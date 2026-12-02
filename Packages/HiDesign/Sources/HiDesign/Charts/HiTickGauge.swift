import SwiftUI

/// Tick Gauge F11：`ticks` 根细竖线，前 `value × ticks` 根为墨色，其余为 `border`。
public struct HiTickGauge: View {
    let value: Double
    let ticks: Int
    public init(value: Double, ticks: Int = 10) { self.value = min(1, max(0, value)); self.ticks = max(1, ticks) }
    public var body: some View {
        Canvas { ctx, size in
            let on = Int((value * Double(ticks)).rounded())
            let step = size.width / CGFloat(ticks)
            for i in 0..<ticks {
                let x = step * (CGFloat(i) + 0.5)
                var p = Path(); p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height))
                ctx.stroke(p, with: .color(i < on ? HiChartTokens.ladder(0) : Color.sh.border), style: StrokeStyle(lineWidth: i < on ? 1.5 : 1, lineCap: .round))
            }
        }
        .frame(height: 20)
        .accessibilityElement().accessibilityValue("\(Int(value * 100))%")
    }
}
