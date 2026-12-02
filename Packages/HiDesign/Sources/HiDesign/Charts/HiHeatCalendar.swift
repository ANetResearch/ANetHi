import SwiftUI

/// Calendar Heat L17：一列一周、一行一个星期几；每天一个点，灰阶深浅 = 次数，没有记录的日子是 `border` 色的小点。
public struct HiHeatCalendar: View {
    let counts: [Date: Int]
    var calendar: Calendar
    /// 朗读摘要（如 "12 notes over 30 days"）；调用方给本地化文案，缺省 "总数 / 天数"。
    let accessibilitySummary: String?
    public init(counts: [Date: Int], calendar: Calendar = .current, accessibilitySummary: String? = nil) { self.counts = counts; self.calendar = calendar; self.accessibilitySummary = accessibilitySummary }

    /// 布局（纯函数，测试用）：每个日期的 (列, 行)。列 = 距首周起点的周数，行 = 与 `firstWeekday` 的偏差。
    static func grid(days: [Date], calendar: Calendar) -> (cells: [(Date, col: Int, row: Int)], columns: Int) {
        guard let first = days.min() else { return ([], 0) }
        let start = calendar.startOfDay(for: first)
        let lead = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        let anchor = calendar.date(byAdding: .day, value: -lead, to: start) ?? start
        var cols = 0
        let cells = days.sorted().map { day -> (Date, col: Int, row: Int) in
            let off = calendar.dateComponents([.day], from: anchor, to: calendar.startOfDay(for: day)).day ?? 0
            cols = max(cols, off / 7 + 1)
            return (day, off / 7, off % 7)
        }
        return (cells, cols)
    }

    public var body: some View {
        let g = Self.grid(days: Array(counts.keys), calendar: calendar)
        let mx = max(1, counts.values.max() ?? 1)
        HiReveal(duration: HiChartTokens.dotStagger * Double(max(1, g.cells.count)) + 0.2) { _, e in
            Canvas { ctx, size in
                guard g.columns > 0 else { return }
                let d = min(14, size.width / CGFloat(g.columns))
                for (k, c) in g.cells.enumerated() {
                    guard e >= HiChartTokens.dotStagger * Double(k) else { continue }
                    let n = counts[c.0, default: 0]
                    let rect = CGRect(x: CGFloat(c.col) * d + d * 0.2, y: CGFloat(c.row) * d + d * 0.2, width: d * 0.6, height: d * 0.6)
                    if n == 0 {
                        ctx.fill(Path(ellipseIn: rect.insetBy(dx: d * 0.15, dy: d * 0.15)), with: .color(Color.sh.border))
                    } else {
                        let step = [0, 1, 3, 4][max(0, min(3, 3 - Int((Double(n) / Double(mx) * 3).rounded(.down))))]
                        ctx.fill(Path(ellipseIn: rect), with: .color(HiChartTokens.ladder(step)))
                    }
                }
            }
        }
        .frame(height: 7 * min(14, 360 / CGFloat(max(1, g.columns))))
        .accessibilityElement().accessibilityLabel(Text(verbatim: accessibilitySummary ?? "\(counts.values.reduce(0, +)) / \(counts.count)"))
    }
}
