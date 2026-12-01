import SwiftUI

/// 已完成语音的静态波形（Canvas）。`progress` 之前的条为 foreground，之后为 mutedForeground。VoiceOver 隐藏。
public struct HiWaveform: View {
    let samples: [Float]
    let progress: Double
    public init(samples: [Float], progress: Double = 0) { self.samples = samples; self.progress = progress }
    public var body: some View {
        Canvas { gc, size in
            let n = samples.count
            guard n > 0 else { return }
            let gap: CGFloat = 2
            let w = max(1.5, (size.width - gap * CGFloat(n - 1)) / CGFloat(n))
            for (i, v) in samples.enumerated() {
                let h = max(3, CGFloat(min(1, max(0, v))) * size.height)
                let r = CGRect(x: CGFloat(i) * (w + gap), y: (size.height - h) / 2, width: w, height: h)
                let played = Double(i) / Double(n) < progress
                gc.fill(Path(roundedRect: r, cornerRadius: w / 2),
                        with: .color(played ? Color.sh.foreground : Color.sh.mutedForeground.opacity(0.6)))
            }
        }
        .frame(height: 22)
        .accessibilityHidden(true)
    }
}

/// 空页（§5.19）：横格线 + 一句话。
public struct HiEmptyPage: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(text).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                .padding(.leading, HiNote.contentX).padding(.trailing, HiNote.gutter).padding(.bottom, 14)
            ForEach(0..<4, id: \.self) { _ in
                HiRuledLine()
                Color.clear.frame(height: 35)
            }
        }
    }
}
