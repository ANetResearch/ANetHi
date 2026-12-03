import Foundation

// 公开 API（规格 §10.4）：
//   SendFocusPolicy.afterSend(mode:wasFocused:stage:) -> FocusAfterSend
// 发送之后键盘去留的纯函数：对话还会继续（chat / recall / reply）且发送时输入框有焦点 -> 保持键盘；其余收起。
// 例外（规格 §12 UX 复审）：回复的是审批（stage = approval）时收起：下一步是点 Approve / Deny，不是再打字，审批独自留在 Stage 上。

public enum FocusAfterSend: Sendable, Equatable {
    case keepKeyboard, dismissKeyboard
}

public enum SendFocusPolicy {
    public static func afterSend(mode: IntentMode, wasFocused: Bool, stage: StageKind = .empty) -> FocusAfterSend {
        guard wasFocused else { return .dismissKeyboard }
        if mode == .reply, stage == .approval { return .dismissKeyboard }
        switch mode {
        case .chat, .recall, .reply: return .keepKeyboard
        case .note, .remind, .task, .app: return .dismissKeyboard
        }
    }
}
