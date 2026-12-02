import SwiftUI
import UIKit

/// 页面骨架：隐藏系统导航栏，用 shadcn 风格页头（返回 ghost icon 按钮 + 标题 + 右侧操作）。
public struct ShScreen<Trailing: View, Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: Text
    let showsBack: Bool
    let trailing: Trailing
    let content: Content
    /// Literals are localized in the caller's (main app) string catalog.
    public init(_ title: LocalizedStringKey, showsBack: Bool = true, @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content) {
        self.title = Text(title); self.showsBack = showsBack; self.trailing = trailing(); self.content = content()
    }
    /// Already-localized or dynamic string.
    @_disfavoredOverload
    public init(_ title: String, showsBack: Bool = true, @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content) {
        self.title = Text(verbatim: title); self.showsBack = showsBack; self.trailing = trailing(); self.content = content()
    }
    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                if showsBack {
                    Button { dismiss() } label: { Icon(.chevronLeft, size: 20) }
                        .buttonStyle(.sh(.ghost, size: .icon))
                        .accessibilityLabel(Text("Back", bundle: .module, comment: "Accessibility label of the back button in the page header"))
                }
                title.font(.sh(.lg, .semibold)).foregroundStyle(Color.sh.foreground)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.leading, showsBack ? 0 : 20)
                Spacer()
                trailing
            }
            .padding(.horizontal, 8).frame(minHeight: 52)
            ShSeparator()
            content
        }
        .background(Color.sh.background)
        .navigationBarBackButtonHidden()
        .background(SwipeBackEnabler())
        .toolbar(.hidden, for: .navigationBar)
    }
}

public extension ShScreen where Trailing == EmptyView {
    init(_ title: LocalizedStringKey, showsBack: Bool = true, @ViewBuilder content: () -> Content) {
        self.init(title, showsBack: showsBack, trailing: { EmptyView() }, content: content)
    }
    @_disfavoredOverload
    init(_ title: String, showsBack: Bool = true, @ViewBuilder content: () -> Content) {
        self.init(title, showsBack: showsBack, trailing: { EmptyView() }, content: content)
    }
}

/// 隐藏系统导航栏后保留边缘右滑返回。
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    open override func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }
    public func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { viewControllers.count > 1 }
}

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
                Icon(icon, size: 20).foregroundStyle(Color.sh.foreground)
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
                if on && !reduce { withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { angle = 360 } }
                else { withAnimation(nil) { angle = 0 } }
            }
    }
}

/// 隐藏系统返回按钮后仍保留侧滑返回手势（规格 §9：保留系统手势）。
private struct SwipeBackEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Probe { Probe() }
    func updateUIViewController(_ vc: Probe, context: Context) {}
    final class Probe: UIViewController {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.delegate = nil
            navigationController?.interactivePopGestureRecognizer?.isEnabled = (navigationController?.viewControllers.count ?? 0) > 1
        }
    }
}
