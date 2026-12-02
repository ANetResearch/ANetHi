import SwiftUI

/// Barcode L3：录音电平，细竖线（2 pt，`foreground` 0.5，24 pt 高），从右向左流动。取代 v3 `WaveformUnderline`。
/// 非 shadcn 组件（文档化例外）。`level` 为实时幅度 0…1；采样历史在内部维护。
public struct HiBarcodeLevel: View {
    var level: Double
    @State private var history: [Double] = Array(repeating: 0, count: 48)
    public init(level: Double) { self.level = min(1, max(0, level)) }
    public var body: some View {
        Canvas { ctx, size in
            let n = history.count
            let step = size.width / CGFloat(n)
            for (i, h) in history.enumerated() {
                let x = step * (CGFloat(i) + 0.5)
                let hh = max(2, CGFloat(h) * size.height)
                var p = Path(); p.move(to: CGPoint(x: x, y: (size.height - hh) / 2)); p.addLine(to: CGPoint(x: x, y: (size.height + hh) / 2))
                ctx.stroke(p, with: .color(Color.sh.foreground.opacity(0.5)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
        }
        .frame(height: 24)
        .onChange(of: level, initial: true) { _, l in history.removeFirst(); history.append(l) }
        .accessibilityHidden(true)      // 装饰：电平始终与录音时间 / 状态文字成对出现，文字承担朗读
    }
}
