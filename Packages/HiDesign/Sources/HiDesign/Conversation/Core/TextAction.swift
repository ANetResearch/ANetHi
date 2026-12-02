import SwiftUI

/// 文字动作（`Allow`、`Undo`、`Pair now`…）：`action` 角色 20 pt Medium，下划线 1.5 pt（距字 4 pt），命中高度 >= 44。
/// 次级动作（`Not now`）墨色 0.55。不是按钮外观：没有底、没有框。
public struct TextAction: View {
    let title: String
    let secondary: Bool
    let underlined: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    public init(_ title: String, secondary: Bool = false, underlined: Bool = true, action: @escaping () -> Void) {
        self.title = title; self.secondary = secondary; self.underlined = underlined; self.action = action
    }

    private var level: CGFloat { secondary ? ConversationTokens.Ink.secondaryAction : ConversationTokens.Ink.full }
    private var lineColor: Color { ConversationTokens.ink(level, dark: scheme == .dark, highContrast: contrast == .increased) }

    public var body: some View {
        Button(action: action) { label }
            .buttonStyle(TextActionStyle())
    }

    private var label: some View {
        Text(title)
            .conversationText(.action, ink: level)
            .lineLimit(1)
            .overlay(alignment: .bottom) {
                if underlined { Rectangle().fill(lineColor).frame(height: 1.5).offset(y: 4) }
            }
            .frame(minWidth: ConversationTokens.minHit, minHeight: ConversationTokens.minHit, alignment: .leading)
            .contentShape(Rectangle())
    }
}

/// 按下只降透明度，不缩放（页面保持平静）。
struct TextActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.55 : 1)
    }
}
