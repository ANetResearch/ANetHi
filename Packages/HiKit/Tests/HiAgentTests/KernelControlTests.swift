import Foundation
import Testing
import HiAgentCore
import HiCore
@testable import HiAgent

/// Collects a status stream (doc 17 s6).
final class StatusCollector: @unchecked Sendable {
    private let box = Box<[RunStatus]>([])
    private var task: Task<Void, Never>?
    init(_ stream: AsyncStream<RunStatus>) { task = Task { [box] in for await s in stream { box.with { $0.append(s) } } } }
    var all: [RunStatus] { box.value }
    /// Presence changes only, consecutive repeats removed.
    var presences: [PresenceState] { all.map(\.presence).reduce(into: []) { if $0.last != $1 { $0.append($1) } } }
    func stop() { task?.cancel() }
}

func eventually(_ timeout: TimeInterval = 5, _ cond: () -> Bool) async throws {
    let end = Date().addingTimeInterval(timeout)
    while !cond() { if Date() > end { Issue.record("timed out"); return }; try await Task.sleep(for: .milliseconds(5)) }
}

/// Answers `calls` tool calls (named `tool`, one per turn), then text. Stateless: the count comes from the transcript.
func repeatingResponder(tool: String, calls: Int, final: String = "all done") -> @Sendable (TranscriptContext) -> FauxStep {
    { ctx in
        let results = ctx.messages.filter { if case .toolResult = $0 { true } else { false } }.count
        // explicit ids: a restarted FauxProvider would otherwise number its calls from 1 again and collide with the stored ones
        return results >= calls ? .text(final) : .toolCall(tool, ["text": .string("step\(results + 1)")], id: "c\(results + 1)")
    }
}

@Suite struct PauseResumeTests {
    @Test func pauseStopsAfterTheCallInFlightAndSurvivesRelaunch() async throws {
        let log = EffectLog(), release = Box(false), started = Box(0)
        let slow = TestTool(name: "fx", replay: .safe) { c in
            log.record(c.idempotencyKey, "fx"); started.with { $0 += 1 }
            if started.value == 1 { while !release.value { try? await Task.sleep(for: .milliseconds(5)) } }
            return .result(AgentToolResult(text: "done"))
        }
        let rig = try Rig(tools: [slow], responder: repeatingResponder(tool: "fx", calls: 3))
        let id = try await rig.submit()
        let stream = StatusCollector(rig.kernel.statusUpdates(for: id))
        let driver = Task { await rig.kernel.wake(.foreground, deadline: .none) }
        try await eventually { started.value == 1 }
        #expect(await rig.kernel.pause(id) == .applied)
        #expect(await rig.kernel.pause(id) == .duplicate)
        let mid = try #require(await rig.kernel.status(of: id))
        #expect(mid.presence == .paused); #expect(mid.stopping, "the call is still finishing"); #expect(mid.step == .paused)
        release.value = true
        _ = await driver.value
        #expect(log.executions == 1, "the second call never started")
        #expect(rig.provider.requests.count == 1, "no request after the pause")
        let requestsBeforeKill = rig.provider.requests.count
        #expect(resultText(rig.messages(), tool: "fx")?.text == "done", "the call in flight finished and committed")
        #expect(rig.run().state == .running); #expect(rig.run().quiesced)
        let stopped = try #require(await rig.kernel.status(of: id))
        #expect(stopped.presence == .paused); #expect(!stopped.stopping)

        // the process dies; the owner's pause is still there
        try rig.reopen()
        await rig.kernel.recover()
        #expect(await rig.kernel.status(of: id)?.presence == .paused)
        let idle = await rig.kernel.wake(.launch, deadline: .none)
        #expect(idle.ranTurns == 0); #expect(log.executions == 1, "a paused run is not driven by any wake")
        #expect(requestsBeforeKill == 1); #expect(rig.provider.requests.isEmpty, "the new process made no request")

        #expect(await rig.kernel.resume(id) == .applied)
        #expect(await rig.kernel.resume(id) == .duplicate)
        let rep = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(rep.finishedRuns == 1)
        #expect(log.executions == 3); #expect(log.distinct == 3)
        #expect(rig.run().state == .done)
        #expect(rig.assertTranscriptSound().isEmpty, "\(rig.assertTranscriptSound())")
        let end = try #require(await rig.kernel.status(of: id))
        #expect(end.presence == .completed); #expect(end.progress.done == end.progress.planned)
        stream.stop()
    }

    @Test func pauseBeforeAnyWakeMakesNoRequest() async throws {
        let rig = try Rig(tools: [], responder: { _ in .text("hi") })
        let id = try await rig.submit()
        #expect(await rig.kernel.pause(id) == .applied)
        let rep = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(rep.ranTurns == 0); #expect(rig.provider.requests.isEmpty)
        #expect(await rig.kernel.status(of: id)?.presence == .paused)
        #expect(await rig.kernel.resume(id) == .applied)
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(rig.run().state == .done)
        #expect(await rig.kernel.outcome(for: "r1") == .done(text: "hi"))
    }

    @Test func pauseCancelsARequestInFlightAndResumeRepeatsIt() async throws {
        let entered = Box(0), release = Box(false)
        let rig = try Rig(tools: [], responder: { _ in
            let n = entered.with { $0 += 1; return $0 }
            if n == 1 { while !release.value && !Task.isCancelled { usleep(2000) }; if Task.isCancelled { return .abort } }
            return .text("answer")
        })
        let id = try await rig.submit()
        let driver = Task { await rig.kernel.wake(.foreground, deadline: .none) }
        try await eventually { entered.value == 1 }
        #expect(await rig.kernel.pause(id) == .applied)
        _ = await driver.value
        #expect(rig.messages().compactMap(\.assistant).isEmpty, "the cancelled attempt is not committed")
        #expect(rig.run().state == .running)
        #expect(await rig.kernel.status(of: id)?.presence == .paused)
        #expect(await rig.kernel.resume(id) == .applied)
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(await rig.kernel.outcome(for: "r1") == .done(text: "answer"))
        #expect(entered.value == 2, "the request was repeated once")
        #expect(rig.assertTranscriptSound().isEmpty)
    }

    @Test func pauseBetweenTwoCallsOfOneMessageRunsNeitherTheRest() async throws {
        let log = EffectLog(), pauseNow = Box<(@Sendable () async -> Void)?>(nil)
        let first = TestTool(name: "a", replay: .safe) { c in log.record(c.idempotencyKey, "a"); await pauseNow.value?(); return .result(AgentToolResult(text: "a ok")) }
        let second = TestTool.effect("b", replay: .safe, log: log)
        let rig = try Rig(tools: [first, second], responder: { ctx in
            let results = ctx.messages.filter { if case .toolResult = $0 { true } else { false } }.count
            return results == 0 ? .reply([.toolCall(name: "a", args: [:]), .toolCall(name: "b", args: [:])]) : .text("done")
        })
        let id = try await rig.submit()
        pauseNow.value = { _ = await rig.kernel.pause(id) }
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(log.order == ["a"], "b was not started")
        #expect(rig.messages().compactMap(\.toolResult).map(\.toolName) == ["a"], "no error result was invented for b")
        #expect(rig.run().state == .running)
        pauseNow.value = nil
        #expect(await rig.kernel.resume(id) == .applied)
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(log.order == ["a", "b"]); #expect(rig.run().state == .done)
        #expect(rig.assertTranscriptSound().isEmpty, "\(rig.assertTranscriptSound())")
    }

    @Test func aParkedRunStaysPausedEvenWhenTheApprovalArrives() async throws {
        let log = EffectLog(), gates = Box(0)
        let rig = try Rig(tools: [.effect("fx", replay: .safe, log: log)], responder: standardResponder(tool: "fx"))
        rig.gate = ParkTests.parkingGate(approval: "a1", counter: gates); try rig.build()
        let id = try await rig.submit()
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        let s0 = try #require(await rig.kernel.status(of: id))
        #expect(s0.presence == .needsAttention); #expect(s0.step == .approval(id: "a1"))
        #expect(await rig.kernel.pause(id) == .applied)
        #expect(await rig.kernel.status(of: id)?.presence == .paused, "the owner paused it on purpose: paused wins over the pending approval")
        await rig.kernel.deliverApproval(approvalID: "a1", allow: true, scope: .once)
        let rep = await rig.kernel.wake(.notification, deadline: .none)
        #expect(rep.ranTurns == 0); #expect(log.executions == 0)
        #expect(await rig.kernel.resume(id) == .applied)
        let rep2 = await rig.kernel.wake(.notification, deadline: .none)
        #expect(rep2.finishedRuns == 1); #expect(log.executions == 1)
    }

    @Test func stopWhilePausingEndsTheRunAndKeepsTheFinishedCall() async throws {
        let log = EffectLog(), release = Box(false), started = Box(0)
        let slow = TestTool(name: "fx", replay: .safe) { c in
            log.record(c.idempotencyKey, "fx"); started.with { $0 += 1 }
            while !release.value { try? await Task.sleep(for: .milliseconds(5)) }
            return .result(AgentToolResult(text: "done"))
        }
        let rig = try Rig(tools: [slow], responder: repeatingResponder(tool: "fx", calls: 3))
        let id = try await rig.submit()
        let driver = Task { await rig.kernel.wake(.foreground, deadline: .none) }
        try await eventually { started.value == 1 }
        #expect(await rig.kernel.pause(id) == .applied)
        let stopper = Task { await rig.kernel.abort(id) }
        try await Task.sleep(for: .milliseconds(30))
        release.value = true
        _ = await driver.value; _ = await stopper.value
        #expect(rig.run().state == .failed)
        #expect(await rig.kernel.outcome(for: "r1") == .failed(reason: "aborted"))
        #expect(await rig.kernel.status(of: id)?.step == .finished(.stopped))
        #expect(log.executions == 1)
        #expect(rig.assertTranscriptSound().isEmpty, "\(rig.assertTranscriptSound())")
        // a paused run that is idle can be stopped as well
        let rig2 = try Rig(tools: [], responder: { _ in .text("x") })
        let id2 = try await rig2.submit()
        #expect(await rig2.kernel.pause(id2) == .applied)
        await rig2.kernel.abort(id2)
        #expect(await rig2.kernel.status(of: id2)?.step == .finished(.stopped))
        #expect(await rig2.kernel.resume(id2) == .ended)
    }

    @Test func pauseAndResumeOnAnEndedOrUnknownRun() async throws {
        let rig = try Rig(tools: [], responder: { _ in .text("ok") })
        let id = try await rig.submit()
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(await rig.kernel.pause(id) == .ended); #expect(await rig.kernel.resume(id) == .ended)
        #expect(await rig.kernel.steer(id, text: "x", requestID: "s1") == .ended)
        #expect(await rig.kernel.pause(HarnessRunID(raw: "nope")) == .notFound)
        #expect(await rig.kernel.status(of: HarnessRunID(raw: "nope")) == nil)
    }
}

@Suite struct SteerAndFollowUpTests {
    func userTexts(_ ms: [AgentMessage]) -> [String] { ms.compactMap { m -> String? in if case .llm(.user(let u)) = m { u.content.joinedText } else { nil } } }

    @Test func steerIsDeliveredAtTheNextTurnBoundaryAndOnlyOnce() async throws {
        let release = Box(false), started = Box(0)
        let log = EffectLog()
        let slow = TestTool(name: "fx", replay: .safe) { c in
            log.record(c.idempotencyKey, "fx"); started.with { $0 += 1 }
            if started.value == 1 { while !release.value { try? await Task.sleep(for: .milliseconds(5)) } }
            return .result(AgentToolResult(text: "done"))
        }
        let rig = try Rig(tools: [slow], responder: repeatingResponder(tool: "fx", calls: 2))
        let id = try await rig.submit("write the report")
        let driver = Task { await rig.kernel.wake(.foreground, deadline: .none) }
        try await eventually { started.value == 1 }
        #expect(await rig.kernel.steer(id, text: "use the March figures instead", requestID: "steer-1") == .applied)
        #expect(await rig.kernel.steer(id, text: "use the March figures instead", requestID: "steer-1") == .duplicate)
        #expect(await rig.kernel.status(of: id)?.queuedMessages == 1, "journaled, not delivered yet")
        release.value = true
        _ = await driver.value
        #expect(rig.run().state == .done)
        let users = userTexts(rig.messages())
        #expect(users.count == 2, "the goal and exactly one steer: \(users)")
        #expect(users.last?.hasSuffix("use the March figures instead") == true)
        // the model saw it before its next request, after the tool result of the turn that was running
        let seen = rig.provider.requests.map { ctx in ctx.messages.contains { if case .user(let u) = $0 { u.content.joinedText.contains("March figures") } else { false } } }
        #expect(seen == [false, true, true], "request 1 predates the steer, 2 and 3 follow it: \(seen)")
        #expect(await rig.kernel.status(of: id)?.queuedMessages == 0)
        #expect(rig.assertTranscriptSound().isEmpty)
    }

    @Test func aSteerSurvivesTerminationBeforeDelivery() async throws {
        let rig = try Rig(tools: [], responder: { _ in .text("ok") })
        let id = try await rig.submit("plan the trip")
        #expect(await rig.kernel.steer(id, text: "make it a day trip", requestID: "s1") == .applied)
        try rig.reopen()
        await rig.kernel.recover()
        #expect(await rig.kernel.status(of: id)?.queuedMessages == 1)
        _ = await rig.kernel.wake(.launch, deadline: .none)
        let users = userTexts(rig.messages())
        #expect(users.count == 2 && users[1].hasSuffix("make it a day trip"), "\(users)")
        let first = try #require(rig.provider.requests.first)
        #expect(first.messages.contains { if case .user(let u) = $0 { u.content.joinedText.contains("day trip") } else { false } }, "delivered before the first request")
        #expect(rig.run().state == .done)
        #expect(await rig.kernel.status(of: id)?.queuedMessages == 0)
    }

    @Test func aCrashRightAfterTheDeliveryCommitDoesNotDeliverTwice() async throws {
        let rig = try Rig(tools: [], responder: { _ in .text("ok") })
        let id = try await rig.submit("plan the trip")
        #expect(await rig.kernel.steer(id, text: "make it a day trip", requestID: "s1") == .applied)
        // die on the SECOND committed user message (the first is the goal; the steer is committed with it)
        let hits = Box(0)
        let hook: CrashHook = { [unowned rig] p in
            if p == .afterUserCommit, hits.with({ $0 += 1; return $0 }) == 2 { rig.db.db.kill(); throw CrashSignal() }
        }
        rig.crash = hook; try rig.build()
        _ = await rig.kernel.wake(.launch, deadline: .none)
        #expect(hits.value == 2)
        try rig.reopen()
        await rig.kernel.recover()
        #expect(await rig.kernel.status(of: id)?.queuedMessages == 0, "committed with the entry: nothing left to redeliver")
        _ = await rig.kernel.wake(.launch, deadline: .none)
        let users = userTexts(rig.messages())
        #expect(users.filter { $0.contains("day trip") }.count == 1, "\(users)")
        #expect(rig.run().state == .done)
        #expect(rig.assertTranscriptSound().isEmpty)
    }

    @Test func aFollowUpWaitsUntilTheAgentWouldStopThenRunsAnotherTurn() async throws {
        let release = Box(false), started = Box(0), log = EffectLog()
        let slow = TestTool(name: "fx", replay: .safe) { c in
            log.record(c.idempotencyKey, "fx"); started.with { $0 += 1 }
            while !release.value { try? await Task.sleep(for: .milliseconds(5)) }
            return .result(AgentToolResult(text: "done"))
        }
        let rig = try Rig(tools: [slow], responder: { ctx in
            let results = ctx.messages.filter { if case .toolResult = $0 { true } else { false } }.count
            let users = ctx.messages.filter { if case .user = $0 { true } else { false } }.count
            if results == 0 { return .toolCall("fx") }
            return users >= 2 ? .text("second answer") : .text("first answer")
        })
        let id = try await rig.submit("do the thing")
        let driver = Task { await rig.kernel.wake(.foreground, deadline: .none) }
        try await eventually { started.value == 1 }
        #expect(await rig.kernel.followUp(id, text: "and then summarise it", requestID: "f1") == .applied)
        release.value = true
        _ = await driver.value
        let texts = rig.messages().compactMap { m -> String? in
            if case .llm(.assistant(let a)) = m { return "A:" + a.text }
            if case .llm(.user(let u)) = m { return "U:" + u.content.joinedText }
            return nil
        }
        #expect(texts.count == 5, "\(texts)")
        #expect(texts.map { String($0.prefix(2)) } == ["U:", "A:", "A:", "U:", "A:"], "tool turn, first answer, the follow-up, second answer: \(texts)")
        #expect(texts[2] == "A:first answer"); #expect(texts[4] == "A:second answer")
        #expect(await rig.kernel.outcome(for: "r1") == .done(text: "second answer"))
        #expect(log.executions == 1)
    }

    @Test func aFollowUpOnAFinishedRunIsRefusedAndBadTextIsInvalid() async throws {
        let rig = try Rig(tools: [], responder: { _ in .text("ok") })
        let id = try await rig.submit()
        #expect(await rig.kernel.followUp(id, text: "   ", requestID: "f0") == .invalid)
        #expect(await rig.kernel.steer(id, text: String(repeating: "x", count: HarnessKernel.maxMessageLength + 1), requestID: "f0") == .invalid)
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(await rig.kernel.followUp(id, text: "one more thing", requestID: "f1") == .ended)
    }
}

@Suite struct StatusStreamTests {
    @Test func aPlainRunReportsThinkingWorkingThinkingCompletedWithGrowingProgress() async throws {
        let log = EffectLog()
        let rig = try Rig(tools: [.effect("fx", replay: .safe, log: log)], responder: repeatingResponder(tool: "fx", calls: 2))
        let id = try await rig.submit("tidy my notes")
        let c = StatusCollector(rig.kernel.statusUpdates(for: id))
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        await rig.settleEvents()
        #expect(c.presences == [.waiting, .thinking, .working, .thinking, .working, .thinking, .completed], "\(c.presences)")
        let all = c.all
        #expect(all.first?.step == .queued)
        #expect(all.contains { $0.step == .tool(name: "fx") })
        #expect(all.allSatisfy { $0.goal == "tidy my notes" })
        // progress never goes backwards, planned never shrinks while the run works, and the run ends at done == planned
        for (a, b) in zip(all, all.dropFirst()) {
            #expect(b.progress.done >= a.progress.done)
            if !a.isFinished { #expect(b.progress.planned >= a.progress.planned || b.isFinished) }
        }
        let last = try #require(all.last)
        #expect(last.presence == .completed); #expect(last.step == .finished(.done)); #expect(last.progress.done == last.progress.planned)
        #expect(last.progress.done == 5, "three model turns and two tool calls")
        c.stop()
        // the progress event the continued task mirrors carries the same numbers
        let progress = rig.eventList.compactMap { e -> (Int, Int)? in if case .progress(_, let d, let p) = e { (d, p) } else { nil } }
        #expect(!progress.isEmpty); #expect(progress.allSatisfy { $0.1 >= $0.0 })
        #expect(progress.map(\.0) == progress.map(\.0).sorted())
    }

    @Test func aSendTaskCallIsDelegatingAndAnApprovalNeedsAttention() async throws {
        let log = EffectLog()
        let rig = try Rig(tools: [.effect("send_task", replay: .safe, log: log)], responder: standardResponder(tool: "send_task"))
        rig.gate = { _, signals in
            { call in
                let key = "approval:a1"
                _ = try? signals.register(key: key, kind: "approval", expiresAt: Date(timeIntervalSince1970: 1_800_000_000 + 3600))
                switch try? signals.read(key: key) {
                case .value(let v)?: return v["allow"]?.boolValue == true ? .allow : .block(reason: "no")
                default: return .park(.signal(keys: [key], until: Date(timeIntervalSince1970: 1_800_000_000 + 3600), checkpoint: nil))
                }
            }
        }
        try rig.build()
        let id = try await rig.submit("ask my computer to build it")
        let c = StatusCollector(rig.kernel.statusUpdates(for: id))
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(await rig.kernel.status(of: id)?.presence == .needsAttention)
        await rig.kernel.deliverApproval(approvalID: "a1", allow: true, scope: .once)
        _ = await rig.kernel.wake(.notification, deadline: .none)
        await rig.settleEvents()
        #expect(c.presences.contains(.needsAttention)); #expect(c.presences.contains(.delegating)); #expect(c.presences.last == .completed)
        #expect(!c.presences.contains(.working), "send_task is delegation, not local work: \(c.presences)")
        c.stop()
    }

    @Test func offlineParksTheRunAsWaitingWithBackoffAndOnlyFailsAfterTheRetryLimit() async throws {
        let rig = try Rig(tools: [], responder: { _ in .error("offline") })
        let id = try await rig.submit()
        var delays: [TimeInterval] = []
        for _ in 0..<12 {
            let rep = await rig.kernel.wake(.foreground, deadline: .none)
            if rig.run().state == .failed { break }
            let next = try #require(rep.nextWake)
            delays.append(next.timeIntervalSince(rig.clock.now))
            let s = try #require(await rig.kernel.status(of: id))
            #expect(s.presence == .waiting); #expect(s.step == .sleeping(until: next), "\(s.step) \(next)")
            rig.clock.advance(delays.last! + 1)
        }
        #expect(Array(delays.prefix(5)) == [60, 120, 240, 480, 900], "\(delays) state \(rig.run().state) attempt \(rig.run().attempt)")
        #expect(delays.dropFirst(4).allSatisfy { $0 == 900 }, "capped")
        #expect(rig.run().state == .failed)
        #expect(await rig.kernel.outcome(for: "r1") == .failed(reason: "offline"))
        #expect(await rig.kernel.status(of: id)?.step == .finished(.failed(reason: "offline")))
    }

    @Test func stopKeepsTheCompletedStepsAndReportsStoppedNotFailed() async throws {
        let log = EffectLog(), gates = Box(0)
        let rig = try Rig(tools: [.effect("fx", replay: .safe, log: log), .effect("gated", replay: .safe, log: log)], responder: { ctx in
            let results = ctx.messages.filter { if case .toolResult = $0 { true } else { false } }.count
            return results == 0 ? .toolCall("fx") : (results == 1 ? .toolCall("gated") : .text("done"))
        })
        rig.gate = { _, signals in
            { call in
                guard call.toolCall.name == "gated" else { return .allow }
                gates.with { $0 += 1 }
                return .park(.signal(keys: ["approval:a9"], until: nil, checkpoint: nil))
            }
        }
        try rig.build()
        let id = try await rig.submit()
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        let before = try #require(await rig.kernel.status(of: id))
        #expect(before.presence == .needsAttention); #expect(before.progress.done >= 3)
        await rig.kernel.abort(id)
        let end = try #require(await rig.kernel.status(of: id))
        #expect(end.presence == .failed); #expect(end.step == .finished(.stopped))
        #expect(end.progress.done >= before.progress.done, "completed steps are kept (the synthetic result for the aborted call is one more settled row)")
        #expect(resultText(rig.messages(), tool: "fx")?.text == "done:", "the finished call's result is still in the transcript")
        #expect(log.executions == 1)
        #expect(rig.assertTranscriptSound().isEmpty)
    }

    @Test func statusAfterRelaunchIsDerivedFromTheJournal() async throws {
        let log = EffectLog(), gates = Box(0)
        let rig = try Rig(tools: [.effect("fx", replay: .safe, log: log)], responder: standardResponder(tool: "fx"))
        rig.gate = ParkTests.parkingGate(approval: "a1", counter: gates); try rig.build()
        let id = try await rig.submit("pay the invoice")
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        let before = try #require(await rig.kernel.status(of: id))
        try rig.reopen()
        let after = try #require(await rig.kernel.status(of: id))
        #expect(after.presence == before.presence); #expect(after.step == before.step); #expect(after.goal == "pay the invoice")
        #expect(await rig.kernel.activeStatuses().map(\.run) == [id])
        let first = await Task { () -> RunStatus? in for await s in rig.kernel.statusUpdates(for: nil) { return s }; return nil }.value
        #expect(first?.run == id, "a new subscriber starts from the current snapshot")
    }
}

@Suite struct PresenceMappingTests {
    @Test func everyStepMapsToExactlyOnePresenceAndAllEightAreReachable() {
        let table: [(RunStep, PresenceState)] = [
            (.queued, .waiting), (.model, .thinking), (.tool(name: "memory_search"), .working), (.delegate(name: "send_task"), .delegating),
            (.approval(id: "a"), .needsAttention), (.question, .needsAttention), (.sleeping(until: nil), .waiting), (.paused, .paused),
            (.finished(.done), .completed), (.finished(.failed(reason: "x")), .failed), (.finished(.stopped), .failed),
        ]
        for (step, presence) in table { #expect(step.presence == presence, "\(step)") }
        #expect(Set(table.map(\.1)) == Set(PresenceState.allCases))
        #expect(RunProgress(done: 3, planned: 1).planned == 3, "planned is never below done")
    }
}
