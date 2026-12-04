import Foundation
import Testing
@testable import HiCore

@Suite struct CardVaultTests {
    let vault: Vault
    let cards: CardVault
    let cal: Calendar
    let t0 = Date(timeIntervalSince1970: 1_796_371_200)   // 2026-12-04 08:00 UTC

    init() throws {
        vault = try Vault(directory: FileManager.default.temporaryDirectory.appendingPathComponent("cv-\(UUID())"))
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        cal = c
        cards = CardVault(vault: vault, calendar: c)
    }

    func row(_ id: String, item: String, at: Date, state: CardState = .painting, turns: [String] = [], run: String? = nil) -> CardVault.Row {
        CardVault.Row(id: id, itemID: item, title: "Early start", kind: .remind, palette: .dawn, scene: "an alarm clock on a sunny sill", lang: "en",
                      state: state, turnIDs: turns, sourceRun: run, createdAt: at)
    }

    @Test func insertUpdateAndVersionedImage() throws {
        try cards.insert(row("card_a", item: "mem_a", at: t0))
        #expect(cards.row("card_a")?.state == .painting)
        #expect(cards.today(now: t0).map(\.id) == ["card_a"])
        #expect(cards.today(now: t0).first?.imageURL == nil)
        let u1 = try cards.storeImage("card_a", data: Data(repeating: 1, count: 100), fileExtension: "heic", now: t0)
        #expect(u1.lastPathComponent == "card_a-1.heic")
        #expect(u1.path.contains("/files/cards/2026-12/"))
        #expect(FileManager.default.fileExists(atPath: u1.path))
        var r = try #require(cards.row("card_a"))
        #expect(r.state == .ready && r.version == 1 && r.bytes == 100 && r.imagePath == "cards/2026-12/card_a-1.heic")
        // Paint again: a new file name, the old file deleted, imageURL changes.
        try cards.beginRepaint("card_a")
        #expect(cards.row("card_a")?.state == .painting)
        #expect(cards.today(now: t0).first?.imageURL == u1, "the old picture stays while painting again")
        let u2 = try cards.storeImage("card_a", data: Data(repeating: 2, count: 50), fileExtension: "heic", now: t0)
        #expect(u2 != u1 && u2.lastPathComponent == "card_a-2.heic")
        #expect(!FileManager.default.fileExists(atPath: u1.path))
        r = try #require(cards.row("card_a"))
        #expect(r.version == 2 && r.bytes == 50)
        #expect(cards.today(now: t0).first?.imageURL == u2)
        #expect(cards.totalBytes() == 50)
        try cards.setState("card_a", .failed, failure: .refused)
        #expect(cards.row("card_a")?.failure == .refused)
        #expect(try cards.noteRetry("card_a") == 1)
    }

    @Test func daysGroupByLocalDay() throws {
        // 2026-12-04 23:30 and 2026-12-05 00:30 in Shanghai.
        let late = cal.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 23, minute: 30))!
        let early = cal.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 0, minute: 30))!
        try cards.insert(row("card_1", item: "mem_1", at: late))
        try cards.insert(row("card_2", item: "mem_2", at: early))
        try cards.insert(row("card_3", item: "mem_3", at: early.addingTimeInterval(60)))
        let d = cards.days()
        #expect(d.map(\.id) == ["2026-12-05", "2026-12-04"])
        #expect(d[0].cards.map(\.id) == ["card_2", "card_3"], "oldest first")
        #expect(d[0].date == cal.startOfDay(for: early))
        #expect(cards.today(now: early).map(\.id) == ["card_2", "card_3"])
        #expect(cards.today(now: late).map(\.id) == ["card_1"])
    }

    @Test func removeAndRestore() throws {
        try cards.insert(row("card_p", item: "mem_p", at: t0))
        try cards.insert(row("card_r", item: "mem_r", at: t0, state: .ready))
        try cards.remove("card_p"); try cards.remove("card_r")
        #expect(cards.today(now: t0).isEmpty)
        // A painting card restores as failed (its task was cancelled), a ready one as it was.
        #expect(try cards.restore("card_p")?.state == .failed)
        #expect(cards.row("card_p")?.failure == .cancelled)
        #expect(try cards.restore("card_r")?.state == .ready)
        #expect(cards.today(now: t0).count == 2)
    }

    /// A paint that ends without a new picture: a first paint is `failed`; Paint again goes back to `ready` with the old picture.
    @Test func endPaintingKeepsAnEarlierPicture() throws {
        try cards.insert(row("card_f", item: "mem_f", at: t0))
        try cards.endPainting("card_f", failure: .server)
        #expect(cards.row("card_f")?.state == .failed && cards.row("card_f")?.failure == .server)
        try cards.insert(row("card_g", item: "mem_g", at: t0))
        let u = try cards.storeImage("card_g", data: Data([1, 2, 3]), fileExtension: "heic", now: t0)
        try cards.beginRepaint("card_g")
        try cards.endPainting("card_g", failure: .offline)
        let g = try #require(cards.row("card_g"))
        #expect(g.state == .ready && g.failure == .offline && g.version == 1 && cards.imageURL(g) == u)
        // Removed during the repaint, then Undo: ready with its picture.
        try cards.beginRepaint("card_g")
        try cards.remove("card_g")
        #expect(try cards.restore("card_g")?.state == .ready)
        #expect(cards.today(now: t0).first { $0.id == "card_g" }?.imageURL == u)
    }

    @Test func softDeletedItemHidesItsCard() throws {
        try vault.upsert(MemoryItem(id: "mem_s", kind: .text, entry: .hiInput, userText: "A quiet thought"))
        try cards.insert(row("card_s", item: "mem_s", at: t0))
        try vault.softDelete(id: "mem_s")
        #expect(cards.today(now: t0).isEmpty)
        try vault.restore(id: "mem_s")
        #expect(cards.today(now: t0).map(\.id) == ["card_s"])
    }

    @Test func relinkByTurnIDsAndRun() throws {
        try cards.insert(row("card_c", item: "chat_b", at: t0, turns: ["chat_a", "chat_b"]))
        try cards.relink(turnID: "chat_a", to: "mem_chat_a")
        #expect(cards.row("card_c")?.itemID == "mem_chat_a")
        try cards.insert(row("card_l", item: "loc_1", at: t0, run: "loc_1"))
        try cards.relink(itemID: "loc_1", to: "mem_kept")
        #expect(cards.row("card_l")?.itemID == "mem_kept")
        #expect(cards.rows(sourceRun: "loc_1").map(\.id) == ["card_l"])
    }

    @Test func sweepLooksOnlyAtMemIDs() throws {
        try vault.upsert(MemoryItem(id: "mem_soft", kind: .text, entry: .hiInput, userText: "soft"))
        try vault.upsert(MemoryItem(id: "mem_live", kind: .text, entry: .hiInput, userText: "live"))
        try cards.insert(row("card_soft", item: "mem_soft", at: t0, state: .ready))
        try cards.insert(row("card_live", item: "mem_live", at: t0, state: .ready))
        try cards.insert(row("card_gone", item: "mem_gone", at: t0, state: .ready))
        try cards.insert(row("card_chat", item: "chat_x", at: t0, state: .ready))
        try cards.insert(row("card_loc", item: "loc_x", at: t0, state: .ready))
        let u = try cards.storeImage("card_gone", data: Data([1]), fileExtension: "heic")
        try vault.softDelete(id: "mem_soft")
        let swept = cards.sweep()
        #expect(swept == ["card_gone"])
        #expect(!FileManager.default.fileExists(atPath: u.path))
        #expect(cards.row("card_soft") != nil, "a soft-deleted item keeps its card (hidden)")
        #expect(cards.row("card_chat") != nil && cards.row("card_loc") != nil, "chat_ and loc_ cards are never swept")
        #expect(cards.row("card_live") != nil)
        // Purging the soft-deleted memory sweeps its card on the next pass.
        try vault.delete(id: "mem_soft")
        #expect(cards.sweep() == ["card_soft"])
    }

    @Test func countersAndPending() throws {
        #expect(cards.attempts(on: "2026-12-04") == 0)
        try cards.incrementAttempts(on: "2026-12-04"); try cards.incrementAttempts(on: "2026-12-04")
        #expect(cards.attempts(on: "2026-12-04") == 2)
        #expect(cards.attempts(on: "2026-12-05") == 0)
        try cards.incrementSent(on: "2026-12-04")
        #expect(cards.sent(on: "2026-12-04") == 1)
        #expect(cards.lastEnqueuedAt == nil)
        try cards.setLastEnqueued(t0)
        #expect(cards.lastEnqueuedAt == t0)
        let p = CardVault.Pending(trigger: .note, itemID: "mem_p", offered: [.idea, .note], dueAt: t0, recordedAt: t0)
        try cards.savePending(p)
        #expect(cards.pending() == [p])
        cards.removePending(itemID: "mem_p")
        #expect(cards.pending().isEmpty)
        #expect(!cards.privacyNoteShown)
        try cards.markPrivacyNoteShown()
        #expect(cards.privacyNoteShown)
    }

    @Test func removeAllEmptiesTheTable() throws {
        try cards.insert(row("card_1", item: "mem_1", at: t0))
        let u = try cards.storeImage("card_1", data: Data([1, 2]), fileExtension: "heic")
        try cards.removeAll()
        #expect(cards.allRows().isEmpty)
        #expect(cards.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: u.path))
    }

    @Test func usedToday() throws {
        try cards.insert(row("card_1", item: "mem_1", at: t0))
        var r = row("card_2", item: "mem_2", at: t0.addingTimeInterval(60)); r.palette = .rose; r.scene = "two chairs by an open window"
        try cards.insert(r)
        let u = cards.usedToday(now: t0)
        #expect(u.palettes == [.dawn, .rose])
        #expect(u.scenes == ["an alarm clock on a sunny sill", "two chairs by an open window"])
    }
}
