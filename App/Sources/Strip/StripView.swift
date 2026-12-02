import HiCore
import HiDesign
import SwiftUI

/// 抽屉（160 pt，全高，纸色，左缘一条发丝线）（§6.2）：顶部 `Hi` + 齿轮；三个文字标签 Memory / Tasks / Agents；底部两行小字。
/// **恰好三个标签、一个图标（齿轮，设置的唯一入口）。** 点标签或齿轮调用 `onSelect`（`HiRootView` 把它交给 `TabPageHost`）。
struct StripView: View {
    let session: NoteSession
    let onSelect: (StripDestination) -> Void
    @Environment(\.dynamicTypeSize) private var dts

    init(session: NoteSession, onSelect: @escaping (StripDestination) -> Void) {
        self.session = session
        self.onSelect = onSelect
    }

    var body: some View {
        // 读语言：切换时重算 `V3.strip` 文案
        let _ = LanguageModel.shared.current
        let waiting = session.waiting.count
        let stats = session.stats()
        let ax = dts.isAccessibilitySize
        HStack(spacing: 0) {
            Rectangle().fill(Color.sh.border).frame(width: ConversationTokens.hairline).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 0) {
                    Text(verbatim: V3.strip("strip.hi")).conversationText(.hiOld).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    Button { onSelect(.settings) } label: {
                        Icon(.settings, size: 22).foregroundStyle(Color.sh.foreground)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(V3.strip("tab.settings"))
                }
                .padding(.leading, 20).padding(.trailing, 8)
                .frame(height: ConversationTokens.topRow)

                Color.clear.frame(height: ax ? 24 : 56)
                VStack(alignment: .leading, spacing: ax ? 0 : 16) {
                    tab(.memory)
                    tab(.tasks, count: waiting, dot: waiting > 0)
                    tab(.agents)
                }
                .padding(.leading, 20)
                Spacer(minLength: 24)

                Button { onSelect(.memory) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: V3.format("strip.footer", .strip, stats.keptToday)).conversationText(.caption)
                        Text(verbatim: V3.format("strip.footer2", .strip, stats.memories)).conversationText(.caption)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, 20).padding(.trailing, 8)
                .padding(.bottom, 26)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .conversationPaper()
        .accessibilityElement(children: .contain)
    }

    private func tab(_ d: StripDestination, count: Int? = nil, dot: Bool = false) -> some View {
        let sel = session.shell.destination == d || (session.shell.destination == nil && session.shell.lastTab == d)
        return StripTabRow(V3.strip(d.titleKey), selected: sel, count: count, showsDot: dot) { onSelect(d) }
    }
}
