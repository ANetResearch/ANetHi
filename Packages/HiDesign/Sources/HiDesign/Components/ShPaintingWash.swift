import HiCore
import SwiftUI

/// The painting placeholder's wash (doc 31, 1.3 / 1.4): two soft radial washes in the card's palette on blank paper.
/// Bloom 2.4 s once per painting (`WashClock`), then a slow breath (3 s each way) for at most 2 minutes after the card became visible in this foreground
/// session, then static at 0.30. Gradients only (no `.blur`, spec 9.3). Reduce Motion: static at 0.30.
/// Centres come from a hash of the card id, so the same card always looks the same (screenshots are stable).
public struct ShPaintingWash: View {
    let palette: CardPalette
    let seed: String
    /// `false` while the menu pans or the view is off screen: the wash holds its current look and nothing animates.
    let animates: Bool
    /// `-HiPause wash:<f>`: freeze the bloom at this fraction.
    let pause: Double?

    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.scenePhase) private var scenePhase
    /// When this card's wash started in this foreground session (the 2-minute breath limit counts from here). Shared per card through
    /// `WashClock`, so a recreated view does not bloom again.
    @State private var start: Date
    /// Bumped once when the breath limit passes, so the timeline stops ticking.
    @State private var expired = 0

    public init(palette: CardPalette, seed: String, animates: Bool = true, pause: Double? = nil) {
        self.palette = palette; self.seed = seed; self.animates = animates; self.pause = pause
        _start = State(initialValue: WashClock.start(for: seed))
    }

    public var body: some View {
        let _ = expired
        let live = animates && WashTokens.isAnimating(at: Date().timeIntervalSince(start), reduceMotion: reduce, pause: pause)
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !live)) { ctx in
            let s = WashTokens.state(at: ctx.date.timeIntervalSince(start), reduceMotion: reduce, pause: pause)
            layer(scale: s.scale, alpha: s.alpha)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { start = WashClock.start(for: seed) }
        .task(id: start) {
            let left = WashTokens.breathLimit - Date().timeIntervalSince(start)
            if left > 0 { try? await Task.sleep(for: .seconds(left + 0.1)) }
            if !Task.isCancelled { expired += 1 }
        }
        .onChange(of: scenePhase) { _, p in
            guard p == .active else { return }
            WashClock.activated()
            start = WashClock.start(for: seed)
        }
    }

    private func layer(scale: Double, alpha: Double) -> some View {
        let (c1, c2) = Color.sh.wash(palette)
        let p1 = UnitPoint(x: 0.28 + 0.24 * WashTokens.unit(seed, 1), y: 0.30 + 0.25 * WashTokens.unit(seed, 2))
        let p2 = UnitPoint(x: 0.50 + 0.24 * WashTokens.unit(seed, 3), y: 0.48 + 0.26 * WashTokens.unit(seed, 4))
        let r1 = 0.50 + 0.10 * WashTokens.unit(seed, 5), r2 = 0.40 + 0.10 * WashTokens.unit(seed, 6)
        return GeometryReader { g in
            let side = min(g.size.width, g.size.height)
            ZStack {
                RadialGradient(colors: [c1.opacity(alpha), c1.opacity(alpha * 0.55), c1.opacity(0)], center: p1,
                               startRadius: 0, endRadius: side * r1 * scale)
                RadialGradient(colors: [c2.opacity(alpha * 0.9), c2.opacity(alpha * 0.45), c2.opacity(0)], center: p2,
                               startRadius: 0, endRadius: side * r2 * scale)
            }
        }
    }
}
