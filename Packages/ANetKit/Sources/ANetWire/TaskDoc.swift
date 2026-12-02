// Port of ANetCore tsir/taskdoc.go, delegation/binding.go, evidence/commit.go (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

public struct TaskContext: Equatable, Sendable {
    public var key: String
    public var value = ""
    public var src = ""
    public var format = ""
    public var visibility = ""
    public init(key: String, value: String = "", src: String = "", format: String = "", visibility: String = "") { self.key = key; self.value = value; self.src = src; self.format = format; self.visibility = visibility }
    func cborValue() -> CBOR {
        var m: [CBORKey: CBOR] = [1: .text(key)]
        if !value.isEmpty { m[2] = .text(value) }
        if !src.isEmpty { m[3] = .text(src) }
        if !format.isEmpty { m[4] = .text(format) }
        if !visibility.isEmpty { m[5] = .text(visibility) }
        return .map(m)
    }
}

public struct TaskIntent: Equatable, Sendable {
    public var summary = ""
    public var format = ""
    public var body: String
    public init(summary: String = "", format: String = "", body: String) { self.summary = summary; self.format = format; self.body = body }
    func cborValue() -> CBOR {
        var m: [CBORKey: CBOR] = [3: .text(body)]
        if !summary.isEmpty { m[1] = .text(summary) }
        if !format.isEmpty { m[2] = .text(format) }
        return .map(m)
    }
}

public struct TaskRequire: Equatable, Sendable {
    public var id: String, type = "", necessity: String, description = ""
    public init(id: String, type: String = "", necessity: String, description: String = "") { self.id = id; self.type = type; self.necessity = necessity; self.description = description }
    func cborValue() -> CBOR {
        var m: [CBORKey: CBOR] = [1: .text(id), 3: .text(necessity)]
        if !type.isEmpty { m[2] = .text(type) }
        if !description.isEmpty { m[4] = .text(description) }
        return .map(m)
    }
}

public struct TaskOutput: Equatable, Sendable {
    public var format: String, maxSize = "", name = ""
    func cborValue() -> CBOR {
        var m: [CBORKey: CBOR] = [1: .text(format)]
        if !maxSize.isEmpty { m[2] = .text(maxSize) }
        if !name.isEmpty { m[3] = .text(name) }
        return .map(m)
    }
}

public struct TaskAccept: Equatable, Sendable {
    public var type: String, description = ""
    public var outputs: [TaskOutput] = []
    public var schema: (type: String, body: String)? = nil
    public static func == (a: TaskAccept, b: TaskAccept) -> Bool {
        a.type == b.type && a.description == b.description && a.outputs == b.outputs && a.schema?.type == b.schema?.type && a.schema?.body == b.schema?.body
    }
    func cborValue() -> CBOR {
        var m: [CBORKey: CBOR] = [1: .text(type)]
        if !description.isEmpty { m[2] = .text(description) }
        if !outputs.isEmpty { m[3] = .array(outputs.map { $0.cborValue() }) }
        if let s = schema { m[4] = .map([1: .text(s.type), 2: .text(s.body)]) }
        return .map(m)
    }
}

public struct TaskEntry: Equatable, Sendable {
    public var id = ""
    public var intent: TaskIntent
    public var requires: [TaskRequire] = []
    public var accepts: [TaskAccept] = []
    public var contexts: [TaskContext] = []
    public init(id: String = "", intent: TaskIntent, requires: [TaskRequire] = [], accepts: [TaskAccept] = [], contexts: [TaskContext] = []) { self.id = id; self.intent = intent; self.requires = requires; self.accepts = accepts; self.contexts = contexts }
    func cborValue() -> CBOR {
        var m: [CBORKey: CBOR] = [10: intent.cborValue()]
        if !id.isEmpty { m[1] = .text(id) }
        if !requires.isEmpty { m[11] = .array(requires.map { $0.cborValue() }) }
        if !accepts.isEmpty { m[12] = .array(accepts.map { $0.cborValue() }) }
        if !contexts.isEmpty { m[13] = .array(contexts.map { $0.cborValue() }) }
        return .map(m)
    }
}

/// The TaskDoc subset a mobile node needs: id, intent, requires, accepts, contexts. Predicates, scope clauses, thresholds and floats
/// are refused (`unsupported-taskdoc`), and a delegate carrying them is answered `bad_request` (spec 2.2).
public struct TaskDoc: Equatable, Sendable {
    public var major: UInt64 = 1, minor: UInt64 = 0
    public var meta: [(name: String, value: String)] = []
    public var links: [(rel: String, href: String, title: String)] = []
    public var tasks: [TaskEntry]
    public var critical: [UInt64] = []
    public var envelope: SigEnvelope? = nil
    public init(tasks: [TaskEntry]) { self.tasks = tasks }
    public static func == (a: TaskDoc, b: TaskDoc) -> Bool {
        a.major == b.major && a.minor == b.minor && a.tasks == b.tasks && a.critical == b.critical && a.envelope == b.envelope
            && a.meta.map { "\($0.name)=\($0.value)" } == b.meta.map { "\($0.name)=\($0.value)" } && a.links.map { "\($0.rel)\($0.href)\($0.title)" } == b.links.map { "\($0.rel)\($0.href)\($0.title)" }
    }

    func linksCBOR() -> CBOR { .array(links.map { l in
        var m: [CBORKey: CBOR] = [1: .text(l.rel), 2: .text(l.href)]; if !l.title.isEmpty { m[3] = .text(l.title) }; return .map(m) }) }

    /// coredet(TaskDoc) without the envelope (the signature is detached): DelegateReq.taskdoc
    public func marshal() throws -> [UInt8] {
        var v: [CBORKey: CBOR] = [1: .uint(major)]; if minor != 0 { v[2] = .uint(minor) }
        var m: [CBORKey: CBOR] = [1: .map(v), 4: .array(tasks.map { $0.cborValue() })]
        if !meta.isEmpty { m[2] = .array(meta.map { .map([1: .text($0.name), 2: .text($0.value)]) }) }
        if !links.isEmpty { m[3] = linksCBOR() }
        if !critical.isEmpty { m[7] = .array(critical.map { .uint($0) }) }
        return try CoreDet.encodeBytes(.map(m))
    }

    /// The signature preimage: coredet({1:{1:major}, [3:links], 4:tasks}); minor, meta, critical and the envelope are excluded.
    public func canonicalPreimage() throws -> [UInt8] {
        var m: [CBORKey: CBOR] = [1: .map([1: .uint(major)]), 4: .array(tasks.map { $0.cborValue() })]
        if !links.isEmpty { m[3] = linksCBOR() }
        return try CoreDet.encodeBytes(.map(m))
    }

    public func cid() throws -> String { CID.dagCBOR(try canonicalPreimage()) }

    /// Sign the preimage with the requester's identity key; the envelope travels beside the TaskDoc in DelegateReq key 2.
    public mutating func sign(with signer: Signer) throws {
        let (sig, seq) = try signer.sign(try canonicalPreimage())
        envelope = SigEnvelope(signerAID: signer.aid, keyStateSeq: seq, sig: sig)
    }

    public func verify(kel: [SignedEvent], msgTime: UInt64) throws {
        guard let env = envelope else { throw WireError("bad-sig", "tsir: unsigned TaskDoc") }
        guard env.isValid else { throw WireError("bad-sig", "aobj: invalid envelope") }
        try KEL.verifyObject(kel, signerAID: env.signerAID, keyStateSeq: env.keyStateSeq, msgTime: msgTime, preimage: try canonicalPreimage(), sig: env.sig)
    }

    /// Go `decodeTaskDoc`: strict, closed, canonical, at least one task. Scope predicates, coupling hints and critical-key tricks are refused.
    public static func decode(_ b: [UInt8]) throws -> TaskDoc {
        let o = try BodyCodec.object("TaskDoc", b, keys: [1, 2, 3, 4, 7])
        var d = TaskDoc(tasks: [])
        do {
            let vo = try CBORObject(try o.require(1, WireError.body("TaskDoc", "has no version")))
            try vo.requireClosed([1, 2]) { WireError.cbor("version key \($0)") }
            d.major = try vo[1]?.uint() ?? 0; d.minor = try vo[2]?.uint() ?? 0
            d.meta = try o[2]?.array().map { e in let m = try CBORObject(e); try m.requireClosed([1, 2]) { WireError.cbor("meta key \($0)") }; return (try m[1]?.text() ?? "", try m[2]?.text() ?? "") } ?? []
            d.links = try o[3]?.array().map { e in let m = try CBORObject(e); try m.requireClosed([1, 2, 3]) { WireError.cbor("link key \($0)") }; return (try m[1]?.text() ?? "", try m[2]?.text() ?? "", try m[3]?.text() ?? "") } ?? []
            d.critical = try o[7]?.array().map { try $0.uint() } ?? []
            d.tasks = try o[4]?.array().map(decodeTask) ?? []
        } catch let w as WireError where w.reason == "bad-body" || w.reason == "unsupported-taskdoc" { throw w } catch { throw BodyCodec.fail("TaskDoc", error) }
        try BodyCodec.finish("TaskDoc", try { () -> CBOR in
            var v: [CBORKey: CBOR] = [1: .uint(d.major)]; if d.minor != 0 { v[2] = .uint(d.minor) }
            var m: [CBORKey: CBOR] = [1: .map(v), 4: .array(d.tasks.map { $0.cborValue() })]
            if !d.meta.isEmpty { m[2] = .array(d.meta.map { .map([1: .text($0.name), 2: .text($0.value)]) }) }
            if !d.links.isEmpty { m[3] = d.linksCBOR() }
            if !d.critical.isEmpty { m[7] = .array(d.critical.map { .uint($0) }) }
            return .map(m)
        }(), b)
        if d.tasks.isEmpty { throw WireError.body("TaskDoc", "undecodable or task-less TaskDoc: it has no task") }
        return d
    }

    static func decodeTask(_ item: CBORItem) throws -> TaskEntry {
        let o = try CBORObject(item)
        if o[14] != nil || o[15] != nil || o[16] != nil { throw WireError("unsupported-taskdoc", "a TaskDoc with scope predicates or a coupling hint is not supported") }
        try o.requireClosed([1, 10, 11, 12, 13]) { WireError.cbor("task key \($0)") }
        let io = try CBORObject(try o.require(10, WireError.cbor("task without intent")))
        try io.requireClosed([1, 2, 3]) { WireError.cbor("intent key \($0)") }
        var t = TaskEntry(id: try o[1]?.text() ?? "", intent: TaskIntent(summary: try io[1]?.text() ?? "", format: try io[2]?.text() ?? "", body: try io[3]?.text() ?? ""))
        t.requires = try o[11]?.array().map { e in
            let r = try CBORObject(e); try r.requireClosed([1, 2, 3, 4]) { WireError.cbor("require key \($0)") }
            return TaskRequire(id: try r[1]?.text() ?? "", type: try r[2]?.text() ?? "", necessity: try r[3]?.text() ?? "", description: try r[4]?.text() ?? "") } ?? []
        t.accepts = try o[12]?.array().map { e in
            let a = try CBORObject(e); try a.requireClosed([1, 2, 3, 4]) { WireError.cbor("accept key \($0)") }
            var x = TaskAccept(type: try a[1]?.text() ?? "")
            x.description = try a[2]?.text() ?? ""
            x.outputs = try a[3]?.array().map { oi in
                let oo = try CBORObject(oi); try oo.requireClosed([1, 2, 3]) { WireError.cbor("output key \($0)") }
                return TaskOutput(format: try oo[1]?.text() ?? "", maxSize: try oo[2]?.text() ?? "", name: try oo[3]?.text() ?? "") } ?? []
            if let s = a[4] { let so = try CBORObject(s); try so.requireClosed([1, 2]) { WireError.cbor("schema key \($0)") }; x.schema = (try so[1]?.text() ?? "", try so[2]?.text() ?? "") }
            return x } ?? []
        t.contexts = try o[13]?.array().map { e in
            let c = try CBORObject(e); try c.requireClosed([1, 2, 3, 4, 5]) { WireError.cbor("context key \($0)") }
            return TaskContext(key: try c[1]?.text() ?? "", value: try c[2]?.text() ?? "", src: try c[3]?.text() ?? "", format: try c[4]?.text() ?? "", visibility: try c[5]?.text() ?? "") } ?? []
        return t
    }
}

extension TaskDoc {
    public var goal: String {
        guard let t = tasks.first else { return "" }
        return t.intent.body.isEmpty ? t.intent.summary : t.intent.body
    }
}


public enum EvidenceCommit {
    public static let ixLabel = "anet-receipt-ix/v2", requesterLabel = "anet-receipt-requester/v2"
    static func text(_ what: String, _ v: String) throws {
        if v.isEmpty { throw WireError("nul", "evidence: an AID or commitment input holds U+0000, or a commitment input is empty: \(what) is empty") }
        if v.utf8.contains(0) { throw WireError("nul", "evidence: an AID or commitment input holds U+0000, or a commitment input is empty: \(what)") }
    }
    /// SHA-256("anet-receipt-ix/v2" 00 ix 00 nonce), the nonce exactly as written in the TaskDoc.
    public static func ixCommit(ix: String, nonce: String) throws -> [UInt8] {
        try text("ix", ix); try text("anet.nonce", nonce)
        return sha256(Array(ixLabel.utf8) + [0] + Array(ix.utf8) + [0] + Array(nonce.utf8))
    }
    /// SHA-256("anet-receipt-requester/v2" 00 requesterAID 00 rsalt(32))
    public static func requesterCommit(requesterAID: String, rsalt: [UInt8]) throws -> [UInt8] {
        try text("requester_aid", requesterAID)
        guard rsalt.count == 32 else { throw WireError("malformed", "evidence: not a well-formed evidence object: rsalt is \(rsalt.count) bytes, not 32") }
        return sha256(Array(requesterLabel.utf8) + [0] + Array(requesterAID.utf8) + [0] + rsalt)
    }
}

/// The three private contexts a TaskDoc must carry (Doc10 9.3).
public struct TaskBinding: Equatable, Sendable {
    public static let nonceKey = "anet.nonce", requesterCommitKey = "anet.requester_commit", reviewKeyKey = "anet.review_key"
    public var nonce: String
    public var requesterCommit: [UInt8]
    public var reviewKey: [UInt8]
    public init(nonce: String, requesterCommit: [UInt8], reviewKey: [UInt8]) { self.nonce = nonce; self.requesterCommit = requesterCommit; self.reviewKey = reviewKey }

    static func err(_ s: String) -> WireError { WireError("task-binding", "delegation: the TaskDoc does not carry a well-formed task binding: \(s)") }

    static func decode32(_ key: String, _ v: String) throws -> [UInt8] {
        guard v.utf8.count == 43 else { throw err("\(key) is \(v.utf8.count) characters, not the 43 of 32 bytes in base64url") }
        guard let b = B64URL.decodeStrict(v), b.count == 32 else { throw err("\(key) is not 32 bytes in unpadded base64url") }
        return b
    }

    /// Go `ReadTaskBinding`.
    public static func read(_ td: TaskDoc) throws -> TaskBinding {
        guard let task = td.tasks.first else { throw err("the TaskDoc has no task") }
        var found: [String: String] = [:]
        for c in task.contexts where [nonceKey, requesterCommitKey, reviewKeyKey].contains(c.key) {
            if found[c.key] != nil { throw err("\(c.key) appears twice") }
            if c.visibility != "private" { throw err("\(c.key) is \"\(c.visibility)\", not private") }
            if !c.format.isEmpty && c.format != "text" { throw err("\(c.key) has format \"\(c.format)\", not text") }
            if !c.src.isEmpty { throw err("\(c.key) points elsewhere (src) instead of holding its value") }
            found[c.key] = c.value
        }
        for k in [nonceKey, requesterCommitKey, reviewKeyKey] where found[k] == nil { throw err("\(k) is missing") }
        let nonce = found[nonceKey]!
        if nonce.isEmpty || nonce.utf8.contains(0) { throw err("\(nonceKey) is empty or holds U+0000") }
        return TaskBinding(nonce: nonce, requesterCommit: try decode32(requesterCommitKey, found[requesterCommitKey]!), reviewKey: try decode32(reviewKeyKey, found[reviewKeyKey]!))
    }

    public func contexts() throws -> [TaskContext] {
        if nonce.isEmpty || nonce.utf8.contains(0) { throw TaskBinding.err("\(TaskBinding.nonceKey) is empty or holds U+0000") }
        guard requesterCommit.count == 32, reviewKey.count == 32 else { throw TaskBinding.err("requester_commit and review_key are 32 bytes each") }
        func ctx(_ k: String, _ v: String) -> TaskContext { TaskContext(key: k, value: v, format: "text", visibility: "private") }
        return [ctx(TaskBinding.nonceKey, nonce), ctx(TaskBinding.requesterCommitKey, B64URL.encode(requesterCommit)), ctx(TaskBinding.reviewKeyKey, B64URL.encode(reviewKey))]
    }

    public func ixCommit(ix: String) throws -> [UInt8] { try EvidenceCommit.ixCommit(ix: ix, nonce: nonce) }
}

extension DelegateReq {
    /// Go `VerifyDelegateReqWithKEL`: the TaskDoc named by key 1, signed by the envelope of key 2. Returns the requester AID, the decoded TaskDoc and its bytes.
    public func verify(requesterKEL kel: [SignedEvent], msgTime: UInt64) throws -> (aid: String, doc: TaskDoc, taskDoc: [UInt8]) {
        if interactionID.isEmpty { throw WireError("bad-body", "delegation: missing interaction id") }
        var doc = try TaskDoc.decode(taskDoc)
        if kel.isEmpty { throw WireError("no-kel", "delegation: no resolved requester KEL") }
        doc.envelope = envelope
        do { try doc.verify(kel: kel, msgTime: msgTime) } catch let w as WireError { throw WireError("bad-sig", "delegation: TaskDoc signature invalid: \(w.detail)") }
        return (envelope.signerAID, doc, taskDoc)
    }
}
