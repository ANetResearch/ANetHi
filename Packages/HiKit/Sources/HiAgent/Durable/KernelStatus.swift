import Foundation
import HiAgentCore
import HiCore

/// What only this process knows about a run it is driving. Lost on a kill, and rebuilt by the next drive; nothing recovers from it.
struct LiveRun {
    var inRequest = false
    var tool: String?
    /// Calls of the last assistant message that have no result yet.
    var remaining = 0
    /// The tool call the model is writing in the request in flight (`toolcallStart`), nil otherwise.
    var composing: String?
}

/// Per-run presence, progress and the status stream (doc 17 s6). Everything durable (state, pause flag, settled calls, turns, parks, queued
/// messages) comes from the journal, so a relaunch reports the same status; only "a request is in flight" and "which tool runs" are live.
extension HarnessKernel {
    static let pausedMarker = "Paused by the owner"

    func withLive<T>(_ id: String, _ body: (inout LiveRun) -> T) -> T {
        lock.withLock { var l = live[id] ?? LiveRun(); let r = body(&l); live[id] = l; return r }
    }
    func clearLive(_ id: String) { lock.withLock { live[id] = nil } }
    func liveRun(_ id: String) -> LiveRun? { lock.withLock { live[id] } }

    // MARK: derivation

    func parkedStep(_ run: RunRecord) -> RunStep {
        if case .needsInput? = run.outcome { return .question }
        for row in ((try? journal.toolCalls(run: run.id)) ?? []) where row.phase == .parked {
            guard let p = Self.parkInfo(row) else { continue }
            if let k = p.keys.first(where: { $0.hasPrefix("approval:") }) { return .approval(id: String(k.dropFirst("approval:".count))) }
            if p.keys.contains(where: { $0.hasPrefix("ask:") }) { return .question }
            if p.keys.contains(where: { $0.hasPrefix("task:") }) { return .delegate(name: row.name) }
            return .sleeping(until: p.until)
        }
        return .sleeping(until: nil)
    }

    /// Raw derivation, before `since` and the monotonic `planned` are applied.
    func computeStatus(_ id: String) -> RunStatus? {
        guard let run = try? journal.run(id: id) else { return nil }
        let l = liveRun(id)
        let active = isActive(id), pausedNow = isPaused(id)
        let calls = (try? journal.toolCalls(run: id)) ?? []
        let step: RunStep
        switch run.state {
        case .done: step = .finished(.done)
        case .failed:
            if case .failed(let r)? = run.outcome, r != "aborted" { step = .finished(.failed(reason: r)) }
            else if case .failed? = run.outcome { step = .finished(.stopped) }
            else { step = .finished(.failed(reason: "error")) }
        case .parked, .running:
            if pausedNow { step = .paused }
            else if run.state == .parked { step = parkedStep(run) }
            else if let t = l?.tool { step = config.delegatingTools.contains(t) ? .delegate(name: t) : .tool(name: t) }
            else if active, l?.composing == "capture_note", calls.contains(where: { config.interruptibleTools.contains($0.name) }) {
                step = .tool(name: RunStepNames.writingReport)          // "Writing the report": after web research, the note is the report
            }
            else if active { step = .model }
            else { step = .queued }
        }
        let settled = calls.filter { $0.phase == .settled && $0.toolCallID != "retry" }.count
        let done = settled + ((try? journal.turns(run: id)) ?? 0)
        let remaining = l?.remaining ?? calls.filter { $0.phase != .settled && $0.toolCallID != "retry" }.count
        let finished = step.isFinished
        let progress = RunProgress(done: done, planned: finished ? done : done + remaining + 1)
        let stopping = pausedNow && active && ((l?.inRequest ?? false) || l?.tool != nil)
        let queued = HarnessQueue.undelivered(database.db, session: run.sessionID)
        return RunStatus(run: HarnessRunID(raw: id), requestID: run.requestID, origin: run.origin, presence: step.presence, step: step, progress: progress,
                         goal: run.goal, stopping: stopping, queuedMessages: queued, since: run.updatedAt)
    }

    /// Applies `since` (kept while the presence does not change) and a non-decreasing estimate to a fresh derivation. Call with `lock` NOT held.
    func normalized(_ s0: RunStatus) -> RunStatus {
        var s = s0
        let prev = lock.withLock { lastStatus[s0.run.raw] }
        if let prev {
            s.since = prev.presence == s.presence ? prev.since : clock()
            if !s.isFinished && !prev.isFinished { s.progress = RunProgress(done: s.progress.done, planned: max(prev.progress.planned, s.progress.planned)) }
        }
        return s
    }

    func publishStatus(_ id: String) {
        guard let raw = computeStatus(id) else { return }
        let s = normalized(raw)
        let targets: [AsyncStream<RunStatus>.Continuation] = lock.withLock {
            if lastStatus[id] == s { return [] }
            lastStatus[id] = s
            if lastStatus.count > 256 { for (k, v) in lastStatus where v.isFinished && k != id { lastStatus[k] = nil } }   // a status of a finished run is only needed for `since`
            return subscribers.values.filter { $0.run == nil || $0.run == id }.map(\.cont)
        }
        for c in targets { c.yield(s) }
    }

    // MARK: HarnessControl (status)

    public func status(of run: HarnessRunID) async -> RunStatus? { computeStatus(run.raw).map(normalized) }

    public func activeStatuses() async -> [RunStatus] { activeStatusesSync() }

    func activeStatusesSync() -> [RunStatus] {
        ((try? journal.runs(states: [.running, .parked])) ?? []).compactMap { computeStatus($0.id).map(normalized) }
    }

    public func statusUpdates(for run: HarnessRunID?) -> AsyncStream<RunStatus> {
        let (stream, cont) = AsyncStream<RunStatus>.makeStream(bufferingPolicy: .bufferingNewest(32))
        let key = UUID()
        lock.withLock { subscribers[key] = (run?.raw, cont) }
        cont.onTermination = { [weak self] _ in self?.lock.withLock { self?.subscribers[key] = nil } }
        if let run { if let s = computeStatus(run.raw).map(normalized) { cont.yield(s) } }
        else { for s in activeStatusesSync() { cont.yield(s) } }
        return stream
    }

    /// `HarnessEvent.progress` for the continued-task progress bar: the same numbers as `RunStatus.progress`.
    func emitProgress(_ id: String) {
        guard let s = computeStatus(id).map(normalized) else { return }
        emit(.progress(HarnessRunID(raw: id), done: s.progress.done, planned: s.progress.planned))
    }
}

extension HarnessKernel {
    /// Memory ids of the notes this run saved with `capture_note` (settled calls, oldest first). The ids are derived the way the tool derives
    /// them (`mem_` + the call's idempotency key), so this survives a relaunch. A research run's last one is its report (round 5: the Stage's Open).
    public func savedNotes(run: HarnessRunID) -> [String] {
        guard let r = try? journal.run(id: run.raw) else { return [] }
        let rows = ((try? journal.toolCalls(run: run.raw)) ?? []).filter { $0.name == "capture_note" && $0.phase == .settled }
        // A rewrite (`replace_id`, doc ux-v4/34) saved into the note it names.
        return rows.map { row in
            if let id = row.args["replace_id"]?.stringValue, !id.isEmpty { return id }
            return "mem_" + HiToolSet.suffix(Journal.idempotencyKey(session: r.sessionID, toolCallID: row.toolCallID))
        }
    }
}
