import Foundation

// 与 ios_bridge.py 返回的 JSON 对应的数据结构。

struct FormatOption: Identifiable, Codable, Equatable {
    var id: String { "\(index)-\(label)" }
    var index: Int = 0
    var label: String = ""
    var tag: String = ""
    var kind: String = ""          // video / audio / gallery
    var size: Int = 0
    var res: Int = 0
    var streams: Int = 0

    enum CodingKeys: String, CodingKey {
        case label, tag, kind, size, res, streams
    }
}

struct ParseResult: Codable {
    var key: String = ""
    var url: String = ""
    var title: String = ""
    var platform: String = ""
    var uploader: String = ""
    var duration: Int = 0
    var thumbnail: String = ""
    var subs: [String] = []
    var gallery: String = ""
    var options: [FormatOption] = []

    enum CodingKeys: String, CodingKey {
        case key, url, title, platform, uploader, duration, thumbnail, subs, gallery, options
    }
}

struct DownloadResult: Codable {
    var files: [String] = []
    var subs: [String] = []
    var title: String = ""
    var tag: String = ""
    var index: Int = 0
    var fallback: String = ""
    var ext: String = "mp4"
    var note: String = ""
    var cancelled: Bool = false
    var error: String = ""

    enum CodingKeys: String, CodingKey {
        case files, subs, title, tag, index, fallback, ext, note, cancelled, error
    }
}

struct ProgressInfo: Codable, Equatable {
    var done: Int64 = 0
    var total: Int64 = 0
    var speed: Int64 = 0
    var stage: String = ""
}

/// 解析链接后的一个视频卡片。
struct VideoItem: Identifiable {
    let id = UUID()
    let result: ParseResult
    var selectedIndex: Int = 0
}

enum DownloadState: Equatable {
    case idle
    case parsing
    case parsed([FormatOption])
    case downloading(ProgressInfo)
    case merging
    case saving
    case finished(URL)
    case failed(String)
}
