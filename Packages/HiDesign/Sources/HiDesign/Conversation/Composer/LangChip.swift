import HiCore
import SwiftUI

/// UX v3 §5.3 / §10.5：录音中的识别语言芯片 `中  EN`。两组字形，`caption` 字号：当前语言墨色 1.0，另一个 `mutedForeground`。
/// 点一下 = 为本次录音切换识别语言（分析器在同一路音频上换掉），并成为下次的默认。命中区 44 x 44。
/// 另一种语言的语音资产没装好时：芯片不可切，旁边出 `Downloading...`（从不在录音中途下载）。
public struct LangChip: View {
    let active: SpeechLanguage
    let otherUsable: Bool
    let downloadingText: String?
    let a11yLabel: String
    let onToggle: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    public init(active: SpeechLanguage, otherUsable: Bool, downloadingText: String? = nil, a11yLabel: String, onToggle: @escaping () -> Void) {
        self.active = active; self.otherUsable = otherUsable; self.downloadingText = downloadingText
        self.a11yLabel = a11yLabel; self.onToggle = onToggle
    }

    private func ink(_ on: Bool) -> Color {
        on ? ConversationTokens.ink(1.0, dark: scheme == .dark, highContrast: contrast == .increased) : Color.sh.mutedForeground
    }

    public var body: some View {
        HStack(spacing: 10) {
            if let downloadingText, !otherUsable {
                Text(downloadingText).conversationText(.caption)
            }
            Button {
                guard otherUsable else { return }
                onToggle()
            } label: {
                HStack(spacing: 8) {
                    Text(verbatim: SpeechLanguage.zhCN.chipGlyph).foregroundStyle(ink(active == .zhCN))
                    Text(verbatim: SpeechLanguage.enUS.chipGlyph).foregroundStyle(ink(active == .enUS))
                }
                .conversationFont(.caption)
                .frame(minWidth: ConversationTokens.minHit, minHeight: ConversationTokens.minHit, alignment: .trailing)
                .contentShape(Rectangle())
                .opacity(otherUsable ? 1 : 0.6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(a11yLabel)
            .accessibilityAddTraits(.isButton)
        }
    }
}
