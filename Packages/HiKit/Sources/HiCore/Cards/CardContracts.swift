// FROZEN by docs/design/ux-v4/31-cards-spec.md 7.2 (revision 2). Owner: cards-core. Change only through requests.md.
import Foundation
import Observation

/// Which moment a card keeps.
public enum CardKind: String, Codable, Sendable, CaseIterable {
    /// An event or a reminder.
    case remind
    /// A finished conversation or a finished local task run.
    case talk
    /// A spark: a thought, a plan, a wish.
    case idea
    /// A longer note.
    case note
}

/// Eight fixed palettes. Prompt text: `CardStyle.paletteText`. Wash colours: HiDesign `Color.sh.wash(_:)`.
public enum CardPalette: String, Codable, Sendable, CaseIterable {
    case dawn, honey, sage, harbor, dusk, rose, ink, autumn
}

public enum CardState: String, Codable, Sendable {
    case painting, ready, failed
}

/// Whether a new picture can be painted now, and if not, why. Precedence: off, locked, needsCloud, noKey, keyRejected, cap.
public enum CardAvailability: String, Sendable, CaseIterable {
    /// Painting is possible.
    case ready
    /// The Paint cards switch is off.
    case off
    /// Cloud answers are off, the model source is phone only, or no LLM is configured.
    case needsCloud
    /// No image key.
    case noKey
    /// The image service rejected the key.
    case keyRejected
    /// Hi is locked.
    case locked
    /// The daily cap is reached.
    case cap
}

/// What a tap opens, from the prefix of `HiCard.itemID`.
public enum CardTarget: Hashable, Sendable {
    /// `mem_…` (also a kept chat, `mem_chat_…`, or a kept run): the Peek drawer.
    case entry(String)
    /// `chat_…` (the conversation's last turn): preset chat mode and focus the composer.
    case chat(String)
    /// `loc_…`: the local run card.
    case run(String)
}

public struct HiCard: Identifiable, Hashable, Sendable {
    /// `card_` + 24 hex.
    public var id: String
    public var itemID: String
    /// 2-4 English words (at most 16 characters) or 2-6 Chinese characters, in the language active when painted.
    public var title: String
    public var kind: CardKind
    public var palette: CardPalette
    public var state: CardState
    /// Local 512 px image. `nil` until the first picture exists; while painting again it is the previous picture.
    /// Every new picture has a new file name (`<id>-<version>.heic`), so a cache keyed by URL never shows a stale picture.
    public var imageURL: URL?
    public var createdAt: Date

    public init(id: String, itemID: String, title: String, kind: CardKind, palette: CardPalette, state: CardState, imageURL: URL?, createdAt: Date) {
        self.id = id; self.itemID = itemID; self.title = title; self.kind = kind; self.palette = palette
        self.state = state; self.imageURL = imageURL; self.createdAt = createdAt
    }

    public var target: CardTarget {
        if itemID.hasPrefix("chat_") { return .chat(itemID) }
        if itemID.hasPrefix("loc_") { return .run(itemID) }
        return .entry(itemID)
    }
}

/// One local day of cards.
public struct CardDay: Identifiable, Hashable, Sendable {
    /// `yyyy-MM-dd`, local calendar.
    public var id: String
    /// 00:00 local.
    public var date: Date
    /// Oldest first.
    public var cards: [HiCard]

    public init(id: String, date: Date, cards: [HiCard]) { self.id = id; self.date = date; self.cards = cards }
}

/// What the Home shelf and the Moments page bind to. Implementations are `@Observable` classes.
@MainActor
public protocol CardStore: AnyObject, Observable {
    /// Today's cards (local day, refreshed at midnight), oldest first; removed cards and cards of deleted items excluded. Includes `painting` and `failed`.
    var today: [HiCard] { get }
    /// Every day with cards, newest day first.
    var days: [CardDay] { get }
    /// Paint attempts today, Paint again included.
    var attemptsToday: Int { get }
    /// 6.
    var dailyCap: Int { get }
    /// Whether Paint again (and new cards) can happen now, and if not, why.
    var availability: CardAvailability { get }
    /// The one-time privacy line should show (until `privacyNoteShown()`).
    var needsPrivacyNote: Bool { get }
    /// Same scene, palette and title; a new picture (new `imageURL` when ready). No-op when `availability != .ready` or the card is painting.
    func paintAgain(_ id: String)
    /// Hides the card (restorable); cancels a running paint. Never touches the item.
    func remove(_ id: String)
    /// Undo of `remove`. A card whose paint was cancelled by `remove` comes back as `failed`.
    func restore(_ id: String)
    func privacyNoteShown()
}

extension CardStore {
    /// `availability == .ready`.
    public var canPaint: Bool { availability == .ready }
}

/// The store the UI reads. `current` is set once per process: by the Debug fixture during `DebugScenes.bootstrap()` (`-HiCards …`, wins),
/// else by `AppModel.init` (live). `nil` = no cards UI (the Moments menu item stays, with its empty state). Observable, so views update if it is set late.
@MainActor
@Observable
public final class CardStores {
    public static let shared = CardStores()
    public var current: (any CardStore)?
    public init() {}
}
