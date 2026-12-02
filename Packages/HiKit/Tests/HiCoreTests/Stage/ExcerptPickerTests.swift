import Foundation
import Testing
@testable import HiCore

@Suite struct ExcerptPickerTests {
    @Test func picksTheSentenceWithTheMostOverlap() {
        let text = "Lunch with Lao Wang on Thursday. Aria said the deadline moves to Friday. The invoice is paid."
        let p = ExcerptPicker.best(for: "Aria agreed the deadline moved to Friday", in: text)
        #expect(p.excerpt == "Aria said the deadline moves to Friday.")
        #expect(p.matched == "deadline" || p.matched == "friday" || p.matched == "aria")
    }

    @Test func fallsBackToTheFirstSentence() {
        let p = ExcerptPicker.best(for: "zzz", in: "First one. Second one.")
        #expect(p.excerpt == "First one.")
        #expect(p.matched == nil)
    }

    @Test func clipsLongSentencesAroundTheMatch() {
        let long = String(repeating: "filler words here ", count: 20) + "the contract is signed " + String(repeating: "more filler ", count: 20)
        let p = ExcerptPicker.best(for: "contract signed", in: long, limit: 80)
        #expect(p.excerpt.count <= 90)
        #expect(p.excerpt.lowercased().contains("contract"))
        #expect(p.excerpt.hasPrefix("…") && p.excerpt.hasSuffix("…"))
    }

    @Test func cjkUsesBigrams() {
        let p = ExcerptPicker.best(for: "截止日期改到周五了", in: "我周四要去吃饭。老王说截止日期改到周五。完毕。")
        #expect(p.excerpt == "老王说截止日期改到周五。")
        #expect(p.matched != nil)
    }

    @Test func emptyTextGivesEmptyExcerpt() {
        #expect(ExcerptPicker.best(for: "x", in: "").excerpt.isEmpty)
    }
}
