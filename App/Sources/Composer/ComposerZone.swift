import HiDesign
import SwiftUI

/// WP2 拥有 body。输入区（≈120 pt）：意图行 + 输入框 + mic + `+`；聆听模式与 `+` 菜单。通过 `session` 读写（见契约文档 20-contract.md）。
/// WP0 stub：只画占位符与发丝线。
struct ComposerZone: View {
    let session: NoteSession

    init(session: NoteSession) { self.session = session }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: V3.composer("composer.ph")).conversationText(.composer)
                .foregroundStyle(Color.sh.mutedForeground)
                .frame(minHeight: 48, alignment: .leading)
            Rectangle().fill(Color.sh.border).frame(height: ConversationTokens.hairline)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, ConversationTokens.margin)
        .frame(height: ConversationTokens.composerZoneHeight)
    }
}
