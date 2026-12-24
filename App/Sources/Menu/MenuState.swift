import Foundation
import HiCore
import HiDesign
import Observation
import SwiftUI

/// The drawers that remain (ia-spec 3.1): at most one at a time, presented by `V4Root`. Every other detail is a pushed screen (`Route`).
enum MenuDrawer: Equatable {
    case calendar
    case pair
    /// Memory 行 / 搜索结果的 Peek（内容是 WP2 的 `EntryPeekDrawer`）。
    case peek(String)
    /// A question of an ANet Inbox (phase 4.1): the request's local id `inbq_…`.
    case question(String)
    /// The files a task changed (ia-spec 3.3, *Changed {n} files*): the task's local id (`ChangesDrawer`).
    case changes(String)

    var detents: ShDrawerDetents {
        switch self {
        case .question: .large      // a question is a form with a text field: room for the keyboard
        case .calendar: .medium
        case .pair, .peek, .changes: .mediumLarge
        }
    }
}

/// Navigation state of ANet Hi (ia-spec 3.1): the selected tab, one push path per tab, the Memory segment and the one drawer.
/// `NoteSession.menu` holds it; `V4Root` renders it (`ShTabBar`, one `ShStack` per tab).
@MainActor @Observable
final class MenuState {
    init() {}

    /// 当前底部抽屉。
    var drawer: MenuDrawer?
    /// Memory 页要展开并滚到的日子（`.memory(day:)` 路由 / 日历 / 搜索结果）。
    var memoryDay: Date?
    /// 已经弹过 `Approval waiting` Toast 的审批（每条一次）。
    var toastedApprovals: Set<String> = []
    /// 进行中的任务数（排队 + 运行中 + 草稿）。
    var activeTasks = 0
    /// 「按住批准」被按住时置位（`HiHoldToConfirm`）。
    var holdingApprove = false
    /// The part of This phone to scroll to once its screen shows (`openThisPhone(_:)`); the screen clears it.
    var thisPhoneAnchor: ThisPhonePart?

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

    /// Closes a pushed screen on whichever tab holds it: the screen and every screen above it leave that tab's path, and the other
    /// paths stay as they are. For work that ends after the owner may have switched tabs (removing a computer, cancelling a task).
    func close(_ r: Route) {
        for t in HiTab.allCases {
            let p = path(for: t)
            if let i = p.lastIndex(of: r) { setPath(Array(p.prefix(upTo: i)), for: t) }
        }
    }

    /// Applies an alias of 3.1 (`DestinationAlias.target(for:)`) to the tab state: selects the tab at its root, the Memory segment,
    /// and pushes the screen. A Search screen on top of the tab being left is closed: it hands over to the place it opens.
    func apply(_ target: DestinationAlias.Target) {
        if let t = target.tab {
            if case .search? = path.last { back() }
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

    /// The page of the old menu that shows now, read from the tab state (toasts, routes and debug scenes ask for it). Setting it
    /// opens that page at once, through the same alias as `open(_:)`.
    var destination: MenuDestination {
        get { Self.page(tab: tab, top: path.last, segment: memorySegment) }
        set { apply(DestinationAlias.target(for: newValue)) }
    }

    /// Pure: which old page a tab state shows. A pushed task, conversation or new task reads as Tasks; a pushed Search as Memory.
    nonisolated static func page(tab: HiTab, top: Route?, segment: DestinationAlias.MemorySegment) -> MenuDestination {
        switch top {
        case .settings?, .settingsPage?, .licences?: return .settings
        case .requests?: return .approvals
        case .allTasks?, .task?, .fullConversation?, .newTask?: return .tasks
        case .computer?, .thisPhone?: return .anet
        case .search?: return .memory
        case nil:
            switch tab {
            case .home: return .home
            case .anet: return .anet
            case .memory:
                switch segment {
                case .notes: return .memory
                case .moments: return .moments
                case .insights: return .insights
                }
            }
        }
    }

    // MARK: Open functions (ia-spec 3.1)
    //
    // Every place that opens a task, a request, a computer, This phone, Search or the licences goes through these. Each closes the
    // drawer that shows and pushes its screen on the selected tab. `inPlace` is kept for the existing callers; a pushed screen does
    // not wait for a drawer, so it no longer changes anything.

    /// Opens a destination of the old menu, read as an alias (3.1).
    func open(_ d: MenuDestination, reduceMotion: Bool = false) {
        apply(DestinationAlias.target(for: d))
    }

    /// Opens a destination at once (toast actions, a drawer that hands over to a page, routes consumed by the root). The same as
    /// `open(_:reduceMotion:)`: tabs switch without waiting for a menu.
    func openNow(_ d: MenuDestination) {
        apply(DestinationAlias.target(for: d))
    }

    /// Opens a route.
    func open(route r: Route) {
        switch r {
        case .task(let id): openTask(id)
        case .fullConversation(let ref): openFullConversation(ref)
        case .requests: openNow(.approvals)
        case .allTasks: openNow(.tasks)
        case .computer(let id): openComputer(id)
        case .thisPhone: openThisPhone()
        case .settings: openNow(.settings)
        case .search(let q): openSearch(q)
        case .licences: openLicences()
        case .newTask, .settingsPage: drawer = nil; push(r)
        }
    }

    /// Opens a task by its local id: an Inbox session (`inbs_…`), a vault task, an Inbox task `inbt_…` or a run of Hi `loc_…`.
    func openTask(_ id: String, inPlace: Bool = false) {
        show(.task(id))
    }

    /// Opens the Full conversation of an Inbox session.
    func openFullConversation(_ ref: String, inPlace: Bool = false) {
        show(.fullConversation(ref))
    }

    /// Opens a request (ia-spec 3.9): a question of an Inbox opens its form; a request whose task the phone knows at once opens that
    /// task on Home, with the request at the end of its conversation; any other approval opens All requests on Home. `isQuestion`:
    /// what the caller knows of the request; `nil` reads it from the id (`inbq_…`).
    func openRequest(_ id: String, isQuestion: Bool? = nil, task known: String? = nil) {
        if isQuestion ?? InboxRefs.isQuestion(id) {
            drawer = .question(id)
        } else if let task = known ?? Self.task(ofRequest: id) {
            drawer = nil
            openNow(.home)
            push(.task(task))
        } else {
            drawer = nil
            openNow(.approvals)
        }
    }

    /// The task of a request when the phone knows it without reading the vault: a question of a run of Hi (`loc_…`, the run itself),
    /// or an approval of an Inbox whose task is listed: its session when the task is a turn, and the parent when it is a subtask, as
    /// the request cards list it (rule M6). Nil for a vault approval.
    static func task(ofRequest id: String) -> String? {
        if id.hasPrefix("loc_") { return id }
        guard InboxRefs.isInbox(request: id), let c = InboxWiring.center, let ref = c.request(id)?.taskRef else { return nil }
        if let s = c.session(forTask: ref) { return s.parentRef ?? s.id }
        if let m = c.taskMeta(ref), m.isSubtask, let parent = m.parent { return parent }
        return ref
    }

    /// Pure: whether a request is in view, because the screen on top is its task (or that task's Full conversation), whose end lists
    /// the request (ia-spec 3.3). `task`: the request's task as the phone lists it; `top`: the route on top, a start already resolved to
    /// the task it became.
    nonisolated static func requestInView(task: String?, top: Route?) -> Bool {
        guard let task, !task.isEmpty else { return false }
        switch top {
        case .task(let id)?: return id == task
        case .fullConversation(let ref)?: return ref == task
        default: return false
        }
    }

    /// Opens a computer screen: the id of its row on the ANet tab (`ComputerRow.id`: the agent id, or `<source>:<id>`).
    func openComputer(_ id: String, inPlace: Bool = false) {
        show(.computer(id))
    }

    /// Opens This phone, at one of its parts.
    func openThisPhone(_ part: ThisPhonePart = .overview, inPlace: Bool = false) {
        thisPhoneAnchor = part == .overview ? nil : part
        show(.thisPhone)
    }

    /// Opens Search, with an initial query.
    func openSearch(_ query: String = "", inPlace: Bool = false) {
        show(.search(query))
    }

    /// Opens the licences.
    func openLicences(inPlace: Bool = false) {
        show(.licences)
    }

    private func show(_ r: Route) {
        drawer = nil
        push(r)
    }
}
