import Foundation

/// The gate and enqueue behind `paint_card` (doc 31 section 2.5). Implemented by the app's `LiveCardStore`; not part of the frozen contract.
public protocol CardPainting: Sendable {
    /// Gate + enqueue, atomically (2.3). Returns the tool result.
    func paint(_ request: CardPaintRequest) async -> CardPaintResult
    /// The Paint cards switch: when false, task runs do not get `paint_card` at all (read when a run's tools are built).
    var isEnabled: Bool { get }
}

extension CardPainting {
    public var isEnabled: Bool { true }
}

public struct CardPaintRequest: Sendable, Equatable {
    public var cardID, itemID, scene, title: String
    public var kind: CardKind
    public var palette: CardPalette
    /// T5: skip random gate and cooldown.
    public var explicit: Bool
    /// T5: `ctx.requestID`.
    public var sourceRun: String?
    /// T3: the conversation's turn ids, else [].
    public var turnIDs: [String]
    /// The title's language (`en` | `zh-Hans`), stored with the card.
    public var language: String

    public init(cardID: String, itemID: String, scene: String, title: String, kind: CardKind, palette: CardPalette, explicit: Bool = false,
                sourceRun: String? = nil, turnIDs: [String] = [], language: String = "en") {
        self.cardID = cardID; self.itemID = itemID; self.scene = scene; self.title = title; self.kind = kind; self.palette = palette
        self.explicit = explicit; self.sourceRun = sourceRun; self.turnIDs = turnIDs; self.language = language
    }
}

public enum CardPaintResult: Sendable, Equatable {
    case painting(String), exists(String, CardState), skipped(String), rejected(String)

    /// The plain text the tool returns (2.3 Results). `exists` for the requested card itself (a replay) says its state;
    /// for another card of the same item (one live card per item) it says `exists:`.
    public func toolText(requested cardID: String) -> String {
        switch self {
        case .painting(let id): "painting: " + id
        case .exists(let id, let s) where id == cardID: (s == .painting ? "painting: " : s == .ready ? "ready: " : "failed: ") + id
        case .exists(let id, _): "exists: " + id
        case .skipped(let why): "skipped: " + why
        case .rejected(let why): "rejected: " + why
        }
    }
}

/// The atomic section of doc 31 2.3: replay, availability, cap, one live card per item, D10, row insert, attempts increment.
/// Synchronous on purpose: the caller (`LiveCardStore.paint`, `@MainActor`) runs it and the hand-off to the background session with
/// no `await` in between, so a task-run call cannot race a consider run past the cap. The random gate and the cooldown belong to the
/// pre-gate (`CardPolicy.shouldConsider`), which task-run calls skip.
public enum CardPaintGate {
    public static func admit(_ r: CardPaintRequest, cards: CardVault, availability: CardAvailability, now: Date) -> CardPaintResult {
        // A replay of the same call finds its card and never enqueues twice.
        if let same = cards.row(r.cardID) { return .exists(same.id, same.state) }
        switch availability {
        case .ready: break
        case .cap: return .skipped("daily limit")
        case .off, .needsCloud, .noKey, .keyRejected, .locked: return .skipped("cards are off")
        }
        let day = CardPolicy.dayKey(now, calendar: cards.calendar)
        if cards.attempts(on: day) >= CardPolicy.dailyCap { return .skipped("daily limit") }
        if let live = cards.liveCard(forItem: r.itemID) { return .exists(live.id, live.state) }
        if cards.paintingCount() >= CardPolicy.maxPainting { return .skipped("busy") }
        let row = CardVault.Row(id: r.cardID, itemID: r.itemID, title: r.title, kind: r.kind, palette: r.palette, scene: r.scene, lang: r.language,
                                state: .painting, turnIDs: r.turnIDs, sourceRun: r.sourceRun, createdAt: now)
        do {
            try cards.insert(row)
            try cards.incrementAttempts(on: day)
            try cards.setLastEnqueued(now)
        } catch {
            return .skipped("busy")
        }
        return .painting(r.cardID)
    }
}
