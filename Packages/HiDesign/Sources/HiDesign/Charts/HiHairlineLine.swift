import SwiftUI

/// Hairline Line F2：0.6 pt 细线 + 周末空心点；水平 0.5 pt 网格，无坐标轴。
public struct HiHairlineLine: View {
    let points: [(Date, Double)]
    let hollowWeekends: Bool
    public init(points: [(Date, Double)], hollowWeekends: Bool = true) { self.points = points; self.hollowWeekends = hollowWeekends }
    public var body: some View {
        Canvas { ctx, size in
            guard points.count > 1, let lo = points.map(\.1).min(), let hi = points.map(\.1).max() else { return }
            let span = max(hi - lo, 1e-9)
            func pt(_ i: Int) -> CGPoint {
                CGPoint(x: size.width * CGFloat(i) / CGFloat(points.count - 1), y: size.height - 4 - (size.height - 8) * CGFloat((points[i].1 - lo) / span))
            }
            for k in 0...2 {
                var g = Path(); let y = size.height * CGFloat(k) / 2
                g.move(to: CGPoint(x: 0, y: y)); g.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(g, with: .color(Color.sh.border), lineWidth: HiChartTokens.grid)
            }
            var line = Path(); line.move(to: pt(0))
            for i in 1..<points.count { line.addLine(to: pt(i)) }
            ctx.stroke(line, with: .color(HiChartTokens.ladder(0)), lineWidth: HiChartTokens.hairline)
            if hollowWeekends {
                for i in points.indices where Calendar.current.isDateInWeekend(points[i].0) {
                    let r = CGRect(x: pt(i).x - 2.5, y: pt(i).y - 2.5, width: 5, height: 5)
                    ctx.fill(Path(ellipseIn: r), with: .color(Color.sh.background))
                    ctx.stroke(Path(ellipseIn: r), with: .color(HiChartTokens.ladder(0)), lineWidth: HiChartTokens.hairline)
                }
            }
        }
        .frame(height: 96)
        .accessibilityHidden(true)
    }
}
