import SwiftUI

/// 便笺（The Note）几何与语义别名。零新增色值：全部来自 `Color.sh`。规格：docs/design/ux-v2/00-spec.md §2.5。
public enum HiNote {
    public static let rail: CGFloat = 44          // 页边栏宽
    public static let gutter: CGFloat = 16        // 页面左右边距
    public static let contentX: CGFloat = 60      // gutter + rail
    /// 页边线 x 坐标（§2.1 签名 6）。
    public static let ruleX: CGFloat = 54
    /// rail 内时间/图标右缘（不压线）。
    public static let railTrailingX: CGFloat = 46
    public static let annotationInset: CGFloat = 12
    public static let rowGap: CGFloat = 12        // 行间（同簇 6）
    public static let clusterGap: CGFloat = 6
    public static let slipRadius = ShRadius.sm
    public static let hold: Double = 0.6          // HiHoldToConfirm 秒
    public static let undoSeconds: Double = 5
    public static let foldAfterDays = 3           // 早于此的日默认折叠
    public static let labelBarHeight: CGFloat = 24
    public static let minHit: CGFloat = 44
    public static var inactiveStamp: Color { Color.sh.mutedForeground }
    public static var ruled: Color { Color.sh.border.opacity(0.4) }
}

public extension View {
    /// 视觉可小、命中区 ≥44pt：垂直/水平外扩命中区而不改变布局（§7.2）。
    func hiHitArea(vertical: CGFloat = 8, horizontal: CGFloat = 0) -> some View {
        padding(.vertical, vertical).padding(.horizontal, horizontal)
            .contentShape(Rectangle())
            .padding(.vertical, -vertical).padding(.horizontal, -horizontal)
    }
}
