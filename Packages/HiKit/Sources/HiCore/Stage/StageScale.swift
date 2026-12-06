import Foundation

/// The Stage's three steps of the type scale (doc 35 section 2.4): `display` 28, `title` 22, `body` 17 (reading). Weight is always 400.
/// HiDesign maps them 1:1 onto `HiType`. Order = size, largest first; the Stage only ever steps down.
public enum StageRole: Int, Comparable, CaseIterable, Sendable {
    case display, title, body
    public static func < (a: StageRole, b: StageRole) -> Bool { a.rawValue < b.rawValue }
}

/// Script detection shared by the type system (line box and tracking per string) and the Stage's fallback weights.
public enum TextScript {
    /// Han, kana, Hangul, CJK punctuation (U+3000...) and full-width forms.
    public static func isCJK(_ u: Unicode.Scalar) -> Bool {
        switch u.value {
        case 0x2E80...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x3000...0x303F, 0x20000...0x2FFFF: true
        default: false
        }
    }
    public static func containsCJK(_ s: String) -> Bool { s.unicodeScalars.contains(where: isCJK) }
}

/// Picks the Stage role by a line budget, not by characters (doc 35 section 2.4):
/// fits in 3 lines at `display` -> `display`; else fits in 6 lines at `title` -> `title`; else `body`.
/// `measure` returns the number of lines a text takes at a role on the Stage's width (CoreText in the app). Without it (tests on
/// Linux, no layout yet) the fallback weight `latin + 1.9 x CJK` with thresholds 80 / 200 decides.
public enum StageScale {
    public typealias Measure = (_ text: String, _ role: StageRole) -> Int

    public static let displayLines = 3
    public static let titleLines = 6
    /// Fallback thresholds (weighted characters) for `display` and `title`.
    public static let fallbackThresholds: [Double] = [80, 200]
    public static let fallbackCJKWeight = 1.9

    /// Answers and run results start at `title`: an answer is never shouted.
    public static let answerFloor: StageRole = .title

    /// Role for a text with no history (pure).
    public static func role(for text: String, measure: Measure? = nil) -> StageRole {
        if let measure {
            if measure(text, .display) <= displayLines { return .display }
            if measure(text, .title) <= titleLines { return .title }
            return .body
        }
        let w = fallbackLength(text)
        if w <= fallbackThresholds[0] { return .display }
        if w <= fallbackThresholds[1] { return .title }
        return .body
    }

    /// Only steps down: the role after `current` for the text so far (answers start at `answerFloor`, greeting / approval /
    /// transcript at `display`).
    public static func next(current: StageRole, text: String, floor: StageRole = .display, measure: Measure? = nil) -> StageRole {
        let held = max(current, floor)
        if held == .body { return .body }               // nothing below: skip the measurement while a long answer streams
        return max(held, role(for: text, measure: measure))
    }

    /// `latin + 1.9 x CJK` (calibrated on Geist's 0.58 em average advance against 1 em ideographs).
    public static func fallbackLength(_ s: String) -> Double {
        s.unicodeScalars.reduce(0) { n, u in n + (TextScript.isCJK(u) ? fallbackCJKWeight : 1) }
    }

    /// `latinChars + 1.6 x cjkChars`: a length measure used by card and fold policies (not by the type scale any more).
    public static let cjkWeight = 1.6
    public static func weightedLength(_ s: String) -> Double {
        s.unicodeScalars.reduce(0) { n, u in n + (TextScript.isCJK(u) ? cjkWeight : 1) }
    }

    static func isCJK(_ u: Unicode.Scalar) -> Bool { TextScript.isCJK(u) }
}
