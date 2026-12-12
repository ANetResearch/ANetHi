import CoreGraphics
import Foundation
import HiCore
import HiDesign
import Observation
import SwiftUI

/// 底部抽屉（规格 7.4：详情一律是 Drawer，没有 push 页）。同一时刻最多一个，由 `V4Root` 统一呈现。
enum MenuDrawer: Equatable {
    case calendar
    case search(String)
    case pair
    /// Harness surfaces (spec 5.1, 5.2): the node, its hub address, the Background explanation.
    case node
    case hub
    case bg
    case task(String)
    case agent(String)
    case licences
    /// Memory 行 / 搜索结果的 Peek（内容是 WP2 的 `EntryPeekDrawer`）。
    case peek(String)
    /// A question of an ANet Inbox (phase 4.1): the request's local id `inbq_…`.
    case question(String)
    /// A Claude Code session of an ANet Inbox (contract 1.2): its turns (`inbs_…`), and its conversation (the compact transcript).
    case session(String)
    case transcript(String)

    var detents: ShDrawerDetents {
        switch self {
        case .search, .question, .transcript, .session: .large   // a question is a form with a text field: room for the keyboard; a conversation and a session's turns read tall
        case .calendar: .medium
        case .pair: .mediumLarge
        case .task, .agent, .licences, .peek, .node, .bg: .mediumLarge
        case .hub: .medium
        }
    }
}

/// UX v4 菜单状态（WP0 创建；**WP3 拥有**，之后自由增加存储属性）。`NoteSession.menu` 持有它。
/// `ShSidebarProvider(isOpen: $menu.isOpen, progress: $menu.progress)` 绑定它；拖动手势写 `progress`，松手同时写 `isOpen`。
@MainActor @Observable
final class MenuState {
    init() {}

    var destination: MenuDestination = .home
    var isOpen = false
    /// 0 = 关，1 = 开；手势 1:1 驱动面板、遮罩、视差、触发器变形（橡皮筋区间略超出 0…1）。
    var progress: CGFloat = 0

    // MARK: WP3 扩展

    /// 当前底部抽屉。
    var drawer: MenuDrawer?
    /// 上一次页面切换的方向（`MenuPanTargets.pageDirection`）：+1 新页从右进。
    private(set) var pageDirection = 1
    /// Memory 页要展开并滚到的日子（`.memory(day:)` 路由 / 日历 / 搜索结果）。
    var memoryDay: Date?
    /// 本次启动是否已跑过菜单项的 Texts reveal（每次启动只跑一次，规格 7.5）。
    var revealed = false
    /// 已经弹过 `Approval waiting` Toast 的审批（每条一次）。
    var toastedApprovals: Set<String> = []
    /// 菜单徽标：进行中的任务数（排队 + 运行中 + 草稿）。
    var activeTasks = 0
    /// 「按住批准」被按住时由 Home 置位（`HiHoldToConfirm`）；菜单拖动因此不开始（规格 7.3）。
    var holdingApprove = false

    func open() { isOpen = true }
    func close() { isOpen = false }
    func toggle() { isOpen.toggle() }

    /// 切到某页并收起菜单（页面切换动画 Page side-by-side 08，由 `PageHost` 的 transition 呈现）。
    func go(_ d: MenuDestination) {
        let dir = MenuPanTargets.pageDirection(from: destination, to: d)
        if dir != 0 { pageDirection = dir }
        Motion.animate(Motion.td.smoothOut(Motion.td.fast)) { destination = d }
        isOpen = false
    }

    /// 菜单项点按：面板先收（350 ms），页面切换在收起 150 ms 后开始（规格 7.4）。
    func select(_ d: MenuDestination, reduceMotion: Bool = false) {
        guard d != destination else { isOpen = false; return }
        isOpen = false
        if reduceMotion { go(d); return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            go(d)
        }
    }

    /// 打开某个抽屉。已有抽屉在场时先收，等动画结束再开（避免 sheet 叠 sheet）。
    func present(_ d: MenuDrawer) {
        if drawer == nil { drawer = d; return }
        drawer = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            drawer = d
        }
    }

    /// 关掉当前抽屉，稍后做点事（抽屉关闭动画 ~350 ms）。
    func dismissDrawer(then work: (@MainActor () -> Void)? = nil) {
        drawer = nil
        guard let work else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            work()
        }
    }
}
