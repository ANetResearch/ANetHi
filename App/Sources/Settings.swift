import Foundation
import HiDesign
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
    @State private var testResult: (ok: Bool, text: String)?
    @State private var testing = false
    @State private var shakes = 0

    var body: some View {
        @Bindable var s = model.settings
        ShScreen(String(localized: "Settings", comment: "Settings screen title")) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    section("Model", footer: "Content sent to the model is redacted on your phone first, so the model only sees placeholders. Answers are restored once they return. The key is stored only in this phone’s Keychain.") {
                        VStack(alignment: .leading, spacing: 16) {
                            field("Answer model") {
                                ShTabs(selection: $s.modelSource, items: [.init(.builtIn, String(localized: "Built-in (DeepSeek)", comment: "Model source tab")), .init(.custom, String(localized: "Custom", comment: "Model source tab"))])
                            }
                            if s.modelSource == .custom {
                                VStack(alignment: .leading, spacing: 16) {
                                    field("API type") {
                                        ShTabs(selection: $s.customFlavor, items: [.init(.openAI, String(localized: "OpenAI-compatible", comment: "API flavor tab")), .init(.anthropic, String(localized: "Anthropic-compatible", comment: "API flavor tab"))])
                                    }
                                    field("Endpoint") {
                                        ShInput("https://api.openai.com/v1", text: $s.customBaseURL).urlStyle()
                                    }
                                    field("API Key / Token") { ShInput("sk-…", text: $s.customAPIKey, secure: true) }
                                    field("Default model (required)") { ShInput("gpt-4o-mini", text: $s.customFastModel).urlStyle() }
                                    field("Strong model (optional, for hard questions)") { ShInput("gpt-4o", text: $s.customStrongModel).urlStyle() }
                                }
                                .transition(.blurFade(dy: 8))
                            }
                            HStack(spacing: 12) {
                                Button { Task { await test() } } label: {
                                    HStack(spacing: 8) {
                                        MorphIcon(testing ? .loaderCircle : .zap, size: 16).spinning(testing)
                                        Text("Test connection")
                                    }
                                }
                                .buttonStyle(.sh(.outline, size: .sm)).disabled(testing)
                                if let r = testResult {
                                    HStack(spacing: 6) {
                                        if r.ok { AnimatedCheck(size: 14) } else { Icon(.circleAlert, size: 14).foregroundStyle(Color.sh.destructive) }
                                        Text(r.text).font(.sh(.xs)).foregroundStyle(r.ok ? Color.sh.success : Color.sh.destructive).lineLimit(2)
                                    }
                                    .id(r.text).transition(.blurFade(dy: 4)).shake(trigger: r.ok ? 0 : shakes)
                                }
                            }
                        }
                        .motion(Motion.smoothOut(Motion.medium), value: s.modelSource)
                        .motion(value: testResult?.text)
                    }

                    section("Privacy", footer: "Whether financial details, ID documents, bank cards, keys and similar content may be handed to the model after redaction. When off, memories containing them are searched on this phone only and never sent to the model.") {
                        VStack(alignment: .leading, spacing: 12) {
                            Toggle("Allow sending sensitive categories after redaction", isOn: $s.allowSensitive)
                                .toggleStyle(.sh).font(.sh(.sm, .medium)).foregroundStyle(Color.sh.foreground)
                            ShSeparator()
                            HStack {
                                Text("On-device privacy model").font(.sh(.sm)).foregroundStyle(Color.sh.mutedForeground)
                                Spacer()
                                ShBadge(privacyStateText, variant: model.privacyState == .ready ? .default : .secondary)
                            }
                            .frame(minHeight: 36)
                            .motion(value: model.privacyState)
                        }
                    }

                    section("Capture") {
                        VStack(alignment: .leading, spacing: 12) {
                            kv("Auto-save screenshots", model.screenshots.authorized ? String(localized: "Photos access granted", comment: "Settings value") : String(localized: "Not authorized", comment: "Settings value"))
                            ShSeparator()
                            Button {
                                Task { _ = try? await model.screenshots.ingestNew(prompt: true); model.reload() }
                            } label: { HStack(spacing: 8) { Icon(.image, size: 16); Text("Allow Photos access and import new screenshots now") } }
                                .buttonStyle(.sh(.outline, size: .sm))
                        }
                    }

                    section("Storage") {
                        VStack(spacing: 0) {
                            kv("Memories", "\((try? model.vault.count()) ?? 0)")
                            ShSeparator()
                            kv("Stored on", String(localized: "This phone only", comment: "Settings value"))
                        }
                    }

                    about
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onChange(of: model.settings.llmConfig) { _, _ in model.rebuildBrain() }
        .onChange(of: model.settings.allowSensitive) { _, _ in model.rebuildBrain() }
    }

    private var privacyStateText: String {
        switch model.privacyState {
        case .ready: model.privacy.backend == .neuralEngine ? String(localized: "Ready · Neural Engine", comment: "Privacy model state") : String(localized: "Ready · GPU", comment: "Privacy model state")
        case .warming: String(localized: "Preparing", comment: "Privacy model state")
        case .idle: String(localized: "Not loaded", comment: "Privacy model state")
        case .missing: String(localized: "Not installed, rules only", comment: "Privacy model state")
        case .failed: String(localized: "Load failed, rules only", comment: "Privacy model state")
        }
    }

    private var about: some View {
        VStack(spacing: 10) {
            Image("AnetSmile").resizable().scaledToFit().frame(width: 40, height: 40).accessibilityLabel("ANet")
            Image("AgentNetworkWordmark").resizable().renderingMode(.template).scaledToFit().frame(height: 14)
                .foregroundStyle(Color.sh.mutedForeground).accessibilityLabel("Agent Network")
            Text("ANet Hi \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                .font(.sh(.xs)).foregroundStyle(Color.sh.mutedForeground)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 12)
    }

    private func section<C: View>(_ title: LocalizedStringResource, footer: LocalizedStringResource? = nil, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ShSectionLabel(String(localized: title))
            content().frame(maxWidth: .infinity, alignment: .leading).shCard()
            if let footer { Text(String(localized: footer)).font(.sh(.xs)).foregroundStyle(Color.sh.mutedForeground).padding(.horizontal, 4) }
        }
    }

    private func field<C: View>(_ label: LocalizedStringResource, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) { ShLabel(String(localized: label)); content() }
    }

    private func kv(_ k: LocalizedStringResource, _ v: String) -> some View {
        HStack {
            Text(String(localized: k)).font(.sh(.sm)).foregroundStyle(Color.sh.mutedForeground)
            Spacer()
            Text(v).font(.sh(.sm, .medium)).foregroundStyle(Color.sh.foreground)
        }
        .frame(minHeight: 36)
    }

    private func test() async {
        testing = true
        defer { testing = false }
        guard let cfg = model.settings.llmConfig else { shakes += 1; testResult = (false, String(localized: "Incomplete configuration", comment: "Connection test error")); return }
        do {
            let r = try await ChatClient(config: cfg).ping()
            testResult = (true, String(localized: "Connected: \(String(r.prefix(30)))", comment: "Connection test success; argument is the model reply excerpt"))
        } catch { shakes += 1; testResult = (false, "\(error)") }
    }
}

private extension ShInput {
    func urlStyle() -> some View {
        self.textInputAutocapitalization(.never).autocorrectionDisabled()
    }
}
