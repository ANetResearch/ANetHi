// Port of ANetCore delegation/delegation.go, delegation/status.go (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

/// A body decode refusal (Go `ErrBody`).
extension WireError {
    static func body(_ what: String, _ detail: String) -> WireError { WireError("bad-body", "delegation: not a well-formed body: the \(what) \(detail)") }
}

enum BodyCodec {
    /// Strict decode with a closed key space, as Go's `decodeBody` (UnmarshalStrict + canonical re-encode compare is done by the caller
    /// through `finish`).
    static func object(_ what: String, _ b: [UInt8], keys: Set<UInt64>) throws -> CBORObject {
        let item: CBORItem
        do { item = try CoreDet.decodeStrict(b) } catch let w as WireError { throw WireError.body(what, w.reason == "non-canonical" ? "is not in its one canonical encoding" : "does not decode: \(w.detail)") }
        guard let o = try? CBORObject(item) else { throw WireError.body(what, "does not decode: not a map") }
        for k in o.entries.keys.sorted() where !keys.contains(k.n) { throw WireError.body(what, "carries a key it does not assign (\(k.n))") }
        return o
    }
    static func finish(_ what: String, _ value: CBOR, _ b: [UInt8]) throws {
        guard (try? CoreDet.encodeBytes(value)) == b else { throw WireError.body(what, "is not in its one canonical encoding") }
    }
    static func fail(_ what: String, _ error: Error) -> WireError { WireError.body(what, "does not decode: \(error)") }
}

public struct Attachment: Equatable, Sendable {
    public var name: String
    public var mime: String
    public var size: UInt64
    public var cid: String
    public var data: [UInt8]
    public init(name: String, mime: String = "", size: UInt64, cid: String, data: [UInt8] = []) { self.name = name; self.mime = mime; self.size = size; self.cid = cid; self.data = data }
    func cborValue() -> CBOR {
        var m: [CBORKey: CBOR] = [1: .text(name), 3: .uint(size), 4: .text(cid)]
        if !mime.isEmpty { m[2] = .text(mime) }
        if !data.isEmpty { m[5] = .bstr(data) }
        return .map(m)
    }
    static func decode(_ item: CBORItem) throws -> Attachment {
        let o = try CBORObject(item)
        try o.requireClosed([1, 2, 3, 4, 5]) { WireError.cbor("attachment key \($0)") }
        return Attachment(name: try o[1]?.text() ?? "", mime: try o[2]?.text() ?? "", size: try o[3]?.uint() ?? 0, cid: try o[4]?.text() ?? "", data: try o[5]?.bytes() ?? [])
    }
}

func attachmentsCBOR(_ a: [Attachment]) -> CBOR { .array(a.map { $0.cborValue() }) }

// MARK: anet.delegate/1
public struct DelegateReq: Equatable, Sendable {
    public var taskDoc: [UInt8]
    public var envelope: SigEnvelope
    public var interactionID: String
    public var attachments: [Attachment] = []
    public var contextID = ""
    public var metadata: [UInt8] = []
    public init(taskDoc: [UInt8], envelope: SigEnvelope, interactionID: String) { self.taskDoc = taskDoc; self.envelope = envelope; self.interactionID = interactionID }

    func cborValue() -> CBOR {
        var m: [CBORKey: CBOR] = [1: .bstr(taskDoc), 2: envelope.cborValue(), 4: .text(interactionID)]
        if !attachments.isEmpty { m[5] = attachmentsCBOR(attachments) }
        if !contextID.isEmpty { m[7] = .text(contextID) }
        if !metadata.isEmpty { m[8] = .bstr(metadata) }
        return .map(m)
    }
    public func marshal() throws -> [UInt8] { try CoreDet.encodeBytes(cborValue()) }

    /// Keys 3 and 6 are retired and refused with every other unassigned key.
    public static func unmarshal(_ b: [UInt8]) throws -> DelegateReq {
        let o = try BodyCodec.object("delegation", b, keys: [1, 2, 4, 5, 7, 8])
        var r: DelegateReq
        do {
            guard let envItem = o[2] else { throw WireError.body("delegation", "carries no TaskDoc signature (missing envelope)") }
            r = DelegateReq(taskDoc: try o[1]?.bytes() ?? [], envelope: try SigEnvelope.decode(envItem), interactionID: try o[4]?.text() ?? "")
            r.attachments = try o[5]?.array().map(Attachment.decode) ?? []
            r.contextID = try o[7]?.text() ?? ""
            r.metadata = try o[8]?.bytes() ?? []
        } catch let w as WireError where w.reason == "bad-body" { throw w } catch { throw BodyCodec.fail("delegation", error) }
        try BodyCodec.finish("delegation", r.cborValue(), b)
        if r.taskDoc.isEmpty { throw WireError.body("delegation", "carries no TaskDoc") }
        if r.interactionID.isEmpty { throw WireError.body("delegation", "names no interaction (missing interaction id)") }
        _ = try TaskDoc.decode(r.taskDoc)
        return r
    }
}

// MARK: anet.message/1
public enum ChatKind {
    public static let text = "text", endRequest = "end_request", cancel = "cancel", streamPreview = "stream_preview"
}

public struct ChatMsg: Equatable, Sendable {
    public var kind: String
    public var body = ""
    public var attachments: [Attachment] = []
    public var streamSeq: UInt64 = 0, streamAtMS: UInt64 = 0
    public var reasoningBody = ""
    public var reasoningStreamAtMS: UInt64 = 0
    public var msgID = ""
    public var metadata: [UInt8] = []
    public var omitted: UInt64 = 0, reasoningOmitted: UInt64 = 0
    public var answers = ""
    public init(kind: String, body: String = "", msgID: String = "") { self.kind = kind; self.body = body; self.msgID = msgID }

    func cborValue() -> CBOR {
        var m: [CBORKey: CBOR] = [1: .text(kind)]
        if !body.isEmpty { m[2] = .text(body) }
        if !attachments.isEmpty { m[3] = attachmentsCBOR(attachments) }
        if streamSeq != 0 { m[4] = .uint(streamSeq) }
        if streamAtMS != 0 { m[5] = .uint(streamAtMS) }
        if !reasoningBody.isEmpty { m[6] = .text(reasoningBody) }
        if reasoningStreamAtMS != 0 { m[7] = .uint(reasoningStreamAtMS) }
        if !msgID.isEmpty { m[9] = .text(msgID) }
        if !metadata.isEmpty { m[10] = .bstr(metadata) }
        if omitted != 0 { m[11] = .uint(omitted) }
        if reasoningOmitted != 0 { m[12] = .uint(reasoningOmitted) }
        if !answers.isEmpty { m[13] = .text(answers) }
        return .map(m)
    }
    public func marshal() throws -> [UInt8] { try CoreDet.encodeBytes(cborValue()) }

    var previewKey: Int {
        if streamSeq != 0 { return 4 }; if streamAtMS != 0 { return 5 }; if !reasoningBody.isEmpty { return 6 }
        if reasoningStreamAtMS != 0 { return 7 }; if omitted != 0 { return 11 }; if reasoningOmitted != 0 { return 12 }; if !answers.isEmpty { return 13 }
        return 0
    }

    public static func unmarshal(_ b: [UInt8]) throws -> ChatMsg {
        let o = try BodyCodec.object("message", b, keys: [1, 2, 3, 4, 5, 6, 7, 9, 10, 11, 12, 13])
        var m = ChatMsg(kind: "")
        do {
            m.kind = try o[1]?.text() ?? ""; m.body = try o[2]?.text() ?? ""
            m.attachments = try o[3]?.array().map(Attachment.decode) ?? []
            m.streamSeq = try o[4]?.uint() ?? 0; m.streamAtMS = try o[5]?.uint() ?? 0
            m.reasoningBody = try o[6]?.text() ?? ""; m.reasoningStreamAtMS = try o[7]?.uint() ?? 0
            m.msgID = try o[9]?.text() ?? ""; m.metadata = try o[10]?.bytes() ?? []
            m.omitted = try o[11]?.uint() ?? 0; m.reasoningOmitted = try o[12]?.uint() ?? 0; m.answers = try o[13]?.text() ?? ""
        } catch { throw BodyCodec.fail("message", error) }
        try BodyCodec.finish("message", m.cborValue(), b)
        switch m.kind {
        case ChatKind.text, ChatKind.endRequest, ChatKind.cancel, ChatKind.streamPreview: break
        case "end_accept": throw WireError.body("message", "kind \"end_accept\" is retired: the provider completes a text task on its own")
        default: throw WireError.body("message", "kind \"\(m.kind)\" is not one of text, end_request, cancel, stream_preview")
        }
        if m.kind != ChatKind.streamPreview, m.previewKey != 0 {
            throw WireError.body("message", "a \(m.kind) message carries key \(m.previewKey), which only a preview frame may carry")
        }
        return m
    }
}

// MARK: anet.status/1
public enum TaskState {
    public static let submitted = "submitted", working = "working", inputRequired = "input-required", rejected = "rejected", canceled = "canceled", failed = "failed"
    public static func isValid(_ s: String) -> Bool { [submitted, working, inputRequired, rejected, canceled, failed].contains(s) }
}

public struct StatusMsg: Equatable, Sendable {
    public var state: String
    public var text = ""
    public var metadata: [UInt8] = []
    public var at: UInt64
    public init(state: String, text: String = "", metadata: [UInt8] = [], at: UInt64) { self.state = state; self.text = text; self.metadata = metadata; self.at = at }
    func cborValue() -> CBOR {
        var m: [CBORKey: CBOR] = [1: .text(state), 4: .uint(at)]
        if !text.isEmpty { m[2] = .text(text) }
        if !metadata.isEmpty { m[3] = .bstr(metadata) }
        return .map(m)
    }
    public func marshal() throws -> [UInt8] { try CoreDet.encodeBytes(cborValue()) }
    public static func unmarshal(_ b: [UInt8]) throws -> StatusMsg {
        let o = try BodyCodec.object("status", b, keys: [1, 2, 3, 4])
        var m = StatusMsg(state: "", at: 0)
        do { m.state = try o[1]?.text() ?? ""; m.text = try o[2]?.text() ?? ""; m.metadata = try o[3]?.bytes() ?? []; m.at = try o[4]?.uint() ?? 0 }
        catch { throw BodyCodec.fail("status", error) }
        try BodyCodec.finish("status", m.cborValue(), b)
        return m
    }
}

// MARK: anet.result/1
public struct ReplyMsg: Equatable, Sendable {
    public var kind: String
    public var body = ""
    public var attachments: [Attachment] = []
    public var msgID: String
    public init(kind: String = ChatKind.text, body: String, attachments: [Attachment] = [], msgID: String) { self.kind = kind; self.body = body; self.attachments = attachments; self.msgID = msgID }
    func cborValue() -> CBOR {
        var m: [CBORKey: CBOR] = [1: .text(kind), 9: .text(msgID)]
        if !body.isEmpty { m[2] = .text(body) }
        if !attachments.isEmpty { m[3] = attachmentsCBOR(attachments) }
        return .map(m)
    }
}

public struct ResultResp: Equatable, Sendable {
    public static let done = "done", failed = "failed"
    public var status: String
    public var deliverable: [UInt8] = []
    public var receipt: [UInt8] = []
    public var metadata: [UInt8] = []
    public var reply: ReplyMsg? = nil
    public init(status: String) { self.status = status }
    func cborValue() -> CBOR {
        var m: [CBORKey: CBOR] = [1: .text(status)]
        if !deliverable.isEmpty { m[2] = .bstr(deliverable) }
        if !receipt.isEmpty { m[3] = .bstr(receipt) }
        if !metadata.isEmpty { m[5] = .bstr(metadata) }
        if let r = reply { m[6] = r.cborValue() }
        return .map(m)
    }
    public func marshal() throws -> [UInt8] { try CoreDet.encodeBytes(cborValue()) }
    /// Key 4 is retired and refused like every unassigned key.
    public static func unmarshal(_ b: [UInt8]) throws -> ResultResp {
        let o = try BodyCodec.object("result", b, keys: [1, 2, 3, 5, 6])
        var r = ResultResp(status: "")
        do {
            r.status = try o[1]?.text() ?? ""; r.deliverable = try o[2]?.bytes() ?? []; r.receipt = try o[3]?.bytes() ?? []; r.metadata = try o[5]?.bytes() ?? []
            if let ri = o[6] {
                let ro = try CBORObject(ri)
                try ro.requireClosed([1, 2, 3, 9]) { WireError.cbor("reply key \($0)") }
                r.reply = ReplyMsg(kind: try ro[1]?.text() ?? "", body: try ro[2]?.text() ?? "", attachments: try ro[3]?.array().map(Attachment.decode) ?? [], msgID: try ro[9]?.text() ?? "")
            }
        } catch { throw BodyCodec.fail("result", error) }
        try BodyCodec.finish("result", r.cborValue(), b)
        guard r.status == done || r.status == failed else { throw WireError.body("result", "status \"\(r.status)\" is neither \"done\" nor \"failed\"") }
        if let rp = r.reply {
            guard r.status == done else { throw WireError.body("result", "a \(r.status) result carries a reply; only a done result may") }
            guard rp.kind == ChatKind.text else { throw WireError.body("result", "a reply's kind is \"\(rp.kind)\", not \"text\"") }
            guard !rp.msgID.isEmpty else { throw WireError.body("result", "a reply carries no message id (key 9)") }
        }
        return r
    }
}

/// anet.card.get/1 has an empty body; this node answers it by dropping it (no card is published, spec 2.2).
public enum CardGet { public static let body: [UInt8] = [0xa0] }

extension ChatMsg {
    /// Go `ValidatePreview` (CUX-P2): the shape of a well-formed preview frame. Decode alone accepts frames that fail it.
    public static let maxPreviewTail = 8192, maxPreviewIDLen = 256
    public func validatePreview() throws {
        func bad(_ s: String) -> WireError { WireError.body("message", s) }
        guard kind == ChatKind.streamPreview else { throw bad("a \(kind) message is not a preview frame") }
        if !attachments.isEmpty { throw bad("a preview frame carries attachments (key 3)") }
        if !metadata.isEmpty { throw bad("a preview frame carries metadata (key 10)") }
        for (key, name, t) in [(2, "body", body), (6, "reasoning", reasoningBody)] where t.utf8.count > ChatMsg.maxPreviewTail {
            throw bad("a preview frame's \(name) (key \(key)) is \(t.utf8.count) bytes, over \(ChatMsg.maxPreviewTail)")
        }
        if streamSeq == 0 { throw bad("a preview frame needs a stream_seq above 0 (key 4)") }
        if streamAtMS == 0 { throw bad("a preview frame needs stream_at_ms (key 5)") }
        if msgID.isEmpty { throw bad("a preview frame needs a msg_id (key 9)") }
        if answers.isEmpty { throw bad("a preview frame needs answers, the message it answers (key 13)") }
        if msgID.utf8.count > ChatMsg.maxPreviewIDLen { throw bad("a preview frame's msg_id (key 9) is over \(ChatMsg.maxPreviewIDLen)") }
        if answers.utf8.count > ChatMsg.maxPreviewIDLen { throw bad("a preview frame's answers (key 13) is over \(ChatMsg.maxPreviewIDLen)") }
    }
}
