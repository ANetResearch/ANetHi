import Foundation
import HiCore
import Testing
@testable import HiIntent

/// Round 7 voice: the intent model's reading of a partial transcript -> how long the silence must be before it ends.
@Suite struct SaidCompletenessTests {
    private func verdict(_ text: String, _ mode: [IntentMode: Double], stage: StageKind = .empty) -> UtteranceEndpointer.Verdict {
        let d = IntentDecision(mode: HeadResult(probabilities: mode), place: HeadResult(probabilities: [.phone: 0.9, .computer: 0.1]),
                               affirm: HeadResult(probabilities: [.yes: 0.1, .no: 0.1, .other: 0.8]), source: .jev)
        let ctx = DecisionContext(via: .voice, stage: stage, stageAge: .now, agents: .phone, text: text)
        let r = IntentPolicy().resolve(decision: d, context: ctx)
        return SaidCompleteness.verdict(text: text, resolved: r, now: Date(timeIntervalSince1970: 1_800_000_000))
    }

    @Test func confidentRequestsAreComplete() {
        #expect(verdict("30秒后提醒我", [.remind: 0.97]) == .complete)
        #expect(verdict("remind me in 30 seconds", [.remind: 0.95]) == .complete)
        #expect(verdict("帮我调研一下康冠科技，形成一份报告", [.task: 0.99]) == .complete)
        #expect(verdict("我上次停车在哪", [.recall: 0.9]) == .complete)
        #expect(verdict("切换到中文", [.app: 0.9]) == .complete)
        #expect(verdict("可以", [.reply: 0.9], stage: .approval) == .complete)
    }

    @Test func notYetComplete() {
        #expect(verdict("提醒我", [.remind: 0.9]) == .uncertain)                   // no time yet
        #expect(verdict("帮我调研一下", [.task: 0.95]) == .uncertain)              // a bare verb: what?
        #expect(verdict("帮我调研", [.task: 0.95]) == .uncertain)
        #expect(verdict("停车在B2-35", [.note: 0.95]) == .uncertain)              // a memo is open-ended
        #expect(verdict("explain HPKE", [.chat: 0.45, .recall: 0.3, .note: 0.25]) == .uncertain)    // a guess
        #expect(verdict("remind me to call mom and", [.remind: 0.9]) == .unfinished)
        #expect(verdict("帮我调研一下康冠科技，", [.task: 0.99]) == .unfinished)
    }
}
