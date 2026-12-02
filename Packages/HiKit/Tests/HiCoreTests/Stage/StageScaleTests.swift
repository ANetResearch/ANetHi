import Foundation
import Testing
@testable import HiCore

@Suite struct StageScaleTests {
    @Test func thresholdsAreInclusiveAtTheUpperEdge() {
        #expect(StageScale.size(forLength: 0) == .stage)
        #expect(StageScale.size(forLength: 120) == .stage)
        #expect(StageScale.size(forLength: 120.1) == .m)
        #expect(StageScale.size(forLength: 260) == .m)
        #expect(StageScale.size(forLength: 261) == .l)
        #expect(StageScale.size(forLength: 520) == .l)
        #expect(StageScale.size(forLength: 521) == .xl)
    }

    @Test func cjkIsWeightedOnePointSix() {
        #expect(StageScale.weightedLength("abc") == 3)
        #expect(StageScale.weightedLength("你好") == 3.2)
        // 75 个汉字 = 120 -> 仍是 Stage；76 个 = 121.6 -> M
        #expect(StageScale.size(forLength: StageScale.weightedLength(String(repeating: "字", count: 75))) == .stage)
        #expect(StageScale.size(forLength: StageScale.weightedLength(String(repeating: "字", count: 76))) == .m)
        // 混排：40 汉字 (64) + 56 拉丁 = 120
        #expect(abs(StageScale.weightedLength(String(repeating: "字", count: 40) + String(repeating: "a", count: 56)) - 120) < 0.0001)
    }

    @Test func neverStepsUp() {
        var s: StageSize = .stage
        var seen: [StageSize] = []
        for n in [10, 130, 300, 600, 50, 5] {
            s = StageScale.next(current: s, text: String(repeating: "a", count: n))
            seen.append(s)
        }
        #expect(seen == [.stage, .m, .l, .xl, .xl, .xl])
        #expect(seen == seen.sorted())
    }

    @Test func answerStartsAtM() {
        #expect(StageScale.next(current: .m, text: "Hi", floor: StageScale.answerFloor) == .m)
        #expect(StageScale.next(current: .stage, text: "Hi", floor: StageScale.answerFloor) == .m)
        #expect(StageScale.next(current: .m, text: String(repeating: "a", count: 300), floor: StageScale.answerFloor) == .l)
    }

    @Test func approvalSentenceSize() {
        #expect(StageScale.approvalSize("Send the draft to Aria's agent?") == .stage)
        #expect(StageScale.approvalSize(String(repeating: "x", count: 121)) == .m)
    }

    @Test func pointValues() {
        #expect(StageSize.allCases.map(\.points) == [32, 28, 24, 22])
        #expect(StageSize.allCases.map(\.leading) == [40, 38, 34, 32])
    }
}
