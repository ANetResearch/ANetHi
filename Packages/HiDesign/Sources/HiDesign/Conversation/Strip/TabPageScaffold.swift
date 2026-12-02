import SwiftUI

/// 标签页的统一版式（§6.3）：左上 `‹ Hi`（44 pt 高，x = 24）→ 标题 `hero` 34 pt → 内容列（x = 24…404）。
/// 页面本身不含横向滚动；右滑返回由 `TabPageHost` 处理。内容在 `ScrollView` 里。
public struct TabPageScaffold<Content: View>: View {
    let backLabel: String
    let title: String
    let onBack: () -> Void
    let content: Content
    @Environment(\.dynamicTypeSize) private var dts

    public init(backLabel: String, title: String, onBack: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.backLabel = backLabel; self.title = title; self.onBack = onBack; self.content = content()
    }

    public var body: some View {
        let m = ConversationTokens.sideMargin(dts)
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onBack) {
                HStack(spacing: 4) {
                    Icon(.chevronLeft, size: 20)
                    Text(backLabel).conversationText(.action).lineLimit(1)
                }
                .frame(minHeight: ConversationTokens.minHit, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, m - 4)
            .accessibilityLabel(backLabel)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .conversationText(dts >= .accessibility1 ? .heroM : .hero)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 28)
                        .padding(.bottom, 24)
                    content
                }
                .padding(.horizontal, m)
                .padding(.bottom, 80)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .conversationPaper()
    }
}
