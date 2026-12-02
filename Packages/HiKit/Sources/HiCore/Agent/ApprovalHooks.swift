import Foundation

// WP0 (spec 1.4, C32): hooks so that neither WP-B nor WP-C edits CommandHub.swift.

/// Notified after a decision on an approval has been applied (allow, deny, auto-allow). WP-B's `ApprovalBridge` implements it;
/// WP-C wires it with `CommandHub.setApprovalObserver(_:)`.
public protocol ApprovalDecisionObserver: Sendable {
    func approvalDecided(id: String, allow: Bool, scope: ApprovalRecord.Scope) async
}

@MainActor
public extension CommandHub {
    /// WP-C wires `ApprovalBridge` here (CommandBootstrap). One observer; nil removes it.
    func setApprovalObserver(_ o: (any ApprovalDecisionObserver)?) { approvalObserver = o }

    /// Creates the Tasks row of a task a peer sent to this phone: `TaskRecord(id: "in_" + ix)`, running. Idempotent by id.
    func registerInbound(_ t: InboundTask, agentName: String) async {
        let id = "in_" + t.id
        guard task(id) == nil else { return }
        save(TaskRecord(id: id, title: String(t.text.prefix(80)), agent: agentName, trust: 1, state: .running,
                        steps: [], createdAt: t.receivedAt))
        reload()
    }

    /// Moves the row created by `registerInbound` to its end state from the result the runtime answered the peer with.
    func completeInbound(ix: String, _ r: InboundResult) {
        let id = "in_" + ix
        guard var t = task(id) else { return }
        switch r {
        case .done: t.state = .done
        case .failed, .rejected: t.state = .failed
        case .needsInput: t.state = .running
        }
        t.steps = t.steps.map { var s = $0; if s.state == .running || s.state == .waiting { s.state = t.state == .failed ? .failed : .done }; return s }
        save(t)
        reload()
    }
}
