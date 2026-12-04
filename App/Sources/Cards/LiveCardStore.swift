import Foundation
import HiCore
import Observation
import UIKit

/// What the store hands a paint to (the background painter in the app; a recorder in tests).
nonisolated protocol CardHandoff: AnyObject {
    func enqueue(_ row: CardVault.Row, earliestBegin: Date?)
    func cancel(_ cardID: String)
    func cancelAll()
    func reconcile()
}

extension CardPainterSession: CardHandoff {}

/// The live cards store (doc 31 section 3.4). It owns no network and no image work: it reads `CardVault`, reloads on
/// `CardVault.didChange`, on every return to the foreground and at midnight (`.NSCalendarDayChanged`), and implements the frozen
/// `CardStore` plus `CardPainting`, whose gate and hand-off run in one synchronous main-actor section (2.3).
@MainActor @Observable
final class LiveCardStore: CardStore, CardPainting {
    /// The inputs of `availability` besides the cap (3.4 precedence: off > locked > needsCloud > noKey > keyRejected > cap > ready).
    struct Inputs {
        var paintCards: () -> Bool = { CardSettings.paintCards }
        var locked: () -> Bool = { HiLock.isOn }
        /// Answer with DeepSeek on (built-in or own model) and an LLM configured.
        var cloudReady: () -> Bool = { false }
        var keyStatus: () -> CardKeyStatus = { CardKey.shared.status }
        var hasService: () -> Bool = { CardKey.client != nil }
    }

    private(set) var today: [HiCard] = []
    private(set) var days: [CardDay] = []
    private(set) var attemptsToday = 0
    let dailyCap = CardPolicy.dailyCap
    private(set) var availability: CardAvailability = .off
    private(set) var needsPrivacyNote = false

    @ObservationIgnored let cards: CardVault
    @ObservationIgnored let handoff: any CardHandoff
    @ObservationIgnored var inputs: Inputs
    @ObservationIgnored var now: () -> Date
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(cards: CardVault, handoff: any CardHandoff, inputs: Inputs = Inputs(), now: @escaping () -> Date = { Date() }, observe: Bool = true) {
        self.cards = cards
        self.handoff = handoff
        self.inputs = inputs
        self.now = now
        if observe { startObserving() }
        reload()
    }

    private func startObserving() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: CardVault.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        })
        observers.append(nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.becameActive() }
        })
        observers.append(nc.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        })
    }

    /// The foreground: the painter hands back what the system lost, then the store reloads.
    func becameActive() {
        handoff.reconcile()
        reload()
    }

    var dayKey: String { CardPolicy.dayKey(now(), calendar: cards.calendar) }

    func reload() {
        let t = now()
        let newToday = cards.today(now: t)
        if newToday != today { today = newToday }
        let newDays = cards.days()
        if newDays != days { days = newDays }
        let n = cards.attempts(on: dayKey)
        if n != attemptsToday { attemptsToday = n }
        let a = computeAvailability()
        if a != availability { availability = a }
        let note = !cards.privacyNoteShown && !cards.isEmpty
        if note != needsPrivacyNote { needsPrivacyNote = note }
    }

    func computeAvailability() -> CardAvailability {
        if !inputs.paintCards() { return .off }
        if inputs.locked() { return .locked }
        if !inputs.cloudReady() { return .needsCloud }
        let k = inputs.keyStatus()
        if k == .none || !inputs.hasService() { return .noKey }
        if k == .rejected { return .keyRejected }
        if cards.attempts(on: dayKey) >= dailyCap { return .cap }
        return .ready
    }

    // MARK: CardPainting (2.3: one synchronous section, no await)

    nonisolated var isEnabled: Bool { CardSettings.paintCards }

    func paint(_ r: CardPaintRequest) async -> CardPaintResult {
        let result = admit(r)
        return result
    }

    /// The atomic section: availability, cap, one live card per item, D10, insert, attempts, hand-off.
    func admit(_ r: CardPaintRequest) -> CardPaintResult {
        let result = CardPaintGate.admit(r, cards: cards, availability: computeAvailability(), now: now())
        if case .painting(let id) = result, let row = cards.row(id) { handoff.enqueue(row, earliestBegin: nil) }
        reload()
        return result
    }

    // MARK: CardStore

    func paintAgain(_ id: String) {
        // D10 too: Paint again never makes a fourth painting card (the menu item stays enabled; the action does nothing).
        guard computeAvailability() == .ready, cards.paintingCount() < CardPolicy.maxPainting,
              let r = cards.row(id), r.state != .painting, r.removedAt == nil else { return }
        do {
            try cards.beginRepaint(id, now: now())
            try cards.incrementAttempts(on: dayKey)
            try cards.setLastEnqueued(now())
        } catch { return }
        if let row = cards.row(id) { handoff.enqueue(row, earliestBegin: nil) }
        reload()
    }

    func remove(_ id: String) {
        guard let r = cards.row(id) else { return }
        try? cards.remove(id, at: now())
        if r.state == .painting { handoff.cancel(id) }
        reload()
    }

    func restore(_ id: String) {
        _ = try? cards.restore(id, now: now())
        reload()
    }

    func privacyNoteShown() {
        try? cards.markPrivacyNoteShown()
        reload()
    }

    // MARK: Settings and lifecycle hooks

    /// The Paint cards switch went off: every painting card's task is cancelled; the card becomes `failed` (cancelled), or `ready` with
    /// its earlier picture when it was being painted again.
    func paintSwitchChanged(on: Bool) {
        if !on {
            handoff.cancelAll()
            for r in cards.paintingRows() { try? cards.endPainting(r.id, failure: .cancelled, now: now()) }
        }
        reload()
    }

    /// "Remove all cards": every task, the job files, all rows and all files.
    func removeAll() {
        handoff.cancelAll()
        try? cards.removeAll()
        reload()
    }

    /// A kept chat turn: its conversation's cards now belong to the kept memory.
    func relinkChat(turnID: String, memoryID: String) {
        _ = try? cards.relink(turnID: turnID, to: memoryID)
        reload()
    }

    /// A kept local run: `loc_x` -> the kept memory.
    func relinkRun(requestID: String, memoryID: String) {
        _ = try? cards.relink(itemID: requestID, to: memoryID)
        reload()
    }

    var sentToday: Int { cards.sent(on: dayKey) }
}
