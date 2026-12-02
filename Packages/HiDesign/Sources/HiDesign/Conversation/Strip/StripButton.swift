import SwiftUI

/// 便笺右上角的抽屉按钮（§3.1）：`panel-right` 20 pt，墨色 0.38，44 x 44 命中区；等待 / 未读时右上角一枚 6 pt 红点。
/// `visible == false`（聆听或键盘弹起）时视觉淡出为 0，但仍可被 VoiceOver / 语音控制命中（「Show menu」）。
public struct StripButton: View {
    let label: String
    let showsDot: Bool
    let visible: Bool
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var dts
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.conversationReduceMotion) private var reduce

    public init(label: String, showsDot: Bool, visible: Bool = true, action: @escaping () -> Void) {
        self.label = label; self.showsDot = showsDot; self.visible = visible; self.action = action
    }

    public var body: some View {
        let hit = dts >= .accessibility1 ? ConversationTokens.stripButtonHitAX : ConversationTokens.stripButtonHit
        Button(action: action) {
            ZStack {
                Icon(.panelRight, size: ConversationTokens.stripButtonIcon, weight: 1.75)
                    .foregroundStyle(ConversationTokens.ink(ConversationTokens.Ink.stripIcon, dark: scheme == .dark, highContrast: contrast == .increased))
                if showsDot {
                    PulseDotAdapter(size: 6).offset(x: 10, y: -9)
                }
            }
            .frame(width: hit, height: hit)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(visible ? 1 : 0)
        .animation(reduce ? nil : Motion.smoothOut(Motion.fast), value: visible)
        .accessibilityLabel(label)
        .accessibilityInputLabels([label, "Show menu", "菜单"])
    }
}
