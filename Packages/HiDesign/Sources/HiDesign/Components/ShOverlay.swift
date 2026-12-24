import SwiftUI

public extension View {
    /// Sheet / Drawer 外观：圆角 xl、background 底、拖拽条（shadcn Drawer handle）。
    func shSheet(detents: Set<PresentationDetent> = [.medium, .large]) -> some View {
        self.presentationDetents(detents)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(ShRadius.lg)
            .presentationBackground(Color.sh.background)
    }

    /// shadcn Dialog（居中、遮罩 black/50、scale 0.96 + blur 进场）。
    func shDialog<D: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> D) -> some View {
        overlay {
            ZStack {
                if isPresented.wrappedValue {
                    Color.black.opacity(0.5).ignoresSafeArea()
                        .onTapGesture { isPresented.wrappedValue = false }
                        .transition(.opacity)
                    content()
                        .padding(ShSpace.s6)
                        .frame(maxWidth: 400)
                        .background { RoundedRectangle(cornerRadius: ShRadius.lg, style: .continuous).fill(Color.sh.background).shShadow(.lg) }
                        .overlay(RoundedRectangle(cornerRadius: ShRadius.lg, style: .continuous).strokeBorder(Color.sh.border))
                        .padding(ShSpace.s4)
                        .transition(.popIn)
                        .accessibilityAddTraits(.isModal)
                }
            }
            .motion(Motion.td.smoothOut(isPresented.wrappedValue ? Motion.td.fast : Motion.td.quick), value: isPresented.wrappedValue)
        }
    }
}

// MARK: Toast（Sonner 风格）

public struct ShToast: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable { case normal, success, error, info, loading }
    public let id = UUID()
    public var kind: Kind
    public var title: String
    public var detail: String?
    /// 动作按钮（Undo / Review）：标题 + 回调（UX v4 规格 2.6）。
    public var actionTitle: String?
    public var action: (@MainActor @Sendable () -> Void)?
    public init(_ title: String, detail: String? = nil, kind: Kind = .normal, actionTitle: String? = nil, action: (@MainActor @Sendable () -> Void)? = nil) {
        self.title = title; self.detail = detail; self.kind = kind; self.actionTitle = actionTitle; self.action = action
    }
    public static func == (a: ShToast, b: ShToast) -> Bool { a.id == b.id }
}

public typealias ToastKind = ShToast.Kind

/// 同时最多一条，后来的顶替先前的；4 秒自动消失。
@MainActor @Observable
public final class Toaster {
    public private(set) var current: ShToast?
    private var task: Task<Void, Never>?
    public init() {}
    public func show(_ t: ShToast, duration: Duration = .seconds(4)) {
        task?.cancel()
        current = t
        switch t.kind { case .success: Haptics.success(); case .error: Haptics.error(); default: break }
        task = Task { [weak self] in
            try? await Task.sleep(for: duration)
            if !Task.isCancelled { self?.current = nil }
        }
    }
    public func dismiss() { task?.cancel(); current = nil }

    /// `Toaster.show("Discarded", action: ("Undo") { … })`。有动作的提示停留 6 秒。
    public func show(_ title: String, kind: ToastKind = .normal, action: (String, @MainActor @Sendable () -> Void)? = nil) {
        show(ShToast(title, kind: kind, actionTitle: action?.0, action: action?.1), duration: action == nil ? .seconds(4) : .seconds(6))
    }
}

/// Toast 卡片本体（Sonner：w ≤ 356、p 16、半径 lg、`popover`、border、shadow-lg）。画廊直接画它。
public struct ShToastCard: View {
    let t: ShToast
    public init(_ t: ShToast) { self.t = t }
    public var body: some View {
        HStack(alignment: .center, spacing: 8) {
            switch t.kind {
            case .success: AnimatedCheck(size: 16, color: Color.sh.foreground)          // 规格 2.1：成功图标用 foreground（单色）
            case .loading: ShSpinner()
            case .error: Icon(.circleAlert, size: 16).foregroundStyle(Color.sh.mutedForeground)
            case .info: Icon(.info, size: 16).foregroundStyle(Color.sh.mutedForeground)
            case .normal: EmptyView()
            }
            HiTextStack(.callout, above: .caption) {
                Text(verbatim: t.title).hiType(.callout, script: .of(t.title)).foregroundStyle(Color.sh.foreground)
                if let d = t.detail { HiText(d, .caption) }
            }
            Spacer(minLength: 0)
            if let at = t.actionTitle, let act = t.action {
                ShButton(at, variant: .outline, size: .sm) { act() }.padding(.vertical, -6)
            }
        }
        .padding(16)
        .frame(maxWidth: 356, alignment: .leading)
        .background { RoundedRectangle(cornerRadius: ShRadius.lg, style: .continuous).fill(Color.sh.popover).shShadow(.lg) }
        .overlay(RoundedRectangle(cornerRadius: ShRadius.lg, style: .continuous).strokeBorder(Color.sh.border))
        .accessibilityElement(children: .combine)
    }
}

private struct ToasterHost: ViewModifier {
    let toaster: Toaster
    /// The height of the bottom chrome the toast must not cover (a tab bar, a composer); the toast sits above it.
    let bottomInset: CGFloat
    @State private var drag: CGFloat = 0
    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            ZStack {
                if let t = toaster.current {
                    ShToastCard(t).id(t.id)
                        .transition(.tdToast)
                        .offset(y: max(0, drag))
                        .opacity(1 - Double(min(1, max(0, drag) / 80)))
                        .gesture(DragGesture(minimumDistance: 8)
                            .onChanged { drag = $0.translation.height }
                            .onEnded { v in
                                if v.translation.height > 30 || v.predictedEndTranslation.height > 80 { toaster.dismiss() }
                                withAnimation(Motion.td.smoothOut(Motion.td.quick)) { drag = 0 }
                            })
                        .onTapGesture { if t.action == nil { toaster.dismiss() } }
                }
            }
            .padding(.horizontal, ShSpace.s4).padding(.bottom, ShSpace.s4 + max(0, bottomInset))
            .motion(Motion.td.smoothOut(toaster.current == nil ? Motion.td.fast : Motion.td.medium), value: toaster.current)
        }
    }
}

public extension View {
    /// The toast host. `bottomInset`: the height of the bottom chrome (tab bar, composer) the toast is lifted above, so a notice never
    /// hides the navigation or the composer.
    func shToaster(_ toaster: Toaster, bottomInset: CGFloat = 0) -> some View { modifier(ToasterHost(toaster: toaster, bottomInset: bottomInset)) }
}
