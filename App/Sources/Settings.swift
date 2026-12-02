import Foundation
import HiDesign
import HiLLM
import Security
import SwiftUI

/// E4 / SETTING 条的数据层（design ux-v2 §3.3、§5.17）。UserDefaults 键与 Keychain 账号与旧版兼容，已有用户设置保留。
/// 非敏感项存 UserDefaults；自定义模型的 API Key 存 Keychain（仅本机）。
@Observable
final class HiSettings {
    enum ModelSource: String, CaseIterable, Identifiable { case builtIn, custom, local; var id: String { rawValue } }

    var modelSource: ModelSource { didSet { save() } }
    var customFlavor: LLMFlavor { didSet { save() } }
    var customBaseURL: String { didSet { save() } }
    var customFastModel: String { didSet { save() } }
    var customStrongModel: String { didSet { save() } }
    var customAPIKey: String { didSet { Keychain.set(customAPIKey, for: Self.keyAccount) } }
    /// 敏感类别（财务/身份/凭据）脱敏后可发给模型。默认开，可关。
    var allowSensitive: Bool { didSet { save() } }

    // 显示与输入（E4「显示」；WP3 的输入行/批注读这些值）。
    /// 回车键 = 保存（默认）；false = 换行（保存用 ↑）。
    var enterKeySaves: Bool { didSet { save() } }
    /// 启动时：false = 待录（默认）；true = 弹出键盘。
    var launchToKeyboard: Bool { didSet { save() } }
    /// UX v3 §11：录音时实时字幕（默认开）；关 = 只写文件，停止后整文件转写。低电量模式下同样只写文件。
    var liveCaptions: Bool { didSet { save() } }
    /// UX v3 §11.5 层 3：用大模型只改专有名词（默认关；只发可疑片段 ±20 字，脱敏后）。
    var smartFix: Bool { didSet { save() } }
    /// 批注字号 +1。
    var marginPlus: Bool { didSet { save() } }
    /// 「更快的入口」里无法自检、由用户手动勾选的项（如背面轻点）。
    var fasterManual: Set<String> { didSet { save() } }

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
        enterKeySaves = d.object(forKey: "ui.enterKeySaves") as? Bool ?? true
        launchToKeyboard = d.object(forKey: "ui.launchToKeyboard") as? Bool ?? false
        marginPlus = d.object(forKey: "ui.marginPlus") as? Bool ?? false
        liveCaptions = d.object(forKey: "speech.liveCaptions") as? Bool ?? true
        smartFix = d.object(forKey: "speech.smartFix") as? Bool ?? false
        fasterManual = Set(d.stringArray(forKey: "faster.manual") ?? [])
    }

    private func save() {
        d.set(modelSource.rawValue, forKey: "model.source")
        d.set(customFlavor.rawValue, forKey: "model.flavor")
        d.set(customBaseURL, forKey: "model.baseURL")
        d.set(customFastModel, forKey: "model.fast")
        d.set(customStrongModel, forKey: "model.strong")
        d.set(allowSensitive, forKey: "privacy.allowSensitive")
        d.set(enterKeySaves, forKey: "ui.enterKeySaves")
        d.set(launchToKeyboard, forKey: "ui.launchToKeyboard")
        d.set(marginPlus, forKey: "ui.marginPlus")
        d.set(liveCaptions, forKey: "speech.liveCaptions")
        d.set(smartFix, forKey: "speech.smartFix")
        d.set(Array(fasterManual).sorted(), forKey: "faster.manual")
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
        case .local:
            return nil        // 仅本机：不建大脑，提问走本机检索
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
