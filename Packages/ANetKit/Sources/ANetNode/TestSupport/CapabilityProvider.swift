import Foundation
import ANetWire

// Test support: answers a capability call the way the Go daemon does (`deliverCapabilityResult`), so the requester side of
// `CapabilityCall.swift` is tested against the wire shape it meets in production. The phone never serves capabilities.

extension ANetNode {
    /// The capability a received delegation calls and its arguments, read from the stored TaskDoc (Go `capabilityCall`).
    func testCapabilityCall(ix: String) -> (capability: String, args: String)? {
        guard let i = store.interaction(ix), i.role == "provider", let doc = try? TaskDoc.decode(i.taskDoc) else { return nil }
        return InboxWake.capabilityCall(doc)
    }

    /// Answers the call `ix` with `observed` (the service's JSON answer) as Go does: the effect JSON as the deliverable, a signed receipt
    /// over it; or, with `failReason`, `failed` with `anet.reason`.
    func testRespondCapability(ix: String, observed: String, failReason: String? = nil) throws {
        guard let i = store.interaction(ix), i.role == "provider", let call = testCapabilityCall(ix: ix) else { throw NodeError.noSuchTask }
        let signer = try ident.currentSigner()
        let t = now
        let body: [UInt8]
        if let failReason {
            var r = ResultResp(status: ResultResp.failed)
            r.metadata = JSONCodec.encode(["anet.reason": failReason])
            body = try r.marshal()
        } else {
            body = try CapabilityCall.doneResult(capability: call.capability, observed: observed, taskDoc: i.taskDoc, ix: ix, nonce: i.nonce,
                                                 day: t / Limits.dayMS, signer: signer)
        }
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
