import SwiftUI

/// 一条发丝线（1 pt，`Color.sh.border`）。
public struct HairlineRule: View {
    public init() {}
    public var body: some View {
        Rectangle().fill(Color.sh.border).frame(height: ConversationTokens.hairline).accessibilityHidden(true)
    }
}

/// 句子行：没有卡片、没有框。两种版式：
/// - `.setting`：左 `you` 22 pt 标签，右 `hi` 19 pt 值（`mutedForeground`），行高 >= 56。
/// - `.sentence`：`hi` 24 pt 一句话 + 下方 caption。
/// 行与行之间一条发丝线（`rule`）。可点击时整行命中。
public struct SentenceRow<Trailing: View>: View {
    public enum Style { case setting, sentence }
    let style: Style
    let title: String
    let value: String?
    let caption: String?
    let ink: CGFloat?
    let rule: Bool
    let action: (() -> Void)?
    let trailing: Trailing
    @Environment(\.dynamicTypeSize) private var dts

    public init(_ title: String, value: String? = nil, caption: String? = nil, style: Style = .sentence, ink: CGFloat? = nil,
                rule: Bool = true, action: (() -> Void)? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title; self.value = value; self.caption = caption; self.style = style; self.ink = ink
        self.rule = rule; self.action = action; self.trailing = trailing()
    }

    public var body: some View {
        if let action {
            Button(action: action) { row }.buttonStyle(RowPressStyle())
        } else {
            row
        }
    }

    private var row: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if style == .setting && !dts.isAccessibilitySize {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(title).conversationText(.you, ink: ink ?? 1.0).lineLimit(2)
                        Spacer(minLength: 8)
                        if let value {
                            Text(value).conversationText(.hiOld).foregroundStyle(Color.sh.mutedForeground).multilineTextAlignment(.trailing)
                        }
                        trailing
                    }
                    .padding(.vertical, 14)
                    .frame(minHeight: 56)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(title).conversationText(style == .setting ? .you : .hi, ink: ink ?? 1.0)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            if style == .sentence, let value { Text(value).conversationText(.mono) }
                            trailing
                        }
                        if style == .setting, let value {
                            Text(value).conversationText(.hiOld).foregroundStyle(Color.sh.mutedForeground)
                        }
                        if let caption { Text(caption).conversationText(.caption).fixedSize(horizontal: false, vertical: true) }
                    }
                    .padding(.vertical, 14)
                    .frame(minHeight: 56, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            if rule { HairlineRule() }
        }
        .accessibilityElement(children: .combine)
    }
}

public extension SentenceRow where Trailing == EmptyView {
    init(_ title: String, value: String? = nil, caption: String? = nil, style: Style = .sentence, ink: CGFloat? = nil,
         rule: Bool = true, action: (() -> Void)? = nil) {
        self.init(title, value: value, caption: caption, style: style, ink: ink, rule: rule, action: action) { EmptyView() }
    }
}

/// 点按只降透明度（页面保持平静）。
public struct RowPressStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.55 : 1)
    }
}
