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

        guard let exporter = AVAssetExportSession(asset: composition,
                                                  presetName: AVAssetExportPresetPassthrough) else {
            throw NSError(domain: "MediaMerger", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法创建导出会话"])
        }
        exporter.outputURL = output
        exporter.outputFileType = .mp4
        try? FileManager.default.removeItem(at: output)

        let semaphore = DispatchSemaphore(value: 0)
        exporter.exportAsynchronously {
            semaphore.signal()
        }
        semaphore.wait()

        switch exporter.status {
        case .completed:
            return output
        case .failed, .cancelled:
            if let err = exporter.error {
                throw err
            }
            throw NSError(domain: "MediaMerger", code: 2, userInfo: [NSLocalizedDescriptionKey: "合并失败"])
        default:
            throw NSError(domain: "MediaMerger", code: 3, userInfo: [NSLocalizedDescriptionKey: "合并超时"])
        }
    }
}
