import Foundation

/// UX v3 §11.2：实时转写的「三档墨色」状态机。
/// `committed`（final，墨色 1.0）+ 易变文本里跨两次更新没变的前缀 `firm`（0.6）+ 其余尾巴 `tail`（0.35）。
/// 只增不缩：新易变文本若是已显示文本的真前缀（尾部撤回），忽略这次更新。
public struct StableText: Sendable, Equatable {
    public private(set) var committed = ""
    /// 当前易变文本（显示版本）。
    public private(set) var shown = ""
    /// `shown` 中已稳定的字符数（Character）。
    public private(set) var firmCount = 0

    public init() {}

    /// 夹具 / 调试脚本：直接指定三段。
    public init(committed: String, firm: String, tail: String) {
        self.committed = committed
        self.shown = firm + tail
        self.firmCount = firm.count
    }

    /// 一次易变结果（整体替换上一次易变）。返回显示是否变化。
    @discardableResult
    public mutating func volatile(_ new: String) -> Bool {
        if new.count < shown.count, shown.hasPrefix(new) { return false }       // 尾部撤回：不缩
        if new == shown { return false }
        // 与上一次显示的公共前缀 = 「跨两次更新都没变」的部分。
        firmCount = Self.commonPrefix(shown, new)
        shown = new
        return true
    }

    /// 一个定稿结果：并入 committed，易变清空。
    public mutating func final(_ text: String) {
        committed += text
        shown = ""; firmCount = 0
    }

    /// 换语言 / 分段：把当前易变也并入 committed。
    public mutating func commitAll() {
        committed += shown
        shown = ""; firmCount = 0
    }

    public var firm: String { String(shown.prefix(firmCount)) }
    public var tail: String { String(shown.dropFirst(firmCount)) }
    public var fullText: String { committed + shown }
    /// Live Activity / 锁屏：已确认 + 稳定（不含易变尾巴）。
    public var stableText: String { committed + firm }
    public var isEmpty: Bool { committed.isEmpty && shown.isEmpty }

    static func commonPrefix(_ a: String, _ b: String) -> Int {
        var n = 0
        for (x, y) in zip(a, b) { if x != y { break }; n += 1 }
        return n
    }
}
