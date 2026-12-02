import SwiftUI

/// Calendar Heat L17：每天一个点，灰阶深浅 = 次数。
public struct HiHeatCalendar: View {
    let counts: [Date: Int]
    public init(counts: [Date: Int]) { self.counts = counts }
    public var body: some View {
        let cal = Calendar.current
        let days = counts.keys.sorted()
        Canvas { ctx, size in
            guard let first = days.first else { return }
            let mx = max(1, counts.values.max() ?? 1)
            let d: CGFloat = 12
            for day in days {
                let off = cal.dateComponents([.day], from: cal.startOfDay(for: first), to: cal.startOfDay(for: day)).day ?? 0
                let col = off / 7, row = off % 7
                let level = counts[day, default: 0]
                let idx = level == 0 ? 6 : max(0, 4 - Int(Double(level) / Double(mx) * 4))
                ctx.fill(Path(ellipseIn: CGRect(x: CGFloat(col) * d + 2, y: CGFloat(row) * d + 2, width: d - 4, height: d - 4)), with: .color(HiChartTokens.ladder(idx)))
            }
        }
        .frame(height: 7 * 12)
        .accessibilityHidden(true)
    }
}
