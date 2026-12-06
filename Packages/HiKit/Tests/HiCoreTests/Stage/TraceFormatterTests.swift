import Foundation
import Testing
@testable import HiCore

@Suite struct TraceFormatterTests {
    let t0 = Date(timeIntervalSince1970: 1_000)

    @Test func truncatesToLimitWithEllipsis() {
        let s = TraceFormatter.truncate(String(repeating: "a", count: 60))
        #expect(s.count == 49 && s.hasSuffix("…"))
        #expect(TraceFormatter.truncate("short") == "short")
        #expect(TraceFormatter.truncate(String(repeating: "a", count: 48)).count == 48)
    }

    @Test func truncateIsGraphemeSafeAndCJK() {
        let cjk = String(repeating: "字", count: 60)
        #expect(TraceFormatter.truncate(cjk).count == 49)
        let combining = String(repeating: "e\u{0301}", count: 60)       // 组合字符：一个字素簇 = 两个标量
        let out = TraceFormatter.truncate(combining)
        #expect(out.count == 49)
        #expect(out.dropLast().allSatisfy { $0 == "e\u{0301}" })
    }

    @Test func collapsesNewlines() {
        #expect(TraceFormatter.truncate("a\nb\n\nc") == "a b c")
    }

    @Test func budgetsPerVerb() {
        let q = String(repeating: "q", count: 80)
        let s = TraceFormatter.sentence("trace.asked", body: q, budget: .asked)
        #expect(s.key == "trace.asked")
        if case .text(let t)? = s.args.first { #expect(t.count == 37) } else { Issue.record("no arg") }
        let k = TraceFormatter.sentence("trace.kept.note", body: q, budget: .kept)
        if case .text(let t)? = k.args.first { #expect(t.count == 29) } else { Issue.record("no arg") }
    }

    private func kept(_ id: String, glyph: TraceGlyph, at: TimeInterval) -> TraceItem {
        TraceItem(id: id, glyph: glyph, text: .home(glyph == .screenshot ? "trace.kept.screenshot" : "trace.kept.note", .text("x")), at: t0.addingTimeInterval(at))
    }

    @Test func coalescesWithinEightSeconds() {
        let a = kept("1", glyph: .note, at: 0)
        let b = kept("2", glyph: .note, at: 8)
        let m = TraceFormatter.coalesce(previous: a, new: b)
        #expect(m?.count == 2)
        #expect(m?.text.key == "trace.kept.n")
        #expect(m?.mergedIDs == ["1", "2"])
        let c = kept("3", glyph: .note, at: 15)
        #expect(TraceFormatter.coalesce(previous: m!, new: c)?.count == 3)
        #expect(TraceFormatter.coalesce(previous: m!, new: c)?.mergedIDs == ["1", "2", "3"])
    }

    @Test func screenshotsCoalesceToShotsKey() {
        let a = kept("1", glyph: .screenshot, at: 0)
        let b = kept("2", glyph: .screenshot, at: 3)
        let m = TraceFormatter.coalesce(previous: a, new: b)
        #expect(m?.text.key == "trace.kept.shots")
        #expect(m?.text.args == [.int(2)])
    }

    @Test func doesNotCoalesceAcrossWindowKindOrNonKept() {
        #expect(TraceFormatter.coalesce(previous: kept("1", glyph: .note, at: 0), new: kept("2", glyph: .note, at: 8.5)) == nil)
        #expect(TraceFormatter.coalesce(previous: kept("1", glyph: .note, at: 0), new: kept("2", glyph: .screenshot, at: 1)) == nil)
        let asked = TraceItem(id: "q", glyph: .ask, text: .home("trace.asked", .text("a")), at: t0)
        let asked2 = TraceItem(id: "q2", glyph: .ask, text: .home("trace.asked", .text("b")), at: t0.addingTimeInterval(1))
        #expect(TraceFormatter.coalesce(previous: asked, new: asked2) == nil)
        // 时间倒流不合并
        #expect(TraceFormatter.coalesce(previous: kept("1", glyph: .note, at: 5), new: kept("2", glyph: .note, at: 1)) == nil)
    }

    @Test func everyGlyphHasALucideName() {
        for g in TraceGlyph.allCases { #expect(!g.lucideName.isEmpty) }
    }

    @Test func aKeptReportIsNamedWithoutMarkup() {
        let k = TraceFormatter.sentence("trace.kept.note", body: "# Kangguan Technology\n\n**Revenue** grew", budget: .kept)
        guard case .text(let t)? = k.args.first else { Issue.record("shape: \(k)"); return }
        #expect(!t.contains("#") && !t.contains("**"))
        #expect(t.hasPrefix("Kangguan Technology"))
    }
}
