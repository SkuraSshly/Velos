import VelosOCRKit
import SwiftUI

/// 截屏翻译：译成什么、用哪个引擎（在线的选好后填 Key）、语言包
struct TranslateSettingsView: View {
    @ObservedObject private var prefs = Preferences.shared
    @ObservedObject private var engines = EngineSettingsModel.shared
    @ObservedObject private var packs = LanguagePacks.shared

    /// 语言选项（常用的几种；空字符串 = 自动）
    private static let languages: [TranslateLanguage] = [
        .simplifiedChinese, .traditionalChinese, .english, .japanese, .korean,
        .french, .german, .spanish, .russian,
    ]
    /// 在线引擎：翻译服务（免费额度多的在前）和大模型
    private static let services: [EngineID] = [.tencent, .volcengine, .baidu, .youdao, .deepl, .azure]
    private static let models: [EngineID] = [.claude, .openAI]

    var body: some View {
        SettingsPane {
            SettingsSection {
                SettingsRow(title: "翻译成") {
                    languagePicker($prefs.defaultTargetLanguage, empty: "自动")
                }
                SettingsRow(title: "翻译引擎", caption: engines.result(EngineRouting.chosen)) {
                    HStack(spacing: 8) {
                        engineAction(EngineRouting.chosen)
                        GlassPopup(title: EngineRouting.chosen.displayName) {
                            Picker("", selection: $prefs.defaultEngine) {
                                Text(EngineID.apple.displayName).tag(EngineID.apple.rawValue)
                                Divider()
                                ForEach(Self.services) { Text($0.displayName).tag($0.rawValue) }
                                Divider()
                                ForEach(Self.models) { Text($0.displayName).tag($0.rawValue) }
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                        }
                    }
                }
                EngineKeyRows(model: engines, engine: EngineRouting.chosen)
            }

            SettingsSection {
                SettingsRow(title: "离线语言包") {
                    GlassPopup(title: packs.title) {
                        if !packs.installed.isEmpty {
                            Section("已下载") {
                                ForEach(packs.installed, id: \.self) { Text($0.displayName) }
                            }
                        }
                        Section("下载") {
                            ForEach(packs.missing, id: \.self) { language in Button(language.displayName) { packs.download(language) } }
                        }
                    }
                    .disabled(packs.downloading != nil)
                }
                SwitchRow(title: "译完自动复制", isOn: $prefs.translateAutoCopy)
            }
        }
        .task { await packs.refresh() }
    }

    /// 在线引擎：没填好 Key 时去申请，填好了可以测试
    @ViewBuilder private func engineAction(_ engine: EngineID) -> some View {
        if engine == .apple {
            EmptyView()
        } else if engine.hasCredentials {
            Button(engines.testing.contains(engine) ? "测试中…" : "测试") { engines.test(engine) }
                .buttonStyle(CapsuleButtonStyle())
                .disabled(engines.testing.contains(engine))
        } else if let url = engine.consoleURL {
            Button("申请 Key") { NSWorkspace.shared.open(url) }
                .buttonStyle(CapsuleButtonStyle())
        }
    }

    private func languagePicker(_ selection: Binding<String>, empty: String) -> some View {
        GlassPopup(title: Self.languages.first { $0.rawValue == selection.wrappedValue }?.displayName ?? empty) {
            Picker("", selection: selection) {
                Text(empty).tag("")
                Divider()
                ForEach(Self.languages, id: \.self) { Text($0.displayName).tag($0.rawValue) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }
}

/// 翻译引擎设置的界面状态：Key 输入框的内容（读写钥匙串）、测试结果
@MainActor
final class EngineSettingsModel: ObservableObject {
    static let shared = EngineSettingsModel()

    @Published private var values: [String: String] = [:]
    @Published private(set) var testResults: [EngineID: (ok: Bool, text: String)] = [:]
    @Published private(set) var testing: Set<EngineID> = []
    /// 输入框绑定。改的时候写回（Key、ID 写钥匙串，配置写设置）。
    /// 读的时候：配置照常显示；钥匙串里的 Key、ID 不读出来显示——读钥匙串内容要弹密码框（每次更新签名都不同），
    /// 已经保存的在输入框里提示「已保存」，要换就直接输入新的
    func binding(_ engine: EngineID, _ field: String) -> Binding<String> {
        let key = "\(engine.rawValue).\(field)"
        return Binding(
            get: { [weak self] in
                self?.values[key] ?? (EngineOptions.isOption(field) ? engine.credential(field) : "")
            },
            set: { [weak self] in self?.save($0, engine, field) }
        )
    }

    private func save(_ value: String, _ engine: EngineID, _ field: String) {
        values["\(engine.rawValue).\(field)"] = value
        do {
            try engine.setCredential(value, for: field)
            testResults[engine] = nil
        } catch {
            testResults[engine] = (false, "\(value.isEmpty ? "没能清除" : "没能存进钥匙串")：\(error.localizedDescription)")
        }
    }

    /// 钥匙串里已经保存了、输入框里又没有新输入的字段：显示「已保存」提示和「清除」按钮
    func isSavedInKeychain(_ engine: EngineID, _ field: String) -> Bool {
        _ = values
        return !EngineOptions.isOption(field) && (values["\(engine.rawValue).\(field)"] ?? "").isEmpty && engine.isFilled(field)
    }

    /// 清除钥匙串里保存的这个字段
    func clear(_ engine: EngineID, _ field: String) { save("", engine, field) }

    /// 最近一次测试的结果，或 Key 没存进去的原因
    func result(_ engine: EngineID) -> String? { testResults[engine].map { ($0.ok ? "✓ " : "⚠️ ") + $0.text } }

    /// 测试：把「Hello, world.」翻译成简体中文
    func test(_ engine: EngineID) {
        testing.insert(engine)
        testResults[engine] = nil
        Task { @MainActor in
            defer { testing.remove(engine) }
            do {
                let output = try await engine.translate("Hello, world.", from: .english, to: .simplifiedChinese)
                testResults[engine] = (true, "可以使用：Hello, world. → \(output)")
            } catch {
                testResults[engine] = (false, error.localizedDescription)
            }
        }
    }
}

/// 选的引擎要填的 Key（Apple 翻译没有）。填好才会联网，原文只发给选的这一家，Key 存在钥匙串里
private struct EngineKeyRows: View {
    @ObservedObject var model: EngineSettingsModel
    let engine: EngineID

    var body: some View {
        ForEach(engine.fields, id: \.key) { field in
            SettingsRow(title: field.label) { input(field) }
        }
    }

    private func input(_ field: EngineID.Field) -> some View {
        let text = model.binding(engine, field.key)
        let saved = model.isSavedInKeychain(engine, field.key)
        return HStack(spacing: 4) {
            Group {
                if field.secret {
                    SecureField(field.label, text: text, prompt: Text(""))
                } else {
                    TextField(field.label, text: text, prompt: Text(""))
                }
            }
            .textFieldStyle(.plain)
            .overlay(alignment: .leading) {
                // 不用系统的占位字：它在玻璃上太淡，也不让改颜色
                if text.wrappedValue.isEmpty {
                    Text(saved ? "已保存" : field.placeholder)
                        .foregroundStyle(Color.inkSecondary)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                }
            }
            if saved {
                Button { model.clear(engine, field.key) } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color.inkSecondary)
                }
                .buttonStyle(.plain)
                .help("清除")
                .accessibilityLabel("清除")
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 10)
        .frame(width: 190, height: 24)
        .glassWell()
    }
}
