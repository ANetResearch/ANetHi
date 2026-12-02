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
}
