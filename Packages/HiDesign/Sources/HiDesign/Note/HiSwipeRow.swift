import SwiftUI

public struct HiSwipeAction: Identifiable {
    public var id: String
    public var title: String
    public var icon: LucideIcon
    public var perform: () -> Void
    public init(id: String, title: String, icon: LucideIcon, perform: @escaping () -> Void) {
        self.id = id; self.title = title; self.icon = icon; self.perform = perform
    }
}

/// 自写滑动行（§3.5）：`DragGesture`，**水平主导且位移 >16pt 才捕获**，不与竖滚冲突（`simultaneousGesture`）。
/// 右滑 → `leading`（软删除），左滑 → `trailing`（钉住）；越过 80pt 松手触发该侧首个动作，否则弹回。
/// 每个动作同时暴露为 VoiceOver 自定义动作；宿主另应提供等价长按菜单。
public struct HiSwipeRow<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let leading: [HiSwipeAction]
    let trailing: [HiSwipeAction]
    let content: Content
    @State private var dx: CGFloat = 0
    @State private var axis: Axis?          // nil = 未判定；.horizontal = 已捕获；.vertical = 放行给滚动
    @State private var armed = false

    private static var commit: CGFloat { 80 }

    public init(leading: [HiSwipeAction], trailing: [HiSwipeAction], @ViewBuilder content: () -> Content) {
        self.leading = leading; self.trailing = trailing; self.content = content()
    }

    public var body: some View {
        ZStack {
            if dx != 0 { revealed }
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { if dx != 0 { Color.sh.background } }
                .offset(x: dx)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(drag)
        // 行内容是「容器」元素（含可点的 chip），容器本身不会被 VoiceOver 聚焦。
        // 动作经环境下发，由行内**可聚焦的主元素**用 `.hiSwipeActions()` 挂上。
        .environment(\.hiSwipeActions, leading + trailing)
    }

    private var side: [HiSwipeAction] { dx > 0 ? leading : trailing }

    private var revealed: some View {
        let a = side.first
        return HStack(spacing: 6) {
            if dx < 0 { Spacer(minLength: 0) }
            if let a {
                Icon(a.icon, size: 14)
                Text(a.title).hi(.stamp)
            }
            if dx > 0 { Spacer(minLength: 0) }
        }
        .foregroundStyle(armed ? Color.sh.foreground : Color.sh.mutedForeground)
        .padding(.horizontal, HiNote.gutter)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.sh.muted)
        .opacity(min(1, abs(dx) / 40))
        .accessibilityHidden(true)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { v in
                if axis == nil {
                    // 首次越过 16pt 时判定方向：水平主导才捕获。
                    axis = abs(v.translation.width) > abs(v.translation.height) * 1.2 ? .horizontal : .vertical
                }
                guard axis == .horizontal else { return }
                let raw = v.translation.width
                guard !(raw > 0 ? leading : trailing).isEmpty else { dx = 0; return }
                // 越过 commit 后橡皮筋。
                let cap: CGFloat = 140
                let mag = abs(raw)
                let eased = mag <= Self.commit ? mag : Self.commit + (mag - Self.commit) * 0.35
                dx = (raw < 0 ? -1 : 1) * min(cap, eased)
                let nowArmed = abs(dx) >= Self.commit
                if nowArmed != armed { armed = nowArmed; if nowArmed { HiHaptics.selection() } }
            }
            .onEnded { _ in
                let fire = axis == .horizontal && armed ? side.first : nil
                axis = nil
                armed = false
                withAnimation(reduce ? .linear(duration: 0.1) : Motion.smooth) { dx = 0 }
                if let fire { HiHaptics.impactLight(); fire.perform() }
            }
    }
}

// MARK: - VoiceOver 动作

private struct HiSwipeActionsKey: EnvironmentKey { static var defaultValue: [HiSwipeAction] { [] } }

extension EnvironmentValues {
    var hiSwipeActions: [HiSwipeAction] {
        get { self[HiSwipeActionsKey.self] }
        set { self[HiSwipeActionsKey.self] = newValue }
    }
}

private struct HiSwipeActionsModifier: ViewModifier {
    @Environment(\.hiSwipeActions) private var actions
    func body(content: Content) -> some View {
        content.accessibilityActions {
            ForEach(actions) { a in Button(a.title) { a.perform() } }
        }
    }
}

public extension View {
    /// 把外层 `HiSwipeRow` 的滑动动作作为 VoiceOver 自定义动作挂在这个**可聚焦元素**上（行的主文本 / 条的标签栏）。
    func hiSwipeActions() -> some View { modifier(HiSwipeActionsModifier()) }
}
