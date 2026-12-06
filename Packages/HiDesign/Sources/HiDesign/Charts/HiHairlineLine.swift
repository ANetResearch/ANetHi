import Charts
import HiCore
import SwiftUI

/// Hairline Line F2：Swift Charts 0.6 pt 细线（catmull-rom 缓曲线，无逐点标记）+ 一组实心高亮点（`highlightWeekday` 指定的星期几，缺省只高亮最后一天）；水平 0.5 pt 网格，无坐标轴线、无刻度。
/// 揭示：从左到右 500 ms smooth-out（遮罩，等价于 trim）；按住并拖动选点 → 竖线 + `ShTooltip`，松手后钉住 2 s。
public struct HiHairlineLine: View {
    let points: [(Date, Double)]
    /// 高亮这个星期几（`Calendar.component(.weekday)`，1 = 周日）的点；`nil` = 只高亮最后一点。
    let highlightWeekday: Int?
    @Environment(\.dynamicTypeSize) private var dts
    @State private var selected: Date?
    @State private var pinned: Date?
    @State private var unpin: Task<Void, Never>?
    public init(points: [(Date, Double)], highlightWeekday: Int? = nil) { self.points = points; self.highlightWeekday = highlightWeekday }

    private var shown: (Date, Double)? {
        guard let d = pinned ?? selected else { return nil }
        return points.min { abs($0.0.timeIntervalSince(d)) < abs($1.0.timeIntervalSince(d)) }
    }

    public var body: some View {
        HiReveal { p, _ in
            chart.padding(.top, 10).mask(alignment: .leading) { GeometryReader { g in Rectangle().frame(width: g.size.width * p) } }
        }
        .frame(height: 124)
        .accessibilityChartDescriptor(HairlineDescriptor(points: points))
    }

    private func isHighlighted(_ d: Date) -> Bool {
        if let w = highlightWeekday { return Calendar.current.component(.weekday, from: d) == w }
        return d == points.last?.0
    }

    private var chart: some View {
        let ink = HiChartTokens.ladder(0)
        return Chart {
            ForEach(Array(points.enumerated()), id: \.offset) { _, pt in
                AreaMark(x: .value("Day", pt.0, unit: .day), y: .value("Value", pt.1))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(LinearGradient(colors: [ink.opacity(0.10), ink.opacity(0)], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Day", pt.0, unit: .day), y: .value("Value", pt.1))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: HiChartTokens.hairline, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(ink)
                if isHighlighted(pt.0) {
                    PointMark(x: .value("Day", pt.0, unit: .day), y: .value("Value", pt.1))
                        .symbol { Circle().fill(ink).frame(width: 5, height: 5) }
                }
            }
            if let s = shown {
                RuleMark(x: .value("Day", s.0, unit: .day))
                    .lineStyle(StrokeStyle(lineWidth: HiChartTokens.grid))
                    .foregroundStyle(Color.sh.mutedForeground)
                    .annotation(position: .top, spacing: 4, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        ShTooltip(s.0.formatted(.dateTime.day().month(.abbreviated).locale(.hi)) + " · " + HiChartFormat.plain(s.1))
                    }
            }
        }
        .chartXSelection(value: $selected)
        .chartYScale(domain: .automatic(includesZero: true))
        .chartPlotStyle { $0.background(.clear) }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: HiChartTokens.grid)).foregroundStyle(Color.sh.border)
                AxisValueLabel { if let d = v.as(Double.self) { Text(verbatim: HiChartFormat.plain(d)).font(HiFont.font(.meta, size: min(dts, HiType.meta.cap))).foregroundStyle(Color.sh.mutedForeground) } }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                AxisValueLabel(format: .dateTime.day().month(.abbreviated).locale(.hi), anchor: .top)
                    .font(HiFont.font(.meta, size: min(dts, HiType.meta.cap))).foregroundStyle(Color.sh.mutedForeground)
            }
        }
        .onChange(of: selected) { _, new in
            if let new { unpin?.cancel(); pinned = nil; _ = new; Haptics.select() }
            else if let last = shown?.0 {
                pinned = last
                unpin?.cancel()
                unpin = Task { try? await Task.sleep(for: .seconds(2)); if !Task.isCancelled { pinned = nil } }
            }
        }
    }
}

private struct HairlineDescriptor: AXChartDescriptorRepresentable {
    let points: [(Date, Double)]
    func makeChartDescriptor() -> AXChartDescriptor {
        let xs = points.map { $0.0.timeIntervalSince1970 }
        let ys = points.map(\.1)
        let x = AXNumericDataAxisDescriptor(title: "Day", range: (xs.min() ?? 0)...(xs.max() ?? 1), gridlinePositions: []) { v in
            Date(timeIntervalSince1970: v).formatted(.dateTime.day().month(.abbreviated))
        }
        let y = AXNumericDataAxisDescriptor(title: "Value", range: (ys.min() ?? 0)...(ys.max() ?? 1), gridlinePositions: []) { HiChartFormat.plain($0) }
        let series = AXDataSeriesDescriptor(name: "Series", isContinuous: true,
                                            dataPoints: points.map { AXDataPoint(x: $0.0.timeIntervalSince1970, y: $0.1) })
        return AXChartDescriptor(title: "", summary: nil, xAxis: x, yAxis: y, additionalAxes: [], series: [series])
    }
    func updateChartDescriptor(_ descriptor: AXChartDescriptor) {}
}
