import Foundation
import Testing
@testable import HiCore

@Suite struct AnswerMarkupTests {
    @Test func parsesMarkersByFirstAppearance() {
        let m = AnswerMarkup.parse("Sent on Monday[2], and Aria agreed[1][2].", citationCount: 3)
        let markers = m.tokens.compactMap { t -> [Int]? in if case .marker(let d, let s) = t { [d, s] } else { nil } }
        #expect(markers == [[1, 1], [2, 0], [1, 1]])
        #expect(m.sources == [1, 0])
        #expect(m.plain == "Sent on Monday, and Aria agreed.")
    }

    @Test func outOfRangeBracketsStayText() {
        let m = AnswerMarkup.parse("See [5] and [x].", citationCount: 2)
        // 没有合法角标 -> 来源按顺序补在末尾（2 个），文本里的 [5] [x] 原样保留
        #expect(m.tokens.filter { if case .marker = $0 { true } else { false } }.count == 2)
        #expect(m.plain.contains("[5]") && m.plain.contains("[x]"))
    }

    @Test func listsInsideOneBracket() {
        let m = AnswerMarkup.parse("Both agree[1, 2].", citationCount: 2)
        #expect(m.sources == [0, 1])
    }

    @Test func noMarkersAppendsAllAtTheEnd() {
        let m = AnswerMarkup.parse("It is on Friday.", citationCount: 2)
        let tail = m.tokens.suffix(2)
        #expect(tail.allSatisfy { if case .marker = $0 { true } else { false } })
        #expect(m.sources == [0, 1])
        #expect(AnswerMarkup.parse("Nothing.", citationCount: 0).sources.isEmpty)
    }

    @Test func paragraphsAndWordSpacing() {
        let m = AnswerMarkup.parse("One two\n\nThree", citationCount: 0)
        #expect(m.tokens == [.word("One", space: false), .word("two", space: true), .paragraph, .word("Three", space: false)])
        let single = AnswerMarkup.parse("One\ntwo", citationCount: 0)
        #expect(single.tokens == [.word("One", space: false), .word("two", space: true)])
    }

    @Test func cjkSplitsPerCharacterAndGluesClosers() {
        let m = AnswerMarkup.parse("你答应小米[1]。", citationCount: 1)
        #expect(m.tokens == [.char("你", space: false), .char("答", space: false), .char("应", space: false), .char("小", space: false), .char("米", space: false),
                             .marker(display: 1, source: 0), .glue("。")])
    }

    @Test func mixedLatinAndCjk() {
        let m = AnswerMarkup.parse("把 KV Cache 命中率", citationCount: 0)
        #expect(m.tokens.first == .char("把", space: false))
        #expect(m.tokens.contains(.word("KV", space: true)))
        #expect(m.tokens.contains(.char("命", space: true)))
    }
}
