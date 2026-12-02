import Foundation

/// UX v3 §6.1 抽屉手势的数字与提交规则（纯函数，可单测）。UIKit 平移手势与 `StripPager` 都只调用这里。
public enum StripTargets {
    public static let width: CGFloat = 160
    /// 位移 >= 64 pt 提交。
    public static let commitDistance: CGFloat = 64
    /// 预测终点 >= 112 pt（速度约 500 pt/s）提交。
    public static let commitPredicted: CGFloat = 112
    /// 预测终点 = 位移 + 速度 × projection（0.224 s：500 pt/s 恰好给出 112）。
    public static let projection: CGFloat = 0.224
    /// 起手阈值：|dx| > 8 且 |dx| > 1.4 |dy|。
    public static let beginSlop: CGFloat = 8
    public static let beginRatio: CGFloat = 1.4
    /// 橡皮筋：拉过头的阻力系数与上限。
    public static let rubberResistance: CGFloat = 0.35
    public static let rubberCap: CGFloat = 36

    public static func beginsHorizontally(dx: CGFloat, dy: CGFloat) -> Bool {
        abs(dx) > beginSlop && abs(dx) > beginRatio * abs(dy)
    }

    /// 手指横向位移 `translationX`（左滑为负）-> 抽屉偏移（0 = 关，`width` = 开），含橡皮筋。
    public static func offset(startOpen: Bool, translationX: CGFloat, width: CGFloat = StripTargets.width) -> CGFloat {
        rubber((startOpen ? width : 0) - translationX, width: width)
    }

    public static func rubber(_ x: CGFloat, width: CGFloat = StripTargets.width) -> CGFloat {
        if x < 0 { return -min(rubberCap, -x * rubberResistance) }
        if x > width { return width + min(rubberCap, (x - width) * rubberResistance) }
        return x
    }

    /// 松手后是否打开。`velocityX` 为手指速度（左滑为负）。
    public static func resolve(startOpen: Bool, translationX: CGFloat, velocityX: CGFloat) -> Bool {
        let moved = startOpen ? translationX : -translationX                     // 朝「改变状态」方向的位移
        let predicted = moved + (startOpen ? velocityX : -velocityX) * projection
        let commits = moved >= commitDistance || (moved > 0 && predicted >= commitPredicted)
        return commits ? !startOpen : startOpen
    }

    /// 触感：位移刚越过 64 pt 阈值（来回都触发一次）。
    public static func crossedThreshold(from a: CGFloat, to b: CGFloat) -> Bool {
        (abs(a) < commitDistance) != (abs(b) < commitDistance)
    }

    /// 标签页右滑返回：>= 64 pt（或预测 >= 112 pt）且横向占优。
    public static func backCommits(dx: CGFloat, dy: CGFloat, predictedDx: CGFloat) -> Bool {
        guard dx > 0, dx > beginRatio * abs(dy) else { return false }
        return dx >= commitDistance || predictedDx >= commitPredicted
    }
}
