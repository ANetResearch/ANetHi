import Observation
import SwiftUI

/// 当前有没有 Drawer / AlertDialog / DropdownMenu / HoverCard 在呈现（规格 7.3：菜单拖动在这些存在时不开始）。
/// 各 `Sh*` 叠层在出现 / 消失时 `enter()` / `leave()`；WP3 的窗口级拖动识别器读 `isAnyPresented`。
@MainActor @Observable
public final class ShOverlayRegistry {
    public static let shared = ShOverlayRegistry()
    public private(set) var count = 0
    public var isAnyPresented: Bool { count > 0 }
    public func enter() { count += 1 }
    public func leave() { count = max(0, count - 1) }
}

/// 窗口坐标系下的「菜单拖动排除区」（规格 7.3：横向滚动、`ShCalendar` 月滑动等）。
/// WP3 的识别器在 `gestureRecognizerShouldBegin` 里调用 `MenuPanExclusions.shared.contains(point)`；x ≤ 28 的边缘不受排除。
@MainActor
public final class MenuPanExclusions {
    public static let shared = MenuPanExclusions()
    private var frames: [UUID: CGRect] = [:]
    public func set(_ id: UUID, _ r: CGRect?) { frames[id] = r }
    public func contains(_ p: CGPoint) -> Bool { frames.values.contains { $0.contains(p) } }
}

public extension View {
    /// 标记这块区域不参与「菜单右滑」（除非触点 x ≤ 28）。
    func menuPanExclusion() -> some View { modifier(MenuPanExclusionModifier()) }
    /// 叠层出现时登记到 `ShOverlayRegistry`。
    func registersOverlay(_ present: Bool = true) -> some View { modifier(OverlayRegistration(present: present)) }
}

private struct MenuPanExclusionModifier: ViewModifier {
    @State private var id = UUID()
    func body(content: Content) -> some View {
        content.background {
            GeometryReader { g in
                Color.clear
                    .onAppear { MenuPanExclusions.shared.set(id, g.frame(in: .global)) }
                    .onChange(of: g.frame(in: .global)) { _, f in MenuPanExclusions.shared.set(id, f) }
                    .onDisappear { MenuPanExclusions.shared.set(id, nil) }
            }
        }
    }
}

private struct OverlayRegistration: ViewModifier {
    let present: Bool
    @State private var entered = false
    func body(content: Content) -> some View {
        content
            .onAppear { if present, !entered { entered = true; ShOverlayRegistry.shared.enter() } }
            .onDisappear { if entered { entered = false; ShOverlayRegistry.shared.leave() } }
    }
}
