import SwiftUI

/// 品牌红点（6 pt）：只用于 未读 / 等待 的点（§2.5，P10）。
public struct BrandDot: View {
    let size: CGFloat
    public init(size: CGFloat = 6) { self.size = size }
    public var body: some View {
        Circle().fill(Color.sh.brand).frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// 置顶、不滚动的等待行（§7.2 层 1）：`1 waiting · Review`，高 44 pt，位于输入区上方。
/// 点 `Review` 在原地展开真正的审批块。出现：上浮 8 pt + 淡入，红点弹出（M9）。
public struct WaitingLine: View {
    let label: String
    let reviewTitle: String
    let onReview: () -> Void
    @State private var dotIn = false
    @Environment(\.conversationReduceMotion) private var reduce

    public init(label: String, reviewTitle: String, onReview: @escaping () -> Void) {
        self.label = label; self.reviewTitle = reviewTitle; self.onReview = onReview
    }

    public var body: some View {
        HStack(spacing: 10) {
            BrandDot()
                .scaleEffect(dotIn || reduce ? 1 : 0.6)
                .opacity(dotIn || reduce ? 1 : 0)
            Text(verbatim: label).conversationText(.caption)
            Text(verbatim: "·").conversationText(.caption)
            TextAction(reviewTitle, action: onReview)
            Spacer(minLength: 0)
        }
        .frame(height: ConversationTokens.waitingLineHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: Text(verbatim: reviewTitle), onReview)
        .onAppear { withAnimation(Motion.bouncy) { dotIn = true } }
    }
}

/// 容器白名单 #3：高风险等待条。整宽 52 pt 墨色填充、纸色文字。只在高风险审批等待时出现，不能被滚动或 `Later` 收起；只有 Allow / Deny 能消掉它。
public struct WaitingBar: View {
    let statement: String
    let reviewTitle: String
    let onReview: () -> Void
    @Environment(\.dynamicTypeSize) private var dts

    public init(statement: String, reviewTitle: String, onReview: @escaping () -> Void) {
        self.statement = statement; self.reviewTitle = reviewTitle; self.onReview = onReview
    }

    public var body: some View {
        Button(action: onReview) {
            HStack(spacing: 16) {
                Text(verbatim: statement)
                    .conversationFont(.hi)
                    .foregroundStyle(Color.sh.background)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: reviewTitle)
                    .conversationFont(.action)
                    .foregroundStyle(Color.sh.background)
                    .underline(true, color: Color.sh.background)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, ConversationTokens.sideMargin(dts))
            .frame(maxWidth: .infinity)
            .frame(minHeight: ConversationTokens.waitingBarHeight)
            .background(Color.sh.foreground)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: statement))
        .accessibilityHint(Text(verbatim: reviewTitle))
    }
}
