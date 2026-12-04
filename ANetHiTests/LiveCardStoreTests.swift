import Foundation
import Testing
import HiCore
@testable import ANetHi

/// Doc 31 6.1: the live store over a real `CardVault`, the real painter session with a fake transfer, and a fake clock.
@MainActor @Suite(.serialized) struct LiveCardStoreTests {
    nonisolated final class Flag: @unchecked Sendable { var rejected = false }

    struct Rig {
        let cards: CardVault
        let clock: CardClock
        let transfer: FakeTransfer
        let painter: CardPainterSession
        let store: LiveCardStore
        let flag: Flag
    }

    func rig(observe: Bool = false) throws -> Rig {
        let cards = try CardTestFixtures.vault()
        // 2026-12-04 12:00 in Shanghai.
        let clock = CardClock(Date(timeIntervalSince1970: 1_796_349_600 + 7200))
        let transfer = FakeTransfer()
        let flag = Flag()
        let painter = CardTestFixtures.painter(cards: cards, clock: clock, transfer: transfer, rejected: { flag.rejected = true })
        var inputs = LiveCardStore.Inputs()
        inputs.paintCards = { true }
        inputs.locked = { false }
        inputs.cloudReady = { true }
        inputs.keyStatus = { flag.rejected ? .rejected : .builtIn }
        inputs.hasService = { true }
        let store = LiveCardStore(cards: cards, handoff: painter, inputs: inputs, now: { clock.now }, observe: observe)
        return Rig(cards: cards, clock: clock, transfer: transfer, painter: painter, store: store, flag: flag)
    }

    @Test func paintingThenReady() async throws {
        let r = try rig()
        #expect(r.store.availability == .ready)
        let res = await r.store.paint(CardTestFixtures.request("card_a", item: "mem_a"))
        #expect(res == .painting("card_a"))
        #expect(r.transfer.uploads.count == 1)
        #expect(r.transfer.uploads[0].authorized)
        let body = try #require(r.transfer.uploads[0].body)
        #expect(body == GravitexClient(baseURL: "https://img.example", model: nil)!.body(scene: "a jar of brushes beside a sheet of wet paper", palette: .harbor))
        #expect(r.store.today.map(\.state) == [.painting])
        #expect(r.store.attemptsToday == 1)
        r.painter.didReceive(CardTestFixtures.pngBase64Response(), cardID: "card_a")
        r.painter.didComplete(cardID: "card_a", isDownload: false, status: 200, headers: [:], downloaded: nil, error: nil)
        r.store.reload()
        let c = try #require(r.store.today.first)
        #expect(c.state == .ready)
        let url = try #require(c.imageURL)
        #expect(url.lastPathComponent == "card_a-1.heic" || url.lastPathComponent == "card_a-1.jpg")
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(r.store.needsPrivacyNote)
        r.store.privacyNoteShown()
        #expect(!r.store.needsPrivacyNote)
        // Paint again: a new picture, a new URL, one more attempt.
        r.store.paintAgain("card_a")
        #expect(r.store.today.first?.state == .painting && r.store.attemptsToday == 2)
        #expect(r.store.today.first?.imageURL == url, "the old picture shows while painting again")
        r.painter.didReceive(CardTestFixtures.pngBase64Response(), cardID: "card_a")
        r.painter.didComplete(cardID: "card_a", isDownload: false, status: 200, headers: [:], downloaded: nil, error: nil)
        r.store.reload()
        #expect(r.store.today.first?.imageURL != url)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func transientFailureRetriedTwiceThenFailed() async throws {
        let r = try rig()
        _ = await r.store.paint(CardTestFixtures.request("card_t", item: "mem_t"))
        let t0 = r.clock.now
        r.painter.didComplete(cardID: "card_t", isDownload: false, status: 503, headers: [:], downloaded: nil, error: nil)
        #expect(r.transfer.uploads.count == 2)
        #expect(r.transfer.uploads[1].earliestBegin == t0.addingTimeInterval(20))
        r.painter.didComplete(cardID: "card_t", isDownload: false, status: nil, headers: [:], downloaded: nil, error: URLError(.timedOut))
        #expect(r.transfer.uploads.count == 3)
        #expect(r.transfer.uploads[2].earliestBegin == t0.addingTimeInterval(90))
        #expect(r.cards.row("card_t")?.retries == 2)
        r.painter.didComplete(cardID: "card_t", isDownload: false, status: 502, headers: [:], downloaded: nil, error: nil)
        #expect(r.transfer.uploads.count == 3, "no third retry")
        r.store.reload()
        #expect(r.store.today.first?.state == .failed)
        #expect(r.cards.row("card_t")?.failure == .server)
        #expect(r.store.attemptsToday == 1, "retries do not grow the cap")
    }

    @Test func keyRejected() async throws {
        let r = try rig()
        _ = await r.store.paint(CardTestFixtures.request("card_k", item: "mem_k"))
        r.painter.didComplete(cardID: "card_k", isDownload: false, status: 401, headers: [:], downloaded: nil, error: nil)
        r.store.reload()
        #expect(r.flag.rejected)
        #expect(r.store.availability == .keyRejected)
        #expect(r.cards.row("card_k")?.state == .failed && r.cards.row("card_k")?.failure == .key)
        #expect(r.transfer.uploads.count == 1, "never retried")
        #expect(await r.store.paint(CardTestFixtures.request("card_k2", item: "mem_k2")) == .skipped("cards are off"))
    }

    @Test func removeCancelsAndRestoreComesBackFailed() async throws {
        let r = try rig()
        _ = await r.store.paint(CardTestFixtures.request("card_r", item: "mem_r"))
        r.store.remove("card_r")
        #expect(r.transfer.cancelled == ["card_r"])
        #expect(r.store.today.isEmpty)
        // A late completion of the cancelled task changes nothing.
        r.painter.didComplete(cardID: "card_r", isDownload: false, status: nil, headers: [:], downloaded: nil, error: URLError(.cancelled))
        r.store.restore("card_r")
        #expect(r.store.today.first?.state == .failed)
        #expect(r.store.attemptsToday == 1, "removed cards still count; restore spends nothing")
    }

    @Test func midnightMovesCardsOutOfToday() async throws {
        let r = try rig(observe: true)
        _ = await r.store.paint(CardTestFixtures.request("card_m", item: "mem_m"))
        #expect(r.store.today.count == 1)
        r.clock.advance(15 * 3600)       // 03:00 the next day in Shanghai
        NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil)
        for _ in 0..<50 where !r.store.today.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(r.store.today.isEmpty)
        #expect(r.store.days.count == 1)
        #expect(r.store.attemptsToday == 0)
    }

    @Test func availabilityPrecedence() throws {
        let r = try rig()
        var i = r.store.inputs
        i.paintCards = { false }; i.locked = { true }; r.store.inputs = i
        #expect(r.store.computeAvailability() == .off)
        i.paintCards = { true }; r.store.inputs = i
        #expect(r.store.computeAvailability() == .locked)
        i.locked = { false }; i.cloudReady = { false }; r.store.inputs = i
        #expect(r.store.computeAvailability() == .needsCloud)
        i.cloudReady = { true }; i.keyStatus = { .none }; r.store.inputs = i
        #expect(r.store.computeAvailability() == .noKey)
        i.keyStatus = { .rejected }; r.store.inputs = i
        #expect(r.store.computeAvailability() == .keyRejected)
        i.keyStatus = { .own }; r.store.inputs = i
        try r.cards.setAttempts(6, on: r.store.dayKey)
        #expect(r.store.computeAvailability() == .cap)
        try r.cards.setAttempts(5, on: r.store.dayKey)
        #expect(r.store.computeAvailability() == .ready)
    }

    @Test func switchOffFailsPaintingCards() async throws {
        let r = try rig()
        _ = await r.store.paint(CardTestFixtures.request("card_s", item: "mem_s"))
        r.store.paintSwitchChanged(on: false)
        #expect(r.transfer.cancelled.contains("*"))
        #expect(r.cards.row("card_s")?.state == .failed && r.cards.row("card_s")?.failure == .cancelled)
    }

    /// 2.3: a task-run call and a consider call at the cap minus one: exactly one is enqueued.
    @Test func capRaceIsAtomic() async throws {
        let r = try rig()
        try r.cards.setAttempts(5, on: r.store.dayKey)
        r.store.reload()
        async let a = r.store.paint(CardTestFixtures.request("card_x", item: "loc_x", explicit: true))
        async let b = r.store.paint(CardTestFixtures.request("card_y", item: "mem_y"))
        let results = await [a, b]
        #expect(results.filter { if case .painting = $0 { true } else { false } }.count == 1)
        #expect(results.contains(.skipped("daily limit")))
        #expect(r.transfer.uploads.count == 1)
    }

    func readyCard(_ r: Rig, _ id: String, item: String) async throws -> URL {
        _ = await r.store.paint(CardTestFixtures.request(id, item: item))
        r.painter.didReceive(CardTestFixtures.pngBase64Response(), cardID: id)
        r.painter.didComplete(cardID: id, isDownload: false, status: 200, headers: [:], downloaded: nil, error: nil)
        r.store.reload()
        return try #require(r.cards.row(id).flatMap { r.cards.imageURL($0) })
    }

    /// Review fix: Paint again that ends without a new picture (retries spent) leaves the card `ready` with its old picture.
    @Test func failedRepaintKeepsTheOldPicture() async throws {
        let r = try rig()
        let url = try await readyCard(r, "card_p", item: "mem_p")
        r.store.paintAgain("card_p")
        #expect(r.cards.row("card_p")?.state == .painting)
        for status in [503, 502, 500] {
            r.painter.didComplete(cardID: "card_p", isDownload: false, status: status, headers: [:], downloaded: nil, error: nil)
        }
        #expect(r.transfer.uploads.count == 4, "first paint, repaint, two retries")
        r.store.reload()
        let c = try #require(r.store.today.first)
        #expect(c.state == .ready)
        #expect(c.imageURL == url)
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(r.cards.row("card_p")?.failure == .server, "the failure stays for the log")
        // Refused (400) and a rejected key end the same way.
        r.store.paintAgain("card_p")
        r.painter.didComplete(cardID: "card_p", isDownload: false, status: 400, headers: [:], downloaded: nil, error: nil)
        #expect(r.cards.row("card_p")?.state == .ready && r.cards.row("card_p").flatMap { r.cards.imageURL($0) } == url)
    }

    /// Review fix: removing a card while it is painted again, then Undo, brings it back `ready` with its picture; so does the switch.
    @Test func removeDuringRepaintAndRestoreComesBackReady() async throws {
        let r = try rig()
        let url = try await readyCard(r, "card_q", item: "mem_q")
        r.store.paintAgain("card_q")
        r.store.remove("card_q")
        #expect(r.transfer.cancelled == ["card_q"])
        r.painter.didComplete(cardID: "card_q", isDownload: false, status: nil, headers: [:], downloaded: nil, error: URLError(.cancelled))
        r.store.restore("card_q")
        let c = try #require(r.store.today.first)
        #expect(c.state == .ready && c.imageURL == url)
        // The Paint cards switch going off during a repaint.
        r.store.paintAgain("card_q")
        r.store.paintSwitchChanged(on: false)
        #expect(r.cards.row("card_q")?.state == .ready && r.cards.row("card_q")?.failure == .cancelled)
    }

    /// Review fix: D10 also holds for Paint again (at most 3 cards painting at once).
    @Test func paintAgainRespectsTheThreePaintingLimit() async throws {
        let r = try rig()
        _ = try await readyCard(r, "card_d", item: "mem_d")
        for i in 0..<3 {
            try r.cards.insert(CardVault.Row(id: "card_busy\(i)", itemID: "mem_busy\(i)", title: "Busy", kind: .idea, palette: .sage,
                                             scene: "a fern on a shelf", lang: "en", createdAt: r.clock.now))
        }
        r.store.reload()
        #expect(r.store.availability == .ready)
        let uploads = r.transfer.uploads.count
        let attempts = r.store.attemptsToday
        r.store.paintAgain("card_d")
        #expect(r.cards.row("card_d")?.state == .ready)
        #expect(r.transfer.uploads.count == uploads && r.store.attemptsToday == attempts)
    }
}

