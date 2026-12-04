import Foundation
import Testing
import HiCore
@testable import ANetHi

/// Doc 31 6.1: the painter completes without UI (background relaunch) and rebuilds lost work from the DB (reconcile).
@Suite(.serialized) struct CardPainterSessionTests {
    nonisolated final class Seen: @unchecked Sendable { var state: CardState?; var fileExists = false; var called = false }

    @Test func backgroundRelaunchCompletesAndCallsTheHandlerAfterTheWrite() async throws {
        let cards = try CardTestFixtures.vault()
        let clock = CardClock(Date(timeIntervalSince1970: 1_796_356_800))
        try cards.vault.upsert(MemoryItem(id: "mem_bg", kind: .text, entry: .hiInput, userText: "A quiet thought"))
        try cards.insert(CardVault.Row(id: "card_bg", itemID: "mem_bg", title: "A small idea", kind: .idea, palette: .harbor,
                                       scene: "a jar of brushes beside a sheet of wet paper", lang: "en", createdAt: clock.now))
        let transfer = FakeTransfer()
        transfer.live = ["card_bg"]                   // the system still holds the task
        let painter = CardTestFixtures.painter(cards: cards, clock: clock, transfer: transfer)
        let seen = Seen()
        // handleEventsForBackgroundURLSession -> attach (activates the session; nothing re-sent: the task is live).
        painter.attach {
            let r = cards.row("card_bg")
            seen.state = r?.state
            seen.fileExists = r.flatMap { cards.imageURL($0) }.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            seen.called = true
        }
        #expect(transfer.uploads.isEmpty)
        painter.didReceive(CardTestFixtures.pngBase64Response(), cardID: "card_bg")
        painter.didComplete(cardID: "card_bg", isDownload: false, status: 200, headers: [:], downloaded: nil, error: nil)
        #expect(!seen.called, "the handler waits for urlSessionDidFinishEvents")
        painter.didFinishEvents()
        for _ in 0..<50 where !seen.called { try await Task.sleep(for: .milliseconds(20)) }
        #expect(seen.called)
        #expect(seen.state == .ready)
        #expect(seen.fileExists)
        #expect(!FileManager.default.fileExists(atPath: painter.respURL("card_bg").path), "job files deleted")
    }

    @Test func reconcileAfterForceQuitRebuildsTheBodyFromTheRow() throws {
        let cards = try CardTestFixtures.vault()
        let clock = CardClock(Date(timeIntervalSince1970: 1_796_356_800))
        try cards.vault.upsert(MemoryItem(id: "mem_fq", kind: .text, entry: .hiInput, userText: "A quiet thought"))
        try cards.insert(CardVault.Row(id: "card_fq", itemID: "mem_fq", title: "Early start", kind: .remind, palette: .dawn,
                                       scene: "an alarm clock on a sunny sill", lang: "en", createdAt: clock.now))
        let transfer = FakeTransfer()                 // force-quit: the system cancelled every task
        let painter = CardTestFixtures.painter(cards: cards, clock: clock, transfer: transfer)
        painter.activate()
        // Caches purged: the job directory and its body are gone.
        try? FileManager.default.removeItem(at: painter.bodyURL("card_fq").deletingLastPathComponent())
        transfer.live = []
        let before = transfer.uploads.count
        painter.reconcile()
        #expect(transfer.uploads.count == before + 1)
        let u = try #require(transfer.uploads.last)
        #expect(u.cardID == "card_fq")
        #expect(u.body == GravitexClient(baseURL: "https://img.example", model: nil)!.body(scene: "an alarm clock on a sunny sill", palette: .dawn))
        // A stray response file with no row is deleted.
        try Data([1]).write(to: painter.respURL("card_gone"))
        painter.reconcile()
        #expect(!FileManager.default.fileExists(atPath: painter.respURL("card_gone").path))
    }

    @Test func urlResponseBecomesADownload() throws {
        let cards = try CardTestFixtures.vault()
        let clock = CardClock(Date(timeIntervalSince1970: 1_796_356_800))
        try cards.vault.upsert(MemoryItem(id: "mem_u", kind: .text, entry: .hiInput, userText: "A quiet thought"))
        try cards.insert(CardVault.Row(id: "card_u", itemID: "mem_u", title: "Night garage", kind: .note, palette: .ink,
                                       scene: "a lamp in a quiet garage", lang: "en", createdAt: clock.now))
        let transfer = FakeTransfer(); transfer.live = ["card_u"]
        let painter = CardTestFixtures.painter(cards: cards, clock: clock, transfer: transfer)
        painter.didReceive(Data(#"{"data":[{"url":"https://img.example/f/x.png"}]}"#.utf8), cardID: "card_u")
        painter.didComplete(cardID: "card_u", isDownload: false, status: 200, headers: [:], downloaded: nil, error: nil)
        #expect(transfer.downloads == ["card_u"])
        let png = try #require(Data(base64Encoded: String(String(decoding: CardTestFixtures.pngBase64Response(), as: UTF8.self).split(separator: "\"")[5])))
        painter.didComplete(cardID: "card_u", isDownload: true, status: 200, headers: [:], downloaded: png, error: nil)
        #expect(cards.row("card_u")?.state == .ready)
    }

    @Test func refusedIsNotRetried() throws {
        let cards = try CardTestFixtures.vault()
        let clock = CardClock(Date(timeIntervalSince1970: 1_796_356_800))
        try cards.vault.upsert(MemoryItem(id: "mem_400", kind: .text, entry: .hiInput, userText: "A quiet thought"))
        try cards.insert(CardVault.Row(id: "card_400", itemID: "mem_400", title: "Quiet", kind: .idea, palette: .sage,
                                       scene: "a fern on a shelf", lang: "en", createdAt: clock.now))
        let transfer = FakeTransfer(); transfer.live = ["card_400"]
        let painter = CardTestFixtures.painter(cards: cards, clock: clock, transfer: transfer)
        painter.didComplete(cardID: "card_400", isDownload: false, status: 400, headers: [:], downloaded: nil, error: nil)
        #expect(cards.row("card_400")?.failure == .refused)
        #expect(transfer.uploads.isEmpty)
    }

    /// Review fix: a row handed off after `reconcile` asked for the task list is not sent a second time when the answer comes back
    /// without it (the real answer arrives later, on the delegate queue).
    @Test func reconcileNeverResendsARowHandedOffAfterItAsked() throws {
        let cards = try CardTestFixtures.vault()
        let clock = CardClock(Date(timeIntervalSince1970: 1_796_356_800))
        try cards.vault.upsert(MemoryItem(id: "mem_rc", kind: .text, entry: .hiInput, userText: "A quiet thought"))
        let transfer = FakeTransfer()
        transfer.holdLive = true
        let painter = CardTestFixtures.painter(cards: cards, clock: clock, transfer: transfer)
        painter.activate()
        #expect(transfer.uploads.isEmpty, "activate never reconciles (a background relaunch is delivering finished tasks)")
        painter.reconcile()                           // asks; the answer is held
        let row = CardVault.Row(id: "card_rc", itemID: "mem_rc", title: "Early start", kind: .remind, palette: .dawn,
                                scene: "an alarm clock on a sunny sill", lang: "en", createdAt: clock.now)
        try cards.insert(row)
        painter.enqueue(row)                          // a paint admitted meanwhile
        #expect(transfer.uploads.count == 1)
        transfer.answerLive()                         // the snapshot was taken before that task existed
        #expect(transfer.uploads.count == 1, "not sent twice")
        // A later foreground with the task really gone (force-quit) does hand it over again.
        transfer.holdLive = false
        painter.reconcile()
        #expect(transfer.uploads.count == 2)
    }

    /// Review fix: a second hand-off of a card never deletes the bytes an earlier task already received (one response file per task).
    @Test func aSecondHandOffKeepsTheFirstTasksResponse() throws {
        let cards = try CardTestFixtures.vault()
        let clock = CardClock(Date(timeIntervalSince1970: 1_796_356_800))
        try cards.vault.upsert(MemoryItem(id: "mem_2h", kind: .text, entry: .hiInput, userText: "A quiet thought"))
        let row = CardVault.Row(id: "card_2h", itemID: "mem_2h", title: "A small idea", kind: .idea, palette: .harbor,
                                scene: "a jar of brushes beside a sheet of wet paper", lang: "en", createdAt: clock.now)
        try cards.insert(row)
        let transfer = FakeTransfer()
        let painter = CardTestFixtures.painter(cards: cards, clock: clock, transfer: transfer)
        painter.didReceive(CardTestFixtures.pngBase64Response(), cardID: "card_2h", task: 7)
        painter.enqueue(row)
        #expect(FileManager.default.fileExists(atPath: painter.respURL("card_2h", task: 7).path))
        painter.didComplete(cardID: "card_2h", task: 7, isDownload: false, status: 200, headers: [:], downloaded: nil, error: nil)
        #expect(cards.row("card_2h")?.state == .ready)
        // The duplicate's late completion changes nothing.
        painter.didComplete(cardID: "card_2h", task: 8, isDownload: false, status: 200, headers: [:], downloaded: nil, error: nil)
        #expect(cards.row("card_2h")?.state == .ready)
        #expect(!FileManager.default.fileExists(atPath: painter.respURL("card_2h", task: 7).path), "job files deleted")
    }

    /// Review fix: `urlSessionDidFinishEvents` before `handleEventsForBackgroundURLSession` hands over its handler: the handler still runs.
    @Test func finishedEventsBeforeAttachStillCallTheHandler() async throws {
        let cards = try CardTestFixtures.vault()
        let clock = CardClock(Date(timeIntervalSince1970: 1_796_356_800))
        let painter = CardTestFixtures.painter(cards: cards, clock: clock, transfer: FakeTransfer())
        painter.activate()
        painter.didFinishEvents()
        let seen = Seen()
        painter.attach { seen.called = true }
        for _ in 0..<50 where !seen.called { try await Task.sleep(for: .milliseconds(20)) }
        #expect(seen.called)
        // Consumed: the next launch's handler waits for its own events again.
        let next = Seen()
        painter.attach { next.called = true }
        try await Task.sleep(for: .milliseconds(100))
        #expect(!next.called)
        painter.didFinishEvents()
        for _ in 0..<50 where !next.called { try await Task.sleep(for: .milliseconds(20)) }
        #expect(next.called)
    }
}
