import SwiftUI
import UIKit

// shadcn Sidebar（规格 2.6 / 7.1）。覆盖式 288 宽左侧面板：页面不重排，只平移 +16 并被遮罩盖住。
// 一个共享 `progress`（0…1）驱动面板偏移、遮罩、视差和触发器图标变形。
//
//   ShSidebarProvider(isOpen: $open, progress: $p) {
//       ShSidebarInset { page }
//       ShSidebar { ShSidebarHeader {…}; ShSidebarContent {…}; ShSidebarFooter {…} }
//   }
//
// 拖动手势在 WP3（窗口级 UIPan）：它直接写 `progress`，松手时同时写 `isOpen`。
// Provider 在 `isOpen` 变化时用 `Motion` 把 `progress` 动画到 0 / 1（若已一致则无事发生）。

public struct ShSidebarContext {
    public var isOpen: Binding<Bool>
    public var progress: Binding<CGFloat>
    public static let width: CGFloat = 288
    public static let parallax: CGFloat = 16
}

private struct ShSidebarContextKey: EnvironmentKey { nonisolated(unsafe) static var defaultValue: ShSidebarContext? = nil }
extension EnvironmentValues { var shSidebar: ShSidebarContext? { get { self[ShSidebarContextKey.self] } set { self[ShSidebarContextKey.self] = newValue } } }

public struct ShSidebarProvider<Content: View>: View {
    @Binding var isOpen: Bool
    @Binding var progress: CGFloat
    let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduce
    public init(isOpen: Binding<Bool>, progress: Binding<CGFloat>, @ViewBuilder content: () -> Content) {
        self._isOpen = isOpen; self._progress = progress; self.content = content()
    }
    public var body: some View {
        ZStack(alignment: .leading) { content }
            .environment(\.shSidebar, ShSidebarContext(isOpen: $isOpen, progress: $progress))
            .onChange(of: isOpen) { _, open in
                let target: CGFloat = open ? 1 : 0
                guard abs(progress - target) > 0.001 else { return }
                if reduce { withAnimation(Motion.td.smoothOut(Motion.td.quick)) { progress = target } }
                else { withAnimation(Motion.td.smoothOut(open ? Motion.td.slow : Motion.td.medium)) { progress = target } }
                // 打开时把 VoiceOver 焦点交给面板；关闭后由触发器接回（规格 7.7）。
                UIAccessibility.post(notification: .screenChanged, argument: nil)
            }
    }
}

/// 页面容器：随进度平移 +16（视差，仅 transform），被遮罩盖住并接收「点遮罩关闭」。
public struct ShSidebarInset<Content: View>: View {
    @Environment(\.shSidebar) private var ctx
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accessibilityReduceTransparency) private var solid
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        let p = ctx?.progress.wrappedValue ?? 0
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.sh.background)
            .offset(x: reduce ? 0 : ShSidebarContext.parallax * p)
            .overlay {
                Color.black.opacity((solid || scheme == .dark ? 0.6 : 0.5) * p)          // 降低透明度：遮罩固定 60 %
                    .ignoresSafeArea()
                    .allowsHitTesting(p > 0.01)
                    .onTapGesture { ctx?.isOpen.wrappedValue = false }
                    .accessibilityHidden(true)
            }
    }
}

public struct ShSidebar<Content: View>: View {
    @Environment(\.shSidebar) private var ctx
    let side: ShSheetSide
    let content: Content
    public init(side: ShSheetSide = .left, @ViewBuilder content: () -> Content) { self.side = side; self.content = content() }
    public var body: some View {
        let p = ctx?.progress.wrappedValue ?? 0
        ShSheet(side: side, progress: p, width: ShSidebarContext.width, showsScrim: false) {
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background { Color.sh.sidebar.ignoresSafeArea() }
                .overlay(alignment: .trailing) { Rectangle().fill(Color.sh.sidebarBorder).frame(width: 1).ignoresSafeArea() }
        }
        .allowsHitTesting(p > 0.01)
        .accessibilityHidden(p < 0.01)
        .accessibilityAction(.escape) { ctx?.isOpen.wrappedValue = false }
        .background {                                                        // 外接键盘：Esc 关闭（Cmd+B 在触发器上）
            if p > 0.5 { Button("") { ctx?.isOpen.wrappedValue = false }.keyboardShortcut(.escape, modifiers: []).opacity(0).accessibilityHidden(true) }
        }
    }
}

public struct ShSidebarHeader<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { HStack(spacing: 8) { content }.padding(8) }
}

public struct ShSidebarContent<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { ScrollView { VStack(alignment: .leading, spacing: 0) { content }.padding(8) }.scrollIndicators(.hidden) }
}

public struct ShSidebarFooter<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { VStack(alignment: .leading, spacing: 8) { content }.padding(8) }
}

public struct ShSidebarGroup<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { VStack(alignment: .leading, spacing: 0) { content }.padding(.vertical, 4) }
}

public struct ShSidebarGroupLabel: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text).font(.sh(.xs, .medium)).foregroundStyle(Color.sh.mutedForeground)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).padding(.horizontal, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

public struct ShSidebarGroupContent<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { VStack(alignment: .leading, spacing: 0) { content } }
}

public struct ShSidebarMenu<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { VStack(alignment: .leading, spacing: 0) { content } }
}

/// 一行容器：`ShSidebarMenuButton` + 右侧 `ShSidebarMenuBadge`（徽标叠在行尾）。
public struct ShSidebarMenuItem<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { ZStack(alignment: .trailing) { content } }
}

/// 视觉高 32、文字 15、图标 16、半径 md；热区高 44；active = `sidebarAccent` + 字重 500。
public struct ShSidebarMenuButton: View {
    let icon: LucideIcon
    let title: String
    let isActive: Bool
    let action: () -> Void
    public init(icon: LucideIcon, title: String, isActive: Bool = false, action: @escaping () -> Void) {
        self.icon = icon; self.title = title; self.isActive = isActive; self.action = action
    }
    public var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Icon(icon, size: 16)
                Text(title).font(.custom(isActive ? "Geist-Medium" : "Geist-Regular", size: 15, relativeTo: .body))
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(SidebarRowStyle(isActive: isActive))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

/// 侧栏行：视觉高 32、半径 md；active 与按下都是 `sidebarAccent` 容器，图标 / 文字颜色不变（ICON-STD：pressed = 容器 accent）。
struct SidebarRowStyle: ButtonStyle {
    let isActive: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isActive ? Color.sh.sidebarForeground : Color.sh.mutedForeground)
            .padding(.horizontal, 8)
            .frame(minHeight: 32)
            .background((isActive || configuration.isPressed) ? Color.sh.sidebarAccent : .clear, in: RoundedRectangle(cornerRadius: ShRadius.md, style: .continuous))
            .padding(.vertical, 6)                        // 视觉 32，热区 44
            .contentShape(.rect)
    }
}

/// 数量徽标（h 20、min-w 20、半径 md、12 pt、等宽数字）；0 时隐藏。
public struct ShSidebarMenuBadge: View {
    let count: Int
    public init(_ count: Int) { self.count = count }
    public var body: some View {
        if count > 0 {
            Text("\(count)").font(.sh(.xs, .medium)).monospacedDigit()
                .contentTransition(.numericText(value: Double(count)))
                .foregroundStyle(Color.sh.sidebarForeground)
                .padding(.horizontal, 6).frame(minWidth: 20, minHeight: 20)
                .padding(.trailing, 8)
                .motion(Motion.td.smoothOut(0.455), value: count)
        }
    }
}

public struct ShSidebarSeparator: View {
    public init() {}
    public var body: some View { Rectangle().fill(Color.sh.sidebarBorder).frame(height: 1).padding(.horizontal, 8).padding(.vertical, 4) }
}

/// 菜单触发器：`ShButton(ghost, iconSm)` 外观 + `panel-left → panel-left-close` 随进度变形。`showsDot`：右上角 `ShDot`（等待 / 未读）。
public struct ShSidebarTrigger: View {
    @Environment(\.shSidebar) private var ctx
    let label: String
    let closeLabel: String
    let showsDot: Bool
    let dotLabel: String
    public init(label: String = "Menu", closeLabel: String = "Close menu", showsDot: Bool = false, dotLabel: String = "") {
        self.label = label; self.closeLabel = closeLabel; self.showsDot = showsDot; self.dotLabel = dotLabel
    }
    public var body: some View {
        let open = ctx?.isOpen.wrappedValue ?? false
        let p = Double(ctx?.progress.wrappedValue ?? 0)
        ShButton(variant: .ghost, size: .iconSm, action: {
            Haptics.select()
            ctx?.isOpen.wrappedValue.toggle()
        }) {
            MorphIconFrame(from: .panelLeft, to: .panelLeftClose, progress: p, size: 20)
        }
        .overlay(alignment: .topTrailing) {
            if showsDot { ShDot(size: 8).padding(.top, 8).padding(.trailing, 6).accessibilityLabel(dotLabel).allowsHitTesting(false) }
        }
        .accessibilityLabel(open ? closeLabel : label)
        .keyboardShortcut("b", modifiers: .command)
    }
}
