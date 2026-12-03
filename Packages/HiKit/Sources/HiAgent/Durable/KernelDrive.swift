import Foundation
import HiAgentCore
import HiCore

/// Mutable facts about one drive of one run (what the journal listener saw).
final class DriveFlags: @unchecked Sendable {
    private let lock = NSLock()
    private var _dead = false, _quiesced = false, _deadlineStop = false, _turnLimit = false, _pauseAbort = false
    private var _transient: String?
    private var _turns = 0
    var dead: Bool { get { lock.withLock { _dead } } set { lock.withLock { _dead = newValue } } }
    var quiesced: Bool { get { lock.withLock { _quiesced } } set { lock.withLock { _quiesced = newValue } } }
    var deadlineStop: Bool { get { lock.withLock { _deadlineStop } } set { lock.withLock { _deadlineStop = newValue } } }
    /// The owner paused while a model request was in flight and the kernel cancelled it: every error result after this is the cancellation, not a failure.
    var pauseAbort: Bool { get { lock.withLock { _pauseAbort } } set { lock.withLock { _pauseAbort = newValue } } }
    var turnLimit: Bool { get { lock.withLock { _turnLimit } } set { lock.withLock { _turnLimit = newValue } } }
    var transient: String? { get { lock.withLock { _transient } } set { lock.withLock { _transient = newValue } } }
    var turns: Int { get { lock.withLock { _turns } } set { lock.withLock { _turns = newValue } } }
}

struct DriveResult { var turns = 0; var finished = false; var parked = false; var stopped = false }

extension HarnessKernel {
    // MARK: recover

    func recoverLocked() async {
        guard let running = try? journal.runs(states: [.running]) else { return }
        for run in running where !isActive(run.id) {
            if run.quiesced { continue }                       // stopped cleanly: no request was in flight
            let restarts = run.restarts + 1
            if restarts >= config.restartLimit { await failRun(run, reason: "restart_limit"); continue }
            try? journal.update(run: run.id, restarts: restarts, quiesced: true)
        }
    }

    /// Ends a run as failed with an assistant error message the UI can show (`errorMessage` is the reason code).
    func failRun(_ run: RunRecord, reason: String, message: String? = nil) async {
        let session = SessionHandle(id: run.sessionID)
        _ = try? store.append(.message(.llm(.assistant(AssistantMessage(content: [.text(TextContent("")), ], provider: config.model.provider, model: config.model.id,
                                                                          stopReason: .error, errorMessage: reason, timestamp: clock())))), to: session)
        await closeRun(run, outcome: .failed(reason: reason), state: .failed)
    }

    func closeRun(_ run: RunRecord, outcome: HarnessOutcome, state: RunState) async {
        try? journal.update(run: run.id, state: state, phase: .idle, quiesced: true, outcome: .some(outcome))
        if isPaused(run.id) { _ = try? journal.setPaused(run: run.id, false); setPausedMirror(run.id, false) }
        try? wakes.cancel(runID: run.id)
        let keys = ((try? journal.toolCalls(run: run.id)) ?? []).compactMap { Self.parkInfo($0, anyPhase: true)?.keys }.flatMap { $0 }
        try? signals.close(keys: keys)
        emit(.runEnded(HarnessRunID(raw: run.id), requestID: run.requestID, outcome))
        publishStatus(run.id)
        await services.runEnded(context(of: run), outcome)
    }

    func context(of run: RunRecord) -> RunContext {
        RunContext(runID: run.id, sessionID: run.sessionID, requestID: run.requestID, origin: run.origin, trustCap: run.trustCap, tainted: run.tainted, goal: run.goal)
    }

    // MARK: parks

    struct ParkInfo { var keys: [String]; var until: Date?; var sleep: Bool; var cp: JSONValue? }

    static func parkInfo(_ row: ToolCallRecord, anyPhase: Bool = false) -> ParkInfo? {
        guard anyPhase || row.phase == .parked, let c = row.checkpoint, case .object(let o) = c else { return nil }
        return ParkInfo(keys: (o["keys"]?.arrayValue ?? []).compactMap(\.stringValue), until: o["until"]?.doubleValue.map { Date(timeIntervalSince1970: $0) },
                        sleep: o["sleep"]?.boolValue ?? false, cp: o["cp"].flatMap { $0.isNull ? nil : $0 })
    }

    /// Ready when a signal was delivered, the deadline passed, or the sleep is due. Unknown or still pending: not ready.
    func parkWake(_ row: ToolCallRecord) -> WakeInfo? {
        guard let p = Self.parkInfo(row) else { return nil }
        let now = clock()
        for k in p.keys {
            switch try? signals.read(key: k) {
            case .value(let v)?: return WakeInfo(.signal(key: k, value: v))
            case .expired?: return WakeInfo(.expired)
            default: break
            }
        }
        if let u = p.until, u <= now { return WakeInfo(p.sleep ? .due : .expired) }
        return nil
    }

    func commitPark(run: RunRecord, ctx: RunContext, toolCallID: String, toolName: String, park: Park) async throws {
        var keys: [String] = [], until: Date?, cp: JSONValue?, sleep = false
        switch park {
        case .signal(let k, let u, let c): keys = k; until = u; cp = c
        case .sleep(let u, let c): sleep = true; until = u; cp = c
        }
        let stored: JSONValue = ["keys": .array(keys.map { .string($0) }), "until": until.map { .double($0.timeIntervalSince1970) } ?? .null, "sleep": .bool(sleep), "cp": cp ?? .null]
        try database.db.transaction {
            for k in keys { try signals.register(key: k, kind: String(k.prefix { $0 != ":" }), expiresAt: until) }
            try journal.setToolPhase(run: run.id, id: toolCallID, name: toolName, .parked, checkpoint: stored)
            if let until { try wakes.schedule(id: "park_\(run.id)_\(toolCallID)", runID: run.id, at: until, reason: sleep ? "sleep" : "deadline") }
            try journal.update(run: run.id, state: .parked, phase: .tools, quiesced: true)
        }
        try await crashHook?(.duringPark)
        publishStatus(run.id)
        if let k = keys.first(where: { $0.hasPrefix("approval:") }) {
            emit(.parked(HarnessRunID(raw: run.id), approvalID: String(k.dropFirst("approval:".count))))
        } else if let k = keys.first(where: { $0.hasPrefix("ask:") }), case .object(let o)? = cp, let q = o["question"]?.stringValue {
            _ = k
            try? journal.update(run: run.id, outcome: .some(.needsInput(question: q)))
            emit(.runEnded(HarnessRunID(raw: run.id), requestID: run.requestID, .needsInput(question: q)))
        }
    }

    // MARK: wake

    func shortOnTime(_ reason: WakeReason, _ d: Deadline) -> Bool {
        if d.at == .distantFuture { return false }
        switch reason {
        case .refresh, .intent, .notification, .processing: return d.remaining < HarnessSchedule.minProviderTimeInRefresh
        default: return d.remaining <= 0
        }
    }

    func runnableRuns() -> [RunRecord] {
        var out: [RunRecord] = []
        for r in (try? journal.runs(states: [.running, .parked])) ?? [] where !isActive(r.id) && !isPaused(r.id) {
            if r.state == .running { out.append(r); continue }
            let rows = (try? journal.toolCalls(run: r.id)) ?? []
            if rows.contains(where: { $0.phase == .parked && parkWake($0) != nil }) { out.append(r) }
        }
        return out
    }

    func wakeLocked(_ reason: WakeReason, _ deadline: Deadline) async -> WakeReport {
        await recoverLocked()
        var report = WakeReport()
        await fireOwnerlessWakes()
        var driven = Set<String>()
        for run in runnableRuns() {
            if isQuiescing() { break }
            if shortOnTime(reason, deadline) { report.stoppedByDeadline = true; break }
            driven.insert(run.id)
            let r = await drive(run, reason: reason, deadline: deadline)
            report.ranTurns += r.turns
            if r.finished { report.finishedRuns += 1 }
            if r.stopped { report.stoppedByDeadline = report.stoppedByDeadline || r.stopped }
        }
        settleWakeRows(driven: driven)                       // before `nextWake`: a row this wake just served must not be reported as still pending
        report.stillParked = ((try? journal.runs(states: [.parked]))?.count) ?? 0
        report.nextWake = wakes.next
        return report
    }

    /// `schedule_wake` rows have no run: when due they start one with origin `.wake`. The run is unattended and may be steered by content a peer
    /// supplied, so it is capped at "ask every step" and treated as tainted: it can look, and anything with a side effect asks the owner (spec 10.4).
    /// Idempotent by request id; the row is marked fired only after the run exists.
    func fireOwnerlessWakes() async {
        for w in (try? wakes.due()) ?? [] where w.runID == nil {
            if isQuiescing() { return }
            let input = HarnessInput(requestID: "wake:" + w.id, origin: .wake, text: "Scheduled wake: " + w.reason, trustCap: TrustLevel.askEveryStep.rawValue, tainted: true)
            if (try? await submit(input)) != nil { try? wakes.markFired(w.id) }
        }
    }

    /// Due rows that belong to a run: fired once that run has been driven (its park or retry resolved) or is gone. Rows of a run the deadline
    /// kept from running stay pending, so `nextWake` still points at them.
    func settleWakeRows(driven: Set<String>) {
        for w in (try? wakes.due()) ?? [] {
            guard let rid = w.runID else { continue }
            let state = (try? journal.run(id: rid))?.state
            // A paused run is not driven; its wake row is only an alarm (a park's own deadline is read from the signal, so resume still sees it).
            if driven.contains(rid) || (state != .running && state != .parked) || isPaused(rid) { try? wakes.markFired(w.id) }
        }
    }

    func abortIdle(_ run: RunRecord) async {
        let session = SessionHandle(id: run.sessionID)
        if let ctxMsgs = try? store.buildContext(session).messages, case .assistant(let a)? = ctxMsgs.last(where: { if case .llm(.assistant) = $0 { true } else { false } })?.assistantLLM {
            let have = Set(ctxMsgs.compactMap { $0.toolResult?.toolCallId })
            for c in a.toolCalls where !have.contains(c.id) {
                _ = try? store.append(.message(.llm(.toolResult(ToolResultMessage(toolCallId: c.id, toolName: c.name, content: [.text("Tool \(c.name) was aborted")], isError: true, timestamp: clock())))), to: session) { db, e in
                    try Journal.settle(db, run: run.id, toolCallID: c.id, name: c.name, resultEntryID: e.id)
                }
            }
        }
        await closeRun(run, outcome: .failed(reason: "aborted"), state: .failed)
    }
}

extension AgentMessage {
    var assistantLLM: Message? { if case .llm(let m) = self, case .assistant = m { m } else { nil } }
}
