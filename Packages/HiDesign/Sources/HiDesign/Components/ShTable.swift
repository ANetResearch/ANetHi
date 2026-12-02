import SwiftUI

/// ShTable 的列定义。`mono`：等宽数字（右对齐的数值列）。
public struct ShTableColumn: Sendable {
    public var title: String
    public var alignment: HorizontalAlignment
    public var mono: Bool
    public init(title: String, alignment: HorizontalAlignment = .leading, mono: Bool = false) { self.title = title; self.alignment = alignment; self.mono = mono }
}

private struct ShTableColumnsKey: EnvironmentKey { static let defaultValue: [ShTableColumn] = [] }
extension EnvironmentValues { var shTableColumns: [ShTableColumn] { get { self[ShTableColumnsKey.self] } set { self[ShTableColumnsKey.self] = newValue } } }

/// lieflat 皮肤的表（规格 2.8）：无卡片、无斑马纹、无单元格边框；表头 Geist Mono 11 大写 +0.08em muted；
/// 表头下与行间 0.5 pt 规线（`border`）；行高 ≥ 44；数值右对齐 Geist Mono。最多 3 列、从不横向滚动。caption = 来源线（Mono 11 大写 muted）。
public struct ShTable<Rows: View>: View {
    let caption: String?
    let columns: [ShTableColumn]
    let rows: Rows
    public init(caption: String? = nil, columns: [ShTableColumn], @ViewBuilder rows: () -> Rows) {
        self.caption = caption; self.columns = columns; self.rows = rows()
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                ForEach(Array(columns.enumerated()), id: \.offset) { _, c in
                    Text(c.title).font(.shMono(.xs, .medium)).tracking(0.88).textCase(.uppercase).foregroundStyle(Color.sh.mutedForeground)
                        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: c.alignment, vertical: .center))
                }
            }
            .frame(minHeight: 32)
            Rectangle().fill(Color.sh.border).frame(height: 0.5)
            rows.environment(\.shTableColumns, columns)
            if let caption {
                Text(caption).font(.shMono(.xs, .medium)).tracking(0.88).textCase(.uppercase).foregroundStyle(Color.sh.mutedForeground)
                    .padding(.top, 12)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// 一行：按列对齐的字符串；`selected` 用 `muted` 底。
public struct ShTableRow: View {
    @Environment(\.shTableColumns) private var columns
    let cells: [String]
    let selected: Bool
    public init(_ cells: [String], selected: Bool = false) { self.cells = cells; self.selected = selected }
    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ForEach(Array(cells.enumerated()), id: \.offset) { i, t in
                    let c = i < columns.count ? columns[i] : ShTableColumn(title: "")
                    Text(t).font(c.mono ? .shMono(.sm13, .regular) : .sh(.sm13)).monospacedDigit().foregroundStyle(Color.sh.foreground)
                        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: c.alignment, vertical: .center))
                }
            }
            .frame(minHeight: 44)
            .background(selected ? Color.sh.muted : .clear)
            Rectangle().fill(Color.sh.border).frame(height: 0.5)
        }
        .accessibilityElement(children: .combine)
    }
}
