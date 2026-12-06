import Foundation
import Testing
@testable import HiCore

/// Doc 35 section 2.4: the Stage picks `display` / `title` / `body` by a line budget (3 lines, 6 lines); fallback weights without
/// measurement; only steps down.
@Suite struct StageScaleTests {
    @Test func fallbackThresholdsAreInclusiveAtTheUpperEdge() {
        #expect(StageScale.role(for: String(repeating: "a", count: 0)) == .display)
        #expect(StageScale.role(for: String(repeating: "a", count: 80)) == .display)
        #expect(StageScale.role(for: String(repeating: "a", count: 81)) == .title)
        #expect(StageScale.role(for: String(repeating: "a", count: 200)) == .title)
        #expect(StageScale.role(for: String(repeating: "a", count: 201)) == .body)
    }

    @Test func cjkIsWeightedOnePointNineInTheFallback() {
        #expect(abs(StageScale.fallbackLength("你好") - 3.8) < 0.0001)
        #expect(StageScale.fallbackLength("abc") == 3)
        // 42 ideographs = 79.8 -> display; 43 = 81.7 -> title (about 3 lines of 13 at 28 pt on a 380 pt Stage)
        #expect(StageScale.role(for: String(repeating: "字", count: 42)) == .display)
        #expect(StageScale.role(for: String(repeating: "字", count: 43)) == .title)
        #expect(StageScale.role(for: String(repeating: "字", count: 106)) == .body)
        // CJK punctuation and full-width forms count as CJK
        #expect(TextScript.containsCJK("好。") && TextScript.containsCJK("（a）") && !TextScript.containsCJK("Evening."))
    }

    @Test func theLineBudgetDecidesWhenMeasured() {
        // A fake measure: one line per 10 characters at display, per 14 at title.
        let measure: StageScale.Measure = { t, r in Int((Double(t.count) / (r == .display ? 10 : 14)).rounded(.up)) }
        #expect(StageScale.role(for: String(repeating: "a", count: 30), measure: measure) == .display)    // 3 lines
        #expect(StageScale.role(for: String(repeating: "a", count: 31), measure: measure) == .title)      // 4 lines at display
        #expect(StageScale.role(for: String(repeating: "a", count: 84), measure: measure) == .title)      // 6 lines at title
        #expect(StageScale.role(for: String(repeating: "a", count: 85), measure: measure) == .body)
    }

    @Test func neverStepsUp() {
        var s: StageRole = .display
        var seen: [StageRole] = []
        for n in [10, 130, 300, 600, 50, 5] {
            s = StageScale.next(current: s, text: String(repeating: "a", count: n))
            seen.append(s)
        }
        #expect(seen == [.display, .title, .body, .body, .body, .body])
        #expect(seen == seen.sorted())
    }

    @Test func answersStartAtTitle() {
        #expect(StageScale.answerFloor == .title)
        #expect(StageScale.next(current: .display, text: "Hi", floor: StageScale.answerFloor) == .title)
        #expect(StageScale.next(current: .title, text: String(repeating: "a", count: 300), floor: StageScale.answerFloor) == .body)
    }

    @Test func approvalSentenceStartsAtDisplay() {
        #expect(StageScale.role(for: "Send the draft to Aria's agent?") == .display)
        #expect(StageScale.role(for: String(repeating: "x", count: 121)) == .title)
    }

    @Test func threeRolesLargestFirst() {
        #expect(StageRole.allCases == [.display, .title, .body])
        #expect(StageRole.display < .title && StageRole.title < .body)
    }

    @Test func weightedLengthForPoliciesIsUnchanged() {
        #expect(StageScale.weightedLength("abc") == 3)
        #expect(StageScale.weightedLength("你好") == 3.2)
    }
}
