import Foundation
import ANetWire

// Capability calls as a requester (C1 over the wire, Go `internal/daemon/capability.go`). A call is a delegation whose TaskDoc names the
// capability in `requires` ({id, type "capability", necessity "must"}) and carries the arguments in the context `args` (format `json`),
// both inside the signed preimage. The provider runs it without a model and answers with one `anet.result/1`: `done` with the effect as
// the deliverable (JSON, the provider's own answer in `evidence.observed_state`) and the usual signed receipt, or `failed` with the reason
// in the metadata key `anet.reason`. A node that does not admit the call says so in the delivery token only.
//
// The phone uses this to reach an ANet Inbox as a pull device: `inbox.pair/1`, `inbox.query/1` and `message.send/1`. It never serves a
// capability itself. One call is one interaction of kind `capability`; it produces no task events, its outcome is read back with
// `callOutcome`, and `forgetCall` removes what it left once the caller has taken the answer.

enum CapabilityCall {
    static let kind = "capability"
    static let requireType = "capability"
    static let argsKey = "args"
    /// What one call's arguments may weigh: the Inbox publishes 16 KB per call; the TaskDoc and the binding go on top.
    static let callPeerKey = "call_peer."
    static let maxArgsBytes = 32 << 10

    /// `evidence.observed_state` of a capability deliverable: the provider's answer, as the JSON text it returned.
    static func observedState(_ deliverable: [UInt8]) -> [UInt8]? {
        guard let o = JSONCodec.object(deliverable), let ev = o["evidence"] as? [String: Any], let s = ev["observed_state"] as? String else { return nil }
        return Array(s.utf8)
    }

    /// The `done` result of a call as the Go daemon answers one (`deliverCapabilityResult`): the effect JSON as the deliverable, with the
    /// provider's answer `observed` in `evidence.observed_state`, and the signed receipt over it.
    static func doneResult(capability: String, observed: String, taskDoc: [UInt8], ix: String, nonce: String, day: UInt64, signer: SeedSigner) throws -> [UInt8] {
        let effect: [String: Any] = ["capability": capability, "status": "SUCCESS", "nonce": nonce, "verifiable": false,
                                     "evidence": ["verify_trust": 0, "auth_trust": 0, "observed_state": observed]]
        let deliverable = JSONCodec.encode(effect)
        var r = ResultResp(status: ResultResp.done)
        r.deliverable = deliverable
        r.receipt = try ResultVerify.buildReceipt(taskDoc: taskDoc, ix: ix, deliverable: deliverable, completedDay: day, signer: signer).marshal()
        r.metadata = JSONCodec.encode([:])
        return try r.marshal()
    }

    // An ANet Inbox's wake, the one call this phone serves (ReceivePipeline, `InboxWake`): the interaction kind of its answer, the label
    // of the answer's message id, and the answer itself (the Inbox does not read it; an empty object says nothing).
    static let wakeKind = "wake"
    static let wakeMIDLabel = "anethi-wake/v1"
    static let wakeAnswer = "{}"
}

/// The outcome of a capability call this node made.
public enum NodeCallOutcome: Sendable, Equatable {
    /// Sent, or waiting to be sent; no answer yet.
    case pending
    /// The provider's answer (`evidence.observed_state`, a JSON text) and whether its signed receipt checked out.
    case done(observed: [UInt8], verified: Bool)
    /// Ended without an answer: the provider's reason code (`anet.reason`, for example `not_owner`), the delivery refusal
    /// (`not_accepting`) or the send failure.
    case failed(reason: String)
    /// No call with this id (never made, or forgotten).
    case unknown
}

extension ANetNode {
    /// Calls `capability` on `peerAID` with `args`, a JSON object. Idempotent per `callID`: a second call with the same id sends
    /// nothing. The peer must be in the peer book (any role but `deny`) and the node joined. The answer arrives with a later drain;
    /// read it with `callOutcome`.
    public func call(callID: String, to peerAID: String, capability: String, args: [UInt8]) async throws {
        guard !callID.isEmpty, !capability.isEmpty, capability.utf8.count <= 128 else { throw NodeError.invalid("call id or capability") }
        guard args.count <= CapabilityCall.maxArgsBytes else { throw NodeError.invalid("arguments too large") }
        // The arguments are a JSON object; a key that starts with "$" is anet's own (Go `reservedArgsKey`) and is refused there.
        guard let obj = JSONCodec.object(args), !obj.keys.contains(where: { $0.hasPrefix("$") }) else { throw NodeError.invalid("arguments are not a JSON object") }
        let text = String(decoding: args, as: UTF8.self)
        try createRequest(taskID: callID, to: peerAID, text: "invoke capability " + capability, kind: CapabilityCall.kind, capability: (capability, text))
        if drainTask == nil { var rep = DrainSummary(); await flushOutbox(deadline: Date().addingTimeInterval(15), report: &rep) }
    }

    /// What has become of the call `callID`. Synchronous reads only.
    public func callOutcome(_ callID: String) -> NodeCallOutcome {
        guard let i = store.interaction(taskID: callID), i.kind == CapabilityCall.kind else { return .unknown }
        func inbound(_ type: String) -> [UInt8]? {
            (try? store.db.query("SELECT body FROM message WHERE ix=? AND dir='in' AND kind=? ORDER BY ts DESC LIMIT 1", [.text(i.ix), .text(type)]))?.first?.blob(0)
        }
        func sendError() -> String? {
            (try? store.db.query("SELECT last_error FROM outbox WHERE ix=? AND kind=? ORDER BY id DESC LIMIT 1", [.text(i.ix), .text(MessageType.delegate)]))?.first?.optText(0)
        }
        func metaReason(_ m: [UInt8]) -> String? { (JSONCodec.object(m)?["anet.reason"] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        switch i.state {
        case "done":
            guard let b = inbound(MessageType.result), let r = try? ResultResp.unmarshal(b) else { return .failed(reason: "no_result") }
            guard let observed = CapabilityCall.observedState(r.deliverable) else { return .failed(reason: metaReason(r.metadata) ?? "no_answer") }
            return .done(observed: observed, verified: store.kvText("call_verdict." + i.ix) == "verified")
        case "failed":
            if let b = inbound(MessageType.result), let r = try? ResultResp.unmarshal(b) { return .failed(reason: metaReason(r.metadata) ?? "failed") }
            if let b = inbound(MessageType.status), let st = try? StatusMsg.unmarshal(b) { return .failed(reason: metaReason(st.metadata) ?? "failed") }
            return .failed(reason: sendError() ?? "failed")
        case "rejected", "canceled":
            if let b = inbound(MessageType.status), let st = try? StatusMsg.unmarshal(b) { return .failed(reason: metaReason(st.metadata) ?? i.state) }
            return .failed(reason: i.state)
        case "refused":
            return .failed(reason: sendError() ?? "refused")
        default:
            return .pending
        }
    }

    /// Removes a call and everything it left (its messages, its outbox rows): the caller has its answer, or gave up on it. A result
    /// that arrives later is refused as an unknown interaction. The replay table is left alone (it prunes itself by expiry).
    public func forgetCall(_ callID: String) {
        guard let i = store.interaction(taskID: callID), i.kind == CapabilityCall.kind else { return }
        _ = try? store.db.transaction {
            try store.db.exec("DELETE FROM outbox_ver WHERE outbox_id IN (SELECT id FROM outbox WHERE ix=?)", [.text(i.ix)])
            try store.db.exec("DELETE FROM outbox WHERE ix=?", [.text(i.ix)])
            try store.db.exec("DELETE FROM message WHERE ix=?", [.text(i.ix)])
            try store.db.exec("DELETE FROM interaction WHERE ix=?", [.text(i.ix)])
            try store.kvDelete("call_verdict." + i.ix)
        }
        publish()
    }

    /// Adds `aid` to the peer book for calls only, when it is not there yet: role `allow`, no pairing probe. A peer that is already in
    /// the book keeps its role (a computer paired as the owner stays the owner).
    /// Such a peer is marked call-only: it is not an agent the app sends tasks to (`hasUsablePeer`, the peer lists of the app) until it
    /// is paired for tasks (`addPeer`), which lifts the mark.
    @discardableResult
    public func ensureCallPeer(aid: String, name: String) throws -> NodePeer {
        if let p = store.peer(aid) { return p.info }
        let p = try addPeer(aid: aid, name: name, role: .allow, hello: false)
        try store.kvSet(CapabilityCall.callPeerKey + aid, "1")
        return p
    }

    /// Whether `aid` is in the book only to be called (an ANet Inbox), not as an agent.
    public nonisolated func isCallPeer(_ aid: String) -> Bool { store.kvGet(CapabilityCall.callPeerKey + aid) != nil }

    /// The ANet Inboxes that woke this phone since the last call (contract 1.1 wake, `InboxWake`), each with the last counter it sent (0
    /// when it sent none that reads as one). Taking them clears them. A wake leaves nothing else: no message, task, event or notification.
    public func takeInboxWakes() -> [String: UInt64] {
        defer { inboxWakes = [:] }
        return inboxWakes
    }

    /// The answer to a wake is dropped once it has been delivered, refused or given up, and after a day in any case.
    func pruneWakes() {
        let cutoff = now > Limits.dayMS ? now - Limits.dayMS : 0
        let rows = (try? store.db.query(
            "SELECT ix FROM interaction WHERE kind=? AND role='provider' AND (created_at < ? OR ix NOT IN (SELECT ix FROM outbox WHERE state IN ('pending','sealed','retry','sent')))",
            [.text(CapabilityCall.wakeKind), .u(cutoff)])) ?? []
        guard !rows.isEmpty else { return }
        _ = try? store.db.transaction {
            for r in rows {
                let ix = r.text(0)
                try store.db.exec("DELETE FROM outbox_ver WHERE outbox_id IN (SELECT id FROM outbox WHERE ix=?)", [.text(ix)])
                try store.db.exec("DELETE FROM outbox WHERE ix=?", [.text(ix)])
                try store.db.exec("DELETE FROM message WHERE ix=?", [.text(ix)])
                try store.db.exec("DELETE FROM interaction WHERE ix=?", [.text(ix)])
            }
        }
    }
}
