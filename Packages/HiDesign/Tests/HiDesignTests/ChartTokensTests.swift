import Foundation
import Testing
@testable import HiDesign

@MainActor @Suite struct ChartTokensTests {
    @Test func ladderHasSevenStepsDarkestFirstInLight() {
        let l = HiChartTokens.lightLadder.map(HiChartTokens.luminance)
        #expect(HiChartTokens.lightLadder.count == 7)
        #expect(l == l.sorted())                               // 浅色：最深（最小亮度）在前，逐级变亮
    }

    @Test func darkLadderIsTheReverseOrder() {
        let d = HiChartTokens.darkLadder.map(HiChartTokens.luminance)
        #expect(d == d.sorted(by: >))                          // 深色：最亮（= 最重要）在前，逐级变暗
        #expect(HiChartTokens.darkLadder[0] == 0xFAFAFA && HiChartTokens.lightLadder[0] == 0x0A0A0A)
        #expect(HiChartTokens.darkLadder[6] == 0x404040 && HiChartTokens.lightLadder[6] == 0xE5E5E5)
    }

    @Test func dataMarksHaveThreeToOneAgainstBackground() {
        // 墨阶 0…3 是承载数据的标记：对背景 ≥ 3:1（WCAG 非文本对比）。4…6 只做装饰（网格、空点、次要系列的底色），从不单独承载信息。
        for i in 0...3 {
            #expect(HiChartTokens.contrast(HiChartTokens.lightLadder[i], HiChartTokens.lightBackground) >= 3, "light step \(i)")
            #expect(HiChartTokens.contrast(HiChartTokens.darkLadder[i], HiChartTokens.darkBackground) >= 3, "dark step \(i)")
        }
    }

    @Test func contrastDecreasesDownTheLadder() {
        let c = HiChartTokens.lightLadder.map { HiChartTokens.contrast($0, HiChartTokens.lightBackground) }
        #expect(c == c.sorted(by: >))
        let d = HiChartTokens.darkLadder.map { HiChartTokens.contrast($0, HiChartTokens.darkBackground) }
        #expect(d == d.sorted(by: >))
    }

    @Test func fiveStepPicksZeroOneThreeFourSix() {
        #expect(HiChartTokens.fiveStep == [0, 1, 3, 4, 6])
    }

    @Test func lineWeightsAndTiming() {
        #expect(HiChartTokens.hairline == 0.6 && HiChartTokens.grid == 0.5 && HiChartTokens.glance == 2)
        #expect(HiChartTokens.minBarWidth >= 6)
        #expect(HiChartTokens.reveal == 0.5 && HiChartTokens.barStagger == 0.04 && HiChartTokens.dotStagger == 0.012)
    }

    @Test func numberFormat() {
        #expect(HiChartFormat.plain(412) == "412")
        #expect(HiChartFormat.plain(9999) == "9999")
        #expect(HiChartFormat.plain(12_400) == "12.4k")
        #expect(HiChartFormat.plain(20_000) == "20k")
        #expect(HiChartFormat.plain(-5) == "\u{2212}5")           // 真正的减号
        #expect(HiChartFormat.plain(2.5) == "2.5")
    }

    @Test func waffleAlwaysFillsHundredCells() {
        for parts in [[("a", 50), ("b", 30), ("c", 20)], [("a", 1), ("b", 1), ("c", 1)], [("a", 7)], [("a", 0), ("b", 3)]] {
            #expect(HiDotWaffle.cells(parts).count == 100)
        }
        let c = HiDotWaffle.cells([("a", 1), ("b", 1), ("c", 1)])
        #expect(Set(c).count == 3)
        #expect(c.filter { $0 == 0 }.count >= 33)
    }

    @Test func heatCalendarGridAlignsWeeks() {
        var cal = Calendar(identifier: .gregorian); cal.firstWeekday = 1; cal.timeZone = TimeZone(identifier: "UTC")!
        let d0 = cal.date(from: DateComponents(year: 2026, month: 12, day: 2))!      // 周三
        let days = (0..<15).compactMap { cal.date(byAdding: .day, value: $0, to: d0) }
        let g = HiHeatCalendar.grid(days: days, calendar: cal)
        #expect(g.cells.first?.row == 3 && g.cells.first?.col == 0)
        #expect(g.columns == 3)
        #expect(Set(g.cells.map(\.row)) == Set(0...6))
    }

    @Test func bezierEaseEndpointsAndMonotone() {
        let e = HiBezierEase.smoothOut
        #expect(e.value(0) == 0 && e.value(1) == 1)
        var last = 0.0
        for k in 1...20 { let v = e.value(Double(k) / 20); #expect(v >= last - 1e-9); last = v }
        #expect(e.value(0.5) > 0.5)                               // smooth-out：前快后慢
    }
}
