import CoreGraphics
import Foundation
import HiCore
import Observation

/// UX v4 菜单状态（WP0 创建；**WP3 拥有**，之后自由增加存储属性）。`NoteSession.menu` 持有它。
/// `ShSidebarProvider(isOpen: $menu.isOpen, progress: $menu.progress)` 绑定它；拖动手势写 `progress`，松手同时写 `isOpen`。
@MainActor @Observable
final class MenuState {
    init() {}

    var destination: MenuDestination = .home
    var isOpen = false
    /// 0 = 关，1 = 开；手势 1:1 驱动面板、遮罩、视差、触发器变形。
    var progress: CGFloat = 0

    func open() { isOpen = true }
    func close() { isOpen = false }
    func toggle() { isOpen.toggle() }
    /// 切到某页并收起菜单。
    func go(_ d: MenuDestination) { destination = d; isOpen = false }
}
