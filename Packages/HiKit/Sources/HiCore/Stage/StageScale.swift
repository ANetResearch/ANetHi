import Foundation

/// Stage 字号阶梯（规格 2.3）。WP2 拥有；WP0 给出规格里的数值与朴素实现，签名冻结。
public enum StageSize: Int, Comparable, CaseIterable, Sendable {
    /// 32/40 · 28/38 · 24/34 · 22/32
    case stage, m, l, xl
    public static func < (a: StageSize, b: StageSize) -> Bool { a.rawValue < b.rawValue }
    public var points: Double { [32, 28, 24, 22][rawValue] }
    public var leading: Double { [40, 38, 34, 32][rawValue] }
}

public enum StageScale {
    public static let thresholds: [Double] = [120, 260, 520]
    public static let cjkWeight = 1.6

    /// `latinChars + 1.6 × cjkChars`（空白与标点按 1 个拉丁字符计）。
    public static func weightedLength(_ s: String) -> Double {
        s.unicodeScalars.reduce(0) { n, u in n + (isCJK(u) ? cjkWeight : 1) }
    }

    /// 纯长度到字号（无「只降不升」约束）。
    public static func size(forLength w: Double) -> StageSize {
        if w <= thresholds[0] { return .stage }
        if w <= thresholds[1] { return .m }
        if w <= thresholds[2] { return .l }
        return .xl
    }

    /// Ask 答案的起始字号（polish：24/34 Regular，不抢 Stage；长答案再降）。
    public static let answerFloor: StageSize = .l
    /// 审批句 > 120 字时用 28；其余静态 32。
    public static func approvalSize(_ sentence: String) -> StageSize { weightedLength(sentence) > thresholds[0] ? .m : .stage }

    /// 只降不升：`current` 之后的新文本决定的字号（Ask 答案从 `.m` 起，转写从 `.stage` 起）。
    public static func next(current: StageSize, text: String, floor: StageSize = .stage) -> StageSize {
        max(current, floor, size(forLength: weightedLength(text)))
    }

    static func isCJK(_ u: Unicode.Scalar) -> Bool {
        switch u.value {
        case 0x2E80...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x3000...0x303F, 0x20000...0x2FFFF: true
        default: false
        }
    }
}
