import Foundation
import Testing
@testable import ANetWire

/// The L2 cross-check (spec 8.2 A2, scripts/cross-check.sh). Two phases driven by the environment, otherwise the test is skipped:
///   ANET_CROSS_PHASE=emit   writes swift.json: a Swift identity, a sealed message to a Go-held key, a signed delegation and a signed completion
///   ANET_CROSS_PHASE=check  reads go.json (Go sealed to the Swift key, Go signed a delegation and a completion) and verifies all of it
/// ANET_CROSS_DIR is the exchange directory, ANET_CROSS_NOW the shared clock in unix ms.
/// Only the locally built anetvec tool is on the other side; no ANet service is contacted.
@Suite struct CrossTests {
    struct ID { let aid: String; let kel: [SignedEvent]; let signer: SeedSigner; let k0: [UInt8] }
    typealias J = [String: Any]

    static func seed(_ label: String) -> [UInt8] { sha256(Array(("anet-ios-cross/" + label).utf8)) }
    static func env(_ k: String) -> String? { ProcessInfo.processInfo.environment[k] }

    static func hub(now: UInt64) throws -> ID {
        let k0 = seed("hub/k0"), k1 = seed("hub/k1")
        let icp = try KELBuilder.inception(k0Pub: Ed25519.publicKey(seed: k0), nextDigest: sha256(Ed25519.publicKey(seed: k1)), ts: now - 180_000, toad: KELBuilder.toadHub) { try Ed25519.sign(seed: k0, message: $0) }
        return ID(aid: icp.eventID, kel: [icp], signer: SeedSigner(aid: icp.eventID, keyStateSeq: 0, seed: k0), k0: k0)
    }
    static func agent(_ name: String, hubAID: String, now: UInt64) throws -> ID {
        let k0 = seed(name + "/k0"), k1 = seed(name + "/k1"), rs = seed(name + "/rs")
        let icp = try KELBuilder.inception(k0Pub: Ed25519.publicKey(seed: k0), nextDigest: sha256(Ed25519.publicKey(seed: k1)), ts: now - 120_000, toad: KELBuilder.toadAgent) { try Ed25519.sign(seed: k0, message: $0) }
        let next = try RecoverySeed.nextDigest(rs: rs, aid: icp.eventID, seq: 2)
        let rot = try KELBuilder.witnessDesignation(icp: icp, k1Seed: k1, next: next, witness: hubAID, ts: now - 60_000)
        return ID(aid: icp.eventID, kel: [icp, rot], signer: SeedSigner(aid: icp.eventID, keyStateSeq: 1, seed: k1), k0: k0)
    }

    @Test func crossCheck() throws {
        guard let phase = Self.env("ANET_CROSS_PHASE"), let dir = Self.env("ANET_CROSS_DIR"), let nowS = Self.env("ANET_CROSS_NOW"), let now = UInt64(nowS) else { return }
        let url = URL(fileURLWithPath: dir)
        let day = Limits.dayMS, nb = now / day * day
        let hub = try Self.hub(now: now)
        let me = try Self.agent("swift-node", hubAID: hub.aid, now: now)
        let ek = try EncKeyPair.derive(ikm: Self.seed("swift-node/enc"), notBefore: nb, notAfter: nb + day)
        let hex = { (b: [UInt8]) in Hex.encode(b) }
        if phase == "emit" {
            // 1. Swift seals to a Go-held key (Go opens: openenv). The recipient key is derived here so Go can open without another round trip.
            let recip = try EncKeyPair.derive(ikm: Self.seed("go-recipient/enc"), notBefore: nb, notAfter: nb + day)
            let recipAID = "bafyreihq42j7esljj5drxgieudh2ar4gsspogpejmdxmg4nezfa3twdmke"
            let tip = me.kel[me.kel.count - 1]
            var nb0 = NoticeBody(); nb0.aid = me.aid; nb0.seq = tip.event.seq; nb0.head = tip.eventID; nb0.observedAt = now; nb0.witness = hub.aid
            let notice = try Notice.sign(nb0, signer: hub.signer)
            let set = EncKeySet(aid: me.aid, seq: now, keys: [ek.pub], issuedAt: now, mbox: Mbox(epoch: 1, pub: try Ed25519.publicKey(seed: Self.seed("swift-node/mbox"))))
            let signedSet = try KeySets.sign(set) { try me.signer.sign($0) }
            var inner = SealedInner()
            inner.from = me.aid; inner.keyStateSeq = 1; inner.to = recipAID; inner.type = MessageType.message; inner.ix = "ix-swift-1"
            inner.mid = Array(Self.seed("mid").prefix(16)); inner.ts = now; inner.exp = now + 3_600_000
            let chat = ChatMsg(kind: ChatKind.text, body: "你好 from swift", msgID: "m-swift-1")
            inner.body = try chat.marshal(); inner.kel = try KELCodec.marshal(me.kel); inner.notices = [notice]; inner.keys = try signedSet.marshal()
            let sealed = try Envelope.seal(inner: inner, to: recip.pub, signer: { try me.signer.sign($0) }, random: SystemRandom())
            let envBytes = try Envelope.setAccess(sealed.envelope, .kind0)

            // 2. Swift signs a delegation and a completion (Go verifies them).
            let rsalt = Self.seed("rsalt")
            let binding = TaskBinding(nonce: B64URL.encode(Array(Self.seed("nonce").prefix(16))), requesterCommit: try EvidenceCommit.requesterCommit(requesterAID: me.aid, rsalt: rsalt),
                                      reviewKey: try Ed25519.publicKey(seed: Self.seed("review")))
            var doc = TaskDoc(tasks: [TaskEntry(intent: TaskIntent(summary: "caption", body: "describe the image 你好"), contexts: try binding.contexts())])
            try doc.sign(with: me.signer)
            let tdBytes = try doc.marshal()
            let ix = "ix-swift-2"
            let del = try DelegateReq(taskDoc: tdBytes, envelope: doc.envelope!, interactionID: ix).marshal()
            let transcript = try Transcript.encodeV2(nonce: binding.nonce, messages: [TranscriptMessage(from: "requester", body: "a <b> & \"c\" \u{2028} 你好"), TranscriptMessage(from: "provider", body: "ok")])
            let receipt = try ResultVerify.buildReceipt(taskDoc: tdBytes, ix: ix, deliverable: transcript, completedDay: now / day, signer: me.signer)
            var res = ResultResp(status: ResultResp.done); res.deliverable = transcript; res.receipt = try receipt.marshal()
            let out: J = ["now": now, "aid": me.aid, "kel": hex(try KELCodec.marshal(me.kel)), "hub_aid": hub.aid, "hub_kel": hex(try KELCodec.marshal(hub.kel)),
                          "enc_pub": hex(ek.pub.pub), "enc_not_before": nb, "enc_not_after": nb + day,
                          "env": ["sk": hex(recip.sk), "aid": recipAID, "nb": nb, "na": nb + day, "envelope": hex(envBytes), "ack_key": hex(sealed.ackKey.bytes), "body": hex(inner.body)] as J,
                          "delegate": ["wire": hex(del), "taskdoc": hex(tdBytes)] as J,
                          "result": ["wire": hex(try res.marshal()), "ix": ix, "taskdoc": hex(tdBytes), "day": now / day] as J]
            try JSONSerialization.data(withJSONObject: out, options: [.sortedKeys]).write(to: url.appendingPathComponent("swift.json"))
        } else if phase == "check" {
            let g = try JSONSerialization.jsonObject(with: Data(contentsOf: url.appendingPathComponent("go.json"))) as! J
            let seal = g.obj("sealto"), signed = g.obj("signbodies")
            // 3. Go sealed to the Swift key: open, check time, notice, signature, key set.
            let envBytes = hx(seal.str("envelope"))
            let opened = try Envelope.open(envBytes, selfAID: me.aid, ring: { $0 == ek.pub.kid ? ek : nil })
            #expect(opened.layers == 1)
            let senderKEL = try Envelope.parseKEL(opened.inner.kel ?? [])
            let hubKEL = try KELCodec.unmarshal(hx(seal.str("hub_kel")))
            try Envelope.checkTime(opened.inner, now: now)
            try Envelope.checkNotice(opened.inner, kel: senderKEL, hubKELs: { _ in hubKEL }, arrival: now)
            try Envelope.verifyInnerSig(opened.inner, preimage: opened.preimage, kel: senderKEL, arrival: now)
            _ = try Envelope.verifyInnerKeys(opened.inner, kel: senderKEL, now: now)
            let ex = seal.obj("expect")
            #expect(opened.inner.type == ex.str("type") && opened.inner.ix == ex.str("ix") && hexs(opened.inner.mid) == ex.str("mid"))
            #expect(hexs(opened.inner.body) == ex.str("body"))
            #expect(hexs(opened.ackKey.handle) == ex.str("handle"))
            let chat = try ChatMsg.unmarshal(opened.inner.body)
            #expect(chat.kind == ChatKind.text && chat.body == "你好 hello")
            // 4. Go signed a delegation and a completion: Swift verifies both.
            let gkel = try KELCodec.unmarshal(hx(signed.str("kel")))
            let delReq = try DelegateReq.unmarshal(hx(signed.str("delegate")))
            let (aid, td, _) = try delReq.verify(requesterKEL: gkel, msgTime: now)
            #expect(aid == signed.str("aid") && td.goal == "describe the image 你好")
            _ = try TaskBinding.read(td)
            let res = try ResultResp.unmarshal(hx(signed.str("result")))
            let rc = try ResultVerify.verify(res, providerKEL: gkel, want: ResultCheck(ix: signed.str("ix"), provider: aid, taskDoc: hx(signed.str("taskdoc")), delegatedDay: signed.int("day"), today: signed.int("day")), msgTime: now)
            #expect(rc.provider == aid)
            // Go's JSON encoder and ours produce the same transcript bytes.
            let again = try Transcript.encodeV2(nonce: signed.str("nonce"), messages: [TranscriptMessage(from: "requester", body: "a <b> & \"c\" \u{2028} 你好"), TranscriptMessage(from: "provider", body: "ok")])
            #expect(hexs(again) == signed.str("deliverable"))
        } else { Issue.record("unknown ANET_CROSS_PHASE \(phase)") }
    }
}

extension Dictionary where Key == String, Value == Any {
    func str(_ k: String) -> String { self[k] as? String ?? "" }
    func int(_ k: String) -> UInt64 { (self[k] as? NSNumber)?.uint64Value ?? 0 }
    func obj(_ k: String) -> [String: Any] { self[k] as? [String: Any] ?? [:] }
}
func hx(_ s: String) -> [UInt8] { Hex.decode(s) ?? [] }
func hexs(_ b: [UInt8]) -> String { Hex.encode(b) }
