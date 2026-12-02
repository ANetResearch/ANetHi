import Foundation
import Testing
import HiAgentCore
import HiCore
@testable import HiAgent

@Suite struct KernelBasicsTests {
    @Test func runsToCompletionAndEmitsEventsInOrder() async throws {
        let rig = try Rig(tools: [], responder: { _ in .text("hello back") })
        let id = try await rig.submit("hello")
        let report = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(report.finishedRuns == 1)
        #expect(await rig.kernel.outcome(for: "r1") == .done(text: "hello back"))
        await rig.settleEvents()
        let names = rig.eventList.map { e -> String in
            switch e { case .runStarted: "started"; case .progress: "progress"; case .toolStarted: "tool"; case .parked: "parked"; case .runEnded: "ended" }
        }
        #expect(names.first == "started"); #expect(names.last == "ended")
        #expect(names.filter { $0 == "ended" }.count == 1)
        #expect(rig.run().state == .done)
        #expect(id.raw == rig.run().id)
        #expect(rig.assertTranscriptSound().isEmpty)
    }

    @Test func submitIsIdempotentByRequestID() async throws {
        let rig = try Rig(tools: [], responder: { _ in .text("ok") })
        let a = try await rig.submit("first", id: "same")
        let b = try await rig.submit("second", id: "same")
        #expect(a == b)
        #expect(try rig.kernel.journal.runs(states: [.running]).count == 1)
        #expect(rig.run("same").goal == "first")
    }

    @Test func toolRunsOnceWithAStableKeyAndSettles() async throws {
        let log = EffectLog()
        let rig = try Rig(tools: [.effect("effect_safe", replay: .safe, log: log)], responder: standardResponder(tool: "effect_safe"))
        _ = try await rig.submit()
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(log.executions == 1)
        let key = Journal.idempotencyKey(session: rig.run().sessionID, toolCallID: rig.messages().compactMap(\.assistant).first!.toolCalls[0].id)
        #expect(log.keys == [key])
        let row = try #require(try rig.kernel.journal.toolCalls(run: rig.run().id).first)
        #expect(row.phase == .settled); #expect(row.replay == .safe); #expect(row.idemKey == key); #expect(row.resultEntryID != nil)
        #expect(rig.assertTranscriptSound().isEmpty)
    }

    @Test func hiddenToolsAreAbsentBelowTheirTrustFloor() async throws {
        let log = EffectLog()
        var t = TestTool.effect("effect_safe", replay: .safe, log: log); t.minTrust = .trustedForTask
        let rig = try Rig(tools: [t], responder: standardResponder(tool: "effect_safe"))
        _ = try await rig.submit(trustCap: 1)
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(log.executions == 0)
        #expect(resultText(rig.messages(), tool: "effect_safe")?.text == "Tool effect_safe not found")
        // the declared tool set in the leading system message does not list it either
        if case .llm(.system(let s))? = rig.messages().first { #expect(s.toolsAdded.isEmpty) } else { Issue.record("no system message") }
    }

    @Test func peerInputIsFramedAsDataAndTaintIsRecorded() async throws {
        let rig = try Rig(tools: [], responder: { _ in .text("ok") })
        _ = try await rig.submit("do something", origin: .peer(aid: "b" + String(repeating: "a", count: 58), role: .trust), tainted: true)
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        let userText = rig.messages().compactMap { m -> String? in if case .llm(.user(let u)) = m { u.content.joinedText } else { nil } }.first ?? ""
        #expect(userText.contains("not from the owner")); #expect(userText.hasSuffix("do something"))
        #expect(rig.run().tainted)
    }

    @Test func turnLimitFailsARunawayRun() async throws {
        let log = EffectLog()
        let rig = try { let r = try Rig(tools: [.effect("loop", replay: .safe, log: log)], responder: { _ in .toolCall("loop", ["text": "again"]) }); return r }()
        rig.maxTurns = 3; try rig.build()
        _ = try await rig.submit()
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(rig.run().state == .failed)
        #expect(await rig.kernel.outcome(for: "r1") == .failed(reason: "turn_limit"))
        #expect(rig.assertTranscriptSound().isEmpty)
    }

    @Test func deadlineStopsBeforeTheNextRequestAndResumesLater() async throws {
        let log = EffectLog()
        let rig = try Rig(tools: [.effect("effect_safe", replay: .safe, log: log)], responder: standardResponder(tool: "effect_safe"))
        _ = try await rig.submit()
        let r1 = await rig.kernel.wake(.refresh, deadline: .after(2))          // under the 10 s floor for refresh wakes
        #expect(r1.stoppedByDeadline); #expect(log.executions == 0)
        let r2 = await rig.kernel.wake(.refresh, deadline: .after(60))
        #expect(r2.finishedRuns == 1); #expect(log.executions == 1)
    }
}

@Suite struct CrashInjectionTests {
    struct Case: CustomTestStringConvertible, Sendable {
        var point: CrashPoint; var tool: String; var replay: ReplayPolicy
        var executions: Int; var distinct: Int; var interrupted: Bool
        var testDescription: String { "\(point.rawValue)/\(replay.rawValue)" }
    }
    static let cases: [Case] = [
        Case(point: .afterUserCommit, tool: "fx", replay: .safe, executions: 1, distinct: 1, interrupted: false),
        Case(point: .midRequest, tool: "fx", replay: .safe, executions: 1, distinct: 1, interrupted: false),
        Case(point: .afterAssistantCommit, tool: "fx", replay: .safe, executions: 1, distinct: 1, interrupted: false),
        Case(point: .afterIntent, tool: "fx", replay: .safe, executions: 1, distinct: 1, interrupted: false),
        Case(point: .afterIntent, tool: "fx", replay: .never, executions: 0, distinct: 0, interrupted: true),
        Case(point: .afterEffectBeforeResult, tool: "fx", replay: .safe, executions: 2, distinct: 1, interrupted: false),
        Case(point: .afterEffectBeforeResult, tool: "fx", replay: .never, executions: 1, distinct: 1, interrupted: true),
        Case(point: .afterResultBeforeNextRequest, tool: "fx", replay: .safe, executions: 1, distinct: 1, interrupted: false),
        Case(point: .afterResultBeforeNextRequest, tool: "fx", replay: .never, executions: 1, distinct: 1, interrupted: false),
    ]

    @Test(arguments: CrashInjectionTests.cases)
    func killAndRecover(_ c: Case) async throws {
        let log = EffectLog()
        let rig = try Rig(tools: [.effect(c.tool, replay: c.replay, log: log)], responder: standardResponder(tool: c.tool))
        let (crash, fired) = rig.dieOnce(at: c.point)
        rig.crash = crash; try rig.build()
        _ = try await rig.submit()
        _ = await rig.kernel.wake(.launch, deadline: .none)            // dies at the crash point
        #expect(fired.value, "crash point \(c.point) was never reached")
        try rig.reopen()                                              // new process
        #expect(rig.run().state == .running)
        await rig.kernel.recover()
        #expect(rig.run().restarts == 1, "unclean restart counted once")
        _ = await rig.kernel.wake(.launch, deadline: .none)
        #expect(rig.run().state == .done, "state \(rig.run().state) outcome \(String(describing: rig.run().outcome))")
        #expect(log.executions == c.executions, "executions")
        #expect(log.distinct == c.distinct, "distinct effects (idempotency key)")
        let r = resultText(rig.messages(), tool: c.tool)
        #expect((r?.isError ?? false) == c.interrupted)
        if c.interrupted { #expect(r?.text == Recovery.interruptedText(c.tool)) }
        #expect(rig.assertTranscriptSound().isEmpty, "\(rig.assertTranscriptSound())")
        #expect(rig.run().restarts == 0, "progress resets the unclean-restart count")
        #expect(rig.run().phase == .idle)
    }

    @Test func fiveUncleanRestartsEndTheRunFailed() async throws {
        let log = EffectLog()
        let rig = try Rig(tools: [.effect("fx", replay: .safe, log: log)], responder: standardResponder(tool: "fx"))
        var die = rig.dieOnce(at: .midRequest).hook
        rig.crash = die; try rig.build()
        _ = try await rig.submit()
        _ = await rig.kernel.wake(.launch, deadline: .none)
        for n in 1...5 {
            die = { [unowned rig] p in if p == .midRequest { rig.db.db.kill(); throw CrashSignal() } }
            try rig.reopen(crash: die)
            await rig.kernel.recover()
            if n < 5 { #expect(rig.run().restarts == n); #expect(rig.run().state == .running); _ = await rig.kernel.wake(.launch, deadline: .none) }
        }
        #expect(rig.run().state == .failed)
        #expect(await rig.kernel.outcome(for: "r1") == .failed(reason: "restart_limit"))
        #expect(rig.messages().compactMap(\.assistant).last?.errorMessage == "restart_limit")
        #expect(log.executions == 0)
        // a failed run is not driven again
        let rep = await rig.kernel.wake(.launch, deadline: .none)
        #expect(rep.ranTurns == 0)
    }

    @Test func quiesceIsNotACrash() async throws {
        let log = EffectLog()
        let release = Box(false)
        let slow = TestTool(name: "slow", replay: .safe) { c in
            log.record(c.idempotencyKey, "slow")
            while !release.value && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            if Task.isCancelled { throw CancellationError() }
            return .result(AgentToolResult(text: "finished"))
        }
        let rig = try Rig(tools: [slow], responder: standardResponder(tool: "slow"))
        _ = try await rig.submit()
        let driver = Task { await rig.kernel.wake(.continued, deadline: .none) }
        while log.executions == 0 { try await Task.sleep(for: .milliseconds(5)) }
        await rig.kernel.quiesce()                                   // iOS is about to suspend us
        _ = await driver.value
        #expect(rig.run().state == .running); #expect(rig.run().quiesced)
        #expect(resultText(rig.messages(), tool: "slow") == nil, "the cancelled call has no result: its intent stays for replay")
        #expect(rig.messages().compactMap(\.assistant).allSatisfy { $0.stopReason != .aborted }, "no aborted attempt is committed")
        try rig.reopen()
        await rig.kernel.recover()
        #expect(rig.run().restarts == 0, "quiesced stop does not count")
        release.value = true
        _ = await rig.kernel.wake(.launch, deadline: .none)
        #expect(rig.run().state == .done)
        #expect(log.distinct == 1); #expect(log.executions == 2, "replayed once under the same key")
        #expect(rig.assertTranscriptSound().isEmpty)
    }
}

@Suite struct ParkTests {
    static func parkingGate(approval: String, counter: Box<Int>) -> @Sendable (RunContext, SignalStore) -> (@Sendable (BeforeToolCallContext) async -> GateDecision)? {
        { _, signals in
            { call in
                guard call.toolCall.name == "fx" else { return .allow }
                counter.with { $0 += 1 }
                let key = "approval:" + approval
                let until = Date(timeIntervalSince1970: 1_800_000_000 + 3600)
                _ = try? signals.register(key: key, kind: "approval", expiresAt: until)
                switch try? signals.read(key: key) {
                case .value(let v)?: return v["allow"]?.boolValue == true ? .allow : .block(reason: "Not approved by user")
                case .expired?: return .block(reason: "No approval in time")
                default: return .park(.signal(keys: [key], until: until, checkpoint: nil))
                }
            }
        }
    }

    func parkedRig(_ log: EffectLog, _ gates: Box<Int>) async throws -> Rig {
        let rig = try Rig(tools: [.effect("fx", replay: .safe, log: log)], responder: standardResponder(tool: "fx"))
        rig.gate = Self.parkingGate(approval: "a1", counter: gates); try rig.build()
        _ = try await rig.submit()
        let rep = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(rep.stillParked == 1); #expect(rep.finishedRuns == 0)
        return rig
    }

    @Test func gateParksThenResumesByRerunningTheGate() async throws {
        let log = EffectLog(), gates = Box(0)
        let rig = try await parkedRig(log, gates)
        #expect(rig.run().state == .parked); #expect(log.executions == 0); #expect(gates.value == 1)
        #expect(await rig.kernel.nextWake == Date(timeIntervalSince1970: 1_800_000_000 + 3600))
        await rig.settleEvents()
        #expect(rig.eventList.contains { if case .parked(_, approvalID: "a1") = $0 { true } else { false } })
        // an unanswered wake changes nothing
        let idle = await rig.kernel.wake(.refresh, deadline: .after(60))
        #expect(idle.ranTurns == 0); #expect(gates.value == 1)
        // the human taps Allow twice
        await rig.kernel.deliverApproval(approvalID: "a1", allow: true, scope: .once)
        #expect(try rig.kernel.signals.deliver(key: "approval:a1", kind: "approval", value: ["allow": false]) == .duplicate, "first value wins")
        let rep = await rig.kernel.wake(.notification, deadline: .after(60))
        #expect(rep.finishedRuns == 1)
        #expect(gates.value == 2, "the gate ran again from the top")
        #expect(log.executions == 1)
        #expect(rig.run().state == .done)
        #expect(rig.assertTranscriptSound().isEmpty)
    }

    @Test func denialBlocksTheCallAndTheModelSeesWhy() async throws {
        let log = EffectLog(), gates = Box(0)
        let rig = try await parkedRig(log, gates)
        await rig.kernel.deliverApproval(approvalID: "a1", allow: false, scope: .once)
        _ = await rig.kernel.wake(.notification, deadline: .none)
        #expect(log.executions == 0)
        #expect(resultText(rig.messages(), tool: "fx")?.text == "Not approved by user")
        #expect(rig.run().state == .done)
    }

    @Test func expiredIsDeniedNeverAllowed() async throws {
        let log = EffectLog(), gates = Box(0)
        let rig = try await parkedRig(log, gates)
        rig.clock.advance(3601)
        #expect(try rig.kernel.signals.deliver(key: "approval:a1", kind: "approval", value: ["allow": true]) == .closed, "too late: closed")
        await rig.kernel.deliverApproval(approvalID: "a1", allow: true, scope: .once)
        let rep = await rig.kernel.wake(.schedule, deadline: .none)
        #expect(rep.finishedRuns == 1)
        #expect(log.executions == 0)
        #expect(resultText(rig.messages(), tool: "fx")?.text == "No approval in time")
    }

    @Test func unknownKeyIsNotFound() async throws {
        let rig = try Rig(tools: [], responder: { _ in .text("ok") })
        #expect(try rig.kernel.signals.deliver(key: "approval:nope", kind: "approval", value: ["allow": true]) == .notFound)
        await rig.kernel.deliverApproval(approvalID: "nope", allow: true, scope: .once)       // harmless
    }

    @Test func abortOfAParkedRunClosesItsSignals() async throws {
        let log = EffectLog(), gates = Box(0)
        let rig = try await parkedRig(log, gates)
        await rig.kernel.abort(HarnessRunID(raw: rig.run().id))
        #expect(rig.run().state == .failed)
        #expect(await rig.kernel.outcome(for: "r1") == .failed(reason: "aborted"))
        #expect(resultText(rig.messages(), tool: "fx")?.text == "Tool fx was aborted")
        let dr = try rig.kernel.signals.deliver(key: "approval:a1", kind: "approval", value: ["allow": true])
        #expect(dr == DeliverResult.closed)
        #expect(rig.assertTranscriptSound().isEmpty)
    }

    @Test func crashWhileParkedKeepsTheParkAndResumes() async throws {
        let log = EffectLog(), gates = Box(0)
        let rig = try Rig(tools: [.effect("fx", replay: .safe, log: log)], responder: standardResponder(tool: "fx"))
        rig.gate = Self.parkingGate(approval: "a1", counter: gates)
        let (hook, fired) = rig.dieOnce(at: .duringPark)
        rig.crash = hook
        try rig.build()
        _ = try await rig.submit()
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(fired.value)
        try rig.reopen()
        await rig.kernel.recover()
        #expect(rig.run().restarts == 0 || rig.run().state == .parked)
        #expect(rig.run().state == .parked)
        #expect(await rig.kernel.nextWake != nil, "the wake is re-armed from disk")
        await rig.kernel.deliverApproval(approvalID: "a1", allow: true, scope: .once)
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(rig.run().state == .done); #expect(log.executions == 1)
        #expect(rig.assertTranscriptSound().isEmpty)
    }

    @Test func crashAfterSignalBeforeWakeStillResumes() async throws {
        let log = EffectLog(), gates = Box(0)
        let rig = try await parkedRig(log, gates)
        let (hook, fired) = rig.dieOnce(at: .afterSignalBeforeWake)
        rig.crash = hook
        rig.kernel.setCrashHook(hook); rig.kernel.setAutoStartForTests(true)
        await rig.kernel.deliverApproval(approvalID: "a1", allow: true, scope: .once)
        #expect(fired.value)
        try rig.reopen()
        await rig.kernel.recover()
        let rep = await rig.kernel.wake(.launch, deadline: .none)
        #expect(rep.finishedRuns == 1); #expect(log.executions == 1)
        #expect(rig.run().state == .done)
    }

    @Test func transientProviderFailureParksOnASleepInsteadOfFailing() async throws {
        let calls = Box(0)
        let rig = try Rig(tools: [], responder: { _ in
            .error("offline")
        })
        _ = calls
        _ = try await rig.submit()
        let rep = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(rep.stillParked == 1)
        #expect(rig.run().state == .parked)
        #expect(rig.messages().compactMap(\.assistant).isEmpty, "the failed attempt is not committed")
        #expect(await rig.kernel.nextWake == rig.clock.now.addingTimeInterval(60))
    }
}
