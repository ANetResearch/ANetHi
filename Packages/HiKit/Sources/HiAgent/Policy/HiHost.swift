import Foundation
import HiAgentCore
import HiCore

/// What the harness needs from the app's command layer. `CommandHubHost` adapts the real `CommandHub`; tests may use any conforming type.
public protocol HiHost: Sendable {
    var isLocked: Bool { get }
    /// Hidden pseudo task `hrun_<runID>` that approvals attach to (Doc12 s10.3). Idempotent.
    func ensureRunTask(runID: String, goal: String, trust: TrustLevel) async
    /// Effective trust of the pseudo task (T3 falls back when its grant expired), nil before it exists.
    func runTaskTrust(runID: String) async -> TrustLevel?
    func approval(_ id: String) async -> ApprovalRecord?
    /// Insert only: never overwrites a record that already exists (a replay must not reset a decision).
    func insertApproval(_ a: ApprovalRecord) async
    func markApproval(_ id: String, state: ApprovalRecord.State, scope: ApprovalScope) async
    /// `ApprovalPolicy.autoScope` for the run's pseudo task.
    func autoScope(runID: String, approval: ApprovalRecord, now: Date) async -> ApprovalScope?
    func approvals(waitingOnly: Bool) async -> [ApprovalRecord]
    func task(_ id: String) async -> TaskRecord?
    /// Insert only. Returns the stored row (the existing one on replay).
    func insertDraft(_ t: TaskRecord) async -> TaskRecord
    func send(taskID: String, trustCap: Int) async -> TaskState
    /// The run ended: hide the pseudo task and expire what is still waiting on it.
    func retireRunTask(runID: String, now: Date) async
}

public final class CommandHubHostBox: @unchecked Sendable {
    let hub: CommandHub
    public init(_ hub: CommandHub) { self.hub = hub }
}

/// `HiHost` over the real `CommandHub`. Every call hops to the main actor, where the hub lives.
public struct CommandHubHost: HiHost {
    private let box: CommandHubHostBox
    public init(hub: CommandHub) { box = CommandHubHostBox(hub) }

    public var isLocked: Bool { HiLock.isOn }

    public func ensureRunTask(runID: String, goal: String, trust: TrustLevel) async {
        await MainActor.run {
            let hub = box.hub, id = "hrun_" + runID
            guard hub.task(id) == nil else { return }
            try? hub.vault.upsert(TaskRecord(id: id, title: String(goal.prefix(80)), agent: nil, trust: trust.rawValue, state: .running, createdAt: hub.clock()))
            hub.reload()
        }
    }
    public func runTaskTrust(runID: String) async -> TrustLevel? {
        await MainActor.run { let hub = box.hub; return hub.task("hrun_" + runID).map { hub.effectiveTrust(of: $0) } }
    }
    public func approval(_ id: String) async -> ApprovalRecord? { await MainActor.run { box.hub.approval(id) } }
    public func insertApproval(_ a: ApprovalRecord) async {
        await MainActor.run { let hub = box.hub; if hub.approval(a.id) == nil { try? hub.vault.upsert(a); hub.reload() } }
    }
    public func markApproval(_ id: String, state: ApprovalRecord.State, scope: ApprovalScope) async {
        await MainActor.run {
            let hub = box.hub
            guard var a = hub.approval(id), a.state == .waiting else { return }
            a.state = state; a.scope = scope; a.decidedAt = hub.clock()
            try? hub.vault.upsert(a); hub.reload()
        }
    }
    public func autoScope(runID: String, approval: ApprovalRecord, now: Date) async -> ApprovalScope? {
        await MainActor.run {
            let hub = box.hub
            guard let t = hub.task("hrun_" + runID) else { return nil }
            var eff = t; eff.trust = hub.effectiveTrust(of: t).rawValue
            return ApprovalPolicy.autoScope(task: eff, approval: approval, grant: hub.grant(forTask: t.id), now: now)
        }
    }
    public func approvals(waitingOnly: Bool) async -> [ApprovalRecord] {
        await MainActor.run { (try? box.hub.vault.approvals(states: waitingOnly ? [.waiting] : nil)) ?? [] }
    }
    public func task(_ id: String) async -> TaskRecord? { await MainActor.run { box.hub.task(id) } }
    public func insertDraft(_ t: TaskRecord) async -> TaskRecord {
        await MainActor.run {
            let hub = box.hub
            if let e = hub.task(t.id) { return e }
            try? hub.vault.upsert(t); hub.reload()
            return t
        }
    }
    public func send(taskID: String, trustCap: Int) async -> TaskState { await sendOnHub(taskID, trustCap) }

    @MainActor private func sendOnHub(_ id: String, _ cap: Int) async -> TaskState {
        let hub = box.hub
        guard let t = hub.task(id) else { return .failed }
        if t.state == .sent || t.state == .running || t.state == .done { return t.state }
        let level = TrustLevel(clamping: min(cap, t.trust))
        if level.rawValue < t.trust { _ = hub.setTrust(id, level) }
        return await hub.submit(TaskDraft(id: t.id, sourceMemoryID: t.sourceMemoryID, text: t.title, agent: t.agent, trust: level.rawValue, dueAt: t.dueAt))
    }
    public func retireRunTask(runID: String, now: Date) async {
        await MainActor.run {
            let hub = box.hub, id = "hrun_" + runID
            for var a in (try? hub.vault.approvals(states: [.waiting])) ?? [] where a.taskID == id { a.state = .expired; a.decidedAt = now; try? hub.vault.upsert(a) }
            if var t = hub.task(id) { t.state = .done; t.deletedAt = now; try? hub.vault.upsert(t) }
            hub.reload()
        }
    }
}

/// Delivers a human decision from `CommandHub` (via `ApprovalDecisionObserver`) to the kernel's signal.
public struct ApprovalBridge: ApprovalDecisionObserver {
    let engine: any HarnessEngine
    public init(engine: any HarnessEngine) { self.engine = engine }
    public func approvalDecided(id: String, allow: Bool, scope: ApprovalRecord.Scope) async {
        await engine.deliverApproval(approvalID: id, allow: allow, scope: scope)
    }
}
