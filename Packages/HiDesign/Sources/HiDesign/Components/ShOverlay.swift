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
            .motion(Motion.smoothOut(isPresented.wrappedValue ? 0.25 : 0.15), value: isPresented.wrappedValue)
        }
    }
}

// MARK: Toast（Sonner 风格）

public struct ShToast: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable { case normal, success, error, info }
    public let id = UUID()
    public var kind: Kind
    public var title: String
    public var detail: String?
    public init(_ title: String, detail: String? = nil, kind: Kind = .normal) { self.title = title; self.detail = detail; self.kind = kind }
}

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
}

private struct ToastView: View {
    let t: ShToast
    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            switch t.kind {
            case .success: AnimatedCheck(size: 16)
            case .error: Icon(.circleAlert, size: 16).foregroundStyle(Color.sh.destructive)
            case .info: Icon(.info, size: 16).foregroundStyle(Color.sh.mutedForeground)
            case .normal: EmptyView()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(t.title).font(.sh(.sm13, .medium)).foregroundStyle(Color.sh.foreground)
                if let d = t.detail { Text(d).font(.sh(.sm13)).foregroundStyle(Color.sh.mutedForeground) }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: 356, alignment: .leading)
        .background { RoundedRectangle(cornerRadius: ShRadius.lg, style: .continuous).fill(Color.sh.popover).shadow(color: .black.opacity(0.10), radius: 6, y: 4) }
        .overlay(RoundedRectangle(cornerRadius: ShRadius.lg, style: .continuous).strokeBorder(Color.sh.border))
        .accessibilityElement(children: .combine)
    }
}

private struct ToasterHost: ViewModifier {
    let toaster: Toaster
    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            ZStack {
                if let t = toaster.current {
                    ToastView(t: t).id(t.id)
                        .transition(.asymmetric(insertion: .blurFade(blur: Motion.blurSm, dy: 16, scale: 0.97), removal: .blurFade(blur: Motion.blurSm, dy: 16, scale: 0.97)))
                        .onTapGesture { toaster.dismiss() }
                }
            }
            .padding(.horizontal, ShSpace.s4).padding(.bottom, ShSpace.s4)
            .motion(Motion.smoothOut(toaster.current == nil ? 0.25 : 0.35), value: toaster.current)
        }
    }
}

public extension View {
    func shToaster(_ toaster: Toaster) -> some View { modifier(ToasterHost(toaster: toaster)) }
}
