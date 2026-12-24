import CryptoKit
import Foundation

// The feature `ring` of ANet Inbox 0.4.1 (contract 1.3) on the phone. The phone declares a ring secret S of its own for each paired
// Inbox; for an event the owner should hear while away from the computer, the Inbox seals a short ring body under a key derived from S
// and posts it to the phone's push relay, which passes it to Apple as one alert push. The Notification Service Extension opens it here,
// without a network call. Everything below matches the Inbox's `contract/ring.go` byte for byte (vectors `ring-vectors.json`).
//
// HKDF-SHA256 (RFC 5869), S as input key material, empty salt, 32 bytes: the seal key (`anet-ring/1 seal`), the collapse key
// (`anet-ring/1 collapse`) and the ring token (`anet-ring/1 token`). The sealed text is a 12-byte nonce followed by AES-256-GCM of the body
// padded with spaces to 1536 bytes, with the additional data `anet-ring/1`, a zero byte and the collapse value (22 characters).

public enum InboxRing {
    public static let version = 1
    public static let secretBytes = 32
    public static let nonceBytes = 12
    public static let plainBytes = 1536
    public static let sealedBytes = nonceBytes + plainBytes + 16              // 1564
    /// The ring secret and the ring token on the wire (base64url without padding).
    public static let keyLen = 43
    /// The sealed text on the wire.
    public static let sealedLen = (sealedBytes * 8 + 5) / 6                   // 2086
    public static let collapseLen = 22
    public static let tagLen = 8
    public static let tokenHashLen = 64
    public static let maxURLBytes = 200
    public static let path = "/push/v1/ring"
    /// The relay's expiry of a ring push, and the skew a phone allows beyond it before a ring counts as stale.
    public static let ttlS: Int64 = 4 * 60 * 60
    public static let skewS: Int64 = 300

    public static let infoSeal = "anet-ring/1 seal"
    public static let infoCollapse = "anet-ring/1 collapse"
    public static let infoToken = "anet-ring/1 token"
    /// The label of the phone's own MAC over the references of a delivered ring (the Inbox does not use it).
    public static let infoMAC = "anet-ring/1 mac"
    public static let label = "anet-ring/1"

    public static let kindDone = "done", kindFailed = "failed", kindAsk = "ask", kindAttention = "attention", kindClose = "close"
    public static let kinds = [kindDone, kindFailed, kindAsk, kindAttention, kindClose]

    // Bounds of the contract (`contract/validate.go`, `contract/session.go`).
    static let maxIDLen = 23, maxNameBytes = 32, maxTitleBytes = 120, maxPreviewBytes = 300, maxOptions = 8, maxFree = 2000, maxKindBytes = 16
    static let forms: Set<String> = ["confirm", "plan", "question", "multi", "questions", "elicitation"]

    // MARK: Keys

    /// The three keys a ring secret gives.
    public struct Keys: Sendable, Equatable {
        public let seal: [UInt8]
        public let collapse: [UInt8]
        public let token: [UInt8]
    }

    public static func derive(secret: [UInt8]) throws -> Keys {
        guard secret.count == secretBytes else { throw WireError.invalid("ring secret is \(secretBytes) bytes") }
        func k(_ info: String) throws -> [UInt8] { try HKDF256.derive(ikm: secret, salt: [], info: Array(info.utf8), length: 32) }
        return Keys(seal: try k(infoSeal), collapse: try k(infoCollapse), token: try k(infoToken))
    }

    /// What the phone registers with its relay for a ring token: SHA-256 of the token's 32 bytes, lower-case hex.
    public static func tokenHash(_ token: [UInt8]) -> String { Hex.encode(Array(SHA256.hash(data: token))) }

    /// Names a declaration without revealing it: the first 4 bytes of SHA-256(S || url), lower-case hex.
    public static func tag(secret: [UInt8], url: String) -> String {
        Hex.encode(Array(SHA256.hash(data: secret + Array(url.utf8)).prefix(tagLen / 2)))
    }

    /// The collapse value of a group (the request for `ask` and `close`, the message otherwise): the first 16 bytes of
    /// HMAC-SHA256(collapse key, group), base64url without padding.
    public static func collapse(key: [UInt8], group: String) -> String {
        B64URL.encode(Array(HKDF256.hmac(key: key, Array(group.utf8)).prefix(16)))
    }

    /// `ring.key`: 43 characters of base64url encoding 32 bytes canonically.
    public static func parseKey(_ key: String) -> [UInt8]? {
        guard isB64(key, count: keyLen) else { return nil }
        return B64URL.decodeStrict(key, count: secretBytes)
    }

    public static func key(_ secret: [UInt8]) -> String { B64URL.encode(secret) }

    /// Whether `s` is exactly `count` characters of the base64url alphabet.
    public static func isB64(_ s: String, count: Int) -> Bool {
        let u = Array(s.utf8)
        guard u.count == count else { return false }
        return u.allSatisfy { c in (65...90).contains(c) || (97...122).contains(c) || (48...57).contains(c) || c == 45 || c == 95 }
    }

    // MARK: Sealing

    static func aad(_ collapse: String) -> [UInt8] { Array(label.utf8) + [0] + Array(collapse.utf8) }

    /// Seals the canonical text of a ring body: padded with spaces to 1536 bytes, nonce `nonce` (12 bytes; random when nil). The phone
    /// never seals in production; tests and fixtures do.
    public static func seal(key: [UInt8], collapse: String, body: [UInt8], nonce: [UInt8]? = nil) throws -> [UInt8] {
        guard body.count <= plainBytes else { throw WireError.invalid("a ring body is at most \(plainBytes) bytes") }
        guard isB64(collapse, count: collapseLen) else { throw WireError.invalid("collapse is \(collapseLen) characters of base64url") }
        guard key.count == 32 else { throw WireError.invalid("seal key is 32 bytes") }
        let n = try nonce.map { try AES.GCM.Nonce(data: $0) } ?? AES.GCM.Nonce()
        let plain = body + [UInt8](repeating: 0x20, count: plainBytes - body.count)
        let box = try AES.GCM.seal(plain, using: SymmetricKey(data: key), nonce: n, authenticating: aad(collapse))
        let out = Array(n) + Array(box.ciphertext) + Array(box.tag)
        guard out.count == sealedBytes else { throw WireError.invalid("sealed ring body of \(out.count) bytes") }
        return out
    }

    /// Opens a sealed ring body with the seal key and the collapse value it was sealed with; returns the body without its padding. Fails
    /// for another key, another collapse value, a changed byte or another size.
    public static func open(key: [UInt8], collapse: String, sealed: [UInt8]) throws -> [UInt8] {
        guard sealed.count == sealedBytes, key.count == 32 else { throw WireError.decrypt("size") }
        do {
            let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: sealed[0..<nonceBytes]), ciphertext: sealed[nonceBytes..<(sealedBytes - 16)],
                                            tag: sealed[(sealedBytes - 16)...])
            var plain = Array(try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: aad(collapse)))
            while plain.last == 0x20 { plain.removeLast() }
            return plain
        } catch {
            throw WireError.decrypt("ring")
        }
    }

    /// The sealed text of a ring push (2086 characters of base64url) as its 1564 bytes.
    public static func decodeSealed(_ s: String) -> [UInt8]? {
        guard isB64(s, count: sealedLen) else { return nil }
        return B64URL.decodeStrict(s, count: sealedBytes)
    }

    // MARK: The phone's own MAC

    /// HMAC-SHA256(collapse key, "anet-ring/1 mac" || 0x00 || fields), base64url without padding. `fields` are written in key order, each
    /// as key, 0x00, value, 0x00: the extension computes it over the references it puts in a delivered notification, the app verifies it
    /// before it acts on them.
    public static func mac(key: [UInt8], fields: [String: String]) -> String {
        var m = Array(infoMAC.utf8) + [0]
        for k in fields.keys.sorted() { m += Array(k.utf8) + [0] + Array((fields[k] ?? "").utf8) + [0] }
        return B64URL.encode(HKDF256.hmac(key: key, m))
    }

    /// Compares two MACs in constant time.
    public static func sameMAC(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var d: UInt8 = 0
        for i in 0..<x.count { d |= x[i] ^ y[i] }
        return d == 0
    }

    // MARK: Sanitisation

    /// Whether a banner must not render the scalar: categories Cc and Cf, U+2028 and U+2029.
    static func replaces(_ u: Unicode.Scalar) -> Bool {
        if u.value == 0x2028 || u.value == 0x2029 { return true }
        switch u.properties.generalCategory {
        case .control, .format: return true
        default: return false
        }
    }

    /// Replaces with U+FFFD every character a banner must not render (Cc, Cf, U+2028, U+2029); `replaced` says whether anything was.
    /// Replacement, not removal: a banner never shows a text other than the one decided on.
    public static func text(_ s: String) -> (text: String, replaced: Bool) {
        guard s.unicodeScalars.contains(where: replaces) else { return (s, false) }
        var out = String.UnicodeScalarView()
        for u in s.unicodeScalars { out.append(replaces(u) ? "\u{FFFD}" : u) }
        return (String(out), true)
    }

    /// The same for raw bytes, as the Inbox's `RingText` reads them: each byte that does not start a valid UTF-8 sequence is one U+FFFD.
    public static func text(bytes b: [UInt8]) -> (text: String, replaced: Bool) {
        var out = String.UnicodeScalarView()
        var replaced = false
        var i = 0
        while i < b.count {
            if let (u, n) = decodeScalar(b, at: i) {
                if replaces(u) { out.append("\u{FFFD}"); replaced = true } else { out.append(u) }
                i += n
            } else {
                out.append("\u{FFFD}"); replaced = true; i += 1
            }
        }
        return (String(out), replaced)
    }

    /// One UTF-8 sequence at `i` (shortest form, no surrogates, at most U+10FFFF), or nil.
    static func decodeScalar(_ b: [UInt8], at i: Int) -> (Unicode.Scalar, Int)? {
        let c0 = b[i]
        if c0 < 0x80 { return (Unicode.Scalar(c0), 1) }
        func cont(_ k: Int) -> UInt32? { i + k < b.count && b[i + k] & 0xC0 == 0x80 ? UInt32(b[i + k] & 0x3F) : nil }
        var v: UInt32, n: Int
        switch c0 {
        case 0xC2...0xDF:
            guard let a = cont(1) else { return nil }
            v = UInt32(c0 & 0x1F) << 6 | a; n = 2
        case 0xE0...0xEF:
            guard let a = cont(1), let c = cont(2) else { return nil }
            v = UInt32(c0 & 0x0F) << 12 | a << 6 | c; n = 3
            if v < 0x800 || (0xD800...0xDFFF).contains(v) { return nil }
        case 0xF0...0xF4:
            guard let a = cont(1), let c = cont(2), let d = cont(3) else { return nil }
            v = UInt32(c0 & 0x07) << 18 | a << 12 | c << 6 | d; n = 4
            if v < 0x10000 || v > 0x10FFFF { return nil }
        default:
            return nil
        }
        guard let u = Unicode.Scalar(v) else { return nil }
        return (u, n)
    }

    // MARK: Tokens

    /// A token of the contract (`ValidToken`): 1 to `max` characters of letters, digits, `.`, `_`, `:` and `-`.
    static func validToken(_ s: String, max: Int) -> Bool {
        let u = Array(s.utf8)
        guard !u.isEmpty, u.count <= max else { return false }
        return u.allSatisfy { c in (97...122).contains(c) || (65...90).contains(c) || (48...57).contains(c) || c == 46 || c == 95 || c == 58 || c == 45 }
    }

    /// The urgency of a kind: 0 for close, 1 for done, 2 for failed, ask, attention and a kind this version does not know.
    public static func urgency(_ kind: String) -> Int {
        switch kind {
        case kindClose: 0
        case kindDone: 1
        default: 2
        }
    }
}

// MARK: Ring body

extension InboxRing {
    /// The request of a ring of kind `ask`: what the phone needs to word the banner and to answer from it.
    public struct Ask: Sendable, Equatable {
        public var type: String
        public var form: String
        public var risk: Int
        public var deny: Int
        public var free: Int
        public var expires: Int64
        /// False only when the banner shows everything the answer decides.
        public var clipped: Bool
        public init(type: String, form: String = "", risk: Int, deny: Int, free: Int = 0, expires: Int64, clipped: Bool) {
            self.type = type; self.form = form; self.risk = risk; self.deny = deny; self.free = free; self.expires = expires; self.clipped = clipped
        }
    }

    /// The end of a request that rang: `answered`, `expired` or `cancelled`, and the name of the deciding surface.
    public struct Close: Sendable, Equatable {
        public var reason: String
        public var by: String
        public init(reason: String, by: String = "") { self.reason = reason; self.by = by }
    }

    /// What a ring announces (contract `RingBody`).
    public struct Body: Sendable, Equatable {
        public var v: Int
        public var id: String
        public var kind: String
        public var ref: String
        public var task: String
        public var at: Int64
        public var sent: Int64
        public var title: String
        public var body: String
        public var agent: String
        public var urgency: Int
        public var ask: Ask?
        public var close: Close?
        public init(v: Int = InboxRing.version, id: String, kind: String, ref: String, task: String = "", at: Int64, sent: Int64, title: String = "", body: String = "",
                    agent: String = "", urgency: Int? = nil, ask: Ask? = nil, close: Close? = nil) {
            self.v = v; self.id = id; self.kind = kind; self.ref = ref; self.task = task; self.at = at; self.sent = sent; self.title = title; self.body = body
            self.agent = agent; self.urgency = urgency ?? InboxRing.urgency(kind); self.ask = ask; self.close = close
        }

        /// The group whose collapse value the ring carries: the request for `ask` and `close`, the message itself otherwise.
        public var group: String { kind == InboxRing.kindAsk || kind == InboxRing.kindClose ? ref : id }

        /// A kind this version knows.
        public var isKnown: Bool { InboxRing.kinds.contains(kind) }

        /// Reads an opened ring body strictly, as the Inbox's `ParseRing`: at most 1536 bytes, a JSON object whose members have their
        /// types (unknown members are ignored), `v` 1, a sealing time, and the bounds of the contract.
        public static func parse(_ text: [UInt8]) throws -> Body {
            guard text.count <= InboxRing.plainBytes else { throw WireError.invalid("ring body too long") }
            guard let o = try? JSONSerialization.jsonObject(with: Data(text)) as? [String: Any] else { throw WireError.invalid("ring body is not an object") }
            let r = JSONFields(o)
            var b = Body(v: try r.int("v"), id: try r.string("id"), kind: try r.string("kind"), ref: try r.string("ref"), task: try r.string("task"),
                         at: try r.int64("at"), sent: try r.int64("sent"), title: try r.string("title"), body: try r.string("body"),
                         agent: try r.string("agent"), urgency: try r.int("urgency"))
            if let a = try r.object("ask") {
                let x = JSONFields(a)
                // The two members that decide whether a banner may offer Allow fail closed: an absent or null `clipped` means the banner
                // may not show everything, an absent or null `risk` means high risk.
                b.ask = Ask(type: try x.string("type"), form: try x.string("form"), risk: try x.int("risk", absent: 2), deny: try x.int("deny"),
                            free: try x.int("free"), expires: try x.int64("expires"), clipped: try x.bool("clipped", absent: true))
            }
            if let c = try r.object("close") {
                let x = JSONFields(c)
                b.close = Close(reason: try x.string("reason"), by: try x.string("by"))
            }
            guard b.sent > 0 else { throw WireError.invalid("sent is the time of the sealing") }
            try b.check()
            return b
        }

        /// The bounds of the contract (`RingBody.Check`). A kind this version does not know passes when its common members are valid.
        public func check() throws {
            func str(_ s: String, _ max: Int) -> Bool { s.utf8.count <= max }
            func id(_ s: String) -> Bool { s.isEmpty || InboxRing.validToken(s, max: InboxRing.maxIDLen) }
            func fail(_ why: String) -> WireError { WireError.invalid("ring body: " + why) }
            guard v == InboxRing.version else { throw fail("v") }
            guard InboxRing.validToken(self.id, max: InboxRing.maxIDLen) else { throw fail("id") }
            guard InboxRing.validToken(kind, max: InboxRing.maxKindBytes) else { throw fail("kind") }
            guard id(ref), id(task) else { throw fail("ref") }
            guard at > 0, sent >= 0 else { throw fail("at") }
            guard str(title, InboxRing.maxTitleBytes), str(body, InboxRing.maxPreviewBytes), str(agent, InboxRing.maxNameBytes) else { throw fail("bounds") }
            guard (0...2).contains(urgency) else { throw fail("urgency") }
            if isKnown {
                guard urgency == InboxRing.urgency(kind) else { throw fail("urgency of kind") }
                guard (ask != nil) == (kind == InboxRing.kindAsk), (close != nil) == (kind == InboxRing.kindClose) else { throw fail("ask or close") }
                guard !ref.isEmpty || kind == InboxRing.kindAttention else { throw fail("ref required") }
            }
            if let a = ask {
                guard ["approval", "choice", "context"].contains(a.type) else { throw fail("ask.type") }
                guard a.form.isEmpty || InboxRing.forms.contains(a.form) else { throw fail("ask.form") }
                guard (0...2).contains(a.risk), a.deny >= 0, a.deny < InboxRing.maxOptions, (0...InboxRing.maxFree).contains(a.free), a.expires >= 0 else {
                    throw fail("ask range")
                }
            }
            if let c = close {
                guard ["answered", "expired", "cancelled"].contains(c.reason) else { throw fail("close.reason") }
                guard str(c.by, InboxRing.maxNameBytes) else { throw fail("close.by") }
            }
        }

        /// The canonical text (the Inbox's `Encode`, without shortening): members in order, `task` for `ask` and `attention` or when not
        /// empty, no HTML escaping, no white space.
        public func encoded() -> [UInt8] {
            var s = "{\"v\":\(v),\"id\":\(Self.quote(id)),\"kind\":\(Self.quote(kind)),\"ref\":\(Self.quote(ref))"
            if kind == InboxRing.kindAsk || kind == InboxRing.kindAttention || !task.isEmpty { s += ",\"task\":" + Self.quote(task) }
            s += ",\"at\":\(at),\"sent\":\(sent),\"title\":\(Self.quote(title)),\"body\":\(Self.quote(body)),\"agent\":\(Self.quote(agent)),\"urgency\":\(urgency)"
            if let a = ask {
                s += ",\"ask\":{\"type\":\(Self.quote(a.type)),\"form\":\(Self.quote(a.form)),\"risk\":\(a.risk),\"deny\":\(a.deny),\"free\":\(a.free),"
                s += "\"expires\":\(a.expires),\"clipped\":\(a.clipped)}"
            }
            if let c = close { s += ",\"close\":{\"reason\":\(Self.quote(c.reason)),\"by\":\(Self.quote(c.by))}" }
            return Array((s + "}").utf8)
        }

        /// A JSON string as Go's encoder writes it without HTML escaping.
        static func quote(_ s: String) -> String {
            var o = "\""
            for u in s.unicodeScalars {
                switch u {
                case "\"": o += "\\\""
                case "\\": o += "\\\\"
                case "\n": o += "\\n"
                case "\r": o += "\\r"
                case "\t": o += "\\t"
                case "\u{08}": o += "\\b"
                case "\u{0C}": o += "\\f"
                case "\u{2028}": o += "\\u2028"
                case "\u{2029}": o += "\\u2029"
                default:
                    if u.value < 0x20 { o += String(format: "\\u%04x", u.value) } else { o.unicodeScalars.append(u) }
                }
            }
            return o + "\""
        }
    }
}

/// Reads members of a JSON object with their types: absent or null is the zero value (or the value the caller names), any other type
/// refuses.
struct JSONFields {
    let o: [String: Any]
    init(_ o: [String: Any]) { self.o = o }

    private func value(_ k: String) -> Any? {
        guard let v = o[k], !(v is NSNull) else { return nil }
        return v
    }
    private func number(_ k: String) throws -> NSNumber? {
        guard let v = value(k) else { return nil }
        guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), !CFNumberIsFloatType(n) else { throw WireError.invalid("\(k) is an integer") }
        return n
    }
    func string(_ k: String) throws -> String {
        guard let v = value(k) else { return "" }
        guard let s = v as? String else { throw WireError.invalid("\(k) is a string") }
        return s
    }
    func int(_ k: String, absent: Int = 0) throws -> Int {
        guard let n = try number(k) else { return absent }
        guard let i = Int(exactly: n.int64Value) else { throw WireError.invalid(k) }
        return i
    }
    func int64(_ k: String) throws -> Int64 { try number(k)?.int64Value ?? 0 }
    func bool(_ k: String, absent: Bool = false) throws -> Bool {
        guard let v = value(k) else { return absent }
        guard let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { throw WireError.invalid("\(k) is a boolean") }
        return n.boolValue
    }
    func object(_ k: String) throws -> [String: Any]? {
        guard let v = value(k) else { return nil }
        guard let d = v as? [String: Any] else { throw WireError.invalid("\(k) is an object") }
        return d
    }
}
