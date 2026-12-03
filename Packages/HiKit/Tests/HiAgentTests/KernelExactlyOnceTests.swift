import Foundation
import Testing
import HiAgentCore
import HiCore
@testable import HiAgent

/// Requirement 1 of the presence work: a call that already completed is never executed again after a crash, wherever the crash falls
/// (doc 17 s5). Two tools run one after the other (`a` completes first); the process dies at one phase of `b`; the new process must leave
/// `a` alone and treat `b` according to what the journal proves. The idempotency key is the same across attempts, so a replayed effect is an upsert.
@Suite struct ExactlyOnceTests {
    struct Case: CustomTestStringConvertible, Sendable {
        var point: CrashPoint; var occurrence: Int; var replayB: ReplayPolicy
        /// How often `b`'s effect ran in total, how many distinct keys, and whether the model was told the call was interrupted.
        var executionsB: Int; var distinctB: Int; var interruptedB: Bool
        var testDescription: String { "\(point.rawValue)#\(occurrence)/\(replayB.rawValue)" }
    }
    static let cases: [Case] = [
        // before the call: the assistant message with the call is stored, nothing of `b` has started
        Case(point: .afterAssistantCommit, occurrence: 2, replayB: .safe, executionsB: 1, distinctB: 1, interruptedB: false),
        Case(point: .afterAssistantCommit, occurrence: 2, replayB: .never, executionsB: 1, distinctB: 1, interruptedB: false),
        // before the call: the intent is committed, the effect has not run
        Case(point: .afterIntent, occurrence: 2, replayB: .safe, executionsB: 1, distinctB: 1, interruptedB: false),
        Case(point: .afterIntent, occurrence: 2, replayB: .never, executionsB: 0, distinctB: 0, interruptedB: true),
        // after the call, before the result is recorded: the one window the journal cannot see into
        Case(point: .afterEffectBeforeResult, occurrence: 2, replayB: .safe, executionsB: 2, distinctB: 1, interruptedB: false),
        Case(point: .afterEffectBeforeResult, occurrence: 2, replayB: .never, executionsB: 1, distinctB: 1, interruptedB: true),
        // after the result is recorded
        Case(point: .afterResultBeforeNextRequest, occurrence: 2, replayB: .safe, executionsB: 1, distinctB: 1, interruptedB: false),
        Case(point: .afterResultBeforeNextRequest, occurrence: 2, replayB: .never, executionsB: 1, distinctB: 1, interruptedB: false),
    ]

    static func responder() -> @Sendable (TranscriptContext) -> FauxStep {
        { ctx in
            let results = ctx.messages.filter { if case .toolResult = $0 { true } else { false } }.count
            switch results {
            case 0: return .toolCall("a", ["text": "first"], id: "cA")
            case 1: return .toolCall("b", ["text": "second"], id: "cB")
            default: return .text("both done")
            }
        }
    }

    /// Dies at the `n`-th time `point` is reached in this process.
    static func dieAt(_ point: CrashPoint, occurrence n: Int, rig: Rig) -> CrashHook {
        let hits = Box(0)
        return { [unowned rig] p in
            if p == point, hits.with({ $0 += 1; return $0 }) == n { rig.db.db.kill(); throw CrashSignal() }
        }
    }

    @Test(arguments: ExactlyOnceTests.cases)
    func aCompletedCallIsNeverRunAgain(_ c: Case) async throws {
        let logA = EffectLog(), logB = EffectLog()
        let rig = try Rig(tools: [.effect("a", replay: .safe, log: logA), .effect("b", replay: c.replayB, log: logB)], responder: Self.responder())
        rig.crash = Self.dieAt(c.point, occurrence: c.occurrence, rig: rig); try rig.build()
        let id = try await rig.submit("do a then b")
        _ = await rig.kernel.wake(.launch, deadline: .none)                      // dies inside b's step
        #expect(rig.db.db.isClosed, "the crash point \(c.point) was reached")
        #expect(logA.executions == 1)
        let doneBefore = (try? rig.kernel.journal.settledCalls(run: id.raw)) ?? 0     // the connection is dead: 0
        try rig.reopen()                                                         // new process
        await rig.kernel.recover()
        let progressBefore = try #require(await rig.kernel.status(of: id)).progress.done
        _ = await rig.kernel.wake(.launch, deadline: .none)
        #expect(rig.run().state == .done, "state \(rig.run().state) \(String(describing: rig.run().outcome))")
        #expect(logA.executions == 1 && logA.distinct == 1, "a had completed: executed \(logA.executions) times")
        #expect(logB.executions == c.executionsB, "b executions")
        #expect(logB.distinct == c.distinctB, "b distinct idempotency keys")
        let r = resultText(rig.messages(), tool: "b")
        #expect((r?.isError ?? false) == c.interruptedB)
        if c.interruptedB { #expect(r?.text == Recovery.interruptedText("b")) }
        #expect(resultText(rig.messages(), tool: "a")?.text == "done:first", "a's recorded result is untouched")
        #expect(rig.assertTranscriptSound().isEmpty, "\(rig.assertTranscriptSound())")
        let rows = try rig.kernel.journal.toolCalls(run: rig.run().id)
        #expect(rows.filter { $0.phase == .settled }.count == 2); #expect(Set(rows.map(\.idemKey)).count == 2, "one stable key per call")
        let end = try #require(await rig.kernel.status(of: id))
        #expect(end.presence == .completed); #expect(end.progress.done >= progressBefore); #expect(end.progress.done >= doneBefore)
    }

    @Test func twoCrashesInARowStillRunAOnce() async throws {
        let logA = EffectLog(), logB = EffectLog()
        let rig = try Rig(tools: [.effect("a", replay: .safe, log: logA), .effect("b", replay: .safe, log: logB)], responder: Self.responder())
        rig.crash = Self.dieAt(.afterEffectBeforeResult, occurrence: 2, rig: rig); try rig.build()
        _ = try await rig.submit("do a then b")
        _ = await rig.kernel.wake(.launch, deadline: .none)
        for _ in 0..<2 {
            // the replay of b dies at the same place (its first time in the new process is `b` itself: a is skipped)
            try rig.reopen(crash: Self.dieAt(.afterEffectBeforeResult, occurrence: 1, rig: rig))
            await rig.kernel.recover()
            _ = await rig.kernel.wake(.launch, deadline: .none)
        }
        try rig.reopen()
        await rig.kernel.recover()
        _ = await rig.kernel.wake(.launch, deadline: .none)
        #expect(rig.run().state == .done)
        #expect(logA.executions == 1, "a ran once in total")
        #expect(logB.distinct == 1, "every replay of b used the same key"); #expect(logB.executions >= 2)
        #expect(rig.assertTranscriptSound().isEmpty)
    }

    @Test func aCrashBetweenTwoCallsOfOneMessageKeepsTheFirstAndRunsTheSecondOnce() async throws {
        let logA = EffectLog(), logB = EffectLog()
        let rig = try Rig(tools: [.effect("a", replay: .never, log: logA), .effect("b", replay: .never, log: logB)], responder: { ctx in
            let results = ctx.messages.filter { if case .toolResult = $0 { true } else { false } }.count
            return results == 0 ? .reply([.toolCall(name: "a", args: ["text": "1"], id: "cA"), .toolCall(name: "b", args: ["text": "2"], id: "cB")]) : .text("ok")
        })
        rig.crash = Self.dieAt(.afterResultBeforeNextRequest, occurrence: 1, rig: rig); try rig.build()      // after a's result, before b
        _ = try await rig.submit()
        _ = await rig.kernel.wake(.launch, deadline: .none)
        #expect(logA.executions == 1); #expect(logB.executions == 0)
        try rig.reopen()
        await rig.kernel.recover()
        _ = await rig.kernel.wake(.launch, deadline: .none)
        #expect(rig.run().state == .done)
        #expect(logA.executions == 1, "even a `never` tool is not run again once it has a result")
        #expect(logB.executions == 1)
        #expect(resultText(rig.messages(), tool: "b")?.isError == false)
        #expect(rig.assertTranscriptSound().isEmpty, "\(rig.assertTranscriptSound())")
    }

    @Test func goingOfflineParksOnTheCheckpointAndNothingIsRedone() async throws {
        let logA = EffectLog(), logB = EffectLog(), online = Box(true)
        let rig = try Rig(tools: [.effect("a", replay: .never, log: logA), .effect("b", replay: .never, log: logB)], responder: { ctx in
            let results = ctx.messages.filter { if case .toolResult = $0 { true } else { false } }.count
            if results == 1, !online.value { return .error("offline") }
            switch results {
            case 0: return .toolCall("a", ["text": "x"], id: "cA")
            case 1: return .toolCall("b", ["text": "y"], id: "cB")
            default: return .text("finished")
            }
        })
        let id = try await rig.submit()
        online.value = true
        // go offline right after a's result is recorded
        let go = Box(false)
        rig.tools = [TestTool(name: "a", replay: .never) { c in logA.record(c.idempotencyKey, "a"); go.value = true; online.value = false; return .result(AgentToolResult(text: "done:x")) }, .effect("b", replay: .never, log: logB)]
        try rig.build()
        let rep = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(go.value); #expect(rep.stillParked == 1); #expect(rig.run().state == .parked)
        let waiting = try #require(await rig.kernel.status(of: id))
        #expect(waiting.presence == .waiting); #expect(waiting.progress.done >= 2)
        try rig.reopen()                                                         // the app is killed while the phone is offline
        await rig.kernel.recover()
        #expect(rig.run().state == .parked); #expect(rig.run().restarts == 0, "a parked run is not an unclean restart")
        online.value = true
        rig.clock.advance(61)
        let back = await rig.kernel.wake(.launch, deadline: .none)
        #expect(back.finishedRuns == 1)
        #expect(logA.executions == 1, "a is not run again when the network comes back"); #expect(logB.executions == 1)
        #expect(await rig.kernel.outcome(for: "r1") == .done(text: "finished"))
        #expect(rig.assertTranscriptSound().isEmpty, "\(rig.assertTranscriptSound())")
    }
}
