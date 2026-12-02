import SwiftUI

/// Dot Waffle G4：10 × 10 点阵，按各部分占比涂灰阶。
public struct HiDotWaffle: View {
    let parts: [(String, Int)]
    public init(parts: [(String, Int)]) { self.parts = parts }
    public var body: some View {
        Canvas { ctx, size in
            let total = max(1, parts.reduce(0) { $0 + $1.1 })
            var cells: [Int] = []
            for (i, p) in parts.enumerated() { cells += Array(repeating: i, count: Int((Double(p.1) / Double(total) * 100).rounded())) }
            while cells.count < 100 { cells.append(max(0, parts.count - 1)) }
            let d = min(size.width, size.height) / 10
            for k in 0..<100 {
                let r = CGRect(x: CGFloat(k % 10) * d + d * 0.2, y: CGFloat(k / 10) * d + d * 0.2, width: d * 0.6, height: d * 0.6)
                ctx.fill(Path(ellipseIn: r), with: .color(HiChartTokens.series(cells[k], of: parts.count)))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 200)
        .accessibilityElement().accessibilityLabel(parts.map { "\($0.0) \($0.1)" }.joined(separator: ", "))
    }
}
