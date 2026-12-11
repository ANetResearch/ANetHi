import Foundation
import ANetWire

// Test support: answers a capability call the way the Go daemon does (`deliverCapabilityResult`), so the requester side of
// `CapabilityCall.swift` is tested against the wire shape it meets in production. The phone never serves capabilities.

extension ANetNode {
    /// The capability a received delegation calls and its arguments, read from the stored TaskDoc (Go `capabilityCall`).
    func testCapabilityCall(ix: String) -> (capability: String, args: String)? {
        guard let i = store.interaction(ix), i.role == "provider", let doc = try? TaskDoc.decode(i.taskDoc), let t = doc.tasks.first,
              let req = t.requires.first(where: { $0.type == CapabilityCall.requireType }) else { return nil }
        return (req.id, t.contexts.first { $0.key == CapabilityCall.argsKey }?.value ?? "{}")
    }

    /// Answers the call `ix` with `observed` (the service's JSON answer) as Go does: the effect JSON as the deliverable, a signed receipt
    /// over it; or, with `failReason`, `failed` with `anet.reason`.
    func testRespondCapability(ix: String, observed: String, failReason: String? = nil) throws {
        guard let i = store.interaction(ix), i.role == "provider", let call = testCapabilityCall(ix: ix) else { throw NodeError.noSuchTask }
        let signer = try ident.currentSigner()
        let t = now
        var r: ResultResp
        if let failReason {
            r = ResultResp(status: ResultResp.failed)
            r.metadata = JSONCodec.encode(["anet.reason": failReason])
        } else {
            let effect: [String: Any] = ["capability": call.capability, "status": "SUCCESS", "nonce": i.nonce, "verifiable": false,
                                         "evidence": ["verify_trust": 0, "auth_trust": 0, "observed_state": observed]]
            let deliverable = JSONCodec.encode(effect)
            r = ResultResp(status: ResultResp.done)
            r.deliverable = deliverable
            r.receipt = try ResultVerify.buildReceipt(taskDoc: i.taskDoc, ix: ix, deliverable: deliverable, completedDay: t / Limits.dayMS, signer: signer).marshal()
            r.metadata = JSONCodec.encode([:])
        }
        let body = try r.marshal()
        let mid = deterministicMID("anethi-test-cap/v1", ix)
        try store.db.transaction {
            try store.enqueue(ix: ix, to: i.peer, mid: mid, type: MessageType.result, body: body, now: t)
            try store.db.exec("UPDATE interaction SET state='responded', responded_kind=?, updated_at=? WHERE ix=?", [.text(failReason == nil ? "done" : "failed"), .u(t), .text(ix)])
        }
    }

    /// Sends what `testRespondCapability` queued.
    func testFlush() async {
        var rep = DrainSummary()
        await flushOutbox(deadline: Date().addingTimeInterval(15), report: &rep)
    }
}
