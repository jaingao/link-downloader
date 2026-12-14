import SwiftUI

/// 下载相关设置。用 ObservableObject 承载（绕开本机坏掉的 SwiftUI 宏插件），持久化到 UserDefaults。
final class SettingsModel: ObservableObject {
    @Published var codecPreference: String
    @Published var connections: Int
    @Published var showHDR: Bool

    static let codecOptions: [(value: String, label: String)] = [
        ("compat", "兼容优先（H.264）"),
        ("quality", "体积优先"),
        ("best", "画质优先"),
    ]

    init() {
        let d = UserDefaults.standard
        codecPreference = d.string(forKey: "codecPref") ?? "compat"
        connections = d.object(forKey: "connections") as? Int ?? 8
        showHDR = d.object(forKey: "showHDR") as? Bool ?? true
    }

    func save() {
        let d = UserDefaults.standard
        d.set(codecPreference, forKey: "codecPref")
        d.set(connections, forKey: "connections")
        d.set(showHDR, forKey: "showHDR")
    }

    func apply() {
        save()
        PythonRuntime.shared.applySettings(codecPref: codecPreference,
                                           connections: connections,
                                           showHDR: showHDR)
    }
}

struct SettingsView: View {
    @ObservedObject var settings: SettingsModel
    var onChanged: () -> Void

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("下载选项")) {
                    Picker("编码偏好", selection: $settings.codecPreference) {
                        ForEach(SettingsModel.codecOptions, id: \.value) { opt in
                            Text(opt.label).tag(opt.value)
                        }
                    }
                    Stepper(value: $settings.connections, in: 1...32) {
                        Text("每个文件连接数：\(settings.connections)")
                    }
                    Toggle("显示 HDR / 杜比视界", isOn: $settings.showHDR)
                }
                Section(footer: Text("编码偏好只对之后新解析的视频生效。连接数越大，直链下载越快，但对某些服务器可能更易失败。")) {
                    EmptyView()
                }
            }
            .navigationTitle("设置")
            .onChange(of: settings.codecPreference) { _ in onChanged() }
            .onChange(of: settings.connections) { _ in onChanged() }
            .onChange(of: settings.showHDR) { _ in onChanged() }
        }
    }
}
