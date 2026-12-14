import AVFoundation
import Foundation

/// 把分开下载的视频流和音频流合并成一个 MP4（iOS 上没有 ffmpeg，用 AVFoundation 完成）。
enum MediaMerger {

    /// 合并 video 与 audio 到 output。若只有一个文件（或没有音频流），直接返回原文件。
    static func merge(video: URL, audio: URL?, to output: URL) throws -> URL {
        guard let audio = audio else {
            return video
        }
        let videoAsset = AVURLAsset(url: video)
        let audioAsset = AVURLAsset(url: audio)
        guard videoAsset.tracks(withMediaType: .video).first != nil else {
            return video
        }
        guard audioAsset.tracks(withMediaType: .audio).first != nil else {
            return video
        }

        let composition = AVMutableComposition()
        if let vt = videoAsset.tracks(withMediaType: .video).first {
            let track = composition.addMutableTrack(withMediaType: .video,
                                                    preferredTrackID: kCMPersistentTrackID_Invalid)
            try track?.insertTimeRange(CMTimeRange(start: .zero, duration: videoAsset.duration),
                                       of: vt, at: .zero)
        }
        if let at = audioAsset.tracks(withMediaType: .audio).first {
            let track = composition.addMutableTrack(withMediaType: .audio,
                                                    preferredTrackID: kCMPersistentTrackID_Invalid)
            try track?.insertTimeRange(CMTimeRange(start: .zero, duration: audioAsset.duration),
                                       of: at, at: .zero)
        }

        // 先试 passthrough（不重编码，快）；失败/超时再退回重编码。
        if let result = try? export(composition, to: output, preset: AVAssetExportPresetPassthrough, timeout: 300) {
            return result
        }
        return try export(composition, to: output, preset: AVAssetExportPresetHighestQuality, timeout: 3600)
    }

    private static func export(_ asset: AVAsset, to output: URL, preset: String, timeout: TimeInterval) throws -> URL {
        guard let exporter = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw NSError(domain: "MediaMerger", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法创建导出会话"])
        }
        exporter.outputURL = output
        exporter.outputFileType = .mp4
        try? FileManager.default.removeItem(at: output)

        let semaphore = DispatchSemaphore(value: 0)
        exporter.exportAsynchronously {
            semaphore.signal()
        }
        let timedOut = semaphore.wait(timeout: .now() + timeout) == .timedOut

        if timedOut {
            exporter.cancelExport()
            throw NSError(domain: "MediaMerger", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "合并超时"])
        }
        switch exporter.status {
        case .completed:
            return output
        case .failed, .cancelled:
            if let err = exporter.error {
                throw err
            }
            throw NSError(domain: "MediaMerger", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "合并失败"])
        default:
            throw NSError(domain: "MediaMerger", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "合并超时"])
        }
    }
}
