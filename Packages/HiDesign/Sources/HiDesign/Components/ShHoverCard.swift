import SwiftUI

/// HoverCard 的定位（纯函数，可测，规格 2.6 / 6.2）：宽 288，x 夹在 24 … (容器宽 − 24)，上方放得下就放上方，否则下方。
public enum ShHoverCardPlacement {
    public static let width: CGFloat = 288
    public static let gutter: CGFloat = 24
    public static let gap: CGFloat = 8

    /// - Returns: 卡片的 frame（容器坐标）与是否在锚点上方。
    public static func frame(anchor: CGRect, cardHeight: CGFloat, container: CGSize, topInset: CGFloat = 0) -> (frame: CGRect, above: Bool) {
        let x = min(max(anchor.midX - width / 2, gutter), max(gutter, container.width - gutter - width))
        let roomAbove = anchor.minY - topInset >= cardHeight + gap
        let y = roomAbove ? anchor.minY - gap - cardHeight : anchor.maxY + gap
        return (CGRect(x: x, y: y, width: width, height: cardHeight), roomAbove)
    }
}

struct ShHoverAnchorKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}

public extension View {
    /// 标出 HoverCard 的锚点（如引用角标）。`id` 与 `shHoverCard(anchorID:)` 对应。
    func shHoverAnchor(id: String) -> some View {
        background { GeometryReader { g in Color.clear.preference(key: ShHoverAnchorKey.self, value: [id: g.frame(in: .global)]) } }
    }

    /// 弹出 HoverCard（自定义叠层，iOS 没有悬停：点按 / 长按触发由调用方设 `isPresented`）。
    func shHoverCard<C: View>(isPresented: Binding<Bool>, anchorID: String, @ViewBuilder content: @escaping () -> C) -> some View {
        modifier(ShHoverCardModifier(isPresented: isPresented, anchorID: anchorID, card: content))
    }
}

private struct ShHoverCardModifier<Card: View>: ViewModifier {
    @Binding var isPresented: Bool
    let anchorID: String
    let card: () -> Card
    @State private var anchors: [String: CGRect] = [:]
    @State private var cardHeight: CGFloat = 120
    func body(content: Content) -> some View {
        content
            .onPreferenceChange(ShHoverAnchorKey.self) { anchors = $0 }
            .overlay {
                if isPresented, let a = anchors[anchorID] {
                    ShHoverCard(isPresented: $isPresented, anchor: a, content: card)
                }
            }
    }
}

/// shadcn HoverCard：w-72 p-4、`popover`、`border`、`shadow-md`、半径 md。全屏透明层接外点关闭。
public struct ShHoverCard<Content: View>: View {
    @Binding var isPresented: Bool
    let anchor: CGRect
    let content: Content
    @State private var height: CGFloat = 120
    public init(isPresented: Binding<Bool>, anchor: CGRect, @ViewBuilder content: () -> Content) {
        self._isPresented = isPresented; self.anchor = anchor; self.content = content()
    }
    public var body: some View {
        GeometryReader { g in
            let origin = g.frame(in: .global).origin
            let placed = ShHoverCardPlacement.frame(anchor: anchor.offsetBy(dx: -origin.x, dy: -origin.y), cardHeight: height, container: g.size, topInset: g.safeAreaInsets.top)
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(.rect).onTapGesture { isPresented = false }
                    .gesture(DragGesture(minimumDistance: 4).onChanged { _ in isPresented = false })
                content
                    .padding(16)
                    .frame(width: ShHoverCardPlacement.width, alignment: .leading)
                    .background(Color.sh.popover, in: RoundedRectangle(cornerRadius: ShRadius.md, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: ShRadius.md, style: .continuous).strokeBorder(Color.sh.border))
                    .shShadow(.md)
                    .background(GeometryReader { c in Color.clear.onAppear { height = c.size.height }.onChange(of: c.size.height) { _, h in height = h } })
                    .offset(x: placed.frame.minX, y: placed.frame.minY)
                    .transition(.blurFade(blur: Motion.td.blur2, dy: 0, scale: Motion.td.scale98))
            }
        }
        .ignoresSafeArea()
        .registersOverlay()
    }
}
