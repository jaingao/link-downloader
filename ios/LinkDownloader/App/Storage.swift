import Foundation
import Photos

/// 把下载完成的文件保存到系统相册 / 文件 App。
enum Storage {

    /// 文件 App 里可看到的下载目录：Documents/Downloads（配合 Info.plist 的 UIFileSharingEnabled）。
    static func downloadsDirectory() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 是否是图片（按扩展名粗略判断）。
    static func isImage(ext: String) -> Bool {
        ["jpg", "jpeg", "png", "gif", "webp", "heic", "bmp"].contains(ext.lowercased())
    }

    /// 是否是视频。
    static func isVideo(ext: String) -> Bool {
        ["mp4", "mov", "m4v", "mkv", "webm"].contains(ext.lowercased())
    }

    /// 把文件拷贝到 Documents/Downloads，返回最终位置。
    @discardableResult
    static func copyToDownloads(from src: URL, ext: String, title: String) throws -> URL {
        var name = title
        for ch in "\\/:*?\"<>|" {
            name = name.replacingOccurrences(of: String(ch), with: "_")
        }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = "video" }
        let dest = downloadsDirectory().appendingPathComponent("\(name).\(ext)")
        var unique = dest
        var i = 2
        while FileManager.default.fileExists(atPath: unique.path) {
            unique = downloadsDirectory().appendingPathComponent("\(name)-\(i).\(ext)")
            i += 1
        }
        try FileManager.default.copyItem(at: src, to: unique)
        return unique
    }

    /// 保存到系统相册（视频 / 图片）。同步实现（在后台线程调用），先申请「仅添加」权限。
    static func saveToPhotos(_ url: URL, isVideo: Bool) throws {
        let library = PHPhotoLibrary.shared()

        // 1. 授权（iOS 14+ 用 addOnly）
        var status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .notDetermined {
            let semaphore = DispatchSemaphore(value: 0)
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { st in
                status = st
                semaphore.signal()
            }
            semaphore.wait()
        }

        guard status == .authorized || status == .limited else {
            throw NSError(domain: "Storage", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "没有相册权限，请在系统设置里允许访问相册"])
        }

        // 2. 写入
        let writeSemaphore = DispatchSemaphore(value: 0)
        var writeError: Error?
        library.performChanges {
            if isVideo {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            } else {
                PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
            }
        } completionHandler: { success, error in
            if !success { writeError = error }
            writeSemaphore.signal()
        }
        writeSemaphore.wait()
        if let e = writeError { throw e }
    }
}
