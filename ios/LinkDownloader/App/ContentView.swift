import SwiftUI
import UIKit

/// 界面状态（输入文本 + 设置页开关）。用 ObservableObject 而不是 @State，绕开本机坏掉的 SwiftUI 宏插件。
final class UIModel: ObservableObject {
    @Published var text = ""
    @Published var showSettings = false
}

struct ContentView: View {
    @StateObject private var manager = DownloadManager()
    @StateObject private var ui = UIModel()
    @StateObject private var settings = SettingsModel()

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                inputSection
                Divider()
                contentSection
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle("链接解析下载器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: { ui.showSettings = true }) {
                        Image(systemName: "gearshape")
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { hideKeyboard() }
                }
            }
            .sheet(isPresented: $ui.showSettings) {
                SettingsView(settings: settings) { settings.apply() }
            }
        }
        .onAppear {
            PythonRuntime.shared.initialize()
            PythonRuntime.shared.preload()
            settings.apply()
        }
    }

    // MARK: - 输入区

    private var inputSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("粘贴视频、图文或网盘分享链接")
                .font(.footnote)
                .foregroundColor(.secondary)
            HStack(alignment: .top, spacing: 8) {
                TextEditor(text: $ui.text)
                    .frame(minHeight: 70)
                    .padding(6)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.secondary.opacity(0.4), lineWidth: 1)
                    )
                Button(action: {
                    hideKeyboard()
                    manager.parse(text: ui.text)
                }) {
                    Text("解析")
                        .font(.headline)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 16)
                        .background(Color.accentColor)
                        .foregroundColor(.white)
                        .cornerRadius(8)
                }
            }
        }
        .padding()
    }

    // MARK: - 内容区

    @ViewBuilder
    private var contentSection: some View {
        switch manager.state {
        case .idle:
            placeholder
        case .parsing:
            statusView(title: "正在解析…", showProgress: true)
        case .parsed(let options):
            parsedView(options: options)
        case .downloading(let info):
            downloadingView(info)
        case .merging:
            statusView(title: "正在合并音视频…", showProgress: true)
        case .saving:
            statusView(title: "正在保存到相册…", showProgress: true)
        case .finished(let url):
            finishedView(url)
        case .failed(let message):
            failedView(message)
        }
    }

    private var placeholder: some View {
        VStack(spacing: 12) {
            Image(systemName: "arrow.down.doc")
                .font(.system(size: 48))
                .foregroundColor(.secondary)
            Text("粘贴链接后点「解析」\n支持抖音、B站、YouTube、X、小红书等上千个网站")
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
        }
        .padding()
    }

    private func statusView(title: String, showProgress: Bool) -> some View {
        VStack(spacing: 16) {
            if showProgress { ProgressView() }
            Text(title)
                .foregroundColor(.secondary)
        }
        .padding()
    }

    private func parsedView(options: [FormatOption]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let item = manager.item {
                    HStack(alignment: .top, spacing: 12) {
                        AsyncImage(url: URL(string: item.result.thumbnail)) { image in
                            image.resizable().aspectRatio(contentMode: .fill)
                        } placeholder: {
                            Rectangle().fill(Color.secondary.opacity(0.2))
                        }
                        .frame(width: 96, height: 60)
                        .cornerRadius(6)
                        .clipped()

                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.result.title)
                                .font(.headline)
                                .lineLimit(3)
                            Text("\(item.result.platform) · \(item.result.uploader)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    Text("选择清晰度")
                        .font(.subheadline.bold())
                        .padding(.top, 4)

                    ForEach(options) { option in
                        HStack {
                            Text(option.label)
                                .font(.subheadline)
                                .lineLimit(2)
                            Spacer()
                            if option.index == item.selectedIndex {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(.accentColor)
                            } else {
                                Image(systemName: "circle")
                                    .foregroundColor(.secondary.opacity(0.5))
                            }
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color.secondary.opacity(option.index == item.selectedIndex ? 0.15 : 0.05))
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            manager.item?.selectedIndex = option.index
                        }
                    }

                    Button(action: { manager.startDownload() }) {
                        Text("下载")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.accentColor)
                            .foregroundColor(.white)
                            .cornerRadius(10)
                    }
                    .padding(.top, 8)
                }
            }
            .padding()
        }
    }

    private func downloadingView(_ info: ProgressInfo) -> some View {
        VStack(spacing: 16) {
            ProgressView(value: fraction(info))
            Text(progressText(info))
                .font(.subheadline)
                .foregroundColor(.secondary)
            if !info.stage.isEmpty {
                Text(info.stage)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Button("取消") { manager.cancel() }
                .foregroundColor(.red)
                .padding(.top, 4)
        }
        .padding(24)
    }

    private func finishedView(_ url: URL) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 56))
                .foregroundColor(.green)
            Text("下载完成")
                .font(.title3.bold())
            Text("已保存到相册，并在「文件 App → 我的 iPhone → LinkDownloader → Downloads」里也有一份")
                .multilineTextAlignment(.center)
                .font(.footnote)
                .foregroundColor(.secondary)
            Text(url.lastPathComponent)
                .font(.caption)
                .foregroundColor(.secondary)
            Button("再来一个") {
                manager.reset()
                ui.text = ""
            }
            .padding(.top, 8)
        }
        .padding()
    }

    private func failedView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 48))
                .foregroundColor(.orange)
            Text(message)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
            Button("返回") { manager.reset() }
        }
        .padding()
    }

    // MARK: - helpers

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                        to: nil, from: nil, for: nil)
    }

    private func fraction(_ info: ProgressInfo) -> Double {
        guard info.total > 0 else { return 0 }
        return min(1.0, Double(info.done) / Double(info.total))
    }

    private func progressText(_ info: ProgressInfo) -> String {
        let done = ByteCountFormatter.string(fromByteCount: info.done, countStyle: .file)
        let total = info.total > 0 ? ByteCountFormatter.string(fromByteCount: info.total, countStyle: .file) : "未知"
        let speed = ByteCountFormatter.string(fromByteCount: info.speed, countStyle: .file)
        if info.total > 0 {
            return "\(done) / \(total) · \(speed)/s"
        }
        return "\(done) · \(speed)/s"
    }
}
