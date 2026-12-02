import Accessibility
import SwiftUI

/// 分类图（Rung Bars / Dot Waffle）的 Audio Graphs 描述：x 轴 = 类别，y 轴 = 数值。
struct HiCategoricalDescriptor: AXChartDescriptorRepresentable {
    let rows: [(label: String, value: Int)]

    func makeChartDescriptor() -> AXChartDescriptor {
        let x = AXCategoricalDataAxisDescriptor(title: "", categoryOrder: rows.map(\.label))
        let top = Double(rows.map(\.value).max() ?? 1)
        let y = AXNumericDataAxisDescriptor(title: "", range: 0...max(1, top), gridlinePositions: []) { HiChartFormat.plain($0) }
        let series = AXDataSeriesDescriptor(name: "", isContinuous: false,
                                            dataPoints: rows.map { AXDataPoint(x: $0.label, y: Double($0.value)) })
        return AXChartDescriptor(title: "", summary: rows.map { "\($0.label) \($0.value)" }.joined(separator: ", "),
                                 xAxis: x, yAxis: y, additionalAxes: [], series: [series])
    }
    func updateChartDescriptor(_ descriptor: AXChartDescriptor) {}
}
