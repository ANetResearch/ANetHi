import Foundation

public enum AskFailure: String, Codable, Sendable {
    case noModel, offline, blocked, interrupted, other
}

/// Ask 的事件流（§9.4）。顺序：`citations` → `text`(增量块) → `privacy` → 流结束；失败发 `failed` 后结束。
public enum AskEvent: Sendable, Equatable {
    case citations([String])
    case text(String)
    case privacy(used: Int, redacted: Int, blocked: Int, model: String)
    case failed(AskFailure)
}
