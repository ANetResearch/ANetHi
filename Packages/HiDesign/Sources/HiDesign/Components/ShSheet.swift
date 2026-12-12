import SwiftUI

public enum ShSheetSide: Sendable { case left, right, top }

/// shadcn Sheet 的叠层容器（规格 2.6）：侧边面板 + 遮罩，**进度驱动**（`progress` 0…1 由拖动或动画写入）。
/// 页面不会被重新布局；侧栏用它做 `side: .left` 的 288 宽面板。底部抽屉请用 `ShDrawer`。
public struct ShSheet<Content: View>: View {
    let side: ShSheetSide
    let progress: CGFloat
    let width: CGFloat
    let showsScrim: Bool
    let onDismiss: () -> Void
    let content: Content
    @Environment(\.colorScheme) private var scheme

    public init(side: ShSheetSide, progress: CGFloat, width: CGFloat = 288, showsScrim: Bool = true,
                onDismiss: @escaping () -> Void = {}, @ViewBuilder content: () -> Content) {
        self.side = side; self.progress = progress; self.width = width; self.showsScrim = showsScrim; self.onDismiss = onDismiss; self.content = content()
    }

    public var body: some View {
        ZStack(alignment: alignment) {
            if showsScrim {
                Color.black.opacity((scheme == .dark ? 0.6 : 0.5) * progress)
                    .ignoresSafeArea()
                    .onTapGesture(perform: onDismiss)
                    .allowsHitTesting(progress > 0.01)
                    .accessibilityHidden(true)
            }
            content
                .frame(width: side == .top ? nil : width)
                .frame(maxWidth: side == .top ? .infinity : nil, maxHeight: side == .top ? nil : .infinity)
                .background {   // 阴影只投在面板底板上（不投到文字上）；底板与面板同宽同随动，内容不透明所以填色被盖住
                    Rectangle().fill(Color.sh.background).ignoresSafeArea()
                        .shadow(color: .black.opacity(progress > 0.01 && scheme == .light ? 0.12 : 0), radius: 12, x: side == .left ? 4 : -4)
                }
                .offset(x: xOffset, y: side == .top ? -(1 - progress) * 400 : 0)
        }
    }

    private var alignment: Alignment { switch side { case .left: .leading; case .right: .trailing; case .top: .top } }
    private var xOffset: CGFloat {
        switch side { case .left: -(1 - progress) * width; case .right: (1 - progress) * width; case .top: 0 }
    }
}

public struct ShSheetContent<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { VStack(spacing: 0) { content } }
}
public struct ShSheetHeader<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    /// Title over description, as `ShDrawerHeader`: the type scale's stack gap.
    public var body: some View { HiTextStack(.title, above: .caption) { content }.padding(16) }
}
public struct ShSheetFooter<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { VStack(spacing: 8) { content }.padding(16) }
}
