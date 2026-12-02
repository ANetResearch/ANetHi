import SwiftUI

public enum ShMenuAnchor: Equatable, Sendable {
    /// 贴着触发视图。
    case trigger
    /// 贴着一个点（长按菜单；窗口坐标）。
    case point(CGPoint)
}

public enum ShMenuRole: Sendable { case `default`, destructive }

private struct ShDismissMenuKey: EnvironmentKey { nonisolated(unsafe) static var defaultValue: () -> Void = {} }
extension EnvironmentValues { var shDismissMenu: () -> Void { get { self[ShDismissMenuKey.self] } set { self[ShDismissMenuKey.self] = newValue } } }

/// 一行：图标 16 muted + 标题 14/20；destructive 用 `destructive` 色。触摸尺度行高 40、热区 44。
public struct ShDropdownMenuItem: View {
    @Environment(\.shDismissMenu) private var dismiss
    let icon: LucideIcon?
    let title: String
    let role: ShMenuRole
    let action: () -> Void
    public init(icon: LucideIcon? = nil, title: String, role: ShMenuRole = .default, action: @escaping () -> Void) {
        self.icon = icon; self.title = title; self.role = role; self.action = action
    }
    public var body: some View {
        Button { dismiss(); action() } label: {
            HStack(spacing: 8) {
                if let icon { Icon(icon, size: 16).foregroundStyle(role == .destructive ? Color.sh.destructive : Color.sh.mutedForeground) }
                Text(title).font(.sh(.sm)).foregroundStyle(role == .destructive ? Color.sh.destructive : Color.sh.foreground)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).frame(minHeight: 40).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

public struct ShDropdownMenuLabel: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View { Text(text).font(.sh(.sm, .medium)).foregroundStyle(Color.sh.foreground).padding(.horizontal, 8).padding(.vertical, 6) }
}

public struct ShDropdownMenuSeparator: View {
    public init() {}
    public var body: some View { ShSeparator().padding(.vertical, 4) }
}

/// shadcn DropdownMenu：min-w 128、p 4、半径 md、`popover`、`border`、`shadow-md`。
/// WP0 用原生 popover 作容器（紧凑自适应为气泡）；WP1 换成自绘叠层（Menu dropdown 05，origin 在触点）。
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
    func shDropdownMenu<C: View>(isPresented: Binding<Bool>, anchor: ShMenuAnchor = .trigger, @ViewBuilder content: @escaping () -> C) -> some View {
        modifier(ShDropdownMenuModifier(isPresented: isPresented, anchor: anchor, items: content))
    }
}

private struct ShDropdownMenuModifier<Items: View>: ViewModifier {
    @Binding var isPresented: Bool
    let anchor: ShMenuAnchor
    let items: () -> Items
    func body(content: Content) -> some View {
        switch anchor {
        case .trigger: content.popover(isPresented: $isPresented, attachmentAnchor: .rect(.bounds), arrowEdge: .top) { panel }
        case .point(let p):
            content.overlay(alignment: .topLeading) {
                Color.clear.frame(width: 1, height: 1).offset(x: p.x, y: p.y).popover(isPresented: $isPresented, arrowEdge: .top) { panel }
            }
        }
    }
    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) { items() }
            .environment(\.shDismissMenu, { isPresented = false })
            .padding(4)
            .frame(minWidth: 160, alignment: .leading)
            .presentationCompactAdaptation(.popover)
            .presentationBackground(Color.sh.popover)
            .registersOverlay()
    }
}
