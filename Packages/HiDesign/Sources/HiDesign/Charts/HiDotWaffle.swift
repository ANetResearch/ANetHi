import SwiftUI

/// Dot Waffle G4：25 × 4 点阵（100 点），按各部分占比涂灰阶（最大余数法凑满 100，保证和为 100）。
/// 揭示：点逐个出现（12 ms 间隔）。
public struct HiDotWaffle: View {
    let parts: [(String, Int)]
    public init(parts: [(String, Int)]) { self.parts = parts }

    /// 100 个格子各属于哪个部分（最大余数法；测试用）。
    static func cells(_ parts: [(String, Int)]) -> [Int] {
        let total = max(1, parts.reduce(0) { $0 + max(0, $1.1) })
        let exact = parts.map { Double(max(0, $0.1)) / Double(total) * 100 }
        var counts = exact.map { Int($0) }
        let rest = 100 - counts.reduce(0, +)
        let order = exact.indices.sorted { exact[$0] - Double(counts[$0]) > exact[$1] - Double(counts[$1]) }
        for k in 0..<max(0, rest) where !order.isEmpty { counts[order[k % order.count]] += 1 }
        var out: [Int] = []
        for (i, c) in counts.enumerated() { out += Array(repeating: i, count: c) }
        return Array(out.prefix(100))
    }

    public var body: some View {
        let cells = Self.cells(parts)
        HiReveal(duration: HiChartTokens.dotStagger * 100 + 0.2) { _, e in
            Canvas { ctx, size in
                let cols = 25, cw = size.width / CGFloat(cols), ch = cw      // 100 点排成 25 x 4：整行宽、方格、低矮
                let d = cw * 0.46
                for k in 0..<min(100, cells.count) {
                    guard e >= HiChartTokens.dotStagger * Double(k) else { continue }
                    let r = CGRect(x: CGFloat(k % cols) * cw + (cw - d) / 2, y: CGFloat(k / cols) * ch + (ch - d) / 2, width: d, height: d)
                    ctx.fill(Path(ellipseIn: r), with: .color(HiChartTokens.series(cells[k], of: parts.count)))
                }
            }
        }
        .frame(maxWidth: .infinity).aspectRatio(25.0 / 4.0, contentMode: .fit)
        .accessibilityChartDescriptor(HiCategoricalDescriptor(rows: parts.map { (label: $0.0, value: $0.1) }))
    }
}
