import SwiftUI

/// 语音话轮的波形下划线（§4.5）：横跨文字宽度的一条 1.5 pt 折线，静态峰值（与 `HiWaveform` 同款样本）。
/// `draw`：落位时从左到右画出（420 ms，调用方驱动 0…1）；`progress`：播放头扫过（已播放段墨色 1.0）。
public struct WaveformUnderline: View {
    let samples: [Float]
    let progress: Double
    let draw: Double
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    public init(samples: [Float], progress: Double = 0, draw: Double = 1) {
        self.samples = samples; self.progress = progress; self.draw = draw
    }

    public var body: some View {
        let base = ConversationTokens.ink(ConversationTokens.Ink.hiOld, dark: scheme == .dark, highContrast: contrast == .increased)
        let played = ConversationTokens.ink(ConversationTokens.Ink.full, dark: scheme == .dark, highContrast: contrast == .increased)
        Canvas { gc, size in
            guard samples.count > 1 else { return }
            let mid = size.height / 2
            let amp = (size.height - 1.5) / 2
            func path(upTo f: Double) -> Path {
                var p = Path()
                let n = samples.count
                let last = max(1, Int(Double(n - 1) * min(1, max(0, f))))
                for i in 0...last {
                    let x = size.width * CGFloat(i) / CGFloat(n - 1)
                    let y = mid - CGFloat(samples[i]) * amp * (i % 2 == 0 ? 1 : -1)
                    if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                }
                return p
            }
            let style = StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
            if draw > 0 { gc.stroke(path(upTo: draw), with: .color(base), style: style) }
            if progress > 0 { gc.stroke(path(upTo: min(draw, progress)), with: .color(played), style: style) }
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }
}
