import HiCore
import SwiftUI

/// Painting wash colours for the watercolor cards (doc 31, 1.3 and 7.1): two soft colours per palette, a light and a dark pair.
/// The wash is the only signal that a card is being painted; it never uses Hi's red.
public extension ShColors {
    /// `(first, second)` for the two radial washes of a `painting` card. Max alpha 0.45 is applied by `ShPaintingWash`.
    func wash(_ palette: CardPalette) -> (Color, Color) {
        let p = WashTokens.pairs[palette] ?? WashTokens.pairs[.dawn]!
        return (Color(light: p.light.0, dark: p.dark.0), Color(light: p.light.1, dark: p.dark.1))
    }
}

/// Numbers of the painting wash (doc 31, 1.4). transitions.dev 14 Skeleton pulse, slowed down: `ShSkeleton` pulses 1 s to 0.5;
/// the wash pulses 3 s each way to the same 0.5 (documented deviation: a 1 s pulse held for a minute reads as an alarm).
public enum WashTokens {
    /// Light and dark hex pairs, verbatim from doc 31 section 7.1.
    static let pairs: [CardPalette: (light: (UInt32, UInt32), dark: (UInt32, UInt32))] = [
        .dawn: ((0xF4C7A1, 0xF2A7A0), (0x8A5A3C, 0x87504C)),
        .honey: ((0xF1D38A, 0xE7B467), (0x7E6A35, 0x7A5A2E)),
        .sage: ((0xBFD3B0, 0x9DB89A), (0x4E6248, 0x45573F)),
        .harbor: ((0xA9D3D0, 0xF0B7A4), (0x3E5F5D, 0x7A5448)),
        .dusk: ((0xC9B3DA, 0xF3C2A8), (0x5A4A6A, 0x7A5A4A)),
        .rose: ((0xEDB8B8, 0xD99A86), (0x7A4E4E, 0x6E4A3E)),
        .ink: ((0xA9B8D8, 0xC9CDD6), (0x3E4A66, 0x4A4E58)),
        .autumn: ((0xE3A377, 0xD9B25F), (0x7A4A2E, 0x6E5A2E)),
    ]

    /// Peak wash alpha.
    public static let maxAlpha: Double = 0.45
    /// Alpha once the breath stops (after `breathLimit`, with Reduce Motion, or held by the network).
    public static let restAlpha: Double = 0.30
    /// Bloom: scale 0.6 -> 1.0, alpha 0 -> 0.45, ease-in-out, once.
    public static let bloomDuration: Double = 2.4
    public static let bloomFromScale: Double = 0.6
    /// `ShSkeleton`'s pulse floor (alpha x 0.5) and period (1 s each way).
    public static let pulseMin: Double = 0.5
    public static let pulse: Double = 1.0
    /// One breath each way: 3 x the skeleton pulse.
    public static let breathHalf: Double = 3 * pulse
    /// The wash breathes at most this long after the card became visible in this foreground session, then holds `restAlpha`.
    public static let breathLimit: Double = 120

    /// `(scale, alpha)` of the wash `t` seconds after it became visible. Pure, so tests and `-HiPause wash:<f>` share it.
    /// - Parameters:
    ///   - reduceMotion: static wash at `restAlpha`.
    ///   - pause: a frozen bloom fraction 0...1 (`-HiPause wash:<f>`), for screenshots.
    public static func state(at t: Double, reduceMotion: Bool, pause: Double? = nil) -> (scale: Double, alpha: Double) {
        if reduceMotion { return (1, restAlpha) }
        if let pause {
            let e = ease(min(1, max(0, pause)))
            return (bloomFromScale + (1 - bloomFromScale) * e, maxAlpha * e)
        }
        if t < bloomDuration {
            let e = ease(max(0, t) / bloomDuration)
            return (bloomFromScale + (1 - bloomFromScale) * e, maxAlpha * e)
        }
        if t >= breathLimit { return (1, restAlpha) }
        // Breath: 0.45 <-> 0.45 x pulseMin, starting at the top (continuous with the end of the bloom).
        let phase = (t - bloomDuration) / (2 * breathHalf)
        let k = 0.5 + 0.5 * cos(2 * Double.pi * phase)
        return (1, maxAlpha * (pulseMin + (1 - pulseMin) * k))
    }

    /// Whether the wash still changes over time at `t` (TimelineView pauses otherwise).
    public static func isAnimating(at t: Double, reduceMotion: Bool, pause: Double?) -> Bool {
        !reduceMotion && pause == nil && t < breathLimit
    }

    /// CSS ease-in-out, cubic-bezier(0.42, 0, 0.58, 1) (`Motion.td.easeInOut`).
    static func ease(_ x: Double) -> Double {
        UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.42, y: 0), endControlPoint: UnitPoint(x: 0.58, y: 1)).value(at: x)
    }

    /// Deterministic 0...1 numbers from a card id (FNV-1a; `hashValue` is seeded per process, screenshots must be stable).
    public static func unit(_ seed: String, _ salt: UInt64) -> Double {
        var h: UInt64 = 0xCBF29CE484222325 ^ salt
        for b in seed.utf8 { h ^= UInt64(b); h = h &* 0x100000001B3 }
        h ^= h >> 33; h = h &* 0xFF51AFD7ED558CCD; h ^= h >> 33
        return Double(h % 10_000) / 10_000
    }
}

/// When each painting card's wash started (doc 31, 1.4: the bloom happens once, when painting begins). Lives outside the view, so a
/// wash whose view is recreated (back to Home from a page, a Moments tile scrolling back in) continues in the breath, or at rest after
/// `breathLimit`, instead of blooming again (A8: no motion without a cause). Keyed by card id (`seed`).
@MainActor
public enum WashClock {
    private static var starts: [String: Date] = [:]

    /// The wash start for `seed`: the recorded one, or `now` (a first sight: it blooms) recorded from here on.
    public static func start(for seed: String, now: Date = Date()) -> Date {
        if let s = starts[seed] { return s }
        starts[seed] = now
        return now
    }

    /// The app became active again: every known wash skips the bloom and restarts its 2-minute breath (the limit counts per
    /// foreground session).
    public static func activated(now: Date = Date()) {
        let s = now.addingTimeInterval(-WashTokens.bloomDuration)
        for k in starts.keys { starts[k] = s }
    }

    /// The card left `painting` (or is painted again): its next painting blooms once more.
    public static func forget(_ seed: String) { starts[seed] = nil }

    /// Tests only.
    public static func reset() { starts = [:] }
}
