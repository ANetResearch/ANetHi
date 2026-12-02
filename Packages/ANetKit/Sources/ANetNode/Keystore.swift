import Foundation
import Security
import ANetWire

/// Name of one secret (spec 1.5): `node.install`, `rs`, `k0`, `k1`, `sign.current`, `mbox`, `epoch.<yyyymmdd>`.
public struct KeyName: Hashable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let raw: String
    public init(_ raw: String) { self.raw = raw }
    public init(stringLiteral v: String) { raw = v }
    public var description: String { raw }
    public static let install: KeyName = "node.install"
    public static let rs: KeyName = "rs"
    public static let k0: KeyName = "k0"
    public static let k1: KeyName = "k1"
    public static let signCurrent: KeyName = "sign.current"
    public static let mbox: KeyName = "mbox"
    public static let epochPrefix = "epoch."
    public static func epoch(_ yyyymmdd: String) -> KeyName { KeyName(epochPrefix + yyyymmdd) }
}

public enum KeystoreError: Error, Equatable, Sendable {
    /// errSecInteractionNotAllowed (-25308): the phone is locked before its first unlock. Never "missing".
    case protectedDataUnavailable
    case readBackMismatch
    case status(Int32)
}

/// Secret storage. `get` returns nil only when the item is really absent.
public protocol Keystore: Sendable {
    func get(_ name: KeyName) throws -> Data?
    func put(_ name: KeyName, _ value: Data) throws
    func delete(_ name: KeyName) throws
    /// Every stored name that starts with `prefix` ("" lists all).
    func names(prefix: String) throws -> [KeyName]
}

/// Process memory only.
public final class MemoryKeystore: Keystore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data] = [:]
    public private(set) var locked = false
    public init() {}
    /// Tests: simulate the before-first-unlock state.
    public func setLocked(_ v: Bool) { lock.lock(); locked = v; lock.unlock() }
    public func get(_ name: KeyName) throws -> Data? {
        lock.lock(); defer { lock.unlock() }
        if locked { throw KeystoreError.protectedDataUnavailable }
        return items[name.raw]
    }
    public func put(_ name: KeyName, _ value: Data) throws {
        lock.lock(); defer { lock.unlock() }
        if locked { throw KeystoreError.protectedDataUnavailable }
        items[name.raw] = value
    }
    public func delete(_ name: KeyName) throws {
        lock.lock(); defer { lock.unlock() }
        if locked { throw KeystoreError.protectedDataUnavailable }
        items[name.raw] = nil
    }
    public func names(prefix: String) throws -> [KeyName] {
        lock.lock(); defer { lock.unlock() }
        if locked { throw KeystoreError.protectedDataUnavailable }
        return items.keys.filter { $0.hasPrefix(prefix) }.sorted().map { KeyName($0) }
    }
}

/// One file per item under a directory. For tests and the interop rig, where the unsigned test runner cannot use the Keychain
/// (spec 1.5a item 7). Never used by the app.
public final class FileKeystore: Keystore, @unchecked Sendable {
    private let dir: URL
    private let lock = NSLock()
    public init(directory: URL) throws {
        dir = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    private func url(_ n: KeyName) -> URL { dir.appendingPathComponent(n.raw.replacingOccurrences(of: "/", with: "_") + ".key") }
    public func get(_ name: KeyName) throws -> Data? {
        lock.lock(); defer { lock.unlock() }
        return try? Data(contentsOf: url(name))
    }
    public func put(_ name: KeyName, _ value: Data) throws {
        lock.lock(); defer { lock.unlock() }
        try value.write(to: url(name), options: [.atomic])
        guard let back = try? Data(contentsOf: url(name)), back == value else { throw KeystoreError.readBackMismatch }
    }
    public func delete(_ name: KeyName) throws {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.removeItem(at: url(name))
    }
    public func names(prefix: String) throws -> [KeyName] {
        lock.lock(); defer { lock.unlock() }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return files.filter { $0.hasSuffix(".key") }.map { String($0.dropLast(4)) }.filter { $0.hasPrefix(prefix) }.sorted().map { KeyName($0) }
    }
}

/// The four Security calls the Keychain store makes, injectable so the add-or-update rule, the read-back and the -25308 mapping can be
/// tested without a real keychain (spec 1.5a item 7).
public struct SecItemShim: Sendable {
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
    public static let system = SecItemShim(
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

/// Keychain store: service `chat.anet.hi.node`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, not synchronizable, default access
/// group, no access-control flags (a background wake cannot prompt). Write is add, then update on duplicate, then read back and compare;
/// never delete-then-add (spec 1.5a item 1).
public final class KeychainKeystore: Keystore, @unchecked Sendable {
    public static let service = "chat.anet.hi.node"
    private let shim: SecItemShim
    private let service: String
    public init(shim: SecItemShim = .system, service: String = KeychainKeystore.service) { self.shim = shim; self.service = service }

    func baseQuery(_ name: KeyName?) -> NSMutableDictionary {
        let q = NSMutableDictionary()
        q[kSecClass as String] = kSecClassGenericPassword
        q[kSecAttrService as String] = service
        q[kSecAttrSynchronizable as String] = kCFBooleanFalse
        if let name { q[kSecAttrAccount as String] = name.raw }
        return q
    }

    static func map(_ st: OSStatus) -> KeystoreError { st == errSecInteractionNotAllowed ? .protectedDataUnavailable : .status(st) }

    public func get(_ name: KeyName) throws -> Data? {
        let q = baseQuery(name)
        q[kSecReturnData as String] = kCFBooleanTrue
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        let (st, data) = shim.copy(q)
        if st == errSecItemNotFound { return nil }
        guard st == errSecSuccess else { throw Self.map(st) }
        return data
    }

    public func put(_ name: KeyName, _ value: Data) throws {
        let q = baseQuery(name)
        let attrs = NSMutableDictionary()
        attrs[kSecValueData as String] = value
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let add = NSMutableDictionary(dictionary: q)
        add.addEntries(from: attrs as! [AnyHashable: Any])
        var st = shim.add(add)
        if st == errSecDuplicateItem { st = shim.update(q, attrs) }
        guard st == errSecSuccess else { throw Self.map(st) }
        guard try get(name) == value else { throw KeystoreError.readBackMismatch }
    }

    public func delete(_ name: KeyName) throws {
        let st = shim.delete(baseQuery(name))
        guard st == errSecSuccess || st == errSecItemNotFound else { throw Self.map(st) }
    }

    public func names(prefix: String) throws -> [KeyName] {
        let q = baseQuery(nil)
        q[kSecReturnAttributes as String] = kCFBooleanTrue
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        let (st, names) = shim.list(q)
        if st == errSecItemNotFound { return [] }
        guard st == errSecSuccess else { throw Self.map(st) }
        return names.filter { $0.hasPrefix(prefix) }.sorted().map { KeyName($0) }
    }
}
