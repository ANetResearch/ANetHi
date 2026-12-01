import Foundation
import HiLLM
import Security
import SwiftUI

/// 用户设置。非敏感项存 UserDefaults；自定义模型的 API Key 存 Keychain（仅本机）。
@Observable
final class HiSettings {
    enum ModelSource: String, CaseIterable, Identifiable { case builtIn, custom; var id: String { rawValue } }

    var modelSource: ModelSource { didSet { save() } }
    var customFlavor: LLMFlavor { didSet { save() } }
    var customBaseURL: String { didSet { save() } }
    var customFastModel: String { didSet { save() } }
    var customStrongModel: String { didSet { save() } }
    var customAPIKey: String { didSet { Keychain.set(customAPIKey, for: Self.keyAccount) } }
    /// 敏感类别（财务/身份/凭据）脱敏后可发给模型。默认开，可关。
    var allowSensitive: Bool { didSet { save() } }

    private static let keyAccount = "custom-llm-api-key"
    private let d = UserDefaults.standard

    init() {
        modelSource = ModelSource(rawValue: d.string(forKey: "model.source") ?? "") ?? .builtIn
        customFlavor = LLMFlavor(rawValue: d.string(forKey: "model.flavor") ?? "") ?? .openAI
        customBaseURL = d.string(forKey: "model.baseURL") ?? ""
        customFastModel = d.string(forKey: "model.fast") ?? ""
        customStrongModel = d.string(forKey: "model.strong") ?? ""
        customAPIKey = Keychain.get(Self.keyAccount) ?? ""
        allowSensitive = d.object(forKey: "privacy.allowSensitive") as? Bool ?? true
    }

    private func save() {
        d.set(modelSource.rawValue, forKey: "model.source")
        d.set(customFlavor.rawValue, forKey: "model.flavor")
        d.set(customBaseURL, forKey: "model.baseURL")
        d.set(customFastModel, forKey: "model.fast")
        d.set(customStrongModel, forKey: "model.strong")
        d.set(allowSensitive, forKey: "privacy.allowSensitive")
    }

    /// 内置 key（开发构建注入到 Info.plist）。
    static var builtInKey: String {
        let k = (Bundle.main.object(forInfoDictionaryKey: "HiDeepSeekKey") as? String) ?? ""
        return k.hasPrefix("$(") ? "" : k
    }

    var llmConfig: LLMConfig? {
        switch modelSource {
        case .builtIn:
            let k = Self.builtInKey
            return k.isEmpty ? nil : .deepSeek(apiKey: k)
        case .custom:
            guard let url = URL(string: customBaseURL.trimmingCharacters(in: .whitespaces)), url.scheme?.hasPrefix("http") == true,
                  !customAPIKey.isEmpty, !customFastModel.isEmpty else { return nil }
            return LLMConfig(flavor: customFlavor, baseURL: url, apiKey: customAPIKey, fastModel: customFastModel,
                             strongModel: customStrongModel.isEmpty ? customFastModel : customStrongModel)
        }
    }
}

enum Keychain {
    static let service = "chat.anet.hi"

    static func set(_ value: String, for account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
        guard !value.isEmpty else { return }
        var add = q
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

/// 二级页：设置。
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var testResult: String?
    @State private var testing = false

    var body: some View {
        @Bindable var s = model.settings
        Form {
            Section {
                Picker("回答模型", selection: $s.modelSource) {
                    Text("内置（DeepSeek）").tag(HiSettings.ModelSource.builtIn)
                    Text("自定义").tag(HiSettings.ModelSource.custom)
                }
                if s.modelSource == .custom {
                    Picker("接口类型", selection: $s.customFlavor) {
                        Text("OpenAI 兼容").tag(LLMFlavor.openAI)
                        Text("Anthropic 兼容").tag(LLMFlavor.anthropic)
                    }
                    TextField("Endpoint，例如 https://api.openai.com/v1", text: $s.customBaseURL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    SecureField("API Key / Token", text: $s.customAPIKey)
                    TextField("常用模型（必填）", text: $s.customFastModel)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("强模型（可选，难题时用）", text: $s.customStrongModel)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Button {
                    Task { await test() }
                } label: {
                    HStack { Text("测试连接"); Spacer(); if testing { ProgressView() } }
                }
                .disabled(testing)
                if let testResult { Text(testResult).font(.footnote).foregroundStyle(testResult.hasPrefix("✓") ? .green : .red) }
            } header: { Text("模型") } footer: {
                Text("发给模型的内容会先在手机上脱敏，模型只看到占位符；回答回到手机后再还原。Key 只保存在这台手机的钥匙串里。")
            }

            Section {
                Toggle("敏感类别脱敏后也可发送", isOn: $s.allowSensitive)
            } header: { Text("隐私") } footer: {
                Text("财务、身份证件、银行卡、密钥等内容，脱敏后是否可以交给模型处理。关闭后，含这些内容的记忆只在手机上检索，不发给模型。")
            }

            Section("采集入口") {
                LabeledContent("截屏自动入库", value: model.screenshots.authorized ? "相册已授权" : "未授权")
                Button("授权相册并立即收录新截屏") {
                    Task { _ = try? await model.screenshots.ingestNew(prompt: true); model.reload() }
                }
            }

            Section("存储") {
                LabeledContent("记忆条数", value: "\((try? model.vault.count()) ?? 0)")
                LabeledContent("存放位置", value: "仅此手机")
            }
        }
        .navigationTitle("设置")
        .onChange(of: model.settings.llmConfig) { _, _ in model.rebuildBrain() }
        .onChange(of: model.settings.allowSensitive) { _, _ in model.rebuildBrain() }
    }

    private func test() async {
        testing = true
        defer { testing = false }
        guard let cfg = model.settings.llmConfig else { testResult = "✗ 配置不完整"; return }
        do {
            let r = try await ChatClient(config: cfg).ping()
            testResult = "✓ 已连通：\(r.prefix(30))"
        } catch { testResult = "✗ \(error)" }
    }
}
