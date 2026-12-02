import SwiftUI

/// lieflat 四件套：标题（结论，16/22 600）、副标题（图例，13 muted，" · " 分隔）、图、来源线（Geist Mono 11 大写 +0.08em）。
public struct HiChartCard<Chart: View>: View {
    let title: String
    let subtitle: String?
    let source: String
    let chart: Chart
    public init(title: String, subtitle: String? = nil, source: String, @ViewBuilder chart: () -> Chart) {
        self.title = title; self.subtitle = subtitle; self.source = source; self.chart = chart()
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.sh(.base, .semibold)).tracking(-0.32).foregroundStyle(Color.sh.foreground).accessibilityAddTraits(.isHeader)
            if let subtitle { Text(subtitle).font(.sh(.sm13)).foregroundStyle(Color.sh.mutedForeground) }
            chart.padding(.vertical, 8)
            Text(source).font(.shMono(.xs, .medium)).tracking(0.88).textCase(.uppercase).foregroundStyle(Color.sh.mutedForeground)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title + (subtitle.map { ", " + $0 } ?? ""))
    }
}
