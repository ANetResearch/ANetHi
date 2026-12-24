import ANetWire
import Foundation

/// The keys of the feature `ring` that the Notification Service Extension may read: for each paired Inbox the seal key and the collapse
/// key derived from its ring secret, and during a rotation the previous pair (`.prev`). They live in the keychain group shared with the
/// extension, under a service of their own (`chat.anet.hi.ring`), because the notify mirror deletes every other item of its service
/// (`KeyMirror.sync`). The ring secret itself and the ring token never come here: the secret stays in the app's own group, and the token
/// cannot be derived from these keys. Items are `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` (`SharedKeyStore`).
///
/// Names: `seal.<inbox key>`, `col.<inbox key>`, and the same with `.prev`; the inbox key is the 8 hex characters of `InboxIDs.key`.
public final class RingKeyStore: @unchecked Sendable {
    public static let service = "chat.anet.hi.ring"
    static let sealPrefix = "seal.", colPrefix = "col.", prevSuffix = ".prev"

    let store: SharedKeyStore
    public init(store: SharedKeyStore) { self.store = store }
    /// The store over the shared access group (`NotifyShared.accessGroup()`; nil: the process default, tests and unsigned builds).
    public convenience init(accessGroup: String?, shim: SharedKeychainShim = .system) {
        self.init(store: SharedKeyStore(accessGroup: accessGroup, service: Self.service, shim: shim))
    }

    /// One pair of keys of one Inbox.
    public struct KeySet: Sendable, Equatable {
        public let inbox: String
        public let seal: [UInt8]
        public let collapse: [UInt8]
        /// The pair of the previous ring secret, kept for a while after a rotation.
        public let previous: Bool
        public init(inbox: String, seal: [UInt8], collapse: [UInt8], previous: Bool) {
            self.inbox = inbox; self.seal = seal; self.collapse = collapse; self.previous = previous
        }
    }

    /// The inbox keys that have keys here.
    public func inboxes() throws -> [String] {
        let names = try store.names(prefix: Self.sealPrefix)
        return Array(Set(names.map { n in
            var k = String(n.dropFirst(Self.sealPrefix.count))
            if k.hasSuffix(Self.prevSuffix) { k = String(k.dropLast(Self.prevSuffix.count)) }
            return k
        })).sorted()
    }

    /// Every pair, the current ones of all Inboxes first, then the previous ones. Throws `SharedKeyError` (locked before the first
    /// unlock, missing entitlement) as the keychain does.
    public func sets() throws -> [KeySet] {
        var cur: [KeySet] = [], prev: [KeySet] = []
        for inbox in try inboxes() {
            for s in try sets(inbox: inbox) { if s.previous { prev.append(s) } else { cur.append(s) } }
        }
        return cur + prev
    }

    /// The current and the previous pair of one Inbox, as far as they exist.
    public func sets(inbox: String) throws -> [KeySet] {
        var out: [KeySet] = []
        for previous in [false, true] {
            let suffix = previous ? Self.prevSuffix : ""
            guard let s = try store.get(Self.sealPrefix + inbox + suffix), s.count == 32,
                  let c = try store.get(Self.colPrefix + inbox + suffix), c.count == 32 else { continue }
            out.append(KeySet(inbox: inbox, seal: Array(s), collapse: Array(c), previous: previous))
        }
        return out
    }

    /// Writes the current pair of an Inbox (derived from its new ring secret).
    public func put(inbox: String, seal: [UInt8], collapse: [UInt8]) throws {
        guard seal.count == 32, collapse.count == 32 else { throw SharedKeyError.status(-50) }
        try store.put(Self.sealPrefix + inbox, Data(seal))
        try store.put(Self.colPrefix + inbox, Data(collapse))
    }

    /// Writes the pair derived from a ring secret.
    public func put(inbox: String, secret: [UInt8]) throws {
        let k = try InboxRing.derive(secret: secret)
        try put(inbox: inbox, seal: k.seal, collapse: k.collapse)
    }

    /// A rotation starts: the current pair is kept as the previous one (rings sealed under it may still arrive for 4 h 5 min).
    public func keepPrevious(inbox: String) throws {
        guard let s = try store.get(Self.sealPrefix + inbox), let c = try store.get(Self.colPrefix + inbox) else { return }
        try store.put(Self.sealPrefix + inbox + Self.prevSuffix, s)
        try store.put(Self.colPrefix + inbox + Self.prevSuffix, c)
    }

    /// The previous pair goes (the rotation's overlap has ended).
    public func dropPrevious(inbox: String) throws {
        try store.delete(Self.sealPrefix + inbox + Self.prevSuffix)
        try store.delete(Self.colPrefix + inbox + Self.prevSuffix)
    }

    /// Every key of one Inbox goes (it was removed, or the phone stopped wanting rings and the overlap has ended).
    public func remove(inbox: String) throws {
        try store.delete(Self.sealPrefix + inbox)
        try store.delete(Self.colPrefix + inbox)
        try dropPrevious(inbox: inbox)
    }

    public func wipe() throws { try store.wipe() }
}
