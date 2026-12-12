// Port of ANetCore wire/wsframe (v0.17.1) with the push and watch channels of wire/registry.json (ws_frames) as a static table.
// ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

/// Strict checking of the JSON frames of the hub's WebSocket channels (connectivity v2 sections 3.1.4 and 3.2). A frame is one JSON
/// object with a string member `t` naming a frame the sender's direction may send on the channel; an unknown member, a missing
/// required member, a wrong type, a number that is not a non-negative integer of at most 2^53 - 1, a duplicate member, U+0000 in a
/// string, invalid UTF-8, padded or non-canonical base64url, a value outside its size bounds or an unlisted enum value is a bad
/// frame (reason `bad_frame`, close 4400). A message above the size limit of its direction is `tooLarge` (close 1009).
public enum WSFrame {
    public enum Failure: Error, Equatable, Sendable { case badFrame(String), tooLarge }

    public enum Dir: String, Sendable { case hub, node }

    indirect enum FieldType: Sendable {
        case uint(values: [UInt64])
        case bool
        case string(max: Int)
        case aid
        case b64url(size: Int, max: Int)
        case enumeration([String])
        case reason
        case objects(min: Int, max: Int, fields: [Field], together: [String])
        case scalars(min: Int, max: Int, of: FieldType)
    }

    struct Field: Sendable {
        let name: String
        let type: FieldType
        let required: Bool
        init(_ name: String, _ type: FieldType, _ required: Bool = true) { self.name = name; self.type = type; self.required = required }
    }

    struct Frame: Sendable {
        let t: String
        let dir: Dir
        let fields: [Field]
        var oneOf: [String] = []
    }

    public struct Channel: Sendable {
        public let name: String
        public let maxBytes: [Dir: Int]
        let reasons: [String]
        let frames: [Frame]
        func frame(_ t: String, from: Dir) -> Frame? { frames.first { StrictJSON.same($0.t, t) && $0.dir == from } }
    }

    static let noticeErrors = ["quarantine", "not_admitted", "not_witness"]

    /// `ws_frames.push` of registry 0.4.0 (ANetCore v0.17.1).
    public static let push = Channel(
        name: "push", maxBytes: [.hub: 4 << 20, .node: 1 << 20],
        reasons: ["bad_frame", "unauthorized", "ts_stale", "replayed", "unknown_aid", "bad_authority", "sub_limit", "not_subscribed", "overloaded",
                  "shutdown", "rate_limited", "bad_ack_item"],
        frames: [
            Frame(t: "hello", dir: .hub, fields: [Field("v", .uint(values: [4])), Field("hub", .aid), Field("nonce", .b64url(size: 32, max: 0)), Field("ts", .uint(values: [])),
                                                  Field("inline_max", .uint(values: [])), Field("hb", .uint(values: [])), Field("roster_seq", .uint(values: []))]),
            Frame(t: "sub_ok", dir: .hub, fields: [Field("aid", .aid), Field("pending", .uint(values: [])), Field("notice", .b64url(size: 0, max: 1024), false),
                                                   Field("notice_error", .enumeration(noticeErrors), false)]),
            Frame(t: "sub_err", dir: .hub, fields: [Field("aid", .aid), Field("reason", .reason), Field("retry_after", .uint(values: []), false)]),
            Frame(t: "mail", dir: .hub, fields: [Field("aid", .aid),
                                                 Field("items", .objects(min: 1, max: 100, fields: [Field("id", .uint(values: [])), Field("at", .uint(values: [])),
                                                                                                    Field("size", .uint(values: [])), Field("env", .b64url(size: 0, max: 0), false)], together: [])),
                                                 Field("more", .bool)]),
            Frame(t: "acked", dir: .hub, fields: [Field("aid", .aid), Field("ref", .uint(values: [])), Field("acked", .uint(values: [])), Field("stored", .uint(values: []))]),
            Frame(t: "notice", dir: .hub, fields: [Field("aid", .aid), Field("notice", .b64url(size: 0, max: 1024), false), Field("notice_error", .enumeration(noticeErrors), false)],
                  oneOf: ["notice", "notice_error"]),
            Frame(t: "moved", dir: .hub, fields: [Field("aid", .aid)]),
            Frame(t: "bye", dir: .hub, fields: [Field("reason", .reason), Field("retry_after", .uint(values: []), false)]),
            Frame(t: "err", dir: .hub, fields: [Field("reason", .reason), Field("ref", .uint(values: []), false), Field("aid", .aid, false), Field("item", .uint(values: []), false)]),
            Frame(t: "sub", dir: .node, fields: [Field("aid", .aid), Field("seq", .uint(values: [])), Field("ts", .uint(values: [])), Field("authority", .string(max: 255)),
                                                 Field("sig", .b64url(size: 64, max: 0)), Field("after", .uint(values: []))]),
            Frame(t: "unsub", dir: .node, fields: [Field("aid", .aid)]),
            Frame(t: "ack", dir: .node, fields: [Field("ref", .uint(values: [])), Field("aid", .aid),
                                                 Field("items", .objects(min: 1, max: 1000, fields: [Field("id", .uint(values: [])), Field("handle", .b64url(size: 16, max: 0), false),
                                                                                                     Field("dack", .b64url(size: 80, max: 0), false)], together: ["handle", "dack"]))]),
            Frame(t: "defer", dir: .node, fields: [Field("aid", .aid), Field("ids", .scalars(min: 1, max: 1000, of: .uint(values: [])))]),
            Frame(t: "redo", dir: .node, fields: [Field("aid", .aid), Field("after", .uint(values: []))]),
            Frame(t: "notice_req", dir: .node, fields: [Field("aid", .aid)]),
        ])

    /// `ws_frames.watch` of registry 0.4.0 (ANetCore v0.17.1).
    public static let watch = Channel(
        name: "watch", maxBytes: [.hub: 64 << 10, .node: 64 << 10],
        reasons: ["bad_frame", "bad_status_query", "rate_limited", "overloaded", "shutdown"],
        frames: [
            Frame(t: "hello", dir: .hub, fields: [Field("v", .uint(values: [4])), Field("hub", .aid)]),
            Frame(t: "watch", dir: .node, fields: [Field("items", .objects(min: 1, max: 64, fields: [Field("rid", .b64url(size: 16, max: 0)), Field("handle", .b64url(size: 16, max: 0))], together: [])),
                                                   Field("via_hub", .aid, false)]),
            Frame(t: "status", dir: .hub, fields: [Field("items", .objects(min: 1, max: 64, fields: [Field("rid", .b64url(size: 16, max: 0)),
                                                                                                    Field("state", .enumeration(["queued", "done", "unknown"])),
                                                                                                    Field("dack", .b64url(size: 80, max: 0), false)], together: []))]),
            Frame(t: "got", dir: .node, fields: [Field("rids", .scalars(min: 1, max: 64, of: .b64url(size: 16, max: 0)))]),
            Frame(t: "err", dir: .hub, fields: [Field("reason", .reason), Field("ref", .uint(values: []), false), Field("aid", .aid, false), Field("item", .uint(values: []), false)]),
        ])

    /// Checks one text message that a sender in direction `from` sent on `ch`; returns the parsed frame and its type.
    public static func validate(_ ch: Channel, from: Dir, _ msg: [UInt8]) throws -> (t: String, value: StrictJSON) {
        if let limit = ch.maxBytes[from], msg.count > limit { throw Failure.tooLarge }
        let v: StrictJSON
        do { v = try StrictJSON.parse(msg) } catch { throw Failure.badFrame("\(error)") }
        guard v.isObject else { throw Failure.badFrame("not a JSON object") }
        guard let t = v.member("t")?.text else { throw Failure.badFrame("member t missing or not a string") }
        guard let fr = ch.frame(t, from: from) else { throw Failure.badFrame("\(from.rawValue) does not send frame \(t) on \(ch.name)") }
        do { try checkObject(v, fr.fields, extra: ["t"], together: [], ch) } catch let f as Failure {
            if case .badFrame(let d) = f { throw Failure.badFrame("\(t): \(d)") }
            throw f
        }
        if !fr.oneOf.isEmpty, fr.oneOf.filter({ v.member($0) != nil }).count != 1 { throw Failure.badFrame("\(t): exactly one of \(fr.oneOf.joined(separator: ", "))") }
        return (t, v)
    }

    static func checkObject(_ v: StrictJSON, _ fields: [Field], extra: [String], together: [String], _ ch: Channel) throws {
        guard v.isObject else { throw Failure.badFrame("not an object") }
        let allowed = Set((extra + fields.map(\.name)).map { Array($0.utf8) })
        for f in fields where f.required && v.member(f.name) == nil { throw Failure.badFrame("member \(f.name) missing") }
        for n in v.memberNames where !allowed.contains(Array(n.utf8)) { throw Failure.badFrame("unknown member \(n)") }
        for f in fields { if let m = v.member(f.name) { try checkValue(m, f.type, ch, name: f.name) } }
        if !together.isEmpty {
            let n = together.filter { v.member($0) != nil }.count
            if n != 0 && n != together.count { throw Failure.badFrame("\(together.joined(separator: " and ")): present together or not at all") }
        }
    }

    static func checkValue(_ v: StrictJSON, _ type: FieldType, _ ch: Channel, name: String) throws {
        func bad(_ d: String) -> Failure { Failure.badFrame("\(name): \(d)") }
        switch type {
        case .uint(let values):
            guard let n = v.uint else { throw bad("not a non-negative integer up to 2^53-1") }
            if !values.isEmpty && !values.contains(n) { throw bad("\(n) is not allowed") }
        case .bool: guard v.bool != nil else { throw bad("not a boolean") }
        case .string(let max):
            guard let s = v.text else { throw bad("not a string") }
            if max > 0 && s.utf8.count > max { throw bad("over \(max) bytes") }
        case .aid: guard let s = v.text, AID.isValid(s) else { throw bad("not an AID") }
        case .b64url(let size, let max):
            guard let s = v.text, let b = B64URL.decodeStrict(s), B64URL.encode(b) == s else { throw bad("not strict unpadded base64url") }
            if size > 0 && b.count != size { throw bad("\(b.count) bytes, want \(size)") }
            if max > 0 && b.count > max { throw bad("\(b.count) bytes, at most \(max)") }
        case .enumeration(let values): guard let s = v.text, values.contains(where: { StrictJSON.same($0, s) }) else { throw bad("not one of \(values.joined(separator: ", "))") }
        case .reason: guard let s = v.text, ch.reasons.contains(where: { StrictJSON.same($0, s) }) else { throw bad("not a reason of channel \(ch.name)") }
        case .objects(let min, let max, let fields, let together):
            guard let a = v.items else { throw bad("not an array") }
            guard a.count >= min, max == 0 || a.count <= max else { throw bad("\(a.count) items, want \(min) to \(max)") }
            for (i, it) in a.enumerated() {
                do { try checkObject(it, fields, extra: [], together: together, ch) }
                catch let f as Failure { if case .badFrame(let d) = f { throw bad("item \(i): \(d)") }; throw f }
            }
        case .scalars(let min, let max, let of):
            guard let a = v.items else { throw bad("not an array") }
            guard a.count >= min, max == 0 || a.count <= max else { throw bad("\(a.count) items, want \(min) to \(max)") }
            for (i, it) in a.enumerated() { try checkValue(it, of, ch, name: "\(name) item \(i)") }
        }
    }
}

// MARK: typed push frames

/// A validated hub-to-node frame of the push channel.
public enum PushHubFrame: Equatable, Sendable {
    public struct MailItem: Equatable, Sendable { public var id: UInt64; public var at: UInt64; public var size: UInt64; public var env: [UInt8]? }
    case hello(hub: String, nonce: [UInt8], ts: UInt64, inlineMax: UInt64, hb: UInt64, rosterSeq: UInt64)
    case subOK(aid: String, pending: UInt64, notice: [UInt8]?, noticeError: String?)
    case subErr(aid: String, reason: String, retryAfter: UInt64?)
    case mail(aid: String, items: [MailItem], more: Bool)
    case acked(aid: String, ref: UInt64, acked: UInt64, stored: UInt64)
    case notice(aid: String, notice: [UInt8]?, noticeError: String?)
    case moved(aid: String)
    case bye(reason: String, retryAfter: UInt64?)
    case err(reason: String, ref: UInt64?, aid: String?, item: UInt64?)

    /// Strict decode of one text message from the hub (WSFrame.validate, then the typed values).
    public static func decode(_ msg: [UInt8]) throws -> PushHubFrame {
        let (t, v) = try WSFrame.validate(WSFrame.push, from: .hub, msg)
        func s(_ k: String) -> String { v.member(k)?.text ?? "" }
        func u(_ k: String) -> UInt64 { v.member(k)?.uint ?? 0 }
        func ou(_ k: String) -> UInt64? { v.member(k)?.uint }
        func b(_ k: String) -> [UInt8]? { v.member(k)?.text.flatMap { B64URL.decodeStrict($0) } }
        switch t {
        case "hello": return .hello(hub: s("hub"), nonce: b("nonce") ?? [], ts: u("ts"), inlineMax: u("inline_max"), hb: u("hb"), rosterSeq: u("roster_seq"))
        case "sub_ok": return .subOK(aid: s("aid"), pending: u("pending"), notice: b("notice"), noticeError: v.member("notice_error")?.text)
        case "sub_err": return .subErr(aid: s("aid"), reason: s("reason"), retryAfter: ou("retry_after"))
        case "mail":
            let items = (v.member("items")?.items ?? []).map { it in
                MailItem(id: it.member("id")?.uint ?? 0, at: it.member("at")?.uint ?? 0, size: it.member("size")?.uint ?? 0,
                         env: it.member("env")?.text.flatMap { B64URL.decodeStrict($0) })
            }
            return .mail(aid: s("aid"), items: items, more: v.member("more")?.bool ?? false)
        case "acked": return .acked(aid: s("aid"), ref: u("ref"), acked: u("acked"), stored: u("stored"))
        case "notice": return .notice(aid: s("aid"), notice: b("notice"), noticeError: v.member("notice_error")?.text)
        case "moved": return .moved(aid: s("aid"))
        case "bye": return .bye(reason: s("reason"), retryAfter: ou("retry_after"))
        default: return .err(reason: s("reason"), ref: ou("ref"), aid: v.member("aid")?.text, item: ou("item"))
        }
    }
}

/// Node-to-hub frames, encoded with the member order of the specification's examples.
public enum PushNodeFrame {
    public struct AckItem: Equatable, Sendable {
        public var id: UInt64; public var handle: [UInt8]?; public var dack: [UInt8]?
        public init(id: UInt64, handle: [UInt8]? = nil, dack: [UInt8]? = nil) { self.id = id; self.handle = handle; self.dack = dack }
    }

    static func q(_ s: String) -> String {
        // The values written here are AIDs, base64url, authorities and frame names: no character needs escaping. Anything else is
        // escaped as JSON requires, so the frame stays well formed whatever the caller passes.
        var o = "\""
        for c in s.unicodeScalars {
            switch c {
            case "\"": o += "\\\""
            case "\\": o += "\\\\"
            case _ where c.value < 0x20: o += String(format: "\\u%04x", c.value)
            default: o.unicodeScalars.append(c)
            }
        }
        return o + "\""
    }

    public static func sub(aid: String, seq: UInt64, ts: UInt64, authority: String, sig: [UInt8], after: UInt64) -> [UInt8] {
        Array("{\"t\":\"sub\",\"aid\":\(q(aid)),\"seq\":\(seq),\"ts\":\(ts),\"authority\":\(q(authority)),\"sig\":\(q(B64URL.encode(sig))),\"after\":\(after)}".utf8)
    }
    public static func unsub(aid: String) -> [UInt8] { Array("{\"t\":\"unsub\",\"aid\":\(q(aid))}".utf8) }
    public static func ack(ref: UInt64, aid: String, items: [AckItem]) -> [UInt8] {
        let its = items.map { i -> String in
            if let h = i.handle, let d = i.dack { return "{\"id\":\(i.id),\"handle\":\(q(B64URL.encode(h))),\"dack\":\(q(B64URL.encode(d)))}" }
            return "{\"id\":\(i.id)}"
        }
        return Array("{\"t\":\"ack\",\"ref\":\(ref),\"aid\":\(q(aid)),\"items\":[\(its.joined(separator: ","))]}".utf8)
    }
    public static func deferRows(aid: String, ids: [UInt64]) -> [UInt8] {
        Array("{\"t\":\"defer\",\"aid\":\(q(aid)),\"ids\":[\(ids.map(String.init).joined(separator: ","))]}".utf8)
    }
    public static func redo(aid: String, after: UInt64) -> [UInt8] { Array("{\"t\":\"redo\",\"aid\":\(q(aid)),\"after\":\(after)}".utf8) }
    public static func noticeReq(aid: String) -> [UInt8] { Array("{\"t\":\"notice_req\",\"aid\":\(q(aid))}".utf8) }
}

// MARK: typed watch frames

public enum WatchHubFrame: Equatable, Sendable {
    public struct Item: Equatable, Sendable { public var rid: [UInt8]; public var state: String; public var dack: [UInt8]? }
    case hello(hub: String)
    case status([Item])
    case err(reason: String)

    public static func decode(_ msg: [UInt8]) throws -> WatchHubFrame {
        let (t, v) = try WSFrame.validate(WSFrame.watch, from: .hub, msg)
        switch t {
        case "hello": return .hello(hub: v.member("hub")?.text ?? "")
        case "status":
            return .status((v.member("items")?.items ?? []).map { it in
                Item(rid: it.member("rid")?.text.flatMap { B64URL.decodeStrict($0) } ?? [], state: it.member("state")?.text ?? "",
                     dack: it.member("dack")?.text.flatMap { B64URL.decodeStrict($0) })
            })
        default: return .err(reason: v.member("reason")?.text ?? "")
        }
    }
}

public enum WatchNodeFrame {
    public static let subprotocol = "anet.watch.v4"
    public static let path = "/v4/watch"
    public static func watch(items: [(rid: [UInt8], handle: [UInt8])], viaHub: String?) -> [UInt8] {
        let its = items.map { "{\"rid\":\(PushNodeFrame.q(B64URL.encode($0.rid))),\"handle\":\(PushNodeFrame.q(B64URL.encode($0.handle)))}" }
        var s = "{\"t\":\"watch\",\"items\":[\(its.joined(separator: ","))]"
        if let v = viaHub { s += ",\"via_hub\":\(PushNodeFrame.q(v))" }
        return Array((s + "}").utf8)
    }
    public static func got(rids: [[UInt8]]) -> [UInt8] {
        Array("{\"t\":\"got\",\"rids\":[\(rids.map { PushNodeFrame.q(B64URL.encode($0)) }.joined(separator: ","))]}".utf8)
    }
}
