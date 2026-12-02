import SwiftUI

/// Rung Bars F1：一根横条 = 若干「梯级」（每级 `unit` 个单位）。胶囊一端、宽 ≥ 6、灰阶最深 = 最重要。
public struct HiRungBars: View {
    let rows: [(label: String, value: Int)]
    let unit: Int
    public init(rows: [(label: String, value: Int)], unit: Int) { self.rows = rows; self.unit = max(1, unit) }
    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                HStack(spacing: 12) {
                    Text(r.label).font(.shMono(.xs, .medium)).tracking(0.88).textCase(.uppercase).foregroundStyle(Color.sh.mutedForeground)
                        .frame(width: 56, alignment: .leading)
                    Canvas { ctx, size in
                        let rungs = max(0, Int((Double(r.value) / Double(unit)).rounded(.up)))
                        let w: CGFloat = 6, gap: CGFloat = 4
                        var x: CGFloat = 0
                        for _ in 0..<rungs {
                            guard x + w <= size.width else { break }
                            ctx.fill(Path(roundedRect: CGRect(x: x, y: 0, width: w, height: size.height), cornerRadius: 3), with: .color(HiChartTokens.ladder(HiChartTokens.fiveStep[min(i, 4)])))
                            x += w + gap
                        }
                    }
                    .frame(height: 16)
                    Text("\(r.value)").font(.shMono(.xs, .medium)).monospacedDigit().foregroundStyle(Color.sh.foreground)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(rows.map { "\($0.label) \($0.value)" }.joined(separator: ", "))
    }
}
