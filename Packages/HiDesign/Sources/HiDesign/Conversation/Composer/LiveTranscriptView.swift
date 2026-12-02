import HiCore
import SwiftUI

/// UX v3 §5.3 / §11.2：聆听模式的大字。**一个 `Text`、一个 `AttributedString`**（没有逐词视图、没有逐字动画）。
/// 三档墨色：已确认 1.0 · 稳定 0.6 · 尾巴 0.35（增强对比度下尾巴 0.55）。底部锚定，只向上生长；超出时顶部用 48 pt 渐隐遮罩。
public struct LiveTranscriptView: View {
    let text: StableText
    let a11yLabel: String

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    public init(text: StableText, a11yLabel: String) { self.text = text; self.a11yLabel = a11yLabel }

    private func ink(_ level: CGFloat) -> Color { ConversationTokens.ink(level, dark: scheme == .dark, highContrast: contrast == .increased) }

    /// 三段拼成一个 `AttributedString`（墨色作属性）。
    var attributed: AttributedString {
        var a = AttributedString(text.committed); a.foregroundColor = ink(ConversationTokens.Ink.full)
        var b = AttributedString(text.firm); b.foregroundColor = ink(ConversationTokens.Ink.liveFirm)
        let tailLevel = contrast == .increased ? ConversationTokens.Ink.liveTailHighContrast : ConversationTokens.Ink.liveTail
        var c = AttributedString(text.tail); c.foregroundColor = ink(tailLevel)
        return a + b + c
    }

    public var body: some View {
        Text(attributed)
            .conversationFont(.live)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .mask(
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: ConversationTokens.topFade)
                    Color.black
                }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(a11yLabel)
            .accessibilityValue(text.committed)        // 只读已确认文字；易变文字不进无障碍树
            .accessibilityAddTraits(.updatesFrequently)
    }
}
