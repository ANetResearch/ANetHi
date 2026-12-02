// Port of ANetCore evidence/evidence.go (receipt part) and delegation.VerifyResultForRequest (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

public struct ReceiptBody: Equatable, Sendable {
    public static let type = "anet.receipt/2"
    public var ixCommit: [UInt8]
    public var requesterCommit: [UInt8]
    public var reviewKey: [UInt8]
    public var provider: String
    public var requestCID: String
    public var resultCID: String
    public var completedDay: UInt64
    public init(ixCommit: [UInt8], requesterCommit: [UInt8], reviewKey: [UInt8], provider: String, requestCID: String, resultCID: String, completedDay: UInt64) {
        self.ixCommit = ixCommit; self.requesterCommit = requesterCommit; self.reviewKey = reviewKey; self.provider = provider
        self.requestCID = requestCID; self.resultCID = resultCID; self.completedDay = completedDay
    }

    static func malformed(_ s: String) -> WireError { WireError("malformed", "evidence: not a well-formed evidence object: \(s)") }
    static func textField(_ what: String, _ v: String) throws {
        if v.isEmpty { throw malformed("\(what) is empty") }
        if v.utf8.contains(0) { throw malformed("\(what) holds U+0000") }
    }
    func check() throws {
        for (what, b, n) in [("receipt ix_commit", ixCommit, 32), ("receipt requester_commit", requesterCommit, 32), ("receipt review_key", reviewKey, 32)] where b.count != n {
            throw ReceiptBody.malformed("\(what) is \(b.count) bytes, not \(n)")
        }
        try ReceiptBody.textField("receipt provider", provider)
        try ReceiptBody.textField("receipt request_cid", requestCID)
        try ReceiptBody.textField("receipt result_cid", resultCID)
    }
    func cborValue() -> CBOR {
        .map([0: .text(ReceiptBody.type), 1: .bstr(ixCommit), 2: .bstr(requesterCommit), 3: .bstr(reviewKey), 4: .text(provider), 5: .text(requestCID), 6: .text(resultCID), 7: .uint(completedDay)])
    }
    public func marshal() throws -> [UInt8] { try check(); return try CoreDet.encodeBytes(cborValue()) }

    public static func unmarshal(_ raw: [UInt8]) throws -> ReceiptBody {
        let o = try decodeExact("receipt body", raw)
        try o.requireClosed([0, 1, 2, 3, 4, 5, 6, 7]) { malformed("receipt body does not decode: key \($0)") }
        do {
            guard try o[0]?.text() == type else { throw malformed("receipt type tag is not \"\(type)\"") }
            let b = ReceiptBody(ixCommit: try o[1]?.bytes() ?? [], requesterCommit: try o[2]?.bytes() ?? [], reviewKey: try o[3]?.bytes() ?? [], provider: try o[4]?.text() ?? "",
                                requestCID: try o[5]?.text() ?? "", resultCID: try o[6]?.text() ?? "", completedDay: try o[7]?.uint() ?? 0)
            try b.check()
            guard try b.marshal() == raw else { throw malformed("receipt body is not in its one canonical encoding") }
            return b
        } catch let w as WireError { throw w.reason == "malformed" ? w : malformed("receipt body does not decode: \(w.detail)") }
    }
    static func decodeExact(_ what: String, _ raw: [UInt8]) throws -> CBORObject {
        if raw.isEmpty { throw malformed("\(what): no bytes") }
        do { return try CBORObject(try CoreDet.decodeStrict(raw)) }
        catch let w as WireError { throw malformed(w.reason == "non-canonical" ? "\(what) is not in its one canonical encoding" : "\(what) does not decode: \(w.detail)") }
    }

    public func cid() throws -> String { CID.dagCBOR(try marshal()) }

    /// Sign with the provider's identity key. The wire is {1: body, 2: envelope over the body bytes}.
    public func sign(with signer: Signer) throws -> ReceiptWire {
        guard provider == signer.aid else { throw WireError("signer", "evidence: signed by someone other than the party the object names: the receipt names provider \(provider), the signer is \(signer.aid)") }
        let raw = try marshal()
        let (sig, seq) = try signer.sign(raw)
        return ReceiptWire(body: raw, env: SigEnvelope(signerAID: signer.aid, keyStateSeq: seq, sig: sig))
    }
}

public struct ReceiptWire: Equatable, Sendable {
    public var body: [UInt8]
    public var env: SigEnvelope
    public init(body: [UInt8], env: SigEnvelope) { self.body = body; self.env = env }

    func envelopeCheck() throws {
        guard env.isValid else { throw ReceiptBody.malformed("receipt: invalid envelope") }
        try ReceiptBody.textField("receipt signer", env.signerAID)
        if !env.preimageRef.isEmpty { throw ReceiptBody.malformed("receipt: the envelope names a preimage reference; the body travels beside it") }
    }
    public func marshal() throws -> [UInt8] {
        _ = try ReceiptBody.unmarshal(body); try envelopeCheck()
        return try CoreDet.encodeBytes(.map([1: .bstr(body), 2: env.cborValue()]))
    }
    public static func unmarshal(_ raw: [UInt8]) throws -> ReceiptWire {
        let o = try ReceiptBody.decodeExact("receipt", raw)
        try o.requireClosed([1, 2]) { ReceiptBody.malformed("receipt does not decode: key \($0)") }
        let w: ReceiptWire
        do { w = ReceiptWire(body: try o[1]?.bytes() ?? [], env: o[2] == nil ? SigEnvelope() : try SigEnvelope.decode(o[2]!)) }
        catch { throw ReceiptBody.malformed("receipt does not decode: \(error)") }
        _ = try ReceiptBody.unmarshal(w.body); try w.envelopeCheck()
        guard try w.marshal() == raw else { throw ReceiptBody.malformed("receipt is not in its one canonical encoding") }
        return w
    }
    public func cid() throws -> String {
        if body.isEmpty { throw ReceiptBody.malformed("receipt: no body") }
        return CID.dagCBOR(body)
    }
    /// Go `ReceiptWire.Verify`: the body is read, the signer must be the named provider, the signature is checked against the provider's KEL.
    public func verify(providerKEL: [SignedEvent], msgTime: UInt64) throws -> ReceiptBody {
        let b = try ReceiptBody.unmarshal(body)
        try envelopeCheck()
        guard env.signerAID == b.provider else { throw WireError("signer", "evidence: signed by someone other than the party the object names: the receipt is signed by \(env.signerAID) for provider \(b.provider)") }
        do { try KEL.verifyObject(providerKEL, signerAID: env.signerAID, keyStateSeq: env.keyStateSeq, msgTime: msgTime, preimage: body, sig: env.sig) }
        catch let w as WireError { throw WireError("signature", "evidence: the signature does not verify: receipt: \(w.detail)") }
        return b
    }
}

/// What the requester knows about the task it sent (Go `delegation.ResultCheck`).
public struct ResultCheck: Sendable {
    public var ix: String
    public var provider: String
    public var taskDoc: [UInt8]
    public var delegatedDay: UInt64
    public var today: UInt64
    public init(ix: String, provider: String, taskDoc: [UInt8], delegatedDay: UInt64, today: UInt64) { self.ix = ix; self.provider = provider; self.taskDoc = taskDoc; self.delegatedDay = delegatedDay; self.today = today }
}

public enum ResultVerify {
    static func eq32(_ a: [UInt8], _ b: [UInt8]) -> Bool { a.count == 32 && a == b }

    /// Go `VerifyResultForRequest`. Reasons: no-receipt, bad-check, unverifiable, bad-receipt, receipt-signature,
    /// receipt-mismatch, request-mismatch.
    public static func verify(_ r: ResultResp, providerKEL: [SignedEvent], want: ResultCheck, msgTime: UInt64) throws -> ReceiptBody {
        if r.receipt.isEmpty { throw WireError("no-receipt", "delegation: completion carries no receipt") }
        if want.ix.isEmpty || want.provider.isEmpty || want.taskDoc.isEmpty { throw WireError("bad-check", "delegation: the check needs the interaction, the provider and the TaskDoc sent") }
        if providerKEL.isEmpty { throw WireError("unverifiable", "delegation: no provider KEL to check the receipt against (no resolved provider KEL supplied)") }
        let w: ReceiptWire
        do { w = try ReceiptWire.unmarshal(r.receipt) } catch let e as WireError { throw WireError("bad-receipt", "delegation: undecodable receipt: \(e.detail)") }
        let rc: ReceiptBody
        do { rc = try w.verify(providerKEL: providerKEL, msgTime: msgTime) } catch let e as WireError { throw WireError("receipt-signature", "delegation: receipt signature invalid: \(e.detail)") }
        func mismatch(_ s: String) -> WireError { WireError("receipt-mismatch", "delegation: the receipt is not for this task: \(s)") }
        if rc.provider != want.provider { throw mismatch("receipt signed by \(rc.provider), but the task went to \(want.provider)") }
        let td: TaskDoc
        do { td = try TaskDoc.decode(want.taskDoc) } catch let e as WireError { throw WireError("bad-check", "delegation: the TaskDoc sent does not decode: \(e.detail)") }
        let binding: TaskBinding
        do { binding = try TaskBinding.read(td) } catch let e as WireError { throw WireError("bad-check", "delegation: the TaskDoc sent carries no task binding to check the receipt against: \(e.detail)") }
        let ixc = try binding.ixCommit(ix: want.ix)
        if !eq32(rc.ixCommit, ixc) { throw mismatch("its ix_commit is not that of interaction \(want.ix)") }
        if !eq32(rc.requesterCommit, binding.requesterCommit) { throw mismatch("its requester_commit is not the one this requester sent") }
        if !eq32(rc.reviewKey, binding.reviewKey) { throw mismatch("its review_key is not the one this requester sent") }
        let requestCID = CID.dagCBOR(want.taskDoc)
        if rc.requestCID != requestCID { throw WireError("request-mismatch", "delegation: receipt is for another request: it names \(rc.requestCID), the request sent was \(requestCID)") }
        let resultCID = CID.dagCBOR(r.deliverable)
        if rc.resultCID != resultCID { throw mismatch("receipt covers \(rc.resultCID) but the deliverable hashes to \(resultCID)") }
        if rc.completedDay &+ 1 < want.delegatedDay || rc.completedDay > want.today &+ 1 { throw mismatch("completed on day \(rc.completedDay), the task ran from day \(want.delegatedDay) to day \(want.today)") }
        return rc
    }

    /// Provider side: the receipt for a completed task (Doc10 9.3). `deliverable` is the transcript v2 bytes.
    public static func buildReceipt(taskDoc: [UInt8], ix: String, deliverable: [UInt8], completedDay: UInt64, signer: Signer) throws -> ReceiptWire {
        let binding = try TaskBinding.read(try TaskDoc.decode(taskDoc))
        let body = ReceiptBody(ixCommit: try binding.ixCommit(ix: ix), requesterCommit: binding.requesterCommit, reviewKey: binding.reviewKey, provider: signer.aid,
                               requestCID: CID.dagCBOR(taskDoc), resultCID: CID.dagCBOR(deliverable), completedDay: completedDay)
        return try body.sign(with: signer)
    }
}

// MARK: transcript v2 (the deliverable of a text task)
public struct TranscriptMessage: Equatable, Sendable {
    public var from: String
    public var body: String
    public var attachments: [(name: String, mime: String, size: Int64, cid: String)] = []
    public init(from: String, body: String) { self.from = from; self.body = body }
    public static func == (a: TranscriptMessage, b: TranscriptMessage) -> Bool { a.from == b.from && a.body == b.body && a.attachments.map { "\($0)" } == b.attachments.map { "\($0)" } }
}

public enum Transcript {
    /// Go `json.Marshal(v2{V, Nonce, Messages})`: fields in declaration order, no spaces, HTML escaping on, and `[]` for no messages.
    public static func encodeV2(nonce: String, messages: [TranscriptMessage]) throws -> [UInt8] {
        if nonce.isEmpty { throw WireError.invalid("transcript: v2 needs a nonce") }
        var out = "{\"v\":2,\"nonce\":" + jsonString(nonce) + ",\"messages\":["
        out += messages.map { m in
            var s = "{\"from\":" + jsonString(m.from) + ",\"body\":" + jsonString(m.body)
            if !m.attachments.isEmpty {
                s += ",\"attachments\":[" + m.attachments.map { "{\"name\":\(jsonString($0.name)),\"mime\":\(jsonString($0.mime)),\"size\":\($0.size),\"cid\":\(jsonString($0.cid))}" }.joined(separator: ",") + "]"
            }
            return s + "}"
        }.joined(separator: ",") + "]}"
        return Array(out.utf8)
    }

    /// Go's encoding/json string escaping (HTML-safe: < > & U+2028 U+2029 as \u escapes, control characters short or \u00xx).
    static func jsonString(_ s: String) -> String {
        var o = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": o += "\\\""
            case "\\": o += "\\\\"
            case "\n": o += "\\n"
            case "\r": o += "\\r"
            case "\t": o += "\\t"
            case "<", ">", "&", "\u{2028}", "\u{2029}": o += String(format: "\\u%04x", u.value)
            default:
                if u.value < 0x20 { o += String(format: "\\u%04x", u.value) } else { o.unicodeScalars.append(u) }
            }
        }
        return o + "\""
    }

    /// Parse a v2 transcript; v1 arrays are accepted as messages with no nonce.
    public static func parse(_ b: [UInt8]) throws -> (version: Int, nonce: String, messages: [TranscriptMessage]) {
        guard let any = try? JSONSerialization.jsonObject(with: Data(b), options: [.fragmentsAllowed]) else { throw WireError.invalid("transcript: not JSON") }
        func msgs(_ a: [[String: Any]]) -> [TranscriptMessage] {
            a.map { d in
                var m = TranscriptMessage(from: d["from"] as? String ?? "", body: d["body"] as? String ?? "")
                m.attachments = (d["attachments"] as? [[String: Any]] ?? []).map { ($0["name"] as? String ?? "", $0["mime"] as? String ?? "", ($0["size"] as? NSNumber)?.int64Value ?? 0, $0["cid"] as? String ?? "") }
                return m
            }
        }
        if let a = any as? [[String: Any]] { return (1, "", msgs(a)) }
        if let d = any as? [String: Any] {
            guard (d["v"] as? NSNumber)?.intValue == 2 else { throw WireError.invalid("transcript: unknown version") }
            return (2, d["nonce"] as? String ?? "", msgs(d["messages"] as? [[String: Any]] ?? []))
        }
        throw WireError.invalid("transcript: neither a v1 array nor a v2 object")
    }
}
