import SwiftUI

/// 审批块的视觉（§4.9、§7.2）：话轮里和等待行展开处是**同一个视图、同一条记录**。
/// 纯展示：陈述句 + 事实行 + 文字动作。引擎调用（`CommandHub.resolve`）由 App 层经闭包接。
/// 低风险：`Allow`（主）`Not now`（次）。高风险：陈述用 `heroM`，三行事实，主动作 `Hold to allow`（按住 600 ms，发丝线从左向右填满），次动作 `Deny`（一次点按）。
public struct ApprovalBlock: View {
    public struct Content: Equatable, Sendable {
        public var statement: String
        public var isHigh: Bool
        /// 陈述句下面的 `hi` 档强调句（`This can't be undone.`）。
        public var emphasis: String?
        /// `What: 14 files` 这样的事实行（caption）。
        public var facts: [String]
        /// 陈述字号（hero 档，或待办 `hi`）。
        public var role: ConversationRole
        public init(statement: String, isHigh: Bool, emphasis: String? = nil, facts: [String] = [], role: ConversationRole) {
            self.statement = statement; self.isHigh = isHigh; self.emphasis = emphasis; self.facts = facts; self.role = role
        }
    }

    public struct Labels: Equatable, Sendable {
        public var allow: String
        public var deny: String
        public var hold: String
        public init(allow: String, deny: String, hold: String) { self.allow = allow; self.deny = deny; self.hold = hold }
    }

    let content: Content
    let labels: Labels
    let busy: Bool
    let onAllow: () -> Void
    let onDeny: () -> Void
    /// 无障碍 / 切换控制：不按住，改走确认 alert（调用方弹）。
    let onAssistiveAllow: () -> Void

    public init(content: Content, labels: Labels, busy: Bool = false, onAllow: @escaping () -> Void, onDeny: @escaping () -> Void,
                onAssistiveAllow: @escaping () -> Void) {
        self.content = content; self.labels = labels; self.busy = busy
        self.onAllow = onAllow; self.onDeny = onDeny; self.onAssistiveAllow = onAssistiveAllow
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: ConversationTokens.captionGap) {
            Text(verbatim: content.statement)
                .conversationText(content.role, ink: content.role.isHeroFamily ? nil : ConversationTokens.Ink.full)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let e = content.emphasis {
                Text(verbatim: e).conversationText(.hi)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !content.facts.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(content.facts.enumerated()), id: \.offset) { _, f in
                        Text(verbatim: f).conversationText(.caption).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            actions.padding(.top, 4).opacity(busy ? 0.4 : 1).allowsHitTesting(!busy)
        }
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 28) {
            if content.isHigh {
                HoldWord(labels.hold, onAssistive: onAssistiveAllow, onConfirm: onAllow)
                TextAction(labels.deny, secondary: true, action: onDeny)
            } else {
                TextAction(labels.allow, action: onAllow)
                TextAction(labels.deny, secondary: true, underlined: false, action: onDeny)
            }
            Spacer(minLength: 0)
        }
    }
}
