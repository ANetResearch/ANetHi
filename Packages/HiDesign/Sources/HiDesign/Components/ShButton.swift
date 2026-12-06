import SwiftUI

public enum ShButtonVariant: Sendable { case `default`, secondary, outline, ghost, destructive, link }   // 红色只属于 `ShDot` / logo（规格 2.6）
public enum ShButtonShape: Sendable { case rounded, pill }
public enum ShButtonSize: Sendable {
    case sm, `default`, lg, icon, iconSm, iconLg
    var height: CGFloat { switch self { case .sm, .iconSm: 32; case .default, .icon: 36; case .lg, .iconLg: 40 } }
    var hPad: CGFloat { switch self { case .sm: 12; case .default: 16; case .lg: 24; case .icon, .iconSm, .iconLg: 0 } }
    var isIcon: Bool { self == .icon || self == .iconSm || self == .iconLg }
}

/// shadcn Button：6 变体 × 6 尺寸 × 2 形状。hover 在 iOS 上换成 pressed。点击热区扩到 ≥44pt（不改变视觉尺寸）。
public struct ShButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    let variant: ShButtonVariant
    let size: ShButtonSize
    let shape: ShButtonShape
    /// 铺满父级给的宽度（成对按钮用：两个各占 50%）。
    let fill: Bool
    public init(_ variant: ShButtonVariant = .default, size: ShButtonSize = .default, shape: ShButtonShape = .rounded, fill: Bool = false) {
        self.variant = variant; self.size = size; self.shape = shape; self.fill = fill
    }

    public func makeBody(configuration: Configuration) -> some View {
        let p = configuration.isPressed
        let radius = shape == .pill ? size.height / 2 : ShRadius.md
        let outline = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .hiType(.callout, strong: true)
            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
            .foregroundStyle(fg)
            .underline(variant == .link && p)
            .padding(.horizontal, size.hPad)
            .frame(minWidth: size.isIcon ? size.height : nil, maxWidth: fill ? .infinity : nil, minHeight: size.height)
            .frame(width: size.isIcon ? size.height : nil)
            .background {
                outline.fill(background(p))
                    .shadow(color: variant == .outline ? .black.opacity(0.05) : .clear, radius: 1, y: 1)
            }
            .overlay { if variant == .outline { outline.strokeBorder(Color.sh.input, lineWidth: 1) } }
            .padding(.vertical, max(0, (44 - size.height) / 2))
            .padding(.horizontal, size.isIcon ? max(0, (44 - size.height) / 2) : 0)
            .contentShape(.rect)
            .opacity(enabled ? 1 : 0.5)
            .motion(Motion.td.smoothOut(Motion.td.quick), value: p)
    }

    private var fg: Color {
        switch variant {
        case .default: Color.sh.primaryForeground
        case .secondary: Color.sh.secondaryForeground
        case .outline, .ghost: Color.sh.foreground
        case .destructive: .white
        case .link: Color.sh.primary
        }
    }

    private func background(_ p: Bool) -> Color {
        switch variant {
        case .default: Color.sh.primary.opacity(p ? 0.9 : 1)
        case .secondary: Color.sh.secondary.opacity(p ? 0.8 : 1)
        case .outline: p ? (scheme == .dark ? Color.sh.accent.opacity(0.5) : Color.sh.accent) : (scheme == .dark ? Color.sh.input.opacity(0.3) : Color.sh.background)
        case .ghost: p ? (scheme == .dark ? Color.sh.accent.opacity(0.5) : Color.sh.accent) : .clear
        case .destructive: (scheme == .dark ? Color.sh.destructive.opacity(0.6) : Color.sh.destructive).opacity(p ? 0.9 : 1)
        case .link: .clear
        }
    }
}

public extension ButtonStyle where Self == ShButtonStyle {
    static func sh(_ variant: ShButtonVariant = .default, size: ShButtonSize = .default, shape: ShButtonShape = .rounded, fill: Bool = false) -> ShButtonStyle {
        ShButtonStyle(variant, size: size, shape: shape, fill: fill)
    }
}

/// 带图标的 Button 便捷封装（规格 2.6 冻结签名）。`loading`：`ShSpinner` 替换标题与图标，且不可点。
public struct ShButton: View {
    let title: String?
    let icon: LucideIcon?
    let variant: ShButtonVariant
    let size: ShButtonSize
    let shape: ShButtonShape
    let loading: Bool
    let fill: Bool
    let action: () -> Void
    let custom: AnyView?
    /// 自定义标签（例如 `MorphIcon` 变形的主按钮）。调用方给 `.accessibilityLabel`。
    public init<L: View>(variant: ShButtonVariant = .default, size: ShButtonSize = .default, shape: ShButtonShape = .rounded,
                         loading: Bool = false, fill: Bool = false, action: @escaping () -> Void, @ViewBuilder label: () -> L) {
        title = nil; icon = nil; self.variant = variant; self.size = size; self.shape = shape; self.loading = loading; self.fill = fill; self.action = action
        custom = AnyView(label())
    }
    public init(_ title: String? = nil, icon: LucideIcon? = nil, variant: ShButtonVariant = .default, size: ShButtonSize = .default,
                shape: ShButtonShape = .rounded, loading: Bool = false, fill: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.icon = icon; self.variant = variant; self.size = size; self.shape = shape; self.loading = loading; self.fill = fill; self.action = action; custom = nil
    }
    public var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if loading { ShSpinner(inherits: true) }
                else if let custom { custom }
                else {
                    if let icon { Icon(icon, size: size.isIcon && size != .iconSm ? 20 : 16) }
                    if let title { Text(title) }
                }
            }
        }
        .buttonStyle(ShButtonStyle(variant, size: size, shape: shape, fill: fill))
        .disabled(loading)
        .accessibilityLabel(title ?? icon?.name ?? "")
        .accessibilityShowsLargeContentViewer()      // 只有图标的控件：放大内容查看器显示标签（ICON-STD 10.3.10）
    }
}
