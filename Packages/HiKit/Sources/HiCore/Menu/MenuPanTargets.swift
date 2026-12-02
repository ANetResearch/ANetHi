import CoreGraphics
import Foundation

/// 左侧菜单拖动的纯数字（规格 7.2 / 7.3；WP3 拥有）。与 v3 `StripTargets` 镜像（方向取反），全部可单测。
/// UIKit 识别器（`MenuPanInstaller`）只做「读触点、读状态、调这里」，不自己判断数字。
public enum MenuPanTargets {
    public static let panelWidth: CGFloat = 288
    public static let edgeZone: CGFloat = 28
    public static let slop: CGFloat = 10
    /// 水平主导：`|dx| > angleRatio * |dy|`（夹角 < 约 34°）。
    public static let angleRatio: CGFloat = 1.5
    public static let commitProgress: CGFloat = 0.35
    public static let commitVelocity: CGFloat = 400
    public static let parallax: CGFloat = 16
    public static let overshootCap: CGFloat = 12
    public static let overshootResistance: CGFloat = 0.3
    /// 菜单关着时向左拖：只给 6 pt 的阻力（教方向）。
    public static let closedLeftResistance: CGFloat = 6

    // MARK: 起手

    /// 当前不允许菜单拖动的状态（规格 7.3）。每一项都是「这时手指属于别的东西」。
    public struct Conditions: Equatable, Sendable {
        public var composerFocused = false
        public var keyboardVisible = false
        public var textSelecting = false
        /// 按住录音 / 锁定录音 / Show & Tell 录制（`session.isPagerLocked`）。
        public var recording = false
        public var holdingApprove = false
        /// 任一 Drawer / AlertDialog / DropdownMenu / HoverCard / 按下的 Toast 动作（`ShOverlayRegistry`）。
        public var overlayPresented = false
        public init(composerFocused: Bool = false, keyboardVisible: Bool = false, textSelecting: Bool = false,
                    recording: Bool = false, holdingApprove: Bool = false, overlayPresented: Bool = false) {
            self.composerFocused = composerFocused; self.keyboardVisible = keyboardVisible; self.textSelecting = textSelecting
            self.recording = recording; self.holdingApprove = holdingApprove; self.overlayPresented = overlayPresented
        }
        public var blocksOpening: Bool { composerFocused || keyboardVisible || textSelecting || recording || holdingApprove || overlayPresented }
        public static let none = Conditions()
    }

    /// 触点起点的区域分类。
    public enum Zone: Equatable, Sendable {
        /// x 0…28：每一页都有。
        case edge
        /// 首页的 Stage 区与 Trace 行（Stage 空闲 / 问候 / 回答 / 提示时）。
        case stage
        /// 其余：不属于菜单（输入区、其他页的内容、Drawer 下面…）。
        case other
    }

    public static func zone(startX: CGFloat, onHome: Bool, inStageZone: Bool) -> Zone {
        if startX <= edgeZone { return .edge }
        return onHome && inStageZone ? .stage : .other
    }

    /// 水平主导。
    public static func isHorizontal(dx: CGFloat, dy: CGFloat) -> Bool {
        abs(dx) >= slop && abs(dx) > angleRatio * abs(dy)
    }

    /// 手势能否开始（`gestureRecognizerShouldBegin` 唯一调用的函数）。
    /// - Parameters:
    ///   - startX: 触点起点 x（窗口坐标）。
    ///   - translation: 已拖动距离。
    ///   - isOpen: 面板当前是否打开。
    ///   - onHome / inStageZone: 起点是否在首页的 Stage 区（含 Trace 行）。
    ///   - inExclusion: 起点是否在 `.menuPanExclusion()` 区域里（边缘 x ≤ 28 不受排除）。
    public static func shouldBegin(startX: CGFloat, translation: CGSize, isOpen: Bool, onHome: Bool, inStageZone: Bool,
                                   inExclusion: Bool = false, conditions: Conditions = .none) -> Bool {
        let dx = translation.width, dy = translation.height
        guard isHorizontal(dx: dx, dy: dy) else { return false }
        if isOpen {
            // 打开时：向左拖（关闭）在面板 / 遮罩上任何位置都可以；向右拖只是橡皮筋，不开始。
            return dx < 0 && !conditions.overlayPresented
        }
        guard dx > 0 else { return false }                     // 关着时向左拖不开始
        if conditions.blocksOpening { return false }
        switch zone(startX: startX, onHome: onHome, inStageZone: inStageZone) {
        case .edge: return true
        case .stage: return !inExclusion
        case .other: return false
        }
    }

    /// 旧签名（WP0 占位）：保留给调用方，等价于首页 Stage 区、无排除、无禁用状态。
    public static func shouldBegin(startX: CGFloat, translation: CGSize, isOpen: Bool, inStageZone: Bool) -> Bool {
        shouldBegin(startX: startX, translation: translation, isOpen: isOpen, onHome: true, inStageZone: inStageZone)
    }

    // MARK: 跟手

    /// 面板可见宽度（pt）：1:1 跟手，过头 0.3 倍阻力（上限 12 pt）；关着向左只有 6 pt。
    /// 返回范围 `-6 … 300`；`panelX = visible - 288`。
    public static func visibleWidth(translation dx: CGFloat, isOpen: Bool) -> CGFloat {
        let raw = (isOpen ? panelWidth : 0) + dx
        if raw > panelWidth { return panelWidth + min(overshootCap, (raw - panelWidth) * overshootResistance) }
        if raw < 0 { return -min(isOpen ? overshootCap : closedLeftResistance, -raw * overshootResistance) }
        return raw
    }

    /// 0…1 进度（橡皮筋区间 clamp 到 0 / 1；驱动遮罩、视差、触发器变形）。
    public static func progress(translation dx: CGFloat, isOpen: Bool) -> CGFloat {
        min(1, max(0, ((isOpen ? panelWidth : 0) + dx) / panelWidth))
    }

    /// 带橡皮筋的面板偏移（`-288 … +12`）；视图用它定位面板。
    public static func panelOffset(translation dx: CGFloat, isOpen: Bool) -> CGFloat {
        visibleWidth(translation: dx, isOpen: isOpen) - panelWidth
    }

    /// 视差：页面平移 +16 × progress。
    public static func parallaxOffset(progress: CGFloat) -> CGFloat { parallax * min(1, max(0, progress)) }

    // MARK: 松手 / 触感

    /// 松手：是否落在打开。速度优先（向右 > 400 开，向左 < -400 关），否则看进度是否超过 0.35。
    public static func settlesOpen(progress: CGFloat, velocityX: CGFloat) -> Bool {
        if velocityX > commitVelocity { return true }
        if velocityX < -commitVelocity { return false }
        return progress > commitProgress
    }

    /// 进度穿过 0.35（任一方向）→ 一次 selection tick。
    public static func crossedThreshold(from a: CGFloat, to b: CGFloat) -> Bool {
        (a <= commitProgress) != (b <= commitProgress)
    }

    // MARK: 页面切换方向（Page side-by-side 08）

    /// 新页相对旧页的方向：`+1` = 新页从右进（目的地 index 更高）、旧页向左出；`-1` 反之；`0` = 同一页。
    public static func pageDirection(from: MenuDestination, to: MenuDestination) -> Int {
        to.index == from.index ? 0 : (to.index > from.index ? 1 : -1)
    }
}
