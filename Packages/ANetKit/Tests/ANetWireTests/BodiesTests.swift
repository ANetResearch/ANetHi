import Foundation
import Testing
@testable import ANetWire

@Suite struct BodiesTests {
    static let atts = [Attachment(name: "a.txt", mime: "text/plain", size: 3, cid: "bafkreif2pall7dybz7vecqka3zo24irdwabwdi4wc55jznaq75q7eaavvu", data: Array("abc".utf8))]

    func refused(_ list: [[String: Any]], _ decode: ([UInt8]) throws -> Void) {
        #expect(!list.isEmpty)
        for r in list {
            #expect(r.bool("go_refused"), "go accepts \(r.str("name"))")
            do { try decode(hx(r.str("hex"))); Issue.record("accepted: \(r.str("name"))") } catch is WireError {}
            catch { Issue.record("not a WireError: \(r.str("name"))") }
        }
    }

    @Test func delegate3() throws {
        let v = try Vec.json("generated/bodies.json")
        let d = v.obj("delegate"), at = v.int("at")
        let kel = try KELCodec.unmarshal(hx(v.str("suite_kel")))
        let raw = hx(d.str("taskdoc"))
        let doc = try TaskDoc.decode(raw)
        #expect(try doc.marshal() == raw)
        #expect(try doc.cid() == d.str("taskdoc_cid"))
        var req = DelegateReq(taskDoc: raw, envelope: SigEnvelope(signerAID: v.str("suite_aid"), keyStateSeq: 0, sig: hx(d.str("envelope_sig"))), interactionID: "ix-golden-1")
        req.attachments = Self.atts; req.contextID = "ctx-golden-1"; req.metadata = Array(v.str("metadata").utf8)
        #expect(hexs(try req.marshal()) == d.str("wire"))
        let back = try DelegateReq.unmarshal(hx(d.str("wire")))
        #expect(back == req)
        let (aid, _, tdBytes) = try back.verify(requesterKEL: kel, msgTime: at)
        #expect(aid == v.str("suite_aid") && tdBytes == raw)
        refused(d.arr("refused")) { _ = try DelegateReq.unmarshal($0) }
        let changed = try DelegateReq.unmarshal(hx(d.str("changed_taskdoc_wire")))
        #expect { _ = try changed.verify(requesterKEL: kel, msgTime: at) } throws: { ($0 as? WireError)?.detail.contains("signature invalid") == true }
        // a TaskDoc with scope predicates is not supported on a mobile node
        var withScope = try CoreDet.encodeBytes(.map([1: .map([1: .uint(1)]), 4: .array([.map([10: .map([3: .text("x")]), 14: .map([:])])])]))
        withScope.append(contentsOf: [])
        #expect { _ = try TaskDoc.decode(withScope) } throws: { ($0 as? WireError)?.reason == "unsupported-taskdoc" }
    }

    @Test func chatMsg3() throws {
        let v = try Vec.json("generated/bodies.json"), m = v.obj("message")
        var frame = ChatMsg(kind: ChatKind.streamPreview, body: "the caption so far", msgID: "p-golden-1")
        frame.streamSeq = 1767225600123; frame.streamAtMS = 1767225600000; frame.reasoningBody = "weighing the second approach"
        frame.reasoningStreamAtMS = 1767225599000; frame.omitted = 1024; frame.reasoningOmitted = 2048; frame.answers = "m-golden-1"
        var text = ChatMsg(kind: ChatKind.text, body: "hello", msgID: "m-golden-2")
        text.attachments = Self.atts; text.metadata = Array(v.str("metadata").utf8)
        #expect(hexs(try frame.marshal()) == m.str("preview"))
        #expect(hexs(try text.marshal()) == m.str("text"))
        #expect(try ChatMsg.unmarshal(hx(m.str("preview"))) == frame)
        #expect(try ChatMsg.unmarshal(hx(m.str("text"))) == text)
        try frame.validatePreview()
        #expect(m.bool("valid_preview"))
        refused(m.arr("refused")) { _ = try ChatMsg.unmarshal($0) }
        for r in m.arr("bad_preview") {
            #expect(r.bool("go_refused"))
            let msg = try ChatMsg.unmarshal(hx(r.str("hex")))
            #expect(throws: WireError.self, cm(r.str("name"))) { try msg.validatePreview() }
        }
    }

    @Test func status1() throws {
        let v = try Vec.json("generated/bodies.json")
        let s = StatusMsg(state: TaskState.inputRequired, text: "need the source file", metadata: Array(v.str("metadata").utf8), at: 1767225600000)
        #expect(hexs(try s.marshal()) == v.obj("status").str("wire"))
        #expect(try StatusMsg.unmarshal(hx(v.obj("status").str("wire"))) == s)
        #expect(TaskState.isValid("working") && !TaskState.isValid("done"))
        // an unassigned key is refused
        let withExtra = try CoreDet.encodeBytes(.map([1: .text("working"), 4: .uint(1), 5: .uint(1)]))
        #expect(throws: WireError.self) { _ = try StatusMsg.unmarshal(withExtra) }
    }

    @Test func result3AndReceipt() throws {
        let v = try Vec.json("generated/bodies.json"), r = v.obj("result")
        let kel = try KELCodec.unmarshal(hx(v.str("suite_kel")))
        let reply = ReplyMsg(body: "a cat on a red chair", attachments: Self.atts, msgID: "m-golden-3")
        var rr = ResultResp(status: ResultResp.done)
        rr.deliverable = hx(r.str("deliverable")); rr.receipt = hx(r.str("receipt")); rr.metadata = Array(v.str("metadata").utf8); rr.reply = reply
        #expect(hexs(try rr.marshal()) == r.str("wire"))
        #expect(CID.dagCBOR(try rr.marshal()) == r.str("cid"))
        let back = try ResultResp.unmarshal(hx(r.str("wire")))
        #expect(back == rr)
        refused(r.arr("refused")) { _ = try ResultResp.unmarshal($0) }

        let day = r.int("completed_day")
        let check = ResultCheck(ix: r.str("ix"), provider: v.str("suite_aid"), taskDoc: hx(r.str("taskdoc")), delegatedDay: day, today: day)
        let at = day * 86_400_000
        let rc = try ResultVerify.verify(back, providerKEL: kel, want: check, msgTime: at)
        #expect(rc.completedDay == day && rc.provider == v.str("suite_aid"))
        // receipt wire round trip and CID
        let w = try ReceiptWire.unmarshal(hx(r.str("receipt")))
        #expect(try w.marshal() == hx(r.str("receipt")))
        // another request carrying the same binding
        var other = check; other.taskDoc = hx(r.str("other_taskdoc"))
        #expect { _ = try ResultVerify.verify(back, providerKEL: kel, want: other, msgTime: at) } throws: { ($0 as? WireError)?.reason == "request-mismatch" }
        var changed = back; changed.deliverable[0] ^= 1
        #expect { _ = try ResultVerify.verify(changed, providerKEL: kel, want: check, msgTime: at) } throws: { ($0 as? WireError)?.reason == "receipt-mismatch" }
        var noReceipt = back; noReceipt.receipt = []
        #expect { _ = try ResultVerify.verify(noReceipt, providerKEL: kel, want: check, msgTime: at) } throws: { ($0 as? WireError)?.reason == "no-receipt" }
        #expect { _ = try ResultVerify.verify(back, providerKEL: [], want: check, msgTime: at) } throws: { ($0 as? WireError)?.reason == "unverifiable" }
        var wrongDay = check; wrongDay.today = day - 5; wrongDay.delegatedDay = day - 9
        #expect { _ = try ResultVerify.verify(back, providerKEL: kel, want: wrongDay, msgTime: at) } throws: { ($0 as? WireError)?.reason == "receipt-mismatch" }
    }

    @Test func receiptVec_EV2_1() throws {
        let v = try Vec.json("core/vec-ev2-1.json")
        let t = v.obj("task"), p = v.obj("provider"), rc = v.obj("receipt")
        let bind = try TaskBinding.read(try TaskDoc.decode(hx(t.str("taskdoc"))))
        #expect(hexs(try bind.ixCommit(ix: t.str("ix"))) == v.obj("ix_commit").str("hash"))
        #expect(hexs(try EvidenceCommit.ixCommit(ix: t.str("ix"), nonce: t.str("nonce"))) == v.obj("ix_commit").str("hash"))
        #expect(hexs(try EvidenceCommit.requesterCommit(requesterAID: t.str("requester_aid"), rsalt: hx(t.str("rsalt")))) == v.obj("requester_commit").str("hash"))
        #expect(hexs(bind.requesterCommit) == v.obj("requester_commit").str("hash"))
        let body = ReceiptBody(ixCommit: bind.requesterCommit.isEmpty ? [] : try bind.ixCommit(ix: t.str("ix")), requesterCommit: bind.requesterCommit, reviewKey: bind.reviewKey,
                               provider: p.str("aid"), requestCID: CID.dagCBOR(hx(t.str("taskdoc"))), resultCID: CID.dagCBOR(hx(t.str("deliverable"))), completedDay: t.int("completed_day"))
        #expect(hexs(try body.marshal()) == rc.str("body"))
        #expect(try body.cid() == rc.str("body_cid"))
        #expect(body.requestCID == t.str("request_cid") && body.resultCID == t.str("result_cid"))
        let kel = try KELCodec.unmarshal(hx(p.str("kel")))
        let wire = try ReceiptWire.unmarshal(hx(rc.str("wire")))
        let opened = try wire.verify(providerKEL: kel, msgTime: rc.int("verify_at"))
        #expect(opened == body)
        #expect(hexs(wire.env.sig) == rc.str("sig"))
        // the vector's own negatives: every one is refused (signature, shape, or authorization-wire)
        for n in v.arr("negatives") {
            guard let wireHex = n["wire"] as? String else { continue }
            do { _ = try ReceiptWire.unmarshal(hx(wireHex)).verify(providerKEL: kel, msgTime: n.int("verify_at") == 0 ? rc.int("verify_at") : n.int("verify_at")); Issue.record("accepted \(n.str("name"))") }
            catch is WireError {}
        }
        // NUL cases
        for n in v.arr("nul_refused") {
            #expect(throws: WireError.self) { _ = try EvidenceCommit.ixCommit(ix: n.str("ix"), nonce: n.str("nonce")) }
        }
        // signing a receipt with a signer for another AID is refused
        let other = SeedSigner(aid: "bafyother", keyStateSeq: 0, seed: [UInt8](repeating: 1, count: 32))
        #expect(throws: WireError.self) { _ = try body.sign(with: other) }
    }

    @Test func taskdoc3() throws {
        let v = try Vec.json("generated/bodies.json"), t = v.obj("taskdoc")
        let bind = TaskBinding(nonce: t.str("nonce"), requesterCommit: hx(t.str("requester_commit")), reviewKey: hx(t.str("review_key")))
        func build(_ fileCID: String) throws -> TaskDoc {
            let args = "{\"prompt\":\"describe it\",\"$files\":[{\"name\":\"a.txt\",\"mime\":\"text/plain\",\"size\":3,\"cid\":\"\(fileCID)\"}]}"
            let goal = "invoke capability image.caption"
            return TaskDoc(tasks: [TaskEntry(intent: TaskIntent(summary: goal, body: goal), requires: [TaskRequire(id: "image.caption", type: "capability", necessity: "must")],
                                             contexts: [TaskContext(key: "args", value: args, format: "json")] + (try bind.contexts()))])
        }
        let fileCID = CID.raw(Array("abc".utf8))
        #expect(fileCID == "bafkreif2pall7dybz7vecqka3zo24irdwabwdi4wc55jznaq75q7eaavvu")
        let doc = try build(fileCID)
        let raw = try doc.marshal()
        #expect(hexs(raw) == t.str("wire"))
        #expect(CID.dagCBOR(raw) == t.str("request_cid"))
        #expect(try doc.cid() == t.str("task_cid"))
        #expect(try TaskDoc.decode(raw) == doc)
        #expect(try TaskBinding.read(doc) == bind)
        #expect(hexs(try bind.ixCommit(ix: "ix-golden-1")) == t.str("ix_commit_ix_golden_1"))
        let changedCID = CID.raw(Array("abd".utf8))
        #expect(changedCID == t.str("changed_file_cid"))
        #expect(CID.dagCBOR(try build(changedCID).marshal()) == t.str("changed_request_cid"))
        #expect(CID.dagCBOR(try build(changedCID).marshal()) != t.str("request_cid"))
        for r in t.arr("bad_binding") {
            #expect(r.bool("go_refused"), "go accepts \(r.str("name"))")
            let d = try TaskDoc.decode(hx(r.str("hex")))
            #expect(throws: WireError.self, cm(r.str("name"))) { _ = try TaskBinding.read(d) }
        }
    }

    @Test func transcriptV2() throws {
        var m = TranscriptMessage(from: "requester", body: "a <b> & \"c\"\n\u{2028}")
        m.attachments = [("a.txt", "text/plain", 3, "bafk")]
        let bytes = try Transcript.encodeV2(nonce: "n-1", messages: [m, TranscriptMessage(from: "provider", body: "ok")])
        let bs = "\\"
        let want = "{\"v\":2,\"nonce\":\"n-1\",\"messages\":[{\"from\":\"requester\",\"body\":\"a " + bs + "u003cb" + bs + "u003e " + bs + "u0026 " + bs + "\"c" + bs + "\"" + bs + "n" + bs + "u2028\",\"attachments\":[{\"name\":\"a.txt\",\"mime\":\"text/plain\",\"size\":3,\"cid\":\"bafk\"}]},{\"from\":\"provider\",\"body\":\"ok\"}]}"
        #expect(String(decoding: bytes, as: UTF8.self) == want)
        let p = try Transcript.parse(bytes)
        #expect(p.version == 2 && p.nonce == "n-1" && p.messages == [m, TranscriptMessage(from: "provider", body: "ok")])
        #expect(String(decoding: try Transcript.encodeV2(nonce: "n", messages: []), as: UTF8.self) == #"{"v":2,"nonce":"n","messages":[]}"#)
        #expect(throws: WireError.self) { _ = try Transcript.encodeV2(nonce: "", messages: []) }
        #expect(try Transcript.parse(Array(#"[{"from":"a","body":"b"}]"#.utf8)).version == 1)
    }
}
