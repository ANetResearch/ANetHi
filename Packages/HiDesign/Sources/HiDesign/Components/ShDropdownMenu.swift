import SwiftUI

public enum ShMenuAnchor: Equatable, Sendable {
    /// 贴着触发视图。
    case trigger
    /// 贴着一个点（长按菜单；窗口坐标）。
    case point(CGPoint)
}

public enum ShMenuRole: Sendable { case `default`, destructive }

/// 触发器锚点的水平对齐（shadcn `align` + `alignOffset`）：`start` = 菜单左缘 = 触发器左缘 + offset；`end` = 菜单右缘 = 触发器右缘 - offset。
/// 用途：菜单挂在比按钮更宽的容器上（输入组），向上开时落在整个容器上方、不压住正在写的字，同时仍在按钮那一侧。
public enum ShMenuAlign: Sendable, Equatable { case start, end }

/// DropdownMenu 的定位（纯函数，可测，规格 2.6）：
/// - 触发器锚点：左缘对齐触发器（shadcn `align=start`），下方放得下放下方，否则上方；水平夹在 `gutter` 内。
/// - 点锚点（长按）：菜单左上角贴触点，右 / 下溢出时向左 / 向上翻。
/// - 键盘：`keyboard` = 键盘盖住窗口底部的高度；可用区底界取「安全区底」与「键盘顶」中更靠上的一个，所以菜单永远不会落在键盘下面
///   （下方放不下就向上开；上下都放不下时夹在可用区内，不会进键盘）。
public enum ShDropdownPlacement {
    public static let minWidth: CGFloat = 128
    public static let gutter: CGFloat = 8
    public static let gap: CGFloat = 4

    public struct Result: Equatable, Sendable {
        public var frame: CGRect
        /// 缩放原点（单位坐标，指向触点 / 触发器）。
        public var origin: UnitPoint
        public var below: Bool
    }

    public static func frame(anchor: ShMenuAnchor, triggerFrame: CGRect, size: CGSize, container: CGSize, insets: EdgeInsets = EdgeInsets(), keyboard: CGFloat = 0,
                             align: ShMenuAlign = .start, alignOffset: CGFloat = 0) -> Result {
        let minX = gutter + insets.leading, maxX = container.width - gutter - insets.trailing
        let minY = gutter + insets.top, maxY = container.height - gutter - max(insets.bottom, keyboard)
        func clampX(_ x: CGFloat) -> CGFloat { min(max(x, minX), max(minX, maxX - size.width)) }
        func clampY(_ y: CGFloat) -> CGFloat { min(max(y, minY), max(minY, maxY - size.height)) }
        switch anchor {
        case .trigger:
            let x = clampX(align == .start ? triggerFrame.minX + alignOffset : triggerFrame.maxX - alignOffset - size.width)
            let roomBelow = triggerFrame.maxY + gap + size.height <= maxY
            let y = clampY(roomBelow ? triggerFrame.maxY + gap : triggerFrame.minY - gap - size.height)
            let ox = min(1, max(0, (triggerFrame.midX - x) / max(size.width, 1)))
            return Result(frame: CGRect(origin: CGPoint(x: x, y: y), size: size), origin: UnitPoint(x: ox, y: roomBelow ? 0 : 1), below: roomBelow)
        case .point(let p):
            let flipX = p.x + size.width > maxX
            let flipY = p.y + size.height > maxY
            let x = clampX(flipX ? p.x - size.width : p.x)
            let y = clampY(flipY ? p.y - size.height : p.y)
            return Result(frame: CGRect(origin: CGPoint(x: x, y: y), size: size), origin: UnitPoint(x: flipX ? 1 : 0, y: flipY ? 1 : 0), below: !flipY)
        }
    }
}

private struct ShDismissMenuKey: EnvironmentKey { nonisolated(unsafe) static var defaultValue: () -> Void = {} }
extension EnvironmentValues { var shDismissMenu: () -> Void { get { self[ShDismissMenuKey.self] } set { self[ShDismissMenuKey.self] = newValue } } }

/// 一行：图标 16 muted + 标题 14/20；destructive 用 `destructive` 色。视觉行高 40（按下 `accent`、半径 sm），热区 44。
public struct ShDropdownMenuItem: View {
    @Environment(\.shDismissMenu) private var dismiss
    let icon: LucideIcon?
    let title: String
    let role: ShMenuRole
    let checked: Bool
    let action: () -> Void
    /// `checked`：单选菜单里的当前项（shadcn RadioItem），行尾一个 16 pt `check`。
    public init(icon: LucideIcon? = nil, title: String, role: ShMenuRole = .default, checked: Bool = false, action: @escaping () -> Void) {
        self.icon = icon; self.title = title; self.role = role; self.checked = checked; self.action = action
    }
    public var body: some View {
        Button { dismiss(); action() } label: {
            HStack(spacing: 8) {
                if let icon { Icon(icon, size: 16).foregroundStyle(role == .destructive ? Color.sh.destructive : Color.sh.mutedForeground) }
                Text(title).font(.sh(.sm)).foregroundStyle(role == .destructive ? Color.sh.destructive : Color.sh.foreground)
                Spacer(minLength: 0)
                if checked { Icon(.check, size: 16).foregroundStyle(Color.sh.foreground).padding(.leading, 16) }
            }
            .padding(.horizontal, 8)
        }
        .buttonStyle(ShMenuRowStyle(role: role))
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}

private struct ShMenuRowStyle: ButtonStyle {
    let role: ShMenuRole
    func makeBody(configuration: Configuration) -> some View {
        let hi = role == .destructive ? Color.sh.destructive.opacity(0.1) : Color.sh.accent
        configuration.label
            .frame(minHeight: 40)
            .background(configuration.isPressed ? hi : .clear, in: RoundedRectangle(cornerRadius: ShRadius.sm, style: .continuous))
            .padding(.vertical, 2)                          // 视觉 40，热区 44
            .contentShape(.rect)
    }
}

public struct ShDropdownMenuLabel: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text).font(.sh(.sm, .medium)).foregroundStyle(Color.sh.foreground).padding(.horizontal, 8).padding(.vertical, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

public struct ShDropdownMenuSeparator: View {
    public init() {}
    public var body: some View { Rectangle().fill(Color.sh.border).frame(height: 1).padding(.horizontal, -4).padding(.vertical, 4) }
}

/// 菜单面板本体（画廊也直接用它画静态预览）：min-w 128、p 4、半径 md、`popover`、`border`、`shadow-md`。
public struct ShDropdownMenuPanel<Items: View>: View {
    let items: Items
    public init(@ViewBuilder items: () -> Items) { self.items = items() }
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: ShRadius.md, style: .continuous)
        VStack(alignment: .leading, spacing: 0) { items }
            .padding(4)
            .frame(minWidth: ShDropdownPlacement.minWidth, alignment: .leading)
            .fixedSize()
            .background { shape.fill(Color.sh.popover).shShadow(.md) }
            .overlay(shape.strokeBorder(Color.sh.border))
            .accessibilityElement(children: .contain)
    }
}

/// shadcn DropdownMenu（Menu dropdown 05）：自绘叠层，origin 在触发器 / 触点，开 250 ms、关 150 ms，缩放 .97 → 1。
public struct ShDropdownMenu<Trigger: View, Items: View>: View {
    @State private var open = false
    let anchor: ShMenuAnchor
    let trigger: Trigger
    let items: Items
    public init(anchor: ShMenuAnchor = .trigger, @ViewBuilder trigger: () -> Trigger, @ViewBuilder content: () -> Items) {
        self.anchor = anchor; self.trigger = trigger(); self.items = content()
    }
    public var body: some View {
        Button { open.toggle() } label: { trigger }
            .buttonStyle(.plain)
            .shDropdownMenu(isPresented: $open, anchor: anchor) { items }
    }
}

public extension View {
    func shDropdownMenu<C: View>(isPresented: Binding<Bool>, anchor: ShMenuAnchor = .trigger, align: ShMenuAlign = .start, alignOffset: CGFloat = 0,
                                 @ViewBuilder content: @escaping () -> C) -> some View {
        modifier(ShDropdownMenuModifier(isPresented: isPresented, anchor: anchor, align: align, alignOffset: alignOffset, items: content))
    }
}

private struct ShDropdownMenuModifier<Items: View>: ViewModifier {
    @Binding var isPresented: Bool
    let anchor: ShMenuAnchor
    var align: ShMenuAlign = .start
    var alignOffset: CGFloat = 0
    let items: () -> Items
    @State private var triggerFrame: CGRect = .zero
    @State private var size = CGSize(width: ShDropdownPlacement.minWidth, height: 120)
    /// 只在菜单打开的分支里读 `overlap`（不为每个关闭的菜单订阅键盘）；持有它是为了让键盘观察者在第一次聚焦之前就已安装。
    private let keyboard = ShKeyboard.shared
    @Environment(\.accessibilityReduceMotion) private var reduce

    func body(content: Content) -> some View {
        content
            // 不用 `shReadFrame`（PreferenceKey 会把后代里另一个菜单的触发器 frame 合并进来，嵌套的菜单会互相污染）：只读自己的几何。
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { triggerFrame = $0 }
            .overlay {
                ZStack {
                    if isPresented {
                        ShWindowSpace { win, insets in
                            let placed = ShDropdownPlacement.frame(anchor: anchor, triggerFrame: triggerFrame, size: size, container: win, insets: insets, keyboard: keyboard.overlap,
                                                                    align: align, alignOffset: alignOffset)
                            ZStack(alignment: .topLeading) {
                                Color.clear.contentShape(.rect).onTapGesture { isPresented = false }
                                    .gesture(DragGesture(minimumDistance: 6).onChanged { _ in isPresented = false })
                                    .accessibilityHidden(true)
                                ShDropdownMenuPanel { items() }
                                    .environment(\.shDismissMenu, { isPresented = false })
                                    .shReadSize { size = $0 }
                                    .transition(reduce ? .opacity : .scale(scale: Motion.td.scale97, anchor: placed.origin).combined(with: .opacity))
                                    .offset(x: placed.frame.minX, y: placed.frame.minY)
                            }
                        }
                        .registersOverlay()
                    }
                }
                .animation(reduce ? nil : Motion.td.smoothOut(isPresented ? Motion.td.fast : Motion.td.quick), value: isPresented)
            }
    }
}
