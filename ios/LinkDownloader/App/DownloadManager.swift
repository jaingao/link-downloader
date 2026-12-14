import Foundation
import Combine

/// 解析与下载的编排：串起 Python 解析、下载、AVFoundation 合并、保存到相册 / 文件 App。
final class DownloadManager: ObservableObject {

    @Published var state: DownloadState = .idle
    @Published var item: VideoItem?
    @Published var errorMessage: String?

    private let runtime = PythonRuntime.shared
    private let downloadQueue = DispatchQueue(label: "com.linkdownloader.download", qos: .userInitiated)
    private var workDir: URL?
    private var progressTimer: Timer?
    // 卡死检测：多久没收到新数据就判为卡死并取消
    private var lastDoneBytes: Int64 = 0
    private var lastDoneTime = Date()
    private let stallTimeout: TimeInterval = 90

    deinit {
        progressTimer?.invalidate()
    }

    // MARK: - 解析

    func parse(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        state = .parsing
        errorMessage = nil
        downloadQueue.async { [weak self] in
            guard let self = self else { return }
            do {
                let urls = self.runtime.extractURLs(trimmed)
                guard let first = urls.first else {
                    DispatchQueue.main.async { self.state = .failed("没有在文本里找到可解析的链接") }
                    return
                }
                let result = try self.runtime.parse(url: first)
                let item = VideoItem(result: result, selectedIndex: 0)
                DispatchQueue.main.async {
                    self.item = item
                    self.state = .parsed(result.options)
                }
            } catch {
                DispatchQueue.main.async {
                    self.errorMessage = error.localizedDescription
                    self.state = .failed(error.localizedDescription)
                }
            }
        }
    }

    // MARK: - 下载

    func startDownload() {
        guard let item = item else { return }
        let key = item.result.key
        let index = item.selectedIndex

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("linkdl", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            state = .failed("无法创建临时目录")
            return
        }
        workDir = dir
        state = .downloading(ProgressInfo())
        errorMessage = nil
        lastDoneBytes = 0
        lastDoneTime = Date()
        startProgressTimer()

        downloadQueue.async { [weak self] in
            guard let self = self else { return }
            do {
                let res = try self.runtime.download(key: key, index: index, outDir: dir.path)

                if res.cancelled {
                    DispatchQueue.main.async {
                        self.stopProgressTimer()
                        self.state = .idle
                        self.cleanupWorkDir()
                    }
                    return
                }
                if !res.error.isEmpty {
                    throw NSError(domain: "LinkDownloader", code: 4,
                                  userInfo: [NSLocalizedDescriptionKey: res.error])
                }

                // 合并（若有视频+音频两条流）
                DispatchQueue.main.async { self.state = .merging }
                let finalURL = try self.finalize(res, in: dir, ext: res.ext)

                // 保存到相册（视频/图片）并拷贝到文件 App
                DispatchQueue.main.async { self.state = .saving }
                let ext = res.ext.lowercased()
                if Storage.isVideo(ext: ext) {
                    try Storage.saveToPhotos(finalURL, isVideo: true)
                } else if Storage.isImage(ext: ext) {
                    try Storage.saveToPhotos(finalURL, isVideo: false)
                }
                let savedURL = try Storage.copyToDownloads(from: finalURL, ext: ext, title: res.title)

                DispatchQueue.main.async {
                    self.stopProgressTimer()
                    self.state = .finished(savedURL)
                    self.cleanupWorkDir()
                }
            } catch {
                DispatchQueue.main.async {
                    self.stopProgressTimer()
                    self.errorMessage = error.localizedDescription
                    self.state = .failed(error.localizedDescription)
                    self.cleanupWorkDir()
                }
            }
        }
    }

    func cancel() {
        if let dir = workDir {
            try? "1".write(to: dir.appendingPathComponent("cancel.flag"),
                           atomically: true, encoding: .utf8)
        }
    }

    func reset() {
        cancel()
        progressTimer?.invalidate()
        progressTimer = nil
        item = nil
        state = .idle
        errorMessage = nil
        cleanupWorkDir()
    }

    // MARK: - 内部

    private func finalize(_ res: DownloadResult, in dir: URL, ext: String) throws -> URL {
        let paths = res.files
        guard !paths.isEmpty else { throw NSError(domain: "LinkDownloader", code: 5, userInfo: [NSLocalizedDescriptionKey: "下载结果为空"]) }

        if paths.count == 1 {
            return URL(fileURLWithPath: paths[0])
        }
        // 两条流：视频 + 音频 → 合并
        let videoURL = URL(fileURLWithPath: paths[0])
        let audioURL = URL(fileURLWithPath: paths[1])
        let out = dir.appendingPathComponent("merged.\(ext)")
        return try MediaMerger.merge(video: videoURL, audio: audioURL, to: out)
    }

    private func startProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            self?.pollProgress()
        }
    }

    private func stopProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = nil
    }

    private func pollProgress() {
        guard let dir = workDir else { return }
        let file = dir.appendingPathComponent("progress.json")
        guard let data = try? Data(contentsOf: file),
              let info = try? JSONDecoder().decode(ProgressInfo.self, from: data) else { return }
        state = .downloading(info)

        // 卡死检测：长时间没有任何新数据 → 写取消标记，让下载尽快结束而不是永远卡着
        if info.done > lastDoneBytes {
            lastDoneBytes = info.done
            lastDoneTime = Date()
        } else if Date().timeIntervalSince(lastDoneTime) > stallTimeout {
            cancel()
        }
    }

    private func cleanupWorkDir() {
        if let dir = workDir {
            try? FileManager.default.removeItem(at: dir)
            workDir = nil
        }
    }
}
