import HiCore
import HiDesign
import SwiftUI

/// Tap and long-press routing for a watercolor card (doc 31, 1.5). Home's shelf and the Moments page share it; existing APIs only.
@MainActor
enum CardActions {
    /// The card store the UI binds to (`nil` = no cards UI).
    static var store: (any CardStore)? { CardStores.shared.current }

    /// Tap: by `card.target`. From Moments the tap first returns Home, then acts (after the page swap, like `New note`).
    static func tap(_ card: HiCard, session: NoteSession, fromMoments: Bool = false, reduceMotion: Bool = false) {
        HiHaptics.selection()
        guard fromMoments else { act(card.target, session: session); return }
        session.menu.select(.home, reduceMotion: reduceMotion)
        let target = card.target
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 50 : 450))
            act(target, session: session)
        }
    }

    private static func act(_ target: CardTarget, session: NoteSession) {
        switch target {
        case .entry(let id):
            // Fixture placeholders (`mem_fixture_<n>`, before the fixture vault binds them) tap to nothing.
            guard !id.hasPrefix("mem_fixture_") else { return }
            session.stage.open(.peek(entryID: id))
        case .chat:
            // No API shows an older turn (the conversation is memory only): focus the composer. The Stage is unchanged.
            // `requestFocus` (not `focusInputToken`, whose capture entry clears the greeting).
            // Doc 31 1.5 also presets the chat mode word, but the only API for it (`chooseMode` -> `IntentRouter.choose`) writes a
            // correction ("the owner chose chat over the prediction") into the CorrectionLog and PersonalBias, so every tap on a picture
            // would train the router toward chat, and it fires a second selection haptic. Requested a non-logging
            // `IntentRouter.preset(_:for:)` (requests.md, cards-home); when it lands, add here:
            // `session.router.preset(ModeChoice(mode: .chat, place: nil), for: session.contextInput())`.
            session.requestFocus()
        case .run(let id):
            if let raw = LocalAgent.shared.run(id)?.runID?.raw, LocalAgent.shared.focus(runID: raw) { return }
            session.menu.select(.tasks)
        }
    }

    /// Paint again (`refreshCw`): same scene, palette and title, a new picture. A no-op unless `canPaint` (the store guards too).
    static func paintAgain(_ card: HiCard) {
        guard let s = store, s.canPaint, card.state != .painting else { return }
        HiHaptics.selection()
        WashClock.forget(card.id)       // a new painting blooms once more (1.4)
        s.paintAgain(card.id)
    }

    /// VoiceOver "Paint again" (1.8): paints when it can; otherwise says why, as the disabled menu item and its reason label do (1.5).
    static func paintAgainByVoiceOver(_ card: HiCard) {
        if store?.canPaint == true { paintAgain(card); return }
        if let r = reason(store?.availability ?? .off) { AccessibilityNotification.Announcement(r).post() }
    }

    /// Remove card (`x`): the card leaves; toast "Card removed" with Undo. The item is never touched.
    static func remove(_ card: HiCard, session: NoteSession) {
        guard let s = store else { return }
        let id = card.id
        s.remove(id)
        session.model.toaster.show(V4.home("card.removed"), action: (V4.home("toast.undo"), { CardStores.shared.current?.restore(id) }))
    }

    // MARK: Copy

    static func kindWord(_ k: CardKind) -> String { V4.home("card.kind." + k.rawValue) }

    /// The reason Paint again cannot happen now (`card.unavail.<case>`), or nil when it can.
    static func reason(_ a: CardAvailability) -> String? { a == .ready ? nil : V4.home("card.unavail." + a.rawValue) }

    /// VoiceOver label (1.8): "Card: <title>. <kind word>, <time>" / "Painting a card: <title>" / "Card not painted: <title>".
    static func label(_ card: HiCard, now: Date = Date()) -> String {
        switch card.state {
        case .painting: return V4.home("card.a11y.painting", card.title)
        case .failed: return V4.home("card.a11y.failed", card.title)
        case .ready:
            let when = Calendar.current.isDate(card.createdAt, inSameDayAs: now)
                ? card.createdAt.formatted(.dateTime.hour().minute().locale(.hi))
                : card.createdAt.formatted(.dateTime.day().month(.abbreviated).locale(.hi))
            return V4.home("card.a11y.ready", card.title, kindWord(card.kind), when)
        }
    }
}

/// Cards this view saw `painting` while the app stayed active (doc 31, 1.4): only those get the reveal when their picture arrives.
/// Cleared on every change to `.active`; for a short quiet period after that nothing is marked, so a picture that finished while the
/// app was away (and is reloaded on return) is simply there.
@MainActor @Observable
final class CardSeen {
    private(set) var ids: Set<String> = []
    @ObservationIgnored private var quietUntil = Date.distantPast
    @ObservationIgnored private var pending: Task<Void, Never>?

    func contains(_ id: String) -> Bool { ids.contains(id) }

    /// Marks the cards that are painting now.
    func observe(_ cards: [HiCard]) {
        guard Date() >= quietUntil else { return }
        let painting = Set(cards.filter { $0.state == .painting }.map(\.id))
        if !painting.isSubset(of: ids) { ids.formUnion(painting) }
    }

    /// The app became active: forget what was seen; mark again what is still painting once the store has reloaded.
    func activated(_ current: @escaping @MainActor () -> [HiCard]) {
        ids = []
        quietUntil = Date().addingTimeInterval(1.5)
        pending?.cancel()
        pending = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled else { return }
            self?.observe(current())
        }
    }
}
