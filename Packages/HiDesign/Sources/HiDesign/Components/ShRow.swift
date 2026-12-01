import SwiftUI

/// 列表行 / Command item：图标方块 + 标题/副标题 + 尾部。按下 bg-accent。
public struct ShRow<Trailing: View>: View {
    let icon: LucideIcon?
    let title: String
    let subtitle: String?
    let lines: Int
    let trailing: Trailing
    public init(icon: LucideIcon? = nil, title: String, subtitle: String? = nil, lines: Int = 2, @ViewBuilder trailing: () -> Trailing) {
        self.icon = icon; self.title = title; self.subtitle = subtitle; self.lines = lines; self.trailing = trailing()
    }
    public var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if let icon {
                Icon(icon, size: 16).foregroundStyle(Color.sh.mutedForeground)
                    .frame(width: 32, height: 32)
                    .background(Color.sh.muted, in: RoundedRectangle(cornerRadius: ShRadius.md, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.sh(.sm, .medium)).foregroundStyle(Color.sh.foreground).lineLimit(lines)
                if let subtitle { Text(subtitle).font(.sh(.xs)).foregroundStyle(Color.sh.mutedForeground).lineLimit(1) }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .contentShape(.rect)
    }
}

public extension ShRow where Trailing == EmptyView {
    init(icon: LucideIcon? = nil, title: String, subtitle: String? = nil, lines: Int = 2) {
        self.init(icon: icon, title: title, subtitle: subtitle, lines: lines, trailing: { EmptyView() })
    }
}

/// 分组标题（muted xs medium）。
public struct ShSectionLabel: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text).font(.sh(.xs, .medium)).foregroundStyle(Color.sh.mutedForeground).textCase(nil)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// 数字徽标：数字变化走 numericText，0 时隐藏。
public struct ShCountBadge: View {
    let count: Int
    public init(_ count: Int) { self.count = count }
    public var body: some View {
        if count > 0 {
            Text("\(count)").font(.sh(.xs, .medium)).monospacedDigit()
                .contentTransition(.numericText(value: Double(count)))
                .foregroundStyle(Color.sh.primaryForeground)
                .padding(.horizontal, 6).frame(minWidth: 18, minHeight: 18)
                .background(Color.sh.primary, in: Capsule())
                .transition(.scale(scale: 0.6).combined(with: .opacity))
                .motion(Motion.bounce(), value: count)
        }
    }
}

/// 列表行样式：隐藏系统分隔与背景，行间 1px 分割线。
public extension View {
    func shListRow() -> some View {
        self.listRowBackground(Color.clear)
            .listRowSeparatorTint(Color.sh.border)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
    }
    func shList() -> some View {
        self.listStyle(.plain).scrollContentBackground(.hidden).background(Color.sh.background)
    }
}
