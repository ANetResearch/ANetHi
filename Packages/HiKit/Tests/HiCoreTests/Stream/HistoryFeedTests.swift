import Foundation
import Testing
@testable import HiCore

/// Home history (round 6, owner item 5): paging the vault backwards, newest page first, nothing missed or repeated; the timeline merge.
@Suite struct HistoryFeedTests {
    let t0 = Date(timeIntervalSince1970: 1_780_000_000)
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Shanghai")!; return c }

    func vault() throws -> Vault {
        try Vault(directory: FileManager.default.temporaryDirectory.appendingPathComponent("history-\(UUID().uuidString)"))
    }

    /// `n` notes, asks and tasks over several days, one every 7 minutes, mixed.
    func seed(_ v: Vault, _ n: Int) throws -> [String] {
        var ids: [String] = []
        for i in 0..<n {
            let at = t0.addingTimeInterval(-Double(i) * 420)
            switch i % 5 {
            case 3:
                let a = AskRecord(id: "ask_\(i)", question: "q\(i)", answer: "a\(i)", state: .done, createdAt: at)
                try v.upsert(a); ids.append(a.id)
            case 4:
                let t = TaskRecord(id: "task_\(i)", title: "t\(i)", state: .done, createdAt: at)
                try v.upsert(t); ids.append(t.id)
            default:
                let m = MemoryItem(id: "mem_\(i)", kind: .text, capturedAt: at, entry: .hiInput, userText: "note \(i)")
                try v.upsert(m); ids.append(m.id)
            }
        }
        return ids
    }

    @Test func pagesWalkBackOnceThroughEverything() throws {
        let v = try vault()
        let ids = try seed(v, 1203)
        let feed = HistoryFeed(vault: v)
        var seen: [HistoryItem] = []
        var before: Date? = nil
        var pages = 0
        repeat {
            let p = feed.page(before: before, limit: 60)
            #expect(p.items.count >= 1)
            if let last = seen.last, let first = p.items.first { #expect(first.at < last.at) }      // strictly older than the last page
            seen += p.items
            before = p.next
            pages += 1
        } while before != nil && pages < 100
        #expect(pages == 21)
        #expect(seen.count == ids.count)
        #expect(Set(seen.map(\.id)) == Set(ids))
        #expect(seen.map(\.at) == seen.map(\.at).sorted(by: >))                                     // newest first throughout
    }

    @Test func aPageNeverSplitsOneMoment() throws {
        let v = try vault()
        // 5 rows at the very same time sit across the page edge (limit 3).
        for i in 0..<5 { try v.upsert(MemoryItem(id: "mem_same\(i)", kind: .text, capturedAt: t0, entry: .hiInput, userText: "s\(i)")) }
        try v.upsert(MemoryItem(id: "mem_old", kind: .text, capturedAt: t0.addingTimeInterval(-60), entry: .hiInput, userText: "old"))
        let feed = HistoryFeed(vault: v)
        let p1 = feed.page(before: nil, limit: 3)
        #expect(p1.items.count == 5)
        let p2 = feed.page(before: p1.next, limit: 3)
        #expect(p2.items.map(\.id) == ["mem_old"])
        #expect(p2.next == nil)
    }

    @Test func deletedAndInternalRowsAreNotHistory() throws {
        let v = try vault()
        try v.upsert(MemoryItem(id: "mem_gone", kind: .text, capturedAt: t0, entry: .hiInput, userText: "x", deletedAt: t0))
        try v.upsert(AskRecord(id: "ask_gone", question: "q", state: .done, deletedAt: t0, createdAt: t0))
        try v.upsert(TaskRecord(id: "hrun_abc", title: "internal", createdAt: t0))
        try v.upsert(MemoryItem(id: "mem_ok", kind: .text, capturedAt: t0, entry: .hiInput, userText: "kept"))
        #expect(HistoryFeed(vault: v).page(before: nil).items.map(\.id) == ["mem_ok"])
    }

    @Test func sinceReadsTheNewestAgain() throws {
        let v = try vault()
        _ = try seed(v, 30)
        let feed = HistoryFeed(vault: v)
        let edge = t0.addingTimeInterval(-420 * 9)
        let items = feed.since(edge)
        #expect(items.count == 10)
        #expect(items.allSatisfy { $0.at >= edge })
    }

    @Test func rowsSayWhoSaidWhat() throws {
        let note = HistoryFeed.item(MemoryItem(id: "mem_n", kind: .text, capturedAt: t0, entry: .hiInput, userText: "  call Aria  "),
                                    tags: [AnnotationRecord(memoryID: "mem_n", entryRef: "mem_n", kind: .entity, text: "To-do · Fri 09:00")])
        #expect(note.kind == .note && note.said == "call Aria" && note.hi == nil && note.tag == "To-do · Fri 09:00" && note.entryID == "mem_n")

        let report = HistoryFeed.item(MemoryItem(id: "mem_r", kind: .text, capturedAt: t0, entry: .agent, title: "Kangguan Technology: a report",
                                                 contentText: "# Report"))
        #expect(report.kind == .document && report.said == nil && report.hi == "Kangguan Technology: a report")

        let ask = HistoryFeed.item(AskRecord(id: "ask_1", question: "when is the call?", answer: "Friday at 9.", state: .done, createdAt: t0))
        #expect(ask.kind == .ask && ask.said == "when is the call?" && ask.hi == "Friday at 9." && ask.outcome == .done)

        let long = String(repeating: "a", count: 1000)
        let clipped = HistoryFeed.item(MemoryItem(kind: .text, capturedAt: t0, entry: .hiInput, userText: long))
        #expect(clipped.said?.count == HistoryFeed.saidBudget + 1)

        let photo = HistoryFeed.item(MemoryItem(id: "mem_p", kind: .photo, capturedAt: t0, entry: .camera, title: "Whiteboard"))
        #expect(photo.kind == .photo && photo.said == nil && photo.label == "Whiteboard")
    }

    // MARK: Timeline

    @Test func timelineGroupsByDayOldestFirstAndKeepsThePresentOut() {
        let day1 = t0.addingTimeInterval(-86_400)
        let stored = [
            HistoryItem(id: "mem_b", at: t0, kind: .note, said: "b"),
            HistoryItem(id: "mem_a", at: day1, kind: .note, said: "a"),
            HistoryItem(id: "ask_now", at: t0.addingTimeInterval(60), kind: .ask, said: "q"),
        ]
        let days = HistoryTimeline.days(stored: stored, extras: [], oldestLoaded: nil, excluding: ["ask_now"], calendar: cal)
        #expect(days.count == 2)
        #expect(days.map { $0.items.map(\.id) } == [["mem_a"], ["mem_b"]])
        #expect(days[0].date < days[1].date)
        #expect(days[1].id == StreamProjector.dayID(cal.startOfDay(for: t0), cal))
    }

    @Test func extrasWaitForTheirPageAndReplaceTheirKeptCopy() {
        let stored = [
            HistoryItem(id: "mem_x", at: t0, kind: .note, said: "x"),
            HistoryItem(id: "mem_loc_1", at: t0.addingTimeInterval(30), kind: .result, hi: "kept result"),
        ]
        let run = HistoryItem(id: "loc_1", at: t0.addingTimeInterval(10), kind: .run, said: "research", hi: "done")
        let oldRun = HistoryItem(id: "loc_0", at: t0.addingTimeInterval(-86_400 * 30), kind: .run, said: "old")
        let days = HistoryTimeline.days(stored: stored, extras: [run, oldRun], oldestLoaded: t0, excluding: [], calendar: cal)
        let ids = days.flatMap { $0.items.map(\.id) }
        #expect(ids == ["mem_x", "loc_1"])                       // the old run waits; the kept copy of loc_1 is not repeated
        let all = HistoryTimeline.days(stored: stored, extras: [run, oldRun], oldestLoaded: nil, excluding: [], calendar: cal)
        #expect(all.flatMap { $0.items.map(\.id) }.first == "loc_0")
    }
}
