import Foundation
import Testing
@testable import HiCore

@Suite struct StageArbiterTests {
    let t0 = Date(timeIntervalSince1970: 1_000)
    func appr(_ id: String, risk: Int = 0, at: TimeInterval = 0) -> StageApproval {
        StageApproval(id: id, sentence: id, risk: risk, createdAt: t0.addingTimeInterval(at))
    }
    func ans(_ phase: StageAnswer.Phase) -> StageAnswer { StageAnswer(question: "q", text: "t", phase: phase) }
    let rec = StageRecording(transcript: "hi")
    let notice = StageNotice(kind: .askFailed, title: .home("ask.fail"))
    let greet = V4Sentence.home("hero.evening")

    // MARK: 队列顺序
    @Test func queueOrderRiskThenOldest() {
        let o = StageArbiter.orderedApprovals([appr("a", risk: 0, at: 1), appr("b", risk: 2, at: 5), appr("c", risk: 2, at: 2), appr("d", risk: 0, at: 0)])
        #expect(o.map(\.id) == ["c", "b", "d", "a"])
        #expect(StageArbiter.orderedApprovals([appr("z"), appr("y")]).map(\.id) == ["y", "z"])      // 同风险同时间：按 id，确定
    }

    // MARK: 5.5 行 1：审批到达，Stage 空 / 问候 / 完成的答案 / 通知 -> 占用，旧的变 Trace
    @Test func approvalTakesIdleStage() {
        let idle: [StageOccupant] = [.none, .greeting(greet), .answer(ans(.done)), .notice(notice)]
        for current in idle {
            let a = appr("a")
            let d = StageArbiter.resolve(current: current, event: .approvalArrived(a))
            #expect(d.occupant == .approval(a))
            #expect(d.demoted == (current == .none ? nil : current))
            #expect(d.waiting.isEmpty)
        }
    }

    // MARK: 行 2：录音中到达 -> 等；交接后接管
    @Test func approvalDuringRecordingWaitsThenTakesAfterHandoff() {
        let a = appr("a")
        let d1 = StageArbiter.resolve(current: .recording(rec), event: .approvalArrived(a))
        #expect(d1.occupant == .recording(rec) && d1.demoted == nil && d1.waiting == [.approval(a)])
        let d2 = StageArbiter.resolve(current: d1.occupant, waiting: d1.waiting, event: .recordingHandedOff)
        #expect(d2.occupant == .approval(a))
        #expect(d2.demoted == .recording(rec))      // 录音（的转写）进 Trace
        #expect(d2.waiting.isEmpty)
    }

    @Test func recordingHandoffWithNothingWaitingClearsStage() {
        let d = StageArbiter.resolve(current: .recording(rec), event: .recordingHandedOff)
        #expect(d.occupant == .none && d.demoted == .recording(rec))
    }

    // MARK: 行 3：思考 / 流式中 -> 等 askDone
    @Test func approvalDuringAskWaitsForAskDone() {
        for phase: StageAnswer.Phase in [.thinking(step: 1, notes: 0), .streaming] {
            let a = appr("a")
            let cur = StageOccupant.answer(ans(phase))
            let d1 = StageArbiter.resolve(current: cur, event: .approvalArrived(a))
            #expect(d1.occupant == cur && d1.waiting == [.approval(a)] && d1.demoted == nil)
            let d2 = StageArbiter.resolve(current: cur, waiting: d1.waiting, event: .askFinished)
            #expect(d2.occupant == .approval(a))
            #expect(d2.demoted == cur)       // 答案 -> Trace `Answer ready`
            #expect(d2.waiting.isEmpty)
        }
    }

    @Test func askFinishedWithoutApprovalKeepsAnswer() {
        let cur = StageOccupant.answer(ans(.done))
        let d = StageArbiter.resolve(current: cur, event: .askFinished)
        #expect(d.occupant == cur && d.demoted == nil)
    }

    // MARK: 行 4：2+ 个审批 -> 最高风险再最早；其余排队
    @Test func secondApprovalOrdersByRiskThenAge() {
        let low = appr("low", risk: 0, at: 0), high = appr("high", risk: 2, at: 10)
        let d1 = StageArbiter.resolve(current: .none, event: .approvalArrived(low))
        let d2 = StageArbiter.resolve(current: d1.occupant, waiting: d1.waiting, event: .approvalArrived(high))
        #expect(d2.occupant == .approval(high))          // 高风险抢到 Stage
        #expect(d2.waiting == [.approval(low)])
        let low2 = appr("low2", risk: 0, at: 5)          // 同风险，后到的排队
        let d3 = StageArbiter.resolve(current: d1.occupant, waiting: d1.waiting, event: .approvalArrived(low2))
        #expect(d3.occupant == .approval(low) && d3.waiting == [.approval(low2)])
    }

    @Test func queueOfThreeDrainsInOrder() {
        let a = appr("a", risk: 0, at: 0), b = appr("b", risk: 2, at: 1), c = appr("c", risk: 0, at: 2)
        var cur = StageOccupant.none; var wait: [StageOccupant] = []
        for x in [a, b, c] { let d = StageArbiter.resolve(current: cur, waiting: wait, event: .approvalArrived(x)); cur = d.occupant; wait = d.waiting }
        #expect(cur == .approval(b))
        var order: [String] = []
        while case .approval(let x) = cur {
            order.append(x.id)
            let d = StageArbiter.resolve(current: cur, waiting: wait, event: .approvalResolved(id: x.id)); cur = d.occupant; wait = d.waiting
        }
        #expect(order == ["b", "a", "c"])
        #expect(cur == .none)
    }

    // MARK: 行 5 / 6：用户在审批期间 Keep / Ask
    @Test func userSentWhileApprovalPendingLeavesStageUnchanged() {
        let a = appr("a")
        let d = StageArbiter.resolve(current: .approval(a), event: .userSent)
        #expect(d.occupant == .approval(a) && d.demoted == nil)
    }

    @Test func askDuringApprovalWaitsBehindIt() {
        let a = appr("a")
        let answer = ans(.thinking(step: 1, notes: 0))
        let d1 = StageArbiter.resolve(current: .approval(a), event: .askStarted(answer))
        #expect(d1.occupant == .approval(a) && d1.waiting == [.answer(answer)])
        let d2 = StageArbiter.resolve(current: d1.occupant, waiting: d1.waiting, event: .approvalResolved(id: "a"))       // 批准后答案接管
        #expect(d2.occupant == .answer(answer))
    }

    @Test func approvalsBeatWaitingAnswers() {
        let a = appr("a"), b = appr("b", risk: 2)
        let answer = ans(.done)
        let d = StageArbiter.resolve(current: .approval(a), waiting: [.answer(answer), .approval(b)], event: .approvalResolved(id: "a"))
        #expect(d.occupant == .approval(b) && d.waiting == [.answer(answer)])
    }

    // MARK: 行 7-9：批准 / 拒绝 / 过期 -> 下一个
    @Test func expiredWaitingApprovalJustLeavesTheQueue() {
        let a = appr("a"), b = appr("b")
        let d = StageArbiter.resolve(current: .approval(a), waiting: [.approval(b)], event: .approvalResolved(id: "b"))
        #expect(d.occupant == .approval(a) && d.waiting.isEmpty)
    }

    // MARK: 永不挤掉录音
    @Test func nothingDisplacesRecording() {
        let events: [StageEvent] = [.approvalArrived(appr("a")), .askStarted(ans(.streaming)), .notice(notice), .greeting(greet), .userSent]
        for e in events {
            let d = StageArbiter.resolve(current: .recording(rec), event: e)
            #expect(d.occupant == .recording(rec))
            #expect(d.demoted == nil)
        }
    }

    @Test func recordingStartDisplacesButKeepsApprovalQueued() {
        let a = appr("a")
        let d = StageArbiter.resolve(current: .approval(a), event: .recordingStarted(rec))
        #expect(d.occupant == .recording(rec) && d.waiting == [.approval(a)] && d.demoted == nil)
        let g = StageArbiter.resolve(current: .answer(ans(.done)), event: .recordingStarted(rec))
        #expect(g.occupant == .recording(rec) && g.demoted == .answer(ans(.done)))
    }

    // MARK: 问候 / 通知 / 用户发送
    @Test func greetingOnlyOnEmptyStage() {
        #expect(StageArbiter.resolve(current: .none, event: .greeting(greet)).occupant == .greeting(greet))
        let cur = StageOccupant.answer(ans(.done))
        #expect(StageArbiter.resolve(current: cur, event: .greeting(greet)).occupant == cur)
    }

    @Test func noticeReplacesAnswerButNotApproval() {
        let ansDone = StageOccupant.answer(ans(.done))
        let d = StageArbiter.resolve(current: ansDone, event: .notice(notice))
        #expect(d.occupant == .notice(notice) && d.demoted == ansDone)
        let ap = StageOccupant.approval(appr("a"))
        let d2 = StageArbiter.resolve(current: ap, event: .notice(notice))
        #expect(d2.occupant == ap && d2.waiting == [.notice(notice)])
    }

    @Test func userSentDemotesFinishedThings() {
        let cur = StageOccupant.answer(ans(.done))
        let d = StageArbiter.resolve(current: cur, event: .userSent)
        #expect(d.occupant == .none && d.demoted == cur)
        #expect(StageArbiter.resolve(current: .none, event: .userSent).demoted == nil)
        let g = StageArbiter.resolve(current: .greeting(greet), event: .userSent)
        #expect(g.occupant == .none && g.demoted == .greeting(greet))
    }

    @Test func askReplacesFinishedAnswer() {
        let old = StageOccupant.answer(ans(.done))
        let n = ans(.thinking(step: 1, notes: 0))
        let d = StageArbiter.resolve(current: old, event: .askStarted(n))
        #expect(d.occupant == .answer(n) && d.demoted == old)
    }

    // MARK: 优先级
    @Test func rankOrder() {
        let order: [StageOccupant] = [.recording(rec), .approval(appr("a")), .answer(ans(.done)), .notice(notice), .greeting(greet), .none]
        #expect(order.map(\.rank) == [5, 4, 3, 2, 1, 0])
    }
}
