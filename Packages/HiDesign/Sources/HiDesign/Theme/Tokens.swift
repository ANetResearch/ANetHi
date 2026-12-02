import SwiftUI
import UIKit

/// shadcn/ui new-york-v4 · neutral 令牌（light/dark）。数值来源：docs/design/visual/shadcn-swiftui-spec.md §2。
/// 用法：`Color.sh.background`、`Color.sh.mutedForeground`。
public struct ShColors: Sendable {
    public let background = Color(light: 0xFFFFFF, dark: 0x0A0A0A)
    public let foreground = Color(light: 0x0A0A0A, dark: 0xFAFAFA)
    public let card = Color(light: 0xFFFFFF, dark: 0x171717)
    public let cardForeground = Color(light: 0x0A0A0A, dark: 0xFAFAFA)
    public let popover = Color(light: 0xFFFFFF, dark: 0x171717)
    public let primary = Color(light: 0x171717, dark: 0xE5E5E5)
    public let primaryForeground = Color(light: 0xFAFAFA, dark: 0x171717)
    public let secondary = Color(light: 0xF5F5F5, dark: 0x262626)
    public let secondaryForeground = Color(light: 0x171717, dark: 0xFAFAFA)
    public let muted = Color(light: 0xF5F5F5, dark: 0x262626)
    public let mutedForeground = Color(light: 0x737373, dark: 0xA1A1A1)
    public let accent = Color(light: 0xF5F5F5, dark: 0x262626)
    public let accentForeground = Color(light: 0x171717, dark: 0xFAFAFA)
    public let destructive = Color(light: 0xE7000B, dark: 0xFF6467)
    /// dark: 白 10% / 15%；增强对比度下加深。
    public let border = Color.dynamic { t in
        let hc = t.accessibilityContrast == .high
        if t.userInterfaceStyle == .dark { return UIColor(white: 1, alpha: hc ? 0.22 : 0.10) }
        return hc ? UIColor(hex: 0xA1A1A1) : UIColor(hex: 0xE5E5E5)
    }
    public let input = Color.dynamic { t in
        let hc = t.accessibilityContrast == .high
        if t.userInterfaceStyle == .dark { return UIColor(white: 1, alpha: hc ? 0.28 : 0.15) }
        return hc ? UIColor(hex: 0xA1A1A1) : UIColor(hex: 0xE5E5E5)
    }
    public let ring = Color(light: 0xA1A1A1, dark: 0x737373)
    /// 品牌红（取自 anet-smile.png 像素 ≈ #F52717）。只用于 logo、录音/聆听中、未读点。
    public let brand = Color(light: 0xF52717, dark: 0xFF3B2B)
    /// 成功态：shadcn 本身没有 success token，沿用 Tailwind green-600 / green-500（Sonner richColors 同款）。
    public let success = Color(light: 0x16A34A, dark: 0x22C55E)

    // MARK: Sidebar（UX v4 规格 2.1；WP0 加入，只用既有中性色阶，不引入新色值）
    public let sidebar = Color(light: 0xFAFAFA, dark: 0x171717)
    public let sidebarForeground = Color(light: 0x0A0A0A, dark: 0xFAFAFA)
    /// stock shadcn 暗色里这是蓝色：这里覆盖为 `primary`（中性）。
    public let sidebarPrimary = Color(light: 0x171717, dark: 0xE5E5E5)
    public let sidebarPrimaryForeground = Color(light: 0xFAFAFA, dark: 0x171717)
    public let sidebarAccent = Color(light: 0xF5F5F5, dark: 0x262626)
    public let sidebarAccentForeground = Color(light: 0x171717, dark: 0xFAFAFA)
    public let sidebarBorder = Color.dynamic { t in
        let hc = t.accessibilityContrast == .high
        if t.userInterfaceStyle == .dark { return UIColor(white: 1, alpha: hc ? 0.22 : 0.10) }
        return hc ? UIColor(hex: 0xA1A1A1) : UIColor(hex: 0xE5E5E5)
    }
    public let sidebarRing = Color(light: 0xA1A1A1, dark: 0x737373)
    public init() {}
}

public extension Color {
    static let sh = ShColors()

    init(light: UInt32, dark: UInt32) {
        self = Color.dynamic { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) }
    }

    static func dynamic(_ provider: @escaping @Sendable (UITraitCollection) -> UIColor) -> Color {
        Color(uiColor: UIColor { provider($0) })
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// `--radius: 0.625rem` = 10pt。派生：sm 6 / md 8 / lg 10 / xl 14 / 2xl 18。
public enum ShRadius {
    public static let sm: CGFloat = 6
    public static let md: CGFloat = 8
    public static let lg: CGFloat = 10
    public static let xl: CGFloat = 14
    public static let xl2: CGFloat = 18

    /// 组件 API 里选半径用（`ShInputGroup(radius: .xl)`）。
    public enum Kind: Sendable {
        case sm, md, lg, xl, xl2
        public var value: CGFloat {
            switch self { case .sm: ShRadius.sm; case .md: ShRadius.md; case .lg: ShRadius.lg; case .xl: ShRadius.xl; case .xl2: ShRadius.xl2 }
        }
    }
}

/// Tailwind 4pt 间距。
public enum ShSpace {
    public static let s1: CGFloat = 4
    public static let s2: CGFloat = 8
    public static let s3: CGFloat = 12
    public static let s4: CGFloat = 16
    public static let s5: CGFloat = 20
    public static let s6: CGFloat = 24
    public static let s8: CGFloat = 32
}

public enum ShShadow { case xs, sm, md, lg }

public extension View {
    /// Tailwind shadow-xs/sm/md/lg 的 SwiftUI 近似（双层）。
    @ViewBuilder func shShadow(_ s: ShShadow) -> some View {
        switch s {
        case .xs: shadow(color: .black.opacity(0.05), radius: 1, y: 1)
        case .sm: shadow(color: .black.opacity(0.10), radius: 1.5, y: 1).shadow(color: .black.opacity(0.06), radius: 1, y: 1)
        case .md: shadow(color: .black.opacity(0.10), radius: 3, y: 4).shadow(color: .black.opacity(0.06), radius: 2, y: 2)
        case .lg: shadow(color: .black.opacity(0.10), radius: 7.5, y: 10).shadow(color: .black.opacity(0.05), radius: 3, y: 4)
        }
    }
}
