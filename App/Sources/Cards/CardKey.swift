import CryptoKit
import Foundation
import HiCore
import HiAgent
import Security

/// What Settings may say about the image key. Never the key itself.
nonisolated enum CardKeyStatus: Equatable, Sendable {
    case builtIn, own, none, rejected
}

/// The Gravitex service key, shared by the watercolor cards (doc 31 section 3.5) and the local agent's `web_search` (round 5): one account,
/// one key, one Settings row. Dev builds inject a built-in key into Info.plist (`HiGravitexKey`, from the gitignored `Config/Secrets.xcconfig`);
/// the first launch copies it into the Keychain. The owner can paste their own key and go back. `CardKey` is the old name (an alias).
///
/// Rules: no API returns the key to UI code (only `activeKey()`, read when a request is built: `CardPainterSession`, and the web tools'
/// key closure from `GravitexKey.webTools`); the key is never put in UserDefaults (only a SHA-256 of the bundled value, the source and the hash
/// of a rejected key), logs, toasts, exports or the ledger. A key in a binary can be extracted: before a public release these calls move
/// behind our relay (no key on the phone).
nonisolated struct GravitexKey: Sendable {
    static let service = "chat.anet.hi"
    static let infoKey = "HiGravitexKey"

    var builtInAccount = "gravitex-builtin-key"
    var ownAccount = "gravitex-own-key"
    /// UserDefaults suite (nil = standard).
    var suite: String?
    /// The bundled value as found in Info.plist (`$(…)` or empty = none).
    var bundled: @Sendable () -> String? = { Bundle.main.object(forInfoDictionaryKey: GravitexKey.infoKey) as? String }

    static let shared = GravitexKey()

    private var defaults: UserDefaults { suite.flatMap(UserDefaults.init(suiteName:)) ?? .standard }
    static let hashKey = "cards.key.builtinHash"
    static let sourceKey = "cards.key.source"
    static let rejectedKey = "cards.key.rejectedHash"

    /// The bundled value, or nil when the build has none (empty, or an unexpanded `$(GRAVITEX_API_KEY)`).
    static func bundledValue(_ raw: String?) -> String? {
        guard let v = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty, !v.hasPrefix("$(") else { return nil }
        return v
    }

    static func hash(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined() }

    // MARK: launch

    /// At launch: copy the bundled key into the Keychain when it is new (by hash); a build without a key deletes the built-in account,
    /// so a relay-era build never inherits an old key from the Keychain (which survives app deletion).
    func bootstrap() {
        // A restore to a new device brings UserDefaults back but not the this-device-only Keychain item: "own" without an own key is
        // the built-in key again (Settings must never say "Your own key" while requests use the built-in one).
        if defaults.string(forKey: Self.sourceKey) == "own", read(ownAccount) == nil { defaults.set("builtIn", forKey: Self.sourceKey) }
        guard let value = Self.bundledValue(bundled()) else {
            delete(builtInAccount)
            defaults.removeObject(forKey: Self.hashKey)
            return
        }
        let h = Self.hash(value)
        if defaults.string(forKey: Self.hashKey) != h || read(builtInAccount) == nil {
            write(value, builtInAccount)
            defaults.set(h, forKey: Self.hashKey)
        }
    }

    // MARK: status (safe for UI)

    /// "own" only while the own key is really in the Keychain (`activeKey()` falls back to the built-in key otherwise).
    var source: String { defaults.string(forKey: Self.sourceKey) == "own" && read(ownAccount) != nil ? "own" : "builtIn" }

    var status: CardKeyStatus {
        guard let k = activeKey() else { return .none }
        if defaults.string(forKey: Self.rejectedKey) == Self.hash(k) { return .rejected }
        return source == "own" ? .own : .builtIn
    }

    var hasBuiltIn: Bool { read(builtInAccount) != nil }

    // MARK: changes

    /// Saves the owner's own key and uses it. Empty input does nothing.
    func replace(with key: String) {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        write(k, ownAccount)
        defaults.set("own", forKey: Self.sourceKey)
    }

    /// Back to the built-in key; the own key is deleted.
    func useBuiltIn() {
        delete(ownAccount)
        defaults.set("builtIn", forKey: Self.sourceKey)
    }

    /// 401 / 403 from the image service: `availability = .keyRejected` until the key changes.
    func markRejected() {
        guard let k = activeKey() else { return }
        defaults.set(Self.hash(k), forKey: Self.rejectedKey)
    }

    /// The key a request is built with. Only `CardPainterSession` calls this.
    func activeKey() -> String? {
        if defaults.string(forKey: Self.sourceKey) == "own", let k = read(ownAccount) { return k }
        return read(builtInAccount)
    }

    // MARK: service URL and model (not secret, same Info.plist family)

    static var serviceURL: String { (Bundle.main.object(forInfoDictionaryKey: "HiGravitexURL") as? String) ?? "" }
    static var serviceModel: String? { Bundle.main.object(forInfoDictionaryKey: "HiGravitexModel") as? String }
    static var client: GravitexClient? { GravitexClient(baseURL: serviceURL, model: serviceModel) }
    /// The Responses model for `web_search` (`HiGravitexSearchModel`); empty / unexpanded = `WebToolsConfig.defaultSearchModel` (gpt-5.4-mini).
    static var searchModel: String? { Bundle.main.object(forInfoDictionaryKey: "HiGravitexSearchModel") as? String }

    /// The local agent's web tools over this key (round 5). nil when the build has no service URL: then the agent has no `web_search`
    /// (it keeps `web_fetch`, which needs no key). The key is read per call; a 401 / 403 marks it rejected for the cards too.
    static func webTools(transport: @escaping WebTransport) -> WebToolsConfig {
        WebToolsConfig(search: client, searchModel: searchModel, key: { GravitexKey.shared.activeKey() }, keyRejected: { GravitexKey.shared.markRejected() },
                       transport: transport)
    }

    // MARK: Keychain (this device only, after first unlock: a background completion may need it)

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service, kSecAttrAccount as String: account]
    }

    private func write(_ value: String, _ account: String) {
        SecItemDelete(query(account) as CFDictionary)
        var add = query(account)
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    private func read(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data, !d.isEmpty else { return nil }
        return String(decoding: d, as: UTF8.self)
    }

    private func delete(_ account: String) { SecItemDelete(query(account) as CFDictionary) }
}

/// The cards' name for the shared key (doc 31 code and tests use it).
typealias CardKey = GravitexKey

/// The Paint cards switch (Settings > Privacy, `SettingKey.paintCards`). On by default. Thread-safe (UserDefaults).
nonisolated enum CardSettings {
    static let key = "cards.paint"
    static var paintCards: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}
