import Foundation
import Testing
@testable import HiCore

@Suite struct StripTargetsTests {
    @Test func beginRule() {
        #expect(StripTargets.beginsHorizontally(dx: -12, dy: 5))
        #expect(!StripTargets.beginsHorizontally(dx: -8, dy: 0))        // 不超过 8
        #expect(!StripTargets.beginsHorizontally(dx: -20, dy: 16))      // 20 < 1.4 × 16
        #expect(StripTargets.beginsHorizontally(dx: -20, dy: 14))
    }

    @Test func commitByDistance() {
        #expect(StripTargets.resolve(startOpen: false, translationX: -64, velocityX: 0))
        #expect(!StripTargets.resolve(startOpen: false, translationX: -63, velocityX: 0))
        #expect(!StripTargets.resolve(startOpen: true, translationX: 64, velocityX: 0))     // 右滑 64 关闭
        #expect(StripTargets.resolve(startOpen: true, translationX: 63, velocityX: 0))
    }

    @Test func commitByPredictedEnd() {
        // 位移只有 30，但速度 -500 pt/s：30 + 112 >= 112
        #expect(StripTargets.resolve(startOpen: false, translationX: -30, velocityX: -500))
        #expect(!StripTargets.resolve(startOpen: false, translationX: -30, velocityX: -200))
        #expect(!StripTargets.resolve(startOpen: true, translationX: 30, velocityX: 500))
        // 反向很快但没有朝目标方向移动：不提交
        #expect(!StripTargets.resolve(startOpen: false, translationX: 10, velocityX: -900))
    }

    @Test func offsetAndRubberBand() {
        #expect(StripTargets.offset(startOpen: false, translationX: -80) == 80)
        #expect(StripTargets.offset(startOpen: true, translationX: 60) == 80)
        // 拉过头：阻力 0.35，上限 36
        #expect(abs(StripTargets.offset(startOpen: false, translationX: -200) - (140 + 60 * 0.35)) < 0.001)
        #expect(StripTargets.offset(startOpen: false, translationX: -1000) == CGFloat(176))
        #expect(StripTargets.offset(startOpen: false, translationX: 1000) == CGFloat(-36))
    }

    @Test func hapticThreshold() {
        #expect(StripTargets.crossedThreshold(from: 60, to: 66))
        #expect(StripTargets.crossedThreshold(from: 70, to: 50))
        #expect(!StripTargets.crossedThreshold(from: 10, to: 20))
    }

    @Test func tabPageBack() {
        #expect(StripTargets.backCommits(dx: 70, dy: 10, predictedDx: 70))
        #expect(!StripTargets.backCommits(dx: 70, dy: 60, predictedDx: 70))     // 竖向占优
        #expect(!StripTargets.backCommits(dx: 40, dy: 0, predictedDx: 80))
        #expect(StripTargets.backCommits(dx: 40, dy: 0, predictedDx: 130))
        #expect(!StripTargets.backCommits(dx: -90, dy: 0, predictedDx: -90))   // 左滑不返回
    }
}

@Suite struct MemoryQueryTests {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; c.firstWeekday = 2; return c
    }()
    /// 2026-12-02 (Wed) 12:00 UTC
    private var now: Date { Date(timeIntervalSince1970: 1_796_212_800) }

    private func comps(_ d: Date) -> (Int, Int, Int) { (cal.component(.year, from: d), cal.component(.month, from: d), cal.component(.day, from: d)) }

    @Test func plainTermsNoRange() {
        let q = MemoryQuery.parse("KV cache", now: now, calendar: cal)
        #expect(q.terms == "KV cache" && q.range == nil && q.kinds.isEmpty && !q.isQuestion)
    }

    @Test func englishOnDate() {
        let q = MemoryQuery.parse("on 12 Nov", now: now, calendar: cal)
        let r = try! #require(q.range)
        #expect(comps(r.lowerBound) == (2026, 11, 12))
        #expect(cal.isDate(r.upperBound, inSameDayAs: r.lowerBound))
        #expect(q.terms.isEmpty)
        let q2 = MemoryQuery.parse("quote Nov 12", now: now, calendar: cal)
        #expect(comps(q2.range!.lowerBound) == (2026, 11, 12) && q2.terms == "quote")
    }

    @Test func clearKeepsDateRange() {
        let q = MemoryQuery.parse("voice last week", now: now, calendar: cal)
        #expect(q.rawWithoutKinds == "last week")
        let q2 = MemoryQuery.parse("quote screenshots", now: now, calendar: cal)
        #expect(q2.rawWithoutKinds == "quote")
    }

    @Test func futureDateWithoutYearMeansLastYear() {
        let q = MemoryQuery.parse("on 25 Dec", now: now, calendar: cal)
        #expect(comps(q.range!.lowerBound) == (2025, 12, 25))
    }

    @Test func lastWeekBothLanguages() {
        let en = MemoryQuery.parse("last week", now: now, calendar: cal)
        let zh = MemoryQuery.parse("上周", now: now, calendar: cal)
        #expect(en.range != nil && en.range == zh.range)
        #expect(comps(en.range!.lowerBound) == (2026, 11, 23))      // 周一
        let withTerms = MemoryQuery.parse("上周 报价", now: now, calendar: cal)
        #expect(withTerms.terms == "报价" && withTerms.range == zh.range)
    }

    @Test func chineseDates() {
        let q = MemoryQuery.parse("11月12日", now: now, calendar: cal)
        #expect(comps(q.range!.lowerBound) == (2026, 11, 12))
        let m = MemoryQuery.parse("10月 发票", now: now, calendar: cal)
        #expect(comps(m.range!.lowerBound) == (2026, 10, 1) && m.terms == "发票")
        #expect(cal.component(.day, from: m.range!.upperBound) == 31)
    }

    @Test func monthNeedsIn() {
        #expect(MemoryQuery.parse("may I ask", now: now, calendar: cal).range == nil)
        #expect(MemoryQuery.parse("in October", now: now, calendar: cal).range != nil)
    }

    @Test func questionAndKinds() {
        let q = MemoryQuery.parse("what did I say about pricing?", now: now, calendar: cal)
        #expect(q.isQuestion)
        let k = MemoryQuery.parse("voice yesterday", now: now, calendar: cal)
        #expect(k.kinds == [.voice] && k.range != nil && k.terms.isEmpty)
        let s = MemoryQuery.parse("截图", now: now, calendar: cal)
        #expect(s.kinds == [.shot])
        let zhQ = MemoryQuery.parse("上周我说了什么？", now: now, calendar: cal)
        #expect(zhQ.isQuestion && zhQ.range != nil)
    }
}

@Suite struct MemoryIndexTests {
    @Test func monthsAndDays() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        func d(_ y: Int, _ m: Int, _ day: Int, _ h: Int = 10) -> Date { cal.date(from: DateComponents(year: y, month: m, day: day, hour: h))! }
        let idx = MemoryIndex.build(dates: [d(2026, 12, 1), d(2026, 12, 1, 15), d(2026, 12, 2), d(2026, 11, 25), d(2026, 11, 25, 9), d(2026, 11, 3), d(2026, 10, 9)], calendar: cal)
        #expect(idx.total == 7)
        #expect(idx.months.map(\.count) == [3, 3, 1])
        #expect(idx.months.first?.start == d(2026, 12, 1, 0))
        let nov = idx.days(in: d(2026, 11, 15), calendar: cal)
        #expect(nov.map(\.count) == [2, 1] && nov.first?.start == d(2026, 11, 25, 0))
    }
}
