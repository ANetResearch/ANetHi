import Foundation
import Testing
import HiAgentCore
import HiCore
@testable import HiAgent

@Suite struct KernelWakeTests {
    @Test func aDueScheduleWakeStartsAWakeRunAndIsConsumedOnce() async throws {
        let rig = try Rig(tools: [], responder: { _ in .text("looked") })
        try rig.kernel.wakes.schedule(id: "wake_a", runID: nil, at: rig.clock.now.addingTimeInterval(60), reason: "check mail")
        #expect(await rig.kernel.nextWake != nil)
        _ = await rig.kernel.wake(.refresh, deadline: .none)
        #expect(try rig.kernel.journal.run(requestID: "wake:wake_a") == nil, "not due yet: no run")
        rig.clock.advance(61)
        let report = await rig.kernel.wake(.refresh, deadline: .none)
        let run = try #require(try rig.kernel.journal.run(requestID: "wake:wake_a"))
        #expect(run.origin == .wake); #expect(run.tainted); #expect(run.trustCap == 1)
        #expect(report.finishedRuns == 1)
        #expect(await rig.kernel.nextWake == nil, "the fired row no longer pins nextWake")
        _ = await rig.kernel.wake(.refresh, deadline: .none)
        #expect(try rig.kernel.journal.runs(states: [.running, .parked, .done]).count == 1, "no second run")
    }

    @Test func aParkDeadlineRowIsFiredOnceItsRunHasBeenDriven() async throws {
        let rig = try Rig(tools: [], responder: { _ in .toolCall("sleeper") })
        let slept = Box(false)
        rig.tools = [TestTool(name: "sleeper", replay: .safe) { c in
            if c.wake != nil { slept.with { $0 = true }; return .result(AgentToolResult(text: "woke")) }
            return .park(.sleep(until: rig.clock.now.addingTimeInterval(30), checkpoint: nil))
        }]
        rig.responder = { ctx in
            let hasResult = ctx.messages.contains { if case .toolResult = $0 { true } else { false } }
            return hasResult ? .text("done") : .toolCall("sleeper")
        }
        try rig.build()
        _ = try await rig.submit("go")
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(await rig.kernel.nextWake != nil)
        rig.clock.advance(31)
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(slept.value)
        #expect(await rig.kernel.nextWake == nil)
    }

    @Test func aServedRetryRowDoesNotMakeALaterParkLookDue() async throws {
        let calls = Box(0)
        let rig = try Rig(tools: [TestTool(name: "ask_owner") { _ in .park(.signal(keys: ["approval:appr_x"], until: nil, checkpoint: nil)) }], responder: { ctx in
            let n = calls.with { $0 += 1; return $0 }
            if n == 1 { return .error("offline") }
            let hasResult = ctx.messages.contains { if case .toolResult = $0 { true } else { false } }
            return hasResult ? .text("done") : .toolCall("ask_owner")
        })
        _ = try await rig.submit()
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(rig.run().state == .parked)
        rig.clock.advance(61)
        _ = await rig.kernel.wake(.foreground, deadline: .none)          // retry served; the run now parks on the approval
        #expect(rig.run().state == .parked)
        #expect(try rig.kernel.journal.toolCall(run: rig.run().id, id: "retry") == nil)
        rig.clock.advance(3600)
        #expect(rig.kernel.runnableRuns().isEmpty, "a run waiting for the owner is not runnable by the clock")
    }

    @Test func quiesceReachesADriveThatIsStillFinishingPendingToolCalls() async throws {
        let log = EffectLog(), release = Box(false)
        let slow = TestTool(name: "slow", replay: .safe) { c in
            log.record(c.idempotencyKey, "slow")
            while !release.value && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            if Task.isCancelled { throw CancellationError() }
            return .result(AgentToolResult(text: "finished"))
        }
        let rig = try Rig(tools: [slow], responder: standardResponder(tool: "slow"))
        let (crash, fired) = rig.dieOnce(at: .afterAssistantCommit)       // the assistant message with the tool call is stored, the tool never ran
        rig.crash = crash; try rig.build()
        _ = try await rig.submit()
        _ = await rig.kernel.wake(.launch, deadline: .none)
        #expect(fired.value)
        try rig.reopen()
        await rig.kernel.recover()
        let driver = Task { await rig.kernel.wake(.continued, deadline: .none) }      // finishPending runs the tool: no Agent exists yet
        while log.executions == 0 { try await Task.sleep(for: .milliseconds(5)) }
        let t0 = Date()
        await rig.kernel.quiesce()
        #expect(Date().timeIntervalSince(t0) < 5, "quiesce did not wait for the tool to finish on its own")
        _ = await driver.value
        #expect(rig.run().quiesced); #expect(rig.run().state == .running)
        #expect(resultText(rig.messages(), tool: "slow") == nil, "a cancelled call keeps its intent for replay")
        release.value = true
        _ = await rig.kernel.wake(.launch, deadline: .none)
        #expect(rig.run().state == .done); #expect(log.distinct == 1)
    }
}
