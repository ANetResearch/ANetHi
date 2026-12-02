import CoreGraphics
import Foundation

/// 菜单拖动的纯数字（规格 7.2，WP3 拥有并补全测试）。WP0 只冻结签名并给出规格里的常量与朴素实现。
/// 原则：与 v3 `StripTargets` 镜像（方向取反）。
public enum MenuPanTargets {
    public static let panelWidth: CGFloat = 288
    public static let edgeZone: CGFloat = 28
    public static let slop: CGFloat = 10
    /// 水平主导：`dx > angleRatio * |dy|`。
    public static let angleRatio: CGFloat = 1.5
    public static let commitProgress: CGFloat = 0.35
    public static let commitVelocity: CGFloat = 400
    public static let parallax: CGFloat = 16
    public static let overshootCap: CGFloat = 12
    public static let overshootResistance: CGFloat = 0.3
    public static let closedLeftResistance: CGFloat = 6

    /// 手势能否开始。`startX`：触点 x；`translation`：已拖动距离；`isOpen`：当前面板状态。
    public static func shouldBegin(startX: CGFloat, translation: CGSize, isOpen: Bool, inStageZone: Bool) -> Bool {
        let dx = translation.width, dy = abs(translation.height)
        guard abs(dx) >= slop, abs(dx) > angleRatio * dy else { return false }
        if isOpen { return dx < 0 }
        return dx > 0 && (startX <= edgeZone || inStageZone)
    }

    /// 1:1 跟手后的进度（0...1，含橡皮筋前的 clamp）。
    public static func progress(translation dx: CGFloat, isOpen: Bool) -> CGFloat {
        let base: CGFloat = isOpen ? panelWidth : 0
        return min(1, max(0, (base + dx) / panelWidth))
    }

    /// 松手：是否落在打开。
    public static func settlesOpen(progress: CGFloat, velocityX: CGFloat) -> Bool {
        if velocityX > commitVelocity { return true }
        if velocityX < -commitVelocity { return false }
        return progress > commitProgress
    }
}
