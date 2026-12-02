import SwiftUI

/// UX v3 §5.4：`+` 菜单。**不是容器**：纸色上的六行，行间发丝线，顶部一条发丝线；没有模糊、没有圆角。
/// 行高 56（AX2+ 为 64），`you` 22 pt 文字，左边 18 pt Lucide 图标。进场：每行上升 12 pt + 淡入，错开 40 ms（M13）。
/// 关闭：点外面（调用方放一层透明点击区）、在列表上向下划、再点 `+`。
public struct AttachMenu: View {
    public struct Row: Identifiable, Equatable {
        public var id: String
        public var icon: LucideIcon
        public var title: String
        public var enabled: Bool
        public init(id: String, icon: LucideIcon, title: String, enabled: Bool = true) {
            self.id = id; self.icon = icon; self.title = title; self.enabled = enabled
        }
    }

    let rows: [Row]
    /// 例如 `10 at a time`（达到附件上限时）。
    let footnote: String?
    let onSelect: (String) -> Void
    let onDismiss: () -> Void

    @Environment(\.dynamicTypeSize) private var dts
    @Environment(\.conversationReduceMotion) private var reduce
    @State private var appeared = false

    public init(rows: [Row], footnote: String? = nil, onSelect: @escaping (String) -> Void, onDismiss: @escaping () -> Void) {
        self.rows = rows; self.footnote = footnote; self.onSelect = onSelect; self.onDismiss = onDismiss
    }

    private var rowHeight: CGFloat { dts >= .accessibility2 ? ConversationTokens.attachRowHeightAX : ConversationTokens.attachRowHeight }

    public var body: some View {
        ZStack(alignment: .top) {
            Color.sh.background
            VStack(spacing: 0) {
                Rectangle().fill(Color.sh.border).frame(height: ConversationTokens.hairline)
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                    row(r, index: i)
                    if i < rows.count - 1 { Rectangle().fill(Color.sh.border).frame(height: ConversationTokens.hairline).padding(.horizontal, ConversationTokens.margin) }
                }
                if let footnote {
                    Text(footnote).conversationText(.caption)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, ConversationTokens.margin).padding(.vertical, 10)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .gesture(
            DragGesture(minimumDistance: 24)
                .onEnded { v in if v.translation.height > 40, abs(v.translation.width) < v.translation.height { onDismiss() } }
        )
        .onAppear { appeared = true }
        .accessibilityElement(children: .contain)
    }

    private func row(_ r: Row, index i: Int) -> some View {
        Button { onSelect(r.id) } label: {
            HStack(spacing: 16) {
                Icon(r.icon, size: 18).frame(width: 22)
                Text(r.title).conversationText(.you, ink: 1.0).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, ConversationTokens.margin)
            .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(r.enabled ? 1 : 0.35)
        }
        .buttonStyle(AttachRowStyle())
        .disabled(!r.enabled)
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared || reduce ? 0 : 12)
        .animation(reduce ? .linear(duration: ConversationMotion.reduceDuration)
                          : ConversationMotion.animation(.attachMenu, reduceMotion: false).delay(Double(i) * Motion.stagger),
                   value: appeared)
        .accessibilityLabel(r.title)
    }
}

private struct AttachRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.55 : 1) }
}
