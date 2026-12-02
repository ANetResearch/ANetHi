import SwiftUI

/// Tick Gauge F11：`ticks` 根细竖线，前 `value × ticks` 根为墨色，其余为 `border`。
/// 揭示：逐根点亮（12 ms 间隔）。`onSeek`：可拖动定位（播放进度 H4，20 根）；拖动时每过一根触发一次 `.selection` 触感。
public struct HiTickGauge: View {
    let value: Double
    let ticks: Int
    let onSeek: ((Double) -> Void)?
    @State private var lastTick = -1
    public init(value: Double, ticks: Int = 10, onSeek: ((Double) -> Void)? = nil) {
        self.value = min(1, max(0, value)); self.ticks = max(1, ticks); self.onSeek = onSeek
    }
    public var body: some View {
        GeometryReader { geo in
            HiReveal(duration: HiChartTokens.dotStagger * Double(ticks) + 0.2) { _, e in
                Canvas { ctx, size in
                    let on = Int((value * Double(ticks)).rounded())
                    let step = size.width / CGFloat(ticks)
                    for i in 0..<ticks {
                        let x = step * (CGFloat(i) + 0.5)
                        let lit = e >= HiChartTokens.dotStagger * Double(i)
                        var p = Path(); p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height))
                        let isOn = i < on && lit
                        ctx.stroke(p, with: .color(isOn ? HiChartTokens.ladder(0) : Color.sh.border), style: StrokeStyle(lineWidth: isOn ? 1.5 : 1, lineCap: .round))
                    }
                }
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let v = min(1, max(0, g.location.x / max(geo.size.width, 1)))
                let t = Int((v * Double(ticks)).rounded())
                if t != lastTick { lastTick = t; Haptics.select() }
                onSeek?(v)
            }.onEnded { _ in lastTick = -1 }, isEnabled: onSeek != nil)
        }
        .frame(height: 20)
        .accessibilityElement().accessibilityValue("\(Int(value * 100))%")
        .accessibilityAdjustableAction { dir in
            guard let onSeek else { return }
            onSeek(min(1, max(0, value + (dir == .increment ? 0.1 : -0.1))))
        }
    }
}
