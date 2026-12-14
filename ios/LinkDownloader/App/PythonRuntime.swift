import Foundation

/// 封装嵌入的 CPython：负责初始化解释器，并把 JSON 请求交给 ios_bridge.dispatch。
/// 所有 Python 调用都串行化到一条专用队列，避免 GIL 冲突。
final class PythonRuntime {

    static let shared = PythonRuntime()

    private let queue = DispatchQueue(label: "com.linkdownloader.python", qos: .userInitiated)
    private var initialized = false
    private var initError: String?

    private init() {}

    /// 在 App 启动时调用一次：初始化解释器并完成 ios_bridge.init。幂等。
    func initialize() {
        queue.sync {
            guard !initialized else { return }
            guard let bundleURL = Bundle.main.resourceURL else {
                initError = "找不到 App 资源目录"
                return
            }
            // python 目录：python/lib/python3.13（标准库）+ app/ + ios_bridge.py
            let pythonRoot = bundleURL.appendingPathComponent("python", isDirectory: true).path

            do {
                try PythonEmbed.initialize(withHome: pythonRoot, path: pythonRoot)
                initialized = true
            } catch {
                initError = error.localizedDescription
                return
            }

            // 把 App 私有目录交给 Python（登录信息、历史记录、临时文件）
            let fm = FileManager.default
            let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            try? fm.createDirectory(at: support, withIntermediateDirectories: true)
            try? fm.createDirectory(at: caches, withIntermediateDirectories: true)
            let filesDir = support.appendingPathComponent("data", isDirectory: true).path
            let cacheDir = caches.appendingPathComponent("tmp", isDirectory: true).path
            try? fm.createDirectory(atPath: filesDir, withIntermediateDirectories: true)
            try? fm.createDirectory(atPath: cacheDir, withIntermediateDirectories: true)

            _ = perform("{\"op\":\"init\",\"files_dir\":\"\(jsonEscape(filesDir))\",\"cache_dir\":\"\(jsonEscape(cacheDir))\"}")
        }
    }

    /// 预加载 yt-dlp 与全部提取器（耗时，异步执行，避免卡住界面）。
    func preload() {
        queue.async { [weak self] in
            guard let self = self else { return }
            _ = self.perform("{\"op\":\"preload\"}")
        }
    }

    /// 把下载选项下发到解析核心（编码偏好 / 连接数 / 是否显示 HDR）。
    func applySettings(codecPref: String, connections: Int, showHDR: Bool) {
        _ = call(op: "apply_settings", params: [
            "codec_pref": codecPref,
            "connections": connections,
            "show_hdr": showHDR,
        ])
    }

    /// 阻塞调用 dispatch（放到后台线程调用），返回解析后的字典。
    func call(op: String, params: [String: Any]) -> [String: Any] {
        var body = params
        body["op"] = op
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: []),
              let json = String(data: data, encoding: .utf8) else {
            return ["ok": false, "error": "请求序列化失败"]
        }
        let raw = queue.sync { perform(json) }
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            return ["ok": false, "error": raw]
        }
        return obj
    }

    /// 直接在串行队列上执行（必须已在 queue 上下文中调用）。
    private func perform(_ json: String) -> String {
        PythonEmbed.dispatch(json)
    }

    // MARK: - 高层接口

    func extractURLs(_ text: String) -> [String] {
        let r = call(op: "extract_urls", params: ["text": text])
        guard r["ok"] as? Bool == true, let urls = r["urls"] as? [String] else { return [] }
        return urls
    }

    func parse(url: String) throws -> ParseResult {
        let r = call(op: "parse", params: ["url": url])
        guard r["ok"] as? Bool == true, let result = r["result"] as? [String: Any] else {
            throw NSError(domain: "LinkDownloader", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: r["error"] as? String ?? "解析失败"])
        }
        if let err = result["error"] as? String, !err.isEmpty {
            let body = result["body"] as? String ?? ""
            throw NSError(domain: "LinkDownloader", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: body.isEmpty ? err : "\(err)\n\(body)"])
        }
        // 播放列表 / 一条链接里多个视频：MVP 暂只支持单个视频
        if result["key"] as? String == nil {
            let hint = result["playlist"] != nil ? "这是一个播放列表 / 合集，请粘贴其中某个视频的链接"
                : (result["videos"] != nil ? "这条链接里包含多个视频，暂不支持，请粘贴单个视频链接"
                : "这个链接暂不支持解析")
            throw NSError(domain: "LinkDownloader", code: 3, userInfo: [NSLocalizedDescriptionKey: hint])
        }
        let data = try JSONSerialization.data(withJSONObject: result, options: [])
        var parsed = try JSONDecoder().decode(ParseResult.self, from: data)
        if parsed.options.isEmpty {
            throw NSError(domain: "LinkDownloader", code: 4,
                          userInfo: [NSLocalizedDescriptionKey: "这个视频的格式在 iOS 上暂时无法处理"])
        }
        parsed.options = parsed.options.enumerated().map { idx, o in
            var o = o
            o.index = idx
            return o
        }
        return parsed
    }

    /// 下载指定清晰度（阻塞，放到后台线程调用）。返回下载到的文件列表（可能是视频+音频两条流）。
    /// 进度写入 outDir/progress.json（Swift 端轮询），取消靠 outDir/cancel.flag。
    func download(key: String, index: Int, outDir: String) throws -> DownloadResult {
        let progressFile = (outDir as NSString).appendingPathComponent("progress.json")
        let cancelFile = (outDir as NSString).appendingPathComponent("cancel.flag")

        let r = call(op: "download", params: [
            "key": key,
            "index": index,
            "out_dir": outDir,
            "progress_file": progressFile,
            "cancel_file": cancelFile,
        ])

        guard r["ok"] as? Bool == true, let result = r["result"] as? [String: Any] else {
            throw NSError(domain: "LinkDownloader", code: 5,
                          userInfo: [NSLocalizedDescriptionKey: r["error"] as? String ?? "下载失败"])
        }
        let data = try JSONSerialization.data(withJSONObject: result, options: [])
        return try JSONDecoder().decode(DownloadResult.self, from: data)
    }

    var isReady: Bool { initialized }
    var errorMessage: String? { initError }

    private func jsonEscape(_ s: String) -> String {
        var out = s
        out = out.replacingOccurrences(of: "\\", with: "\\\\")
        out = out.replacingOccurrences(of: "\"", with: "\\\"")
        out = out.replacingOccurrences(of: "\n", with: "\\n")
        out = out.replacingOccurrences(of: "\r", with: "\\r")
        out = out.replacingOccurrences(of: "\t", with: "\\t")
        return out
    }
}
