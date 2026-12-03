import Foundation

/// 发送之后键盘去留（Keyboard 规格 10 项 4）。纯函数，可测。
///
/// 对话继续（chat / recall / reply）且输入框发送前有焦点 -> 键盘保持；其余（记下、提醒、任务、操作）-> 收起。
/// `Mode` 是意图工作包的 7 个行为模式（note remind recall chat task reply app）；main 上目前只有 keep / ask / handOver，
/// 由调用方映射：`ask` 按对话处理（-> `.recall`），`keep` -> `.note`，`handOver` -> `.task`。意图判别落地后直接传判出的模式。
public enum SendFocusPolicy {
    public enum Mode: String, CaseIterable, Sendable {
        case note, remind, recall, chat, task, reply, app

        /// 发送之后用户大概率还会接着说话。
        public var isConversational: Bool {
            switch self {
            case .chat, .recall, .reply: true
            case .note, .remind, .task, .app: false
            }
        }
    }

    /// 发送之后键盘是否保持（= 输入框保持第一响应者）。
    public static func keepsKeyboard(mode: Mode, wasFocused: Bool) -> Bool {
        wasFocused && mode.isConversational
    }
}
