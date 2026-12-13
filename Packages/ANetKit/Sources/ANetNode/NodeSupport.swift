import Foundation
import ANetWire

// Shared small pieces of the node: clock, errors, the hub URL policy and the crash-injection seam.

/// Wall clock of the node in unix milliseconds. Tests and the interop driver inject a skewed or scripted clock (I7, I12).
public protocol NodeClock: Sendable {
    func nowMS() -> UInt64
}

public struct SystemNodeClock: NodeClock {
    public init() {}
    public func nowMS() -> UInt64 { UInt64(max(0, Date().timeIntervalSince1970 * 1000)) }
}

/// A clock that is the system clock plus an adjustable offset (tests: +10 minutes for I7, +73 hours for the pending-expiry case).
public final class OffsetClock: NodeClock, @unchecked Sendable {
    private let lock = NSLock()
    private var offset: Int64
    public init(offsetMS: Int64 = 0) { offset = offsetMS }
    public func setOffset(ms: Int64) { lock.lock(); offset = ms; lock.unlock() }
    public func nowMS() -> UInt64 {
        lock.lock(); let o = offset; lock.unlock()
        return UInt64(max(0, Int64(Date().timeIntervalSince1970 * 1000) + o))
    }
}

public enum NodeError: Error, Equatable, Sendable, CustomStringConvertible {
    case invalidHubURL
    case notConfigured
    case hubPinMismatch(String)
    case protectedDataUnavailable
    case identityKeysMissing
    case identityKeysMismatch
    case noSuchPeer
    case noSuchTask
    case notReady(String)
    case noUsableKeys(String)
    case hub(reason: String, status: Int)
    case store(String)
    case invalid(String)
    case clockSkew
    case noNotice
    case network(String)

    public var description: String {
        switch self {
        case .invalidHubURL: "invalid_hub_url"
        case .notConfigured: "not_configured"
        case .hubPinMismatch(let s): "hub_pin_mismatch: \(s)"
        case .protectedDataUnavailable: "protected_data_unavailable"
        case .identityKeysMissing: "identity_keys_missing"
        case .identityKeysMismatch: "identity_keys_mismatch"
        case .noSuchPeer: "no_such_peer"
        case .noSuchTask: "no_such_task"
        case .notReady(let s): "not_ready: \(s)"
        case .noUsableKeys(let s): "no_usable_keys: \(s)"
        case .hub(let r, let s): "hub \(s) \(r)"
        case .store(let s): "store: \(s)"
        case .invalid(let s): "invalid: \(s)"
        case .clockSkew: "clock_skew"
        case .noNotice: "no_notice"
        case .network(let s): "network: \(s)"
        }
    }
}

/// The node's own copy of the hub URL policy (spec D4; HiCore keeps one for the pairing parser, ANetNode may not import HiCore).
/// https only in Release; `http` to a loopback, RFC 1918 or `.local` host in DEBUG builds.
public enum HubURLPolicy {
    public static var debugBuild: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    public static func validate(_ url: URL, allowLocalCleartext: Bool = HubURLPolicy.debugBuild) throws -> URL {
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = c.scheme?.lowercased(), let rawHost = c.host?.lowercased(), !rawHost.isEmpty,
              case let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]")), !host.isEmpty,
              c.user == nil, c.password == nil, isValidHost(host) else { throw NodeError.invalidHubURL }
        switch scheme {
        case "https": break
        case "http": guard allowLocalCleartext, isLocalHost(host) else { throw NodeError.invalidHubURL }
        default: throw NodeError.invalidHubURL
        }
        if let p = c.port, !(1...65535).contains(p) { throw NodeError.invalidHubURL }
        c.scheme = scheme; c.host = rawHost; c.path = ""; c.query = nil; c.fragment = nil
        guard let out = c.url else { throw NodeError.invalidHubURL }
        return out
    }

    static func isValidHost(_ host: String) -> Bool {
        if host.contains(":") { return host.allSatisfy { $0.isHexDigit || $0 == ":" || $0 == "." } }
        if ipv4(host) != nil { return true }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard !labels.isEmpty, host.count <= 253 else { return false }
        return labels.allSatisfy { l in
            !l.isEmpty && l.count <= 63 && !l.hasPrefix("-") && !l.hasSuffix("-")
                && l.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }

    static func ipv4(_ host: String) -> [Int]? {
        let p = host.split(separator: ".", omittingEmptySubsequences: false)
        guard p.count == 4 else { return nil }
        var out: [Int] = []
        for s in p {
            guard !s.isEmpty, s.count <= 3, s.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(s), n <= 255 else { return nil }
            out.append(n)
        }
        return out
    }

    static func isLocalHost(_ host: String) -> Bool {
        if host == "localhost" || host == "::1" || host.hasSuffix(".local") { return true }
        guard let ip = ipv4(host) else { return false }
        return ip[0] == 127 || ip[0] == 10 || (ip[0] == 172 && (16...31).contains(ip[1])) || (ip[0] == 192 && ip[1] == 168)
    }
}

/// Crash and fault injection seam (spec 7.5 I4/I6). Active only in DEBUG builds and only when `ANET_FAULTS` lists the point:
/// `afterDecided`, `afterHarnessCommit`, `afterHandedBeforeAck` end the process with `_exit(77)`; `skipAck` makes the node skip the
/// ack request of a drain (the hub then redelivers). A Release binary has no such code path.
public enum NodeFaults {
    #if DEBUG
    /// Fault points armed for the current task and the tasks it starts (a unit test arms one without touching other tests, which
    /// run in parallel in the same process; `ANET_FAULTS` arms them for the whole process, for the crash tests of separate runs).
    @TaskLocal public static var testPoints: Set<String> = []
    #endif

    public static func armed(_ point: String) -> Bool {
        #if DEBUG
        if testPoints.contains(point) { return true }
        guard let v = ProcessInfo.processInfo.environment["ANET_FAULTS"] else { return false }
        return v.split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces) == point }
        #else
        return false
        #endif
    }

    /// Terminates the process at `point` when armed.
    public static func crash(at point: String) {
        #if DEBUG
        if armed(point) {
            FileHandle.standardError.write(Data("NODEFAULT crash at \(point)\n".utf8))
            _exit(77)
        }
        #endif
    }
}

func nowDay(_ ms: UInt64) -> UInt64 { ms / Limits.dayMS }

extension Array where Element == UInt8 {
    var hex: String { Hex.encode(self) }
}
