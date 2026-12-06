import SwiftUI

/// shadcn Card：rounded-xl border bg-card shadow-sm。
public struct ShCardModifier: ViewModifier {
    var padding: CGFloat
    var fill: Color
    public func body(content: Content) -> some View {
        content
            .padding(padding)
            .background { RoundedRectangle(cornerRadius: ShRadius.xl, style: .continuous).fill(fill).shShadow(.sm) }   // 阴影只作用于底板，不投到文字上
            .overlay(RoundedRectangle(cornerRadius: ShRadius.xl, style: .continuous).strokeBorder(Color.sh.border, lineWidth: 1))
    }
}

public extension View {
    func shCard(padding: CGFloat = ShSpace.s4, fill: Color = Color.sh.card) -> some View {
        modifier(ShCardModifier(padding: padding, fill: fill))
    }
}

public struct ShCard<Content: View>: View {
    let content: Content
    var padding: CGFloat
    public init(padding: CGFloat = ShSpace.s4, @ViewBuilder content: () -> Content) { self.padding = padding; self.content = content() }
    public var body: some View {
        content.frame(maxWidth: .infinity, alignment: .leading).shCard(padding: padding)
    }
}

public struct ShCardHeader: View {
    let title: String
    let description: String?
    public init(_ title: String, description: String? = nil) { self.title = title; self.description = description }
    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).hiType(.body, strong: true, script: .of(title)).foregroundStyle(Color.sh.cardForeground)
            if let description { HiText(description, .caption) }
        }
    }
}

public struct ShSeparator: View {
    var vertical = false
    var label: String?
    public init(vertical: Bool = false, label: String? = nil) { self.vertical = vertical; self.label = label }
    public var body: some View {
        if let label, !vertical {
            // 居中的小标签：caption strong muted, sentence case（文档 35）。
            HStack(spacing: 12) {
                line
                Text(verbatim: label).hiType(.caption, strong: true, script: .of(label)).foregroundStyle(Color.sh.mutedForeground)
                line
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(label)
        } else { line }
    }
    private var line: some View {
        Rectangle().fill(Color.sh.border)
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
            .accessibilityHidden(true)
    }
}

/// shadcn Badge：`rounded-md border px-2 py-0.5 text-xs font-medium`（new-york-v4：半径 md，不是胶囊）。
/// `.marker` = 引用角标 16 × 16、半径 4、`meta` strong（Geist Mono 12/500，固定字号：它是 16 pt 盒里的字形，热区才随字号变），outline；按下 `muted`/60 底；点击热区 44 × 44（布局仍是 16，见 `shMarkerHitArea`）。
public enum ShBadgeVariant: Sendable { case `default`, secondary, outline, destructive }
public enum ShBadgeSize: Sendable { case `default`, marker }

public struct ShBadge: View {
    let text: String?
    let icon: LucideIcon?
    let variant: ShBadgeVariant
    let size: ShBadgeSize
    /// 角标被按住时 `muted/60` 底（由 `ShMarkerButtonStyle` 或调用方写入）。
    @Environment(\.shMarkerPressed) private var pressed
    public init(_ text: String? = nil, icon: LucideIcon? = nil, variant: ShBadgeVariant = .default, size: ShBadgeSize = .default) {
        self.text = text; self.icon = icon; self.variant = variant; self.size = size
    }
    public var body: some View {
        switch size {
        case .default:
            let shape = RoundedRectangle(cornerRadius: ShRadius.md, style: .continuous)
            HStack(spacing: 4) {
                if let icon { Icon(icon, size: 12) }
                if let text { Text(text).lineLimit(1) }
            }
            .hiType(.caption, strong: true)
            .foregroundStyle(fg)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .frame(minHeight: 22)
            .background(bg, in: shape)
            .overlay { shape.strokeBorder(variant == .outline ? Color.sh.border : .clear, lineWidth: 1) }
        case .marker:
            let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
            Text(verbatim: text ?? "").font(HiFont.font(.meta, strong: true, fixed: true))   // lint-type:allow citation marker: a glyph in a fixed 16 pt box
                .foregroundStyle(Color.sh.mutedForeground)
                .frame(width: 16, height: 16)
                .background(pressed ? Color.sh.muted.opacity(0.6) : .clear, in: shape)
                .overlay(shape.strokeBorder(Color.sh.border, lineWidth: 1))
                .motion(Motion.td.smoothOut(Motion.td.micro), value: pressed)
        }
    }
    private var fg: Color {
        switch variant {
        case .default: Color.sh.primaryForeground
        case .secondary: Color.sh.secondaryForeground
        case .outline: Color.sh.foreground
        case .destructive: .white
        }
    }
    private var bg: Color {
        switch variant {
        case .default: Color.sh.primary
        case .secondary: Color.sh.secondary
        case .outline: .clear
        case .destructive: Color.sh.destructive
        }
    }
}

private struct ShMarkerPressedKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var shMarkerPressed: Bool { get { self[ShMarkerPressedKey.self] } set { self[ShMarkerPressedKey.self] = newValue } } }

/// 引用角标的按钮样式：按下 → `ShBadge(.marker)` 变 `muted`/60；点按与长按（≥ 0.25 s）都由调用方的 action 处理。
public struct ShMarkerButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label.environment(\.shMarkerPressed, configuration.isPressed).shMarkerHitArea()
    }
}

public extension View {
    /// 强制显示角标「按下」态（画廊 / 引用角标被预览卡片锚定时保持按下）。
    func shMarkerPressed(_ on: Bool) -> some View { environment(\.shMarkerPressed, on) }
    /// 16 × 16 的角标布局不变，点击热区扩到 44 × 44（负内边距的 `contentShape` 叠层）。
    func shMarkerHitArea() -> some View {
        overlay { Color.clear.frame(width: 44, height: 44).contentShape(.rect) }
    }
}

/// shadcn Skeleton：animate-pulse bg-accent rounded-md。
public struct ShSkeleton: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    var width: CGFloat?
    var height: CGFloat
    var radius: CGFloat
    @State private var dim = false
    public init(width: CGFloat? = nil, height: CGFloat = 16, radius: CGFloat = ShRadius.md) { self.width = width; self.height = height; self.radius = radius }
    public var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Color.sh.accent)
            .frame(width: width, height: height)
            .opacity(dim ? 0.5 : 1)
            .onAppear { if !reduce { withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) { dim = true } } } // lint-ui:allow continuous loop
            .accessibilityHidden(true)
    }
}

/// shadcn Avatar：圆形，图片或 fallback 文字。
public struct ShAvatar<Content: View>: View {
    var size: CGFloat
    var rounded: Bool
    let content: Content
    /// `rounded`：半径 md 的方形头像（缺省全圆）。尺寸 20 / 24 / 32（规格 2.6）。
    public init(size: CGFloat = 32, rounded: Bool = false, @ViewBuilder content: () -> Content) { self.size = size; self.rounded = rounded; self.content = content() }
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: rounded ? ShRadius.md : size / 2, style: .continuous)
        content.frame(width: size, height: size).background(Color.sh.muted).clipShape(shape)
    }
}

/// shadcn AvatarGroup：`-space-x-1.5`、`ring-2 ring-background`，最多 `max` 个 + 溢出计数（规格 2.6）。
public struct ShAvatarGroup: View {
    let icons: [LucideIcon]
    var size: CGFloat
    var max: Int
    public init(icons: [LucideIcon], size: CGFloat = 24, max: Int = 3) { self.icons = icons; self.size = size; self.max = max }
    public var body: some View {
        HStack(spacing: -6) {
            ForEach(Array(icons.prefix(max).enumerated()), id: \.offset) { _, ic in
                ShAvatar(size: size) { Icon(ic, size: 16).foregroundStyle(Color.sh.mutedForeground) }
                    .overlay(Circle().strokeBorder(Color.sh.background, lineWidth: 2))
            }
            if icons.count > max {
                ShAvatar(size: size) { Text(verbatim: "+\(icons.count - max)").hiType(.meta).foregroundStyle(Color.sh.mutedForeground) }
                    .overlay(Circle().strokeBorder(Color.sh.background, lineWidth: 2))
            }
        }
    }
}

/// shadcn Alert：grid 图标 + 标题 + 描述。
public struct ShAlert: View {
    let icon: LucideIcon
    let title: String
    let message: String?
    let destructive: Bool
    public init(_ title: String, message: String? = nil, icon: LucideIcon = .info, destructive: Bool = false) {
        self.title = title; self.message = message; self.icon = icon; self.destructive = destructive
    }
    public var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Icon(icon, size: 16).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).hiType(.callout, script: .of(title))
                if let message { Text(verbatim: message).hiType(.callout, script: .of(message)).foregroundStyle(destructive ? Color.sh.destructive.opacity(0.9) : Color.sh.mutedForeground) }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(destructive ? Color.sh.destructive : Color.sh.cardForeground)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Color.sh.card, in: RoundedRectangle(cornerRadius: ShRadius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ShRadius.lg, style: .continuous).strokeBorder(Color.sh.border))
        .accessibilityElement(children: .combine)
    }
}

/// Kbd：等宽小徽标。
public struct ShKbd: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(verbatim: text).hiType(.meta).foregroundStyle(Color.sh.mutedForeground)
            .padding(.horizontal, 6).frame(minWidth: 20, minHeight: 20)
            .background(Color.sh.muted, in: RoundedRectangle(cornerRadius: ShRadius.sm, style: .continuous))
    }
}
