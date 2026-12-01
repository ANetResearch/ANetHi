import SwiftUI

public enum ShButtonVariant: Sendable { case `default`, secondary, outline, ghost, destructive, link, brand }
public enum ShButtonSize: Sendable {
    case sm, `default`, lg, icon, iconSm
    var height: CGFloat { switch self { case .sm, .iconSm: 32; case .default, .icon: 36; case .lg: 40 } }
    var hPad: CGFloat { switch self { case .sm: 12; case .default: 16; case .lg: 24; case .icon, .iconSm: 0 } }
    var isIcon: Bool { self == .icon || self == .iconSm }
}

/// shadcn Button：6 变体 × 4 尺寸。hover 在 iOS 上换成 pressed。点击热区扩到 ≥44pt（不改变视觉尺寸）。
public struct ShButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    let variant: ShButtonVariant
    let size: ShButtonSize
    public init(_ variant: ShButtonVariant = .default, size: ShButtonSize = .default) { self.variant = variant; self.size = size }

    public func makeBody(configuration: Configuration) -> some View {
        let p = configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: ShRadius.md, style: .continuous)
        configuration.label
            .font(.sh(.sm, .medium))
            .foregroundStyle(fg)
            .underline(variant == .link && p)
            .padding(.horizontal, size.hPad)
            .frame(minWidth: size.isIcon ? size.height : nil, minHeight: size.height)
            .frame(width: size.isIcon ? size.height : nil)
            .background {
                shape.fill(background(p))
                    }
            .overlay { if variant == .outline { shape.strokeBorder(Color.sh.input, lineWidth: 1) } }
            .padding(.vertical, max(0, (44 - size.height) / 2))
            .padding(.horizontal, size.isIcon ? max(0, (44 - size.height) / 2) : 0)
            .contentShape(.rect)
            .opacity(enabled ? 1 : 0.5)
            .motion(Motion.smoothOut(Motion.fast), value: p)
    }

    private var fg: Color {
        switch variant {
        case .default: Color.sh.primaryForeground
        case .secondary: Color.sh.secondaryForeground
        case .outline, .ghost: Color.sh.foreground
        case .destructive, .brand: .white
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
        case .brand: Color.sh.brand.opacity(p ? 0.9 : 1)
        case .link: .clear
        }
    }
}

public extension ButtonStyle where Self == ShButtonStyle {
    static func sh(_ variant: ShButtonVariant = .default, size: ShButtonSize = .default) -> ShButtonStyle { ShButtonStyle(variant, size: size) }
}

/// 带图标的 Button 便捷封装。
public struct ShButton: View {
    let title: String?
    let icon: LucideIcon?
    let variant: ShButtonVariant
    let size: ShButtonSize
    let action: () -> Void
    public init(_ title: String? = nil, icon: LucideIcon? = nil, variant: ShButtonVariant = .default, size: ShButtonSize = .default, action: @escaping () -> Void) {
        self.title = title; self.icon = icon; self.variant = variant; self.size = size; self.action = action
    }
    public var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { Icon(icon, size: 16) }
                if let title { Text(title) }
            }
        }
        .buttonStyle(ShButtonStyle(variant, size: size))
        .accessibilityLabel(title ?? icon?.name ?? "")
    }
}
