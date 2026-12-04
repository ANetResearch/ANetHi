import Foundation
import HiAgentCore
import HiCore

/// Owner control of a run: pause, resume, redirect, inject (doc 17 s4). Stop is `abort(_:)`.
/// Every call is journaled before it returns `.applied`, so a kill right after it changes nothing:
/// - pause/resume write `h_control` (a relaunch finds the run still paused / still runnable);
/// - steer/follow-up write `h_queue`, and delivery appends the transcript entry and marks the row in ONE transaction (`HarnessQueue`).
extension HarnessKernel {
    static let maxMessageLength = 8_000

    public func pause(_ run: HarnessRunID) async -> ControlResult {
        guard let r = try? journal.run(id: run.raw) else { return .notFound }
        if r.state == .done || r.state == .failed { return .ended }
        guard let changed = try? journal.setPaused(run: r.id, true) else { return .notFound }
        if !changed { return .duplicate }
        setPausedMirror(r.id, true)
        // A model request in flight is cancelled and discarded (it commits nothing; resume repeats it). A tool call in flight is NOT cancelled:
        // it finishes and commits its result, and the drive stops before the next call or request (the safe point). Exception: the
        // interruptible tools (`config.interruptibleTools`, the web tools) notice the flag within 150 ms, cancel, commit nothing, and are
        // repeated on resume (`DurableTool.pausedNow`).
        if let a = activeRun(r.id), let f = a.flags, liveRun(r.id)?.inRequest == true {
            f.pauseAbort = true
            await a.agent?.abort()
        }
        publishStatus(r.id)
        return .applied
    }

    public func resume(_ run: HarnessRunID) async -> ControlResult {
        guard let r = try? journal.run(id: run.raw) else { return .notFound }
        if r.state == .done || r.state == .failed { return .ended }
        guard let changed = try? journal.setPaused(run: r.id, false) else { return .notFound }
        if !changed { return .duplicate }
        setPausedMirror(r.id, false)
        publishStatus(r.id)
        if autoStart { startAuto(reason: .notification) }
        return .applied
    }

    public func steer(_ run: HarnessRunID, text: String, requestID: String) async -> ControlResult {
        await enqueueOwnerMessage(.steer, run, text, requestID)
    }

    public func followUp(_ run: HarnessRunID, text: String, requestID: String) async -> ControlResult {
        await enqueueOwnerMessage(.followUp, run, text, requestID)
    }

    private func enqueueOwnerMessage(_ kind: HarnessQueue.Kind, _ run: HarnessRunID, _ text: String, _ requestID: String) async -> ControlResult {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= Self.maxMessageLength, !requestID.isEmpty else { return .invalid }
        guard let r = try? journal.run(id: run.raw) else { return .notFound }
        if r.state == .done || r.state == .failed { return .ended }
        let tag = kind == .steer ? "[The owner changed your instructions. Follow this from now on.]\n\n" : "[Follow-up from the owner, after your current task.]\n\n"
        let msg = AgentMessage.llm(.user(UserMessage(text: tag + t, timestamp: clock())))
        let q = HarnessQueue(store: store, session: SessionHandle(id: r.sessionID), kind: kind)
        guard let inserted = try? q.enqueue(msg, requestID: requestID) else { return .notFound }
        if !inserted { return .duplicate }
        publishStatus(r.id)
        // Nobody is driving a runnable run: do not wait for the next wake to let the owner's words be heard.
        if autoStart, r.state == .running, !isActive(r.id), !isPaused(r.id) { startAuto(reason: .foreground) }
        return .applied
    }
}

extension HarnessKernel: HarnessConnectivity {
    public func connectivityRestored() async -> Int {
        var brought: [String] = []
        for run in (try? journal.runs(states: [.parked])) ?? [] where !isPaused(run.id) {
            let rows = (try? journal.toolCalls(run: run.id)) ?? []
            guard rows.contains(where: { $0.toolCallID == "retry" && $0.phase == .parked }) else { continue }
            let now = clock().timeIntervalSince1970
            var ok = true
            do {
                try database.db.transaction { () throws -> Void in
                    try journal.setToolPhase(run: run.id, id: "retry", name: "provider", .parked,
                                             checkpoint: ["keys": [], "until": .double(now), "sleep": true, "cp": .null])
                    try database.db.run("UPDATE h_wake SET at=? WHERE run_id=? AND reason='retry' AND fired_at IS NULL", [.double(now), .text(run.id)])
                }
            } catch { ok = false }
            if ok { brought.append(run.id) }
        }
        for id in brought { publishStatus(id) }
        return brought.count
    }
}
