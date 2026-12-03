import Foundation
import Security

/// The few Security calls the shared store makes, injectable so the access-group rule can be tested without a real keychain.
public struct SharedKeychainShim: Sendable {
    public var add: @Sendable (NSDictionary) -> OSStatus
    public var update: @Sendable (NSDictionary, NSDictionary) -> OSStatus
    public var copy: @Sendable (NSDictionary) -> (OSStatus, Data?)
    public var delete: @Sendable (NSDictionary) -> OSStatus
    public var list: @Sendable (NSDictionary) -> (OSStatus, [String])
    public init(add: @escaping @Sendable (NSDictionary) -> OSStatus, update: @escaping @Sendable (NSDictionary, NSDictionary) -> OSStatus,
                copy: @escaping @Sendable (NSDictionary) -> (OSStatus, Data?), delete: @escaping @Sendable (NSDictionary) -> OSStatus,
                list: @escaping @Sendable (NSDictionary) -> (OSStatus, [String])) {
        self.add = add; self.update = update; self.copy = copy; self.delete = delete; self.list = list
    }
    public static let system = SharedKeychainShim(
        add: { SecItemAdd($0 as CFDictionary, nil) },
        update: { SecItemUpdate($0 as CFDictionary, $1 as CFDictionary) },
        copy: { q in
            var out: CFTypeRef?
            let st = SecItemCopyMatching(q as CFDictionary, &out)
            return (st, out as? Data)
        },
        delete: { SecItemDelete($0 as CFDictionary) },
        list: { q in
            var out: CFTypeRef?
            let st = SecItemCopyMatching(q as CFDictionary, &out)
            let rows = (out as? [[String: Any]]) ?? []
            return (st, rows.compactMap { $0[kSecAttrAccount as String] as? String })
        })
}

public enum SharedKeyError: Error, Equatable, Sendable {
    /// The phone is locked before its first unlock (errSecInteractionNotAllowed): never "missing".
    case protectedDataUnavailable
    /// errSecMissingEntitlement: the build has no keychain access group (unsigned build): the extension then falls back to generic text.
    case missingEntitlement
    case status(Int32)
}

/// The copy of the node's keys that the Notification Service Extension may read: `sign.current` and `epoch.*` only, in a keychain access
/// group shared by the app and its extension, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` (readable while locked after first unlock,
/// never leaves the device, not in backups). Everything the node keeps in its own group stays there.
public final class SharedKeyStore: @unchecked Sendable {
    private let shim: SharedKeychainShim
    private let service: String
    private let accessGroup: String?

    /// `accessGroup` nil: the process's default group (unit tests and unsigned builds).
    public init(accessGroup: String?, service: String = NotifyShared.keychainService, shim: SharedKeychainShim = .system) {
        self.accessGroup = accessGroup; self.service = service; self.shim = shim
    }

    func base(_ name: String?) -> NSMutableDictionary {
        let q = NSMutableDictionary()
        q[kSecClass as String] = kSecClassGenericPassword
        q[kSecAttrService as String] = service
        q[kSecAttrSynchronizable as String] = kCFBooleanFalse
        if let accessGroup { q[kSecAttrAccessGroup as String] = accessGroup }
        if let name { q[kSecAttrAccount as String] = name }
        return q
    }

    static func map(_ st: OSStatus) -> SharedKeyError {
        switch st {
        case errSecInteractionNotAllowed: .protectedDataUnavailable
        case errSecMissingEntitlement: .missingEntitlement
        default: .status(st)
        }
    }

    public func get(_ name: String) throws -> Data? {
        let q = base(name)
        q[kSecReturnData as String] = kCFBooleanTrue
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        let (st, data) = shim.copy(q)
        if st == errSecItemNotFound { return nil }
        guard st == errSecSuccess else { throw Self.map(st) }
        return data
    }

    /// Add, then update on duplicate; no delete-then-add (a kill between the two would leave the extension with nothing).
    public func put(_ name: String, _ value: Data) throws {
        let q = base(name)
        let attrs = NSMutableDictionary()
        attrs[kSecValueData as String] = value
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let add = NSMutableDictionary(dictionary: q)
        add.addEntries(from: attrs as! [AnyHashable: Any])
        var st = shim.add(add)
        if st == errSecDuplicateItem { st = shim.update(q, attrs) }
        guard st == errSecSuccess else { throw Self.map(st) }
    }

    public func delete(_ name: String) throws {
        let st = shim.delete(base(name))
        guard st == errSecSuccess || st == errSecItemNotFound else { throw Self.map(st) }
    }

    public func names(prefix: String = "") throws -> [String] {
        let q = base(nil)
        q[kSecReturnAttributes as String] = kCFBooleanTrue
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        let (st, names) = shim.list(q)
        if st == errSecItemNotFound { return [] }
        guard st == errSecSuccess else { throw Self.map(st) }
        return names.filter { $0.hasPrefix(prefix) }.sorted()
    }

    /// Removes every mirrored item (sign-out, identity reset).
    public func wipe() throws { for n in try names() { try delete(n) } }
}
