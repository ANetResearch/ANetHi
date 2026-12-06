import Foundation

/// A finished result on the Stage folds after it has been read (round 6, owner item 4). Pure, tested.
///
/// A finished run's result (a research report) or a long answer is shown large once. Once the owner has read it, it folds to one
/// compact row (title + Open) and lives in the history. "Read" is something the owner did, never a timer alone:
/// - opened it (Open, the Peek): it folds when the Stage is back in view (`atRest`), not behind the open drawer;
/// - scrolled up past it into the history: folds at once when that cannot move what they are looking at (the result fit the Stage),
///   otherwise when they come back down (`atRest`);
/// - left Hi after it had been on screen for `seenAfter` and came back (`foregrounded`); a result that arrived while Hi was in the
///   background was never seen and stays large;
/// - folded it (the control or a swipe down on it).
/// Sending something new puts any finished result off the Stage altogether (`StageArbiter`, `userSent`): it is in the history then.
public struct ResultFold: Equatable, Sendable {
    public enum Signal: Equatable, Sendable {
        /// The large result is on screen while Hi is active (repeats are ignored).
        case shown(Date)
        /// The owner opened it (Open on the row or the result, its Peek).
        case opened
        /// The owner scrolled up past it into the history. `fits`: the result is no taller than the Stage, so folding it changes nothing
        /// above the fold (the present block keeps the Stage's height).
        case scrolledAway(fits: Bool)
        /// The Stage is fully in view again: the scroll is back at rest at the bottom and no drawer covers it.
        case atRest
        /// Hi went to the background.
        case backgrounded(Date)
        /// Hi is active again.
        case foregrounded
        /// The owner folded it (the control, a swipe down).
        case fold
        /// The owner unfolded it again (shown large; the rules start over).
        case unfold
    }

    /// Being on screen this long counts as seen (for "returns later").
    public static let seenAfter: TimeInterval = 2
    /// Long: more than this weighted length (`StageScale.weightedLength`; the size step where an answer drops to its smallest sizes),
    /// or this many lines.
    public static let longLength: Double = 260
    public static let longLines = 6

    /// Whether a result is worth folding: a document (a run that saved its report) always; text when it is long.
    public static func folds(text: String, hasDocument: Bool) -> Bool {
        if hasDocument { return true }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        return StageScale.weightedLength(t) > longLength || t.split(separator: "\n", omittingEmptySubsequences: true).count >= longLines
    }

    public let id: String
    public private(set) var folded = false
    /// Read, but folding now would move something the owner is looking at: folds on the next `atRest` / `foregrounded`.
    public private(set) var pending = false
    public private(set) var shownAt: Date?
    private var seenBeforeLeaving = false

    public init(id: String) { self.id = id }

    public mutating func apply(_ s: Signal) {
        switch s {
        case .shown(let t):
            if shownAt == nil, !folded { shownAt = t }
        case .opened:
            if !folded { pending = true }
        case .scrolledAway(let fits):
            guard !folded, shownAt != nil else { return }
            if fits { fold() } else { pending = true }
        case .atRest:
            if pending { fold() }
        case .backgrounded(let t):
            if let s = shownAt, t.timeIntervalSince(s) >= Self.seenAfter, !folded { seenBeforeLeaving = true }
            if shownAt != nil, !seenBeforeLeaving { shownAt = nil }      // not seen long enough: the next showing starts over
        case .foregrounded:
            if seenBeforeLeaving || pending { fold() }
        case .fold:
            fold()
        case .unfold:
            folded = false; pending = false; shownAt = nil; seenBeforeLeaving = false
        }
    }

    private mutating func fold() { folded = true; pending = false; seenBeforeLeaving = false }
}
