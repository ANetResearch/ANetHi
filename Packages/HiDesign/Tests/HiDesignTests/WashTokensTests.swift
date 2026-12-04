import Foundation
import HiCore
import Testing
@testable import HiDesign

/// The painting wash (doc 31, 1.4): bloom 2.4 s, breath 0.45 <-> 0.225 for at most 2 minutes, then 0.30; Reduce Motion and `-HiPause`
/// static. `WashClock`: the bloom happens once per painting, not on every view rebuild.
@Suite struct WashTokensTests {
    private func atRest(_ s: (scale: Double, alpha: Double)) -> Bool { s.scale == 1 && s.alpha == WashTokens.restAlpha }

    @Test func bloom() {
        let s0 = WashTokens.state(at: 0, reduceMotion: false)
        #expect(s0.scale == WashTokens.bloomFromScale && s0.alpha == 0)
        let mid = WashTokens.state(at: WashTokens.bloomDuration / 2, reduceMotion: false)
        #expect(abs(mid.alpha - WashTokens.maxAlpha / 2) < 0.01)
        #expect(abs(mid.scale - 0.8) < 0.01)
        let end = WashTokens.state(at: WashTokens.bloomDuration, reduceMotion: false)
        #expect(end.scale == 1 && abs(end.alpha - WashTokens.maxAlpha) < 1e-9, "the breath starts where the bloom ends")
    }

    @Test func breathBoundsAndRest() {
        let lo = WashTokens.maxAlpha * WashTokens.pulseMin
        var minA = 1.0, maxA = 0.0
        for k in 0..<2000 {
            let t = WashTokens.bloomDuration + Double(k) * (WashTokens.breathLimit - WashTokens.bloomDuration) / 2000
            let a = WashTokens.state(at: t, reduceMotion: false).alpha
            minA = min(minA, a); maxA = max(maxA, a)
        }
        #expect(minA >= lo - 1e-9 && minA < lo + 0.01)
        #expect(maxA <= WashTokens.maxAlpha + 1e-9 && maxA > WashTokens.maxAlpha - 0.01)
        // The trough is one breath (3 s) after the bloom.
        let trough = WashTokens.state(at: WashTokens.bloomDuration + WashTokens.breathHalf, reduceMotion: false).alpha
        #expect(abs(trough - lo) < 1e-9)
        #expect(atRest(WashTokens.state(at: 120, reduceMotion: false)))
        #expect(atRest(WashTokens.state(at: 600, reduceMotion: false)))
    }

    @Test func reduceMotionAndPause() {
        #expect(atRest(WashTokens.state(at: 0, reduceMotion: true)))
        #expect(atRest(WashTokens.state(at: 30, reduceMotion: true)))
        let p = WashTokens.state(at: 50, reduceMotion: false, pause: 0.5)
        #expect(abs(p.alpha - WashTokens.maxAlpha / 2) < 0.01)
        #expect(WashTokens.state(at: 0, reduceMotion: false, pause: 1).alpha == WashTokens.maxAlpha)
    }

    @Test func animatingWindow() {
        #expect(WashTokens.isAnimating(at: 0, reduceMotion: false, pause: nil))
        #expect(WashTokens.isAnimating(at: 119.9, reduceMotion: false, pause: nil))
        #expect(!WashTokens.isAnimating(at: 120, reduceMotion: false, pause: nil))
        #expect(!WashTokens.isAnimating(at: 1, reduceMotion: true, pause: nil))
        #expect(!WashTokens.isAnimating(at: 1, reduceMotion: false, pause: 0.5))
    }

    @Test func numbers() {
        #expect(WashTokens.maxAlpha == 0.45 && WashTokens.restAlpha == 0.30 && WashTokens.bloomDuration == 2.4)
        #expect(WashTokens.breathHalf == 3 && WashTokens.breathLimit == 120)
        #expect(CardPalette.allCases.allSatisfy { WashTokens.pairs[$0] != nil })
        #expect(WashTokens.unit("card_1", 1) == WashTokens.unit("card_1", 1))
    }

    @MainActor @Test func clockBloomsOncePerPainting() {
        WashClock.reset()
        let t0 = Date(timeIntervalSince1970: 1_000)
        #expect(WashClock.start(for: "a", now: t0) == t0)
        // A recreated view (back to Home, a tile scrolling back in) keeps the first start: no second bloom.
        #expect(WashClock.start(for: "a", now: t0.addingTimeInterval(30)) == t0)
        // Back in the foreground: skip the bloom, restart the breath.
        let t1 = t0.addingTimeInterval(500)
        WashClock.activated(now: t1)
        #expect(WashClock.start(for: "a", now: t1) == t1.addingTimeInterval(-WashTokens.bloomDuration))
        // Painted again: the new painting blooms.
        WashClock.forget("a")
        let t2 = t1.addingTimeInterval(10)
        #expect(WashClock.start(for: "a", now: t2) == t2)
        WashClock.reset()
    }
}
