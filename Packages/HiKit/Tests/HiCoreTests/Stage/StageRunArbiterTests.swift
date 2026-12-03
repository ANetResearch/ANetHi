import Foundation
import Testing
@testable import HiCore

/// 本机 agent 的 run 卡在 Stage 仲裁里的位置（意图规格 11）：它像录音 / 审批一样不被悄悄挤掉；审批来了让位，批完回来。
@Suite struct StageRunArbiterTests {
    let t0 = Date(timeIntervalSince1970: 1_000)
    func run(_ id: String = "loc_1", _ phase: StageRun.Phase = .working) -> StageRun { StageRun(id: id, task: "draft a reply", phase: phase) }
    func appr(_ id: String) -> StageApproval { StageApproval(id: id, sentence: id, createdAt: t0) }
    let rec = StageRecording(transcript: "hi")

    @Test func runTakesIdleStageAndDemotesIdleContent() {
        let d = StageArbiter.resolve(current: .none, event: .runUpdated(run()))
        #expect(d.occupant == .run(run()) && d.demoted == nil)
        let a = StageOccupant.answer(StageAnswer(question: "q", text: "t", phase: .done))
        let d2 = StageArbiter.resolve(current: a, event: .runUpdated(run()))
        #expect(d2.occupant == .run(run()) && d2.demoted == a)
    }

    @Test func updateReplacesInPlace() {
        let step = StageRun(id: "loc_1", task: "draft a reply", step: .home("run.step.search"))
        let d = StageArbiter.resolve(current: .run(run()), event: .runUpdated(step))
        #expect(d.occupant == .run(step) && d.demoted == nil && d.waiting.isEmpty)
    }

    @Test func approvalTakesStageAndRunWaitsBehindIt() {
        let a = appr("a")
        let d = StageArbiter.resolve(current: .run(run()), event: .approvalArrived(a))
        #expect(d.occupant == .approval(a))
        #expect(d.demoted == nil)                 // not a Trace: it comes back
        #expect(d.waiting == [.run(run())])
        let back = StageArbiter.resolve(current: d.occupant, waiting: d.waiting, event: .approvalResolved(id: "a"))
        #expect(back.occupant == .run(run()) && back.waiting.isEmpty)
    }

    @Test func updatesWhileApprovalOnStageGoToTheQueue() {
        let a = appr("a")
        let upd = StageRun(id: "loc_1", task: "draft a reply", phase: .done, result: "ok")
        let d = StageArbiter.resolve(current: .approval(a), waiting: [.run(run())], event: .runUpdated(upd))
        #expect(d.occupant == .approval(a) && d.waiting == [.run(upd)])
    }

    @Test func recordingTakesStageAndRunWaits() {
        let d = StageArbiter.resolve(current: .run(run()), event: .recordingStarted(rec))
        #expect(d.occupant == .recording(rec) && d.waiting == [.run(run())] && d.demoted == nil)
        let after = StageArbiter.resolve(current: d.occupant, waiting: d.waiting, event: .recordingHandedOff)
        #expect(after.occupant == .run(run()))
    }

    @Test func activeRunSurvivesKeepButFinishedRunYields() {
        let active = StageArbiter.resolve(current: .run(run()), event: .userSent)
        #expect(active.occupant == .run(run()) && active.demoted == nil)
        let done = run("loc_1", .done)
        let finished = StageArbiter.resolve(current: .run(done), event: .userSent)
        #expect(finished.occupant == .none && finished.demoted == .run(done))
    }

    @Test func askingCountsAsActiveAndFailedDoesNot() {
        #expect(run("x", .asking(question: "which file?")).isActive)
        #expect(run("x", .waiting).isActive)
        #expect(!run("x", .failed(reason: nil)).isActive && !run("x", .stopped).isActive && !run("x", .done).isActive)
    }

    @Test func askQueuesAnActiveRun() {
        let ans = StageAnswer(question: "q", phase: .thinking(step: 1, notes: 0))
        let d = StageArbiter.resolve(current: .run(run()), event: .askStarted(ans))
        #expect(d.occupant == .answer(ans) && d.waiting == [.run(run())] && d.demoted == nil)
    }

    @Test func clearedRunLeavesStageOrQueue() {
        let d = StageArbiter.resolve(current: .run(run()), event: .runCleared(id: "loc_1"))
        #expect(d.occupant == .none)
        let a = appr("a")
        let q = StageArbiter.resolve(current: .approval(a), waiting: [.run(run())], event: .runCleared(id: "loc_1"))
        #expect(q.occupant == .approval(a) && q.waiting.isEmpty)
    }

    @Test func stepNamesAreHumanAndNeverRawToolNames() {
        for tool in ["memory_search", "memory_read", "capture_note", "ask", "create_task", "send_task", "check_approvals", "request_approval", "schedule_wake"] {
            let s = RunStepNames.sentence(tool: tool)
            #expect(s.key?.hasPrefix("run.step.") == true && s.key != "run.step.think", "\(tool)")
        }
        #expect(RunStepNames.sentence(tool: nil).key == "run.step.think")
        #expect(RunStepNames.sentence(tool: "something_new").key == "run.step.think")
        #expect(RunStepNames.failureKey("outbound_blocked") == "run.fail.blocked")
        #expect(RunStepNames.failureKey("turn_limit") == "run.fail.limit")
        #expect(RunStepNames.failureKey("weird") == "run.fail.other")
    }
}
