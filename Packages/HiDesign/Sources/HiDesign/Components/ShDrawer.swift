import SwiftUI

/// 抽屉停靠位（规格 2.6：.6 / .95）。
public enum ShDrawerDetents: Sendable {
    case mediumLarge, medium, large
    var set: Set<PresentationDetent> {
        switch self {
        case .mediumLarge: [.fraction(0.6), .fraction(0.95)]
        case .medium: [.fraction(0.6)]
        case .large: [.fraction(0.95)]
        }
    }
}

/// shadcn Drawer：包住原生 `.sheet`（保留 detents 与交互式下滑关闭），内容全部是 `Sh*`。
/// 用法：`ShDrawer(isPresented: $on) { … }` 放在任何视图旁，或 `view.shDrawer(isPresented:detents:content:)`。
public struct ShDrawer<Content: View>: View {
    @Binding var isPresented: Bool
    let detents: ShDrawerDetents
    let content: Content
    public init(isPresented: Binding<Bool>, detents: ShDrawerDetents = .mediumLarge, @ViewBuilder content: () -> Content) {
        self._isPresented = isPresented; self.detents = detents; self.content = content()
    }
    public var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .sheet(isPresented: $isPresented) {
                VStack(spacing: 0) {
                    ShDrawerHandle()
                    ShDrawerReveal { content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top) }
                }
                .background(Color.sh.popover)
                .presentationDetents(detents.set)
                .presentationDragIndicator(.hidden)
                .presentationCornerRadius(ShRadius.lg)
                .presentationBackground(Color.sh.popover)
                .registersOverlay()
            }
    }
}

public extension View {
    func shDrawer<C: View>(isPresented: Binding<Bool>, detents: ShDrawerDetents = .mediumLarge, @ViewBuilder content: () -> C) -> some View {
        background { ShDrawer(isPresented: isPresented, detents: detents, content: content) }
    }
}

/// 100 × 8、`muted`、全圆角、上边 16。
public struct ShDrawerHandle: View {
    public init() {}
    public var body: some View {
        Capsule().fill(Color.sh.muted).frame(width: 100, height: 8).padding(.top, 16).padding(.bottom, 8).accessibilityHidden(true)
    }
}

public struct ShDrawerHeader<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { VStack(alignment: .leading, spacing: 6) { content }.padding(16).frame(maxWidth: .infinity, alignment: .leading) }
}

public struct ShDrawerFooter<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { VStack(spacing: 8) { content }.padding(16).frame(maxWidth: .infinity) }
}

public struct ShDrawerTitle: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View { Text(text).font(.sh(.xl, .semibold)).tracking(-0.2).foregroundStyle(Color.sh.foreground).accessibilityAddTraits(.isHeader) }
}

public struct ShDrawerDescription: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View { Text(text).font(.sh(.sm13)).foregroundStyle(Color.sh.mutedForeground) }
}

/// Panel reveal 07：抽屉内层内容在容器滑入的同时 400 ms smooth-out 从 blur 2 / 透明淡入（减弱动效：只淡入 150 ms）。
struct ShDrawerReveal<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var shown = false
    @ViewBuilder let content: Content
    var body: some View {
        content
            .opacity(shown ? 1 : 0)
            .blur(radius: shown || reduce ? 0 : Motion.td.blur2)
            .onAppear { withAnimation(Motion.td.smoothOut(reduce ? Motion.td.quick : Motion.td.slow)) { shown = true } }
    }
}
