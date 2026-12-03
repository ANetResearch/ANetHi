// ANetNotify: what the app and its Notification Service Extension share (design 18 section 1.2, tier T1).
// Imports Foundation, Security and ANetWire only: the extension may link this and nothing else from ANetKit (scripts/check-deps.sh rule 6).
import Foundation

public enum NotifyShared {
    /// App Group of the app and its extensions (same as HiPaths.appGroup).
    public static let appGroup = "group.chat.anet.hi"
    /// Keychain service of the mirrored keys; the access group is the shared one below, never the app's default group.
    public static let keychainService = "chat.anet.hi.notify"
    /// Info.plist key (both the app and the extension) that carries `$(AppIdentifierPrefix)chat.anet.hi.shared`.
    public static let accessGroupInfoKey = "HiKeychainGroup"
    public static let snapshotFile = "notify-snapshot.json"
    /// App Group defaults key of the in-app language (HiCore LanguageStore.key).
    public static let languageKey = "ui.language"

    public static func accessGroup(bundle: Bundle = .main) -> String? {
        guard let v = bundle.object(forInfoDictionaryKey: accessGroupInfoKey) as? String, !v.isEmpty, !v.contains("$(") else { return nil }
        return v
    }

    public static func container() -> URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) }

    public static func language(defaults: UserDefaults? = UserDefaults(suiteName: appGroup)) -> String? { defaults?.string(forKey: languageKey) }
}

/// What the extension needs to know about the node, written by the app after every wake and status change. No secrets: addresses and
/// the names the owner gave their computers (which the lock screen would show anyway once the notification text names them).
public struct NotifySnapshot: Codable, Equatable, Sendable {
    public var version = 1
    public var aid: String
    public var hubURL: String
    public var hubAID: String
    /// Current key state of the AID (0 before the hub witnessed it, 1 after): the extension signs its poll with the matching key.
    public var keyStateSeq: UInt64
    /// peer AID -> display name
    public var peers: [String: String]
    public var updatedAt: Date
    public init(aid: String, hubURL: String, hubAID: String, keyStateSeq: UInt64, peers: [String: String], updatedAt: Date = Date()) {
        self.aid = aid; self.hubURL = hubURL; self.hubAID = hubAID; self.keyStateSeq = keyStateSeq; self.peers = peers; self.updatedAt = updatedAt
    }

    public func write(to url: URL) throws {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970; enc.outputFormatting = [.sortedKeys]
        try enc.encode(self).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    public static func read(from url: URL) -> NotifySnapshot? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        guard let s = try? dec.decode(NotifySnapshot.self, from: d), s.version == 1 else { return nil }
        return s
    }

    public static func remove(at url: URL) { try? FileManager.default.removeItem(at: url) }
}
