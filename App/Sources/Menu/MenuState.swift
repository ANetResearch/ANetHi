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
    /// The files a task changed (ia-spec 3.3, *Changed {n} files*): the task's local id. Lane ia-h2 provides its content.
    case changes(String)

    var detents: ShDrawerDetents {
        switch self {
        case .search, .question, .transcript, .session: .large   // a question is a form with a text field: room for the keyboard; a conversation and a session's turns read tall
        case .calendar: .medium
        case .pair: .mediumLarge
        case .task, .agent, .licences, .peek, .node, .bg: .mediumLarge
        case .hub: .medium
        case .changes: .mediumLarge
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

    // MARK: Tabs and push paths (ia-spec 3.1)
    //
    // Lane ia-h0 adds the state and its operations; lane ia-h1 renders them (`ShTabBar`, one `ShStack` per tab). Until then nothing
    // reads them on screen: the sidebar pages and the drawers above still show.

    /// The selected tab.
    var tab: HiTab = .home
    /// One push path per tab, root first.
    var homePath: [Route] = []
    var memoryPath: [Route] = []
    var anetPath: [Route] = []
    /// The segment the Memory tab shows.
    var memorySegment: DestinationAlias.MemorySegment = .notes

    /// The push path of a tab.
    func path(for t: HiTab) -> [Route] {
        switch t {
        case .home: return homePath
        case .memory: return memoryPath
        case .anet: return anetPath
        }
    }

    func setPath(_ p: [Route], for t: HiTab) {
        switch t {
        case .home: homePath = p
        case .memory: memoryPath = p
        case .anet: anetPath = p
        }
    }

    /// The push path of the selected tab.
    var path: [Route] {
        get { path(for: tab) }
        set { setPath(newValue, for: tab) }
    }

    /// Selects a tab. Selecting the tab that is already selected returns it to its root.
    func selectTab(_ t: HiTab) {
        if t == tab { popToRoot() } else { tab = t }
    }

    /// Pushes a screen on the selected tab. A screen already on top is not pushed twice.
    func push(_ r: Route) {
        var p = path
        if p.last == r { return }
        p.append(r)
        path = p
    }

    /// Returns to the previous screen of the selected tab.
    func back() {
        var p = path
        guard !p.isEmpty else { return }
        p.removeLast()
        path = p
    }

    /// Returns the selected tab to its root.
    func popToRoot() {
        if !path.isEmpty { path = [] }
    }

    /// Applies an alias of 3.1 (`DestinationAlias.target(for:)`) to the tab state: selects the tab at its root, the Memory segment,
    /// and pushes the screen. Lane ia-h1 calls it from `open(_:reduceMotion:)`.
    func apply(_ target: DestinationAlias.Target) {
        if let t = target.tab {
            tab = HiTab(t)
            popToRoot()
        }
        if let s = target.segment { memorySegment = s }
        guard let p = target.push else { return }
        let r = Route(p)
        // On the current tab, a screen already in the path is returned to rather than pushed again (Settings under one of its pages).
        if target.tab == nil, let i = path.firstIndex(of: r) {
            path = Array(path.prefix(through: i))
        } else {
            push(r)
        }
    }

    // MARK: Open functions (ia-spec 3.1)
    //
    // Every place that opens a task, a request, a computer, This phone, Search or the licences goes through these. In lane ia-h0
    // they present today's pages and drawers, so nothing changes on screen; lane ia-h1 changes only their bodies to push routes.
    // `inPlace`: replace the drawer that shows at once (a drawer that leads to another drawer), as those call sites did; otherwise
    // `present(_:)`, which first closes a drawer that shows.

    /// Opens a destination of the old menu, read as an alias (3.1). `anet` shows the Agents page until the ANet tab ships.
    func open(_ d: MenuDestination, reduceMotion: Bool = false) {
        select(Self.shownPage(d), reduceMotion: reduceMotion)
    }

    /// Opens a destination at once, without waiting for the menu to close (toast actions, a drawer that hands over to a page, routes
    /// consumed by the root). The same alias as `open(_:reduceMotion:)`; lane ia-h1 gives both the same body.
    func openNow(_ d: MenuDestination) {
        go(Self.shownPage(d))
    }

    /// The page of the current page host that shows a destination: `anet` shows the Agents page until the ANet tab ships.
    static func shownPage(_ d: MenuDestination) -> MenuDestination {
        d == .anet ? .agents : d
    }

    /// Opens a route. Until the tab navigation ships, each route opens today's page or drawer.
    func open(route r: Route) {
        switch r {
        case .task(let id): openTask(id)
        case .fullConversation(let ref): openFullConversation(ref)
        case .requests: open(.approvals)
        case .allTasks: open(.tasks)
        case .computer(let id): openComputer(id)
        case .thisPhone: openThisPhone()
        case .newTask: open(.home)
        case .settings, .settingsPage: open(.settings)
        case .search(let q): openSearch(q)
        case .licences: openLicences()
        }
    }

    /// Opens a task by its local id: an Inbox session (`inbs_…`) or any other task (vault task, Inbox task `inbt_…`, run of Hi `loc_…`).
    func openTask(_ id: String, inPlace: Bool = false) {
        showDrawer(InboxRefs.isInbox(session: id) ? .session(id) : .task(id), inPlace: inPlace)
    }

    /// Opens the Full conversation of an Inbox session.
    func openFullConversation(_ ref: String, inPlace: Bool = false) {
        showDrawer(.transcript(ref), inPlace: inPlace)
    }

    /// Opens a request: a question of an Inbox opens its form; an approval opens the approvals page. `isQuestion`: what the caller
    /// knows of the request; `nil` reads it from the id (`inbq_…`).
    func openRequest(_ id: String, isQuestion: Bool? = nil) {
        if isQuestion ?? InboxRefs.isQuestion(id) {
            drawer = .question(id)
        } else {
            drawer = nil
            openNow(.approvals)
        }
    }

    /// Opens a computer: today the drawer of the hub agent with this name.
    func openComputer(_ id: String, inPlace: Bool = false) {
        showDrawer(.agent(id), inPlace: inPlace)
    }

    /// Opens This phone, at one of its parts.
    func openThisPhone(_ part: ThisPhonePart = .overview, inPlace: Bool = false) {
        switch part {
        case .overview: showDrawer(.node, inPlace: inPlace)
        case .hub: showDrawer(.hub, inPlace: inPlace)
        case .background: showDrawer(.bg, inPlace: inPlace)
        }
    }

    /// Opens Search, with an initial query.
    func openSearch(_ query: String = "", inPlace: Bool = false) {
        showDrawer(.search(query), inPlace: inPlace)
    }

    /// Opens the licences.
    func openLicences(inPlace: Bool = false) {
        showDrawer(.licences, inPlace: inPlace)
    }

    private func showDrawer(_ d: MenuDrawer, inPlace: Bool) {
        if inPlace { drawer = d } else { present(d) }
    }
}
