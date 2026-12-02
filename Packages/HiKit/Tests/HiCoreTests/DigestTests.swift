import Foundation
import Testing
@testable import HiCore

@Suite("Weekly digests (spec 4.4)")
struct DigestTests {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; c.firstWeekday = 2; return c }
    func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 10) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
    func line(_ id: String, _ at: Date, _ text: String, pinned: Bool = false) -> StreamEntry {
        .line(NoteLineModel(id: id, at: at, text: text, isTruncated: false, lineCount: 1, save: .saved, annotations: [], pinned: pinned, showsTime: true))
    }
    func shot(_ id: String, _ at: Date) -> StreamEntry {
        .slip(SlipModel(id: id, kind: .shot, at: at, sourceIcon: .image, payload: .media(.init(assetPath: nil, processing: false, sourceApp: nil, noText: false))))
    }

    @Test func recentStaysIndividual() {
        let n = day(2026, 12, 2)
        let parts = DigestBuilder.split([line("a", day(2026, 11, 28), "recent"), line("b", day(2026, 12, 1), "today-ish")], now: n, calendar: cal)
        #expect(parts.count == 2)
        for p in parts { if case .week = p { Issue.record("recent entries must not fold") } }
    }

    @Test func oldEntriesFoldByWeek() {
        let n = day(2026, 12, 2)
        let e = [line("a", day(2026, 9, 14), "KV cache notes"), line("b", day(2026, 9, 15), "The quote thread"), shot("c", day(2026, 9, 16)), shot("d", day(2026, 9, 17)),
                 line("e", day(2026, 9, 22), "Another week")]
        let parts = DigestBuilder.split(e, now: n, calendar: cal)
        #expect(parts.count == 2)
        guard case .week(let w1, let es) = parts[0] else { Issue.record("expected week"); return }
        #expect(es.count == 4)
        #expect(w1.pictures == 2)
        #expect(w1.titles == ["KV cache notes", "The quote thread"])
        #expect(w1.id == "digest_2026-09-14")
    }

    @Test func pinnedTitlesWinAndMaxThree() {
        let e = (0..<6).map { line("l\($0)", day(2026, 9, 14 + ($0 % 4)), "Note number \($0)", pinned: $0 == 5) }
        let d = DigestBuilder.digest(for: e, weekStart: day(2026, 9, 14, 0), calendar: cal)!
        #expect(d.titles.count == 3)
        #expect(d.titles.contains("Note number 5"))
    }

    @Test func onlyDayMarkersProduceNoDigest() {
        let db = StreamEntry.dayBreak(DayBreak(id: "day_x", date: day(2026, 9, 14, 0), count: 0, counts: DayCounts(), folded: false, expanded: false, isToday: false))
        let parts = DigestBuilder.split([db], now: day(2026, 12, 2), calendar: cal)
        #expect(parts.count == 1)
        if case .week = parts[0] { Issue.record("no digest for markers only") }
    }
}
