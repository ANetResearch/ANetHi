import SwiftUI

// shadcn Item 家族（规格 2.6；取代 ShRow）：
// ShItemGroup { ShItem(variant:size:action:) { ShItemMedia(.icon(..)); ShItemContent { ShItemTitle; ShItemDescription }; ShItemActions { .. } } }

public enum ShItemVariant: Sendable { case `default`, outline, muted }
public enum ShItemSize: Sendable {
    case `default`, sm, xs
    var vPad: CGFloat { switch self { case .default: 16; case .sm: 12; case .xs: 8 } }
    var hPad: CGFloat { switch self { case .default, .sm: 16; case .xs: 12 } }
    var gap: CGFloat { switch self { case .default: 16; case .sm: 10; case .xs: 8 } }
}

private struct ShItemSizeKey: EnvironmentKey { static let defaultValue: ShItemSize = .default }
extension EnvironmentValues { var shItemSize: ShItemSize { get { self[ShItemSizeKey.self] } set { self[ShItemSizeKey.self] = newValue } } }

public struct ShItemGroup<Content: View>: View {
    var spacing: CGFloat
    let content: Content
    public init(spacing: CGFloat = 8, @ViewBuilder content: () -> Content) { self.spacing = spacing; self.content = content() }
    public var body: some View { VStack(alignment: .leading, spacing: spacing) { content } }
}

public struct ShItem<Content: View>: View {
    let variant: ShItemVariant
    let size: ShItemSize
    let action: (() -> Void)?
    let inset: Bool
    let content: Content
    /// `inset: false`：不加内边距（放进已有 p-4 的 HoverCard / Drawer 里时用）。
    public init(variant: ShItemVariant = .default, size: ShItemSize = .default, action: (() -> Void)? = nil, inset: Bool = true, @ViewBuilder content: () -> Content) {
        self.variant = variant; self.size = size; self.action = action; self.inset = inset; self.content = content()
    }
    public var body: some View {
        if let action {
            Button(action: action) { row }.buttonStyle(ShItemPressStyle(variant: variant))
        } else { row }
    }
    private var row: some View {
        let shape = RoundedRectangle(cornerRadius: ShRadius.md, style: .continuous)
        return HStack(alignment: .center, spacing: size.gap) { content }
            .environment(\.shItemSize, size)
            .padding(.vertical, inset ? size.vPad : 0).padding(.horizontal, inset ? size.hPad : 0)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(variant == .muted ? Color.sh.muted.opacity(0.5) : Color.clear, in: shape)
            .overlay { if variant == .outline { shape.strokeBorder(Color.sh.border, lineWidth: 1) } }
            .contentShape(.rect)
    }
}

private struct ShItemPressStyle: ButtonStyle {
    let variant: ShItemVariant
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.sh.accent.opacity(0.5) : .clear, in: RoundedRectangle(cornerRadius: ShRadius.md, style: .continuous))
            .motion(Motion.td.smoothOut(Motion.td.quick), value: configuration.isPressed)
    }
}

public enum ShItemMediaStyle { case icon(LucideIcon), image(Image), thumbnail(Image), none }

/// 32 × 32 图标块（半径 6、`border`、`muted` 底）或 40 × 40 缩略图（半径 6）。
public struct ShItemMedia: View {
    let style: ShItemMediaStyle
    @Environment(\.shItemSize) private var size
    public init(_ style: ShItemMediaStyle) { self.style = style }
    public var body: some View {
        switch style {
        case .icon(let i):
            let d: CGFloat = size == .xs ? 24 : 32
            Icon(i, size: size == .xs ? 12 : 16).foregroundStyle(Color.sh.mutedForeground)
                .frame(width: d, height: d)
                .background(Color.sh.muted, in: RoundedRectangle(cornerRadius: ShRadius.sm, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: ShRadius.sm, style: .continuous).strokeBorder(Color.sh.border))
        case .thumbnail(let img):
            // 与图标块同一个外框（32 / 24），缩略图裁在里面：一列对齐。
            let d: CGFloat = size == .xs ? 24 : 32
            img.resizable().scaledToFill().frame(width: d, height: d)
                .background(Color.sh.muted)
                .clipShape(RoundedRectangle(cornerRadius: ShRadius.sm, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: ShRadius.sm, style: .continuous).strokeBorder(Color.sh.border))
        case .image(let img):
            img.resizable().scaledToFill().frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: ShRadius.sm, style: .continuous))
        case .none: EmptyView()
        }
    }
}

public struct ShItemContent<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { VStack(alignment: .leading, spacing: 2) { content }.frame(maxWidth: .infinity, alignment: .leading) }
}

public struct ShItemTitle: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View { Text(text).font(.sh(.sm, .medium)).foregroundStyle(Color.sh.foreground).lineLimit(1) }
}

public struct ShItemDescription: View {
    let text: String
    let lines: Int
    public init(_ text: String, lines: Int = 2) { self.text = text; self.lines = lines }
    public var body: some View { Text(text).font(.sh(.sm13)).foregroundStyle(Color.sh.mutedForeground).lineLimit(lines).truncationMode(.tail).multilineTextAlignment(.leading) }
}

public struct ShItemActions<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { HStack(spacing: 8) { content } }
}

public struct ShItemHeader<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { HStack { content }.frame(maxWidth: .infinity) }
}

public struct ShItemFooter<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { HStack { content }.frame(maxWidth: .infinity) }
}

public struct ShItemSeparator: View {
    public init() {}
    public var body: some View { ShSeparator() }
}
