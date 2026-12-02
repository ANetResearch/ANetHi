import SwiftUI

/// UX v3 几何与墨色令牌（spec §2.5-§2.8、§3.1）。**零新增色值**：只用 `Color.sh`。
/// 变更须经 WP0 负责人（见 docs/design/ux-v3/20-contract.md）。
public enum ConversationTokens {
    // MARK: 间距（pt，§2.6）
    public static let margin: CGFloat = 24
    public static let marginAX: CGFloat = 20
    /// 正文列宽上限（x = 24…404）。
    public static let columnWidth: CGFloat = 380
    public static let youIndent: CGFloat = 40
    public static let turnGap: CGFloat = 32
    public static let captionGap: CGFloat = 12
    public static let thumbGap: CGFloat = 16
    public static let dayBefore: CGFloat = 56
    public static let dayAfter: CGFloat = 28
    public static let digestBefore: CGFloat = 40
    public static let digestBetween: CGFloat = 16
    public static let topRow: CGFloat = 44
    public static let topFade: CGFloat = 48
    public static let bottomFade: CGFloat = 24
    public static let minHit: CGFloat = 44
    /// Hero 容器最小高度 = 0.4 × 线程视口高度（P1）。
    public static let heroMinHeightFraction: CGFloat = 0.4

    // MARK: 组件尺寸（§3.1、§5、§6）
    public static let waitingLineHeight: CGFloat = 44
    public static let waitingBarHeight: CGFloat = 52
    public static let intentLineHeight: CGFloat = 36
    public static let composerZoneHeight: CGFloat = 120
    public static let micDiameter: CGFloat = 52
    public static let micHeldDiameter: CGFloat = 76
    public static let micHit: CGFloat = 60
    public static let plusHit: CGFloat = 44
    public static let stripButtonHit: CGFloat = 44
    public static let stripButtonHitAX: CGFloat = 52
    public static let stripButtonIcon: CGFloat = 20
    public static let stripWidth: CGFloat = 160
    public static let stripWidthAXFraction: CGFloat = 0.96
    public static let logoSize: CGFloat = 20
    public static let attachRowHeight: CGFloat = 56
    public static let attachRowHeightAX: CGFloat = 64
    public static let thumbRadius: CGFloat = 12
    public static let thumbMax: CGFloat = 180
    public static let thumbOld: CGFloat = 120
    public static let hairline: CGFloat = 1

    /// 侧边距：AX2+ 为 20。
    public static func sideMargin(_ size: DynamicTypeSize) -> CGFloat { size >= .accessibility2 ? marginAX : margin }
    /// 辅助字号档（>= AX1）：旧话轮不再缩小（只靠墨色区分）。
    public static func flattensAging(_ size: DynamicTypeSize) -> Bool { size >= .accessibility1 }

    // MARK: 墨色（§2.2 / §2.5 / §2.8）

    /// 暗色下 hero 字号的墨色上限，防光晕。
    public static let inkMaxDark: CGFloat = 0.94
    /// 档位墨色（亮色）：1.0 / 0.72 / 0.62 / 0.52 / 0.46；暗色按 0.94 倍缩放。
    public enum Ink {
        public static let full: CGFloat = 1.0
        public static let hi: CGFloat = 0.72
        public static let you: CGFloat = 0.62
        public static let hiOld: CGFloat = 0.52
        public static let youOld: CGFloat = 0.46
        public static let secondaryAction: CGFloat = 0.55
        public static let stripIcon: CGFloat = 0.38
        public static let dimmedPage: CGFloat = 0.40
        /// 增强对比度下的下限（§2.8）。
        public static let highContrastFloor: CGFloat = 0.66
        public static let liveFirm: CGFloat = 0.6
        public static let liveTail: CGFloat = 0.35
        public static let liveTailHighContrast: CGFloat = 0.55
        /// 输入或抽屉打开时，其他话轮淡到 30%。
        public static let dimmedThread: CGFloat = 0.30
        public static let frozenThread: CGFloat = 0.20
    }

    /// 墨色 = `Color.sh.foreground` × 不透明度。暗色按 `inkMaxDark` 缩放；增强对比度抬到下限。
    public static func ink(_ level: CGFloat, dark: Bool, highContrast: Bool) -> Color {
        var o = level
        if dark { o *= inkMaxDark }
        if highContrast { o = max(o, Ink.highContrastFloor * (dark ? inkMaxDark : 1)) }
        return Color.sh.foreground.opacity(Double(min(1, o)))
    }
}

public extension View {
    /// 纸色铺满（带安全区）。在 Conversation/Strip 目录里用它代替 `.background(`（容器白名单 §1.4）。
    func conversationPaper() -> some View {
        ZStack { Color.sh.background.ignoresSafeArea(); self }
    }
}
