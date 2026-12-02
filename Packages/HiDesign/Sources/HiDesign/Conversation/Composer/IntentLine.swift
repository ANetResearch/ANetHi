import SwiftUI

/// UX v3 §5.2：意图行。输入框非空时出现在输入区正上方（36 pt）：`Keep  Ask  Hand over`，`action` 20 pt。
/// 选中的词墨色 1.0 + 下划线；其余 `mutedForeground`、无下划线。点别的词只是**选中**，不发送；发送键 / 回车发出当前选中的那个。
/// VoiceOver：一个单选组（"Send as"），每个词读作 "Send as, Keep, selected"。AX2+ 改成纵向三行。
public struct IntentLine: View {
    public struct Option: Identifiable, Equatable, Sendable {
        public var id: String
        public var title: String
        public var accessibilityLabel: String
        public init(id: String, title: String, accessibilityLabel: String) {
            self.id = id; self.title = title; self.accessibilityLabel = accessibilityLabel
        }
    }

    let options: [Option]
    let selected: String
    let groupLabel: String
    let onSelect: (String) -> Void

    @Environment(\.dynamicTypeSize) private var dts
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    public init(options: [Option], selected: String, groupLabel: String, onSelect: @escaping (String) -> Void) {
        self.options = options; self.selected = selected; self.groupLabel = groupLabel; self.onSelect = onSelect
    }

    public var body: some View {
        Group {
            if dts >= .accessibility2 {
                VStack(alignment: .leading, spacing: 0) { words }
            } else {
                HStack(spacing: 22) { words }
            }
        }
        .frame(maxWidth: .infinity, minHeight: ConversationTokens.intentLineHeight, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(groupLabel)
    }

    @ViewBuilder private var words: some View {
        ForEach(options) { o in
            let on = o.id == selected
            Button { onSelect(o.id) } label: {
                Text(o.title)
                    .conversationText(.action, ink: on ? 1.0 : nil)
                    .foregroundStyle(on ? ConversationTokens.ink(1.0, dark: scheme == .dark, highContrast: contrast == .increased) : Color.sh.mutedForeground)
                    .lineLimit(1)
                    .overlay(alignment: .bottom) {
                        if on { Rectangle().fill(ConversationTokens.ink(1.0, dark: scheme == .dark, highContrast: contrast == .increased)).frame(height: 1.5).offset(y: 4) }
                    }
                    .frame(minHeight: ConversationTokens.minHit, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IntentWordStyle())
            .accessibilityLabel(o.accessibilityLabel)
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        }
    }
}

private struct IntentWordStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.55 : 1) }
}
