import CryptoKit
import Foundation

// WP0 frozen contract (spec 00-spec.md section 1.4). Boundary between the app, the native ANet node
// (Packages/ANetKit, behind ANetHiBridge) and the kernel runtime. Signatures here are pinned by
// ContractFreezeTests; change them only through docs/design/harness/requests-wp0.md.

public enum PeerRole: String, Codable, Sendable { case owner, trust, allow, deny }
public enum InboundPolicyMode: String, Codable, Sendable { case closed, approve }          // never `open` on a phone (Doc10 s10.3)
public enum PairingState: String, Codable, Sendable { case invited, awaitingTrust, active, refused }
public enum JoinStep: String, Codable, Sendable { case pinHub, probe, solvePow, register, publishKeys }

public enum NodeState: Sendable, Equatable, Codable {
    case notSetUp                       // no hub configured
    case joining(JoinStep)
    case awaitingAdmission              // 403 admission_required: show the admit line
    case ready
    case offline(since: Date)
    case clockSkew(seconds: Int)        // |offset| > 120 s
    case failed(code: String)           // a registered `reason` code
}

public struct NodeStatus: Sendable, Equatable, Codable {
    public var aid: String?; public var hubURL: URL?; public var hubAID: String?
    public var state: NodeState; public var lastPollAt: Date?; public var lastNoticeAt: Date?
    public var keysValidThrough: Date?; public var outboxPending: Int; public var inboundHeld: Int
    public var policy: InboundPolicyMode; public var clockOffsetMs: Int?
    public init(aid: String? = nil, hubURL: URL? = nil, hubAID: String? = nil, state: NodeState = .notSetUp, lastPollAt: Date? = nil,
                lastNoticeAt: Date? = nil, keysValidThrough: Date? = nil, outboxPending: Int = 0, inboundHeld: Int = 0,
                policy: InboundPolicyMode = .closed, clockOffsetMs: Int? = nil) {
        self.aid = aid; self.hubURL = hubURL; self.hubAID = hubAID; self.state = state; self.lastPollAt = lastPollAt
        self.lastNoticeAt = lastNoticeAt; self.keysValidThrough = keysValidThrough; self.outboxPending = outboxPending
        self.inboundHeld = inboundHeld; self.policy = policy; self.clockOffsetMs = clockOffsetMs
    }
}

public struct PeerInfo: Identifiable, Sendable, Hashable, Codable {
    public var id: String { aid }; public var aid: String; public var name: String; public var role: PeerRole
    public var pairing: PairingState; public var addedAt: Date; public var lastSeenAt: Date?
    public init(aid: String, name: String, role: PeerRole, pairing: PairingState = .invited, addedAt: Date = Date(), lastSeenAt: Date? = nil) {
        self.aid = aid; self.name = name; self.role = role; self.pairing = pairing; self.addedAt = addedAt; self.lastSeenAt = lastSeenAt
    }
}

/// Errors of the node boundary that exist before the node does (parse and policy failures).
public enum NodeContractError: Error, Sendable, Equatable {
    case invalidHubURL
    case invalidInvite
    case invalidAID
    case missingHub
    case badChecksum
}

public struct PairInvite: Sendable, Equatable {                 // section 3.2
    public var peerAID: String; public var hubURL: URL; public var hubAID: String?; public var name: String?
    public init(peerAID: String, hubURL: URL, hubAID: String? = nil, name: String? = nil) {
        self.peerAID = peerAID; self.hubURL = hubURL; self.hubAID = hubAID; self.name = name
    }
    /// Accepts the URI form (`anethi://pair?...`). A bare 59-char AID has no hub: use `parse(_:hub:hubAID:)`.
    public static func parse(_ text: String) throws -> PairInvite { try PairLink.parseInvite(text, hub: nil, hubAID: nil) }
    /// Accepts the URI form, or a bare 59-character AID plus a separately supplied hub (the already configured one, or the manual form).
    public static func parse(_ text: String, hub: URL?, hubAID: String? = nil) throws -> PairInvite {
        try PairLink.parseInvite(text, hub: hub, hubAID: hubAID)
    }
    public var uri: String {
        var q: [(String, String)] = [("v", "1"), ("aid", peerAID), ("hub", hubURL.absoluteString)]
        if let hubAID { q.append(("hubaid", hubAID)) }
        if let name, !name.isEmpty { q.append(("n", name)) }
        return PairLink.build(host: "pair", q)
    }
}

public struct OwnCard: Sendable, Equatable {
    public var aid: String; public var hubURL: URL; public var hubAID: String; public var name: String
    public init(aid: String, hubURL: URL, hubAID: String, name: String) { self.aid = aid; self.hubURL = hubURL; self.hubAID = hubAID; self.name = name }
    public var uri: String {
        PairLink.build(host: "peer", [("v", "1"), ("aid", aid), ("hub", hubURL.absoluteString), ("hubaid", hubAID), ("n", name)])
    }
    public var trustCommand: String { "anet peers trust \(aid)" }
    public var admitCommand: String { "anet-hub admit \(aid)" }
}

public struct InboundTask: Sendable, Hashable, Identifiable, Codable {
    public var id: String                  // = interaction id (ix); stable across redelivery
    public var fromAID: String; public var fromName: String; public var role: PeerRole
    public var text: String; public var receivedAt: Date
    public init(id: String, fromAID: String, fromName: String, role: PeerRole, text: String, receivedAt: Date = Date()) {
        self.id = id; self.fromAID = fromAID; self.fromName = fromName; self.role = role; self.text = text; self.receivedAt = receivedAt
    }
}

public enum InboundResult: Sendable, Equatable { case done(text: String), failed(reason: String), needsInput(question: String), rejected(reason: String) }
public enum DrainReason: String, Codable, Sendable { case launch, foreground, grace, refresh, processing, continued, intent, manual }

public struct Deadline: Sendable {
    public let at: Date
    public var remaining: TimeInterval { at.timeIntervalSinceNow }
    public init(at: Date) { self.at = at }
    public static func after(_ s: TimeInterval) -> Deadline { Deadline(at: Date().addingTimeInterval(s)) }
    public static let none = Deadline(at: .distantFuture)
}

public struct DrainReport: Sendable, Equatable {
    public var fetched = 0, opened = 0, acked = 0, refused = 0, held = 0, tasksReceived = 0
    /// ANet Inbox wakes among `fetched` (phase 4 item 4.4): no mail and nothing to tell the owner; they only make the phone fetch.
    public var inboxWakes = 0
    public var errors: [String] = []; public var finishedCleanly = true
    public init() {}
}

public protocol InboundTaskSink: Sendable {
    /// Returns only after the task is durably committed on the kernel side (`h_run` row, requestID "ix:"+task.id, idempotent: a second call returns normally).
    /// Throws if it could not be committed; the node then does NOT ack the mailbox row and re-offers the task on the next wake (section 2.6).
    func accept(_ task: InboundTask) async throws
}

public protocol ANetNodeControl: Sendable {
    func status() async -> NodeStatus
    var statusUpdates: AsyncStream<NodeStatus> { get }
    func configureHub(_ url: URL, expectedHubAID: String?) async throws          // throws .invalidHubURL; starts join on next drain
    func ownCard() async throws -> OwnCard                                         // creates identity lazily
    func pair(_ invite: PairInvite) async throws -> PeerInfo                       // adds `owner` (first) or `trust`; sends the hello probe (3.4)
    func peers() async -> [PeerInfo]
    func removePeer(aid: String) async throws
    func setPolicy(_ p: InboundPolicyMode) async throws
    func setSink(_ sink: (any InboundTaskSink)?) async
    func respond(to inboundID: String, _ r: InboundResult) async throws             // idempotent per (inboundID, kind); deterministic mid (2.6 item 1f)
    func unrespondedInbound() async -> [String]                                    // handed but not responded interaction ids, for post-crash reconciliation
    func drain(reason: DrainReason, deadline: Deadline) async -> DrainReport        // join if needed, poll, process, ack, flush outbox
    func forgetHub() async throws                                                  // keeps identity and keys; clears hub pin, notice, cursor
    /// The ANet Inboxes that woke this phone since the last call (contract 1.1 wake), with the last counter of each; taking clears them.
    func takeInboxWakes() async -> [String: UInt64]
}

public extension ANetNodeControl {
    func takeInboxWakes() async -> [String: UInt64] { [:] }
}

public enum DeliveryState: Sendable, Equatable { case handedToHub, delivered, refused(reason: String) }

// MARK: Hub URL policy (spec D4)

/// https required in Release, no exception. `http` to a loopback, RFC 1918 or `.local` host exists in DEBUG builds only.
/// Pure function so the table is testable in both configurations through `allowLocalCleartext`.
public enum HubURLPolicy {
    public static var debugBuild: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    /// Returns the URL normalised to scheme://host[:port] (no path, query, fragment, credentials). Throws `.invalidHubURL`.
    public static func validate(_ url: URL, allowLocalCleartext: Bool = HubURLPolicy.debugBuild) throws -> URL {
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = c.scheme?.lowercased(), let rawHost = c.host?.lowercased(), !rawHost.isEmpty,
              case let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]")), !host.isEmpty,
              c.user == nil, c.password == nil, isValidHost(host) else { throw NodeContractError.invalidHubURL }
        switch scheme {
        case "https": break
        case "http": guard allowLocalCleartext, isLocalHost(host) else { throw NodeContractError.invalidHubURL }
        default: throw NodeContractError.invalidHubURL
        }
        if let p = c.port, !(1...65535).contains(p) { throw NodeContractError.invalidHubURL }
        c.scheme = scheme; c.host = rawHost; c.path = ""; c.query = nil; c.fragment = nil
        guard let out = c.url else { throw NodeContractError.invalidHubURL }
        return out
    }

    public static func validate(_ text: String, allowLocalCleartext: Bool = HubURLPolicy.debugBuild) throws -> URL {
        guard let u = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw NodeContractError.invalidHubURL }
        return try validate(u, allowLocalCleartext: allowLocalCleartext)
    }

    /// Host is a DNS name or an IP literal.
    static func isValidHost(_ host: String) -> Bool {
        if host.contains(":") { return host.allSatisfy { $0.isHexDigit || $0 == ":" || $0 == "." } }     // IPv6 literal (URLComponents strips brackets)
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

    /// Loopback, RFC 1918, or a `.local` name.
    static func isLocalHost(_ host: String) -> Bool {
        if host == "localhost" || host == "::1" || host.hasSuffix(".local") { return true }
        guard let ip = ipv4(host) else { return false }
        return ip[0] == 127 || ip[0] == 10 || (ip[0] == 172 && (16...31).contains(ip[1])) || (ip[0] == 192 && ip[1] == 168)
    }
}

// MARK: Pairing link codec (spec 3.2)

enum PairLink {
    static let scheme = "anethi"

    static func isAID(_ s: String) -> Bool {
        s.utf8.count == 59 && s.hasPrefix("b") && s.utf8.allSatisfy { ($0 >= 97 && $0 <= 122) || ($0 >= 50 && $0 <= 55) }
    }

    static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    static func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: unreserved) ?? s }

    /// chk = first 5 bytes of SHA-256("anethi-pair/v1" 00 canonical query without chk), base32lower (8 chars).
    /// Canonical query: pairs sorted by name then value, `name=value` with unreserved-only percent encoding, joined by `&`.
    static func chk(_ pairs: [(String, String)]) -> String {
        let q = pairs.filter { $0.0 != "chk" }.sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
            .map { enc($0.0) + "=" + enc($0.1) }.joined(separator: "&")
        var data = Data("anethi-pair/v1".utf8); data.append(0); data.append(Data(q.utf8))
        return base32Lower(Array(SHA256.hash(data: data).prefix(5)))
    }

    static func base32Lower(_ bytes: [UInt8]) -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz234567".utf8)
        var out: [UInt8] = []; var acc = 0, bits = 0
        for b in bytes {
            acc = (acc << 8) | Int(b); bits += 8
            while bits >= 5 { bits -= 5; out.append(alphabet[(acc >> bits) & 31]) }
            acc &= (1 << bits) - 1
        }
        if bits > 0 { out.append(alphabet[(acc << (5 - bits)) & 31]) }
        return String(decoding: out, as: UTF8.self)
    }

    static func build(host: String, _ pairs: [(String, String)]) -> String {
        let q = (pairs + [("chk", chk(pairs))]).map { enc($0.0) + "=" + enc($0.1) }.joined(separator: "&")
        return "\(scheme)://\(host)?\(q)"
    }

    static func decode(_ s: Substring) -> String? { String(s).replacingOccurrences(of: "+", with: " ").removingPercentEncoding }

    static func parseInvite(_ raw: String, hub: URL?, hubAID: String?) throws -> PairInvite {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if isAID(text) {
            guard let hub else { throw NodeContractError.missingHub }
            return PairInvite(peerAID: text, hubURL: try HubURLPolicy.validate(hub), hubAID: try checkedAID(hubAID), name: nil)
        }
        guard let qm = text.firstIndex(of: "?"), text.lowercased().hasPrefix("\(scheme)://pair") else { throw NodeContractError.invalidInvite }
        let head = text[..<qm].lowercased()
        guard head == "\(scheme)://pair" || head == "\(scheme)://pair/" else { throw NodeContractError.invalidInvite }
        var pairs: [(String, String)] = []
        for part in text[text.index(after: qm)...].split(separator: "&", omittingEmptySubsequences: true) {
            let kv = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard kv.count == 2, let k = decode(kv[0]), let v = decode(kv[1]) else { throw NodeContractError.invalidInvite }
            pairs.append((k, v))
        }
        func one(_ k: String) -> String? { pairs.first { $0.0 == k }?.1 }
        guard Set(pairs.map(\.0)).count == pairs.count, one("v") == "1" else { throw NodeContractError.invalidInvite }
        guard let given = one("chk"), given == chk(pairs) else { throw NodeContractError.badChecksum }
        guard let aid = one("aid"), isAID(aid) else { throw NodeContractError.invalidAID }
        guard let hubText = one("hub"), let hubURL = URL(string: hubText) else { throw NodeContractError.missingHub }
        let name = one("n").flatMap { $0.isEmpty ? nil : String($0.prefix(64)) }
        return PairInvite(peerAID: aid, hubURL: try HubURLPolicy.validate(hubURL), hubAID: try checkedAID(one("hubaid")), name: name)
    }

    static func checkedAID(_ s: String?) throws -> String? {
        guard let s, !s.isEmpty else { return nil }
        guard isAID(s) else { throw NodeContractError.invalidAID }
        return s
    }
}
