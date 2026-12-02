import SwiftUI

// MARK: - 电平条

/// 录音电平：Canvas + `TimelineView(.animation(minimumInterval: 1/20))`，仅录制中的那一条使用。
/// 减弱动效：静态电平条。
public struct HiLevelMeter: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    var level: Float
    var live: Bool
    var tint: Color
    private static let count = 28
    private static let seed: [Float] = (0..<count).map { i in
        let x = Float(i)
        return 0.35 + 0.35 * abs(sin(x * 0.7)) * (0.5 + 0.5 * abs(cos(x * 0.31)))
    }
    @State private var history: [Float] = HiLevelMeter.seed.map { $0 * 0.6 }

    /// - Parameters:
    ///   - level: 0…1，宿主约每 50ms 更新一次。
    ///   - live: false 时暂停采样（静态条，如 Widget）。
    public init(level: Float, live: Bool = true, tint: Color = Color.sh.brand) {
        self.level = level; self.live = live; self.tint = tint
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: reduce || !live)) { ctx in
            Canvas { gc, size in
                let n = history.count
                let gap: CGFloat = 2
                let w = max(1.5, (size.width - gap * CGFloat(n - 1)) / CGFloat(n))
                for (i, v) in history.enumerated() {
                    let h = max(3, CGFloat(min(1, max(0, v))) * size.height)
                    let r = CGRect(x: CGFloat(i) * (w + gap), y: (size.height - h) / 2, width: w, height: h)
                    gc.fill(Path(roundedRect: r, cornerRadius: w / 2), with: .color(tint))
                }
            }
            .onChange(of: ctx.date) { _, _ in push() }
        }
        .frame(height: 24)
        .onAppear { if reduce { history = Self.seed.map { $0 * max(0.25, level) } } }
        .accessibilityHidden(true)
    }

    private func push() {
        var h = history
        h.removeFirst()
        let jitter = Float.random(in: 0.85...1.0)
        h.append(level * jitter)
        history = h
    }
}

