import SwiftUI

/// 抽屉里的一个文字标签（§6.2）：`hi` 24 pt，行高 64，选中 / 最近访问墨色 1.0，其余 0.62；没有图标、没有下划线。
/// `count`：等待数（caption）；`showsDot`：红点（只在有等待审批时，P10）。
public struct StripTabRow: View {
    let title: String
    let selected: Bool
    let count: Int?
    let showsDot: Bool
    let action: () -> Void

    public init(_ title: String, selected: Bool = false, count: Int? = nil, showsDot: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.selected = selected; self.count = count; self.showsDot = showsDot; self.action = action
    }

    public var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .conversationText(.hi, ink: selected ? 1.0 : 0.62)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let count, count > 0 {
                    HStack(spacing: 6) {
                        Text("\(count)").conversationText(.caption)
                        if showsDot { PulseDotAdapter(size: 6) }
                    }
                }
            }
            .padding(.trailing, 16)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count.map { $0 > 0 ? "\(title), \($0)" : title } ?? title)
    }
}
