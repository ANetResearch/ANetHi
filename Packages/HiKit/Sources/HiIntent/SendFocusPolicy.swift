import Foundation

// 公开 API（规格 §10.4）：
//   SendFocusPolicy.afterSend(mode:wasFocused:) -> FocusAfterSend
// 发送之后键盘去留的纯函数：对话还会继续（chat / recall / reply）且发送时输入框有焦点 -> 保持键盘；其余收起。

public enum FocusAfterSend: Sendable, Equatable {
    case keepKeyboard, dismissKeyboard
}

public enum SendFocusPolicy {
    public static func afterSend(mode: IntentMode, wasFocused: Bool) -> FocusAfterSend {
        guard wasFocused else { return .dismissKeyboard }
        switch mode {
        case .chat, .recall, .reply: return .keepKeyboard
        case .note, .remind, .task, .app: return .dismissKeyboard
        }
    }
}
