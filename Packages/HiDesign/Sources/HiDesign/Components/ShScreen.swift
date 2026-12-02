import SwiftUI

// ShScreen（v3 页面骨架）已随 v3 删除（规格 10.2 / ICON-STD）；本文件只保留 Empty 家族与 `spinning`。
/// 空状态（shadcn Empty）。两种写法：
/// 1. 旧：`ShEmpty(icon:title:message:)`；
/// 2. 新（规格 2.6）：`ShEmpty { ShEmptyHeader { ShEmptyMedia(.icon(.inbox)); ShEmptyTitle("…"); ShEmptyDescription("…") }; ShEmptyContent { … } }`。
public struct ShEmpty: View {
    let icon: LucideIcon?, title: Text?, message: Text?
    let custom: AnyView?
    var dashed = false
    public init(icon: LucideIcon, title: LocalizedStringKey, message: LocalizedStringKey) { self.icon = icon; self.title = Text(title); self.message = Text(message); custom = nil }
    @_disfavoredOverload
    public init(icon: LucideIcon, title: String, message: String) { self.icon = icon; self.title = Text(verbatim: title); self.message = Text(verbatim: message); custom = nil }
    public init<C: View>(dashed: Bool = false, @ViewBuilder content: () -> C) { icon = nil; title = nil; message = nil; custom = AnyView(content()); self.dashed = dashed }
    public var body: some View {
        if let custom {
            VStack(spacing: 24) { custom }
                .padding(24).frame(maxWidth: 320)
                .overlay { if dashed { RoundedRectangle(cornerRadius: ShRadius.lg, style: .continuous).strokeBorder(Color.sh.border, style: StrokeStyle(lineWidth: 1, dash: [4, 4])) } }
                .accessibilityElement(children: .contain)
        } else if let icon, let title, let message {
            VStack(spacing: 12) {
                Icon(icon, size: 24).foregroundStyle(Color.sh.foreground)
                    .frame(width: 40, height: 40)
                    .background(Color.sh.muted, in: RoundedRectangle(cornerRadius: ShRadius.lg, style: .continuous))
                title.font(.sh(.base, .semibold)).foregroundStyle(Color.sh.foreground)
                message.font(.sh(.sm)).foregroundStyle(Color.sh.mutedForeground).multilineTextAlignment(.center)
            }
            .padding(32).frame(maxWidth: 320)
            .accessibilityElement(children: .combine)
        }
    }
}

public struct ShEmptyHeader<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { VStack(spacing: 8) { content }.multilineTextAlignment(.center) }
}

public enum ShEmptyMediaStyle { case icon(LucideIcon), plain(LucideIcon) }
/// 40 × 40、半径 lg、`muted` 底、图标 24（`.icon`）；`.plain` 无底。
public struct ShEmptyMedia: View {
    let style: ShEmptyMediaStyle
    public init(_ style: ShEmptyMediaStyle) { self.style = style }
    public var body: some View {
        switch style {
        case .icon(let i):
            Icon(i, size: 24).foregroundStyle(Color.sh.foreground)
                .frame(width: 40, height: 40)
                .background(Color.sh.muted, in: RoundedRectangle(cornerRadius: ShRadius.lg, style: .continuous))
                .padding(.bottom, 4)
        case .plain(let i): Icon(i, size: 24).foregroundStyle(Color.sh.mutedForeground)
        }
    }
}

public struct ShEmptyTitle: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View { Text(text).font(.sh(.base, .medium)).foregroundStyle(Color.sh.foreground).accessibilityAddTraits(.isHeader) }
}

public struct ShEmptyDescription: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View { Text(text).font(.sh(.sm)).foregroundStyle(Color.sh.mutedForeground).multilineTextAlignment(.center) }
}

public struct ShEmptyContent<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { VStack(spacing: 8) { content } }
}

public extension View {
    /// 持续旋转（loader）。减弱动效时静止。
    func spinning(_ active: Bool) -> some View { modifier(Spinning(active: active)) }
}

private struct Spinning: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let active: Bool
    @State private var angle = 0.0
    func body(content: Content) -> some View {
        content.rotationEffect(.degrees(angle))
            .onChange(of: active, initial: true) { _, on in
                if on && !reduce { withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { angle = 360 } } // lint-ui:allow continuous loop
                else { withAnimation(nil) { angle = 0 } }
            }
    }
}
