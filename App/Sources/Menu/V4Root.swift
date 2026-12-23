import HiCore
import HiDesign
import SwiftUI
import UIKit

/// UX v4 根（**WP3 拥有**；`init(model:session:)` 签名冻结）。
/// 义务（与 v3 `HiRootView` 同）：`.hiLanguage()`、`.v3DebugHooks(session:)`、`scenePhase` 转发、`session.start()`、
/// 消费自己负责的 `session.route`（`.openMenu .closeMenu .go .calendar .search .pairing .memory(day:)`，只清自己处理的）、
/// 录音 / 批准按住期间锁菜单手势、`-HiMenu` / `-HiPage` / `-HiDrawer` / `-HiPause menu-open` 调试参数。
///
/// 结构：`ShSidebarProvider` { `ShSidebarInset`(`PageHost`) + `ShSidebar`(`MenuSidebar`) }；窗口级 UIKit 拖动（`MenuPanInstaller`）；
/// 一个统一的底部 Drawer（Calendar / Search / Pair / Task / Agent / Licences / Peek）；Toast 宿主。**没有 `NavigationStack`。**
struct V4Root: View {
    let model: AppModel
    @State private var session: NoteSession
    /// 抽屉关闭动画期间还要继续画内容，所以记住最后一个。
    @State private var shownDrawer: MenuDrawer?
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduce

    init(model: AppModel, session: NoteSession? = nil) {
        self.model = model
        _session = State(initialValue: session ?? NoteSession(model: model))
    }

    var body: some View {
        @Bindable var menu = session.menu
        let _ = LanguageModel.shared.current
        ShSidebarProvider(isOpen: $menu.isOpen, progress: $menu.progress) {
            ShSidebarInset {
                PageHost(session: session, destination: menu.destination)
                    .accessibilityAction(named: Text(V4.menu("menu.open"))) { session.menu.open() }
            }
            // 关着时不挂面板：WP0 的 `ShSheet` 黑色底板不随 offset 移动，会在左侧留一块黑；同时省掉一棵视图树。
            if menu.progress > 0.001 || menu.isOpen {
                ShSidebar {
                    MenuSidebar(session: session)
                        .accessibilityAction(.escape) { session.menu.close() }
                }
            }
        }
        .background(Color.sh.background)
        .background(MenuPanInstaller(session: session, locked: session.isPagerLocked))
        .background { drawerHost }
        .shToaster(model.toaster)
        .hiLanguage()
        .shAlertDialog(
            isPresented: Binding(get: { DelegationCoordinator.shared.offer != nil && phase == .active }, set: { if !$0 { DelegationCoordinator.shared.decline() } }),
            title: V4.pages("delegate.ask.title"),
            description: DelegationCoordinator.shared.offer?.computer.map { V4.pages("delegate.ask.body", $0) } ?? V4.pages("delegate.ask.body.generic"),
            cancel: V4.pages("delegate.ask.no"),
            action: ShAlertAction(V4.pages("delegate.ask.yes")) { Task { await DelegationCoordinator.shared.accept() } })
        .onChange(of: phase) { _, p in session.sceneChanged(p) }
        .onChange(of: session.route) { _, r in consume(r) }
        .onChange(of: model.pendingShellRoute, initial: true) { _, r in
            if let r { model.pendingShellRoute = nil; session.navigate(r) }
        }
        .onChange(of: menu.isOpen) { _, open in menuToggled(open) }
        .onChange(of: menu.drawer) { _, d in if let d { shownDrawer = d } }
        .onChange(of: session.pendingApprovalsSorted.map(\.id), initial: true) { _, ids in toastApprovals(ids) }
        .onChange(of: menu.destination) { _, _ in toastApprovals(session.pendingApprovalsSorted.map(\.id)) }
        .onReceive(NotificationCenter.default.publisher(for: HiRoutes.openArchiveNotification)) { _ in session.menu.open(.settings, reduceMotion: reduce) }
        .onReceive(NotificationCenter.default.publisher(for: IntentEngine.stateDidChange)) { _ in Task { @MainActor in session.intentEngineChanged() } }
        .onKeyPress(.escape) { if session.menu.isOpen { session.menu.close(); return .handled }; return .ignored }
        .task(id: refreshKey) { await refreshCounts() }
        .task {
            SettingsLedger.shared.model = model
            await session.start()
            #if DEBUG
            applyLaunchState()
            #endif
        }
        .v3DebugHooks(session: session)
    }

    // MARK: 抽屉宿主（所有 Drawer 经这里；同一时刻最多一个）

    private var drawerHost: some View {
        ShDrawer(
            isPresented: Binding(get: { session.menu.drawer != nil }, set: { if !$0 { session.menu.drawer = nil } }),
            detents: (shownDrawer ?? .calendar).detents
        ) {
            drawerContent(shownDrawer)
                .hiLanguage()
        }
    }

    @ViewBuilder private func drawerContent(_ d: MenuDrawer?) -> some View {
        switch d {
        case .calendar: CalendarDrawer(session: session)
        case .search(let q): SearchDrawer(session: session, initialQuery: q)
        case .pair: PairDrawer(session: session)
        case .node: NodeDrawer(session: session)
        case .hub: HubDrawer(session: session)
        case .bg: BackgroundDrawer(session: session)
        case .task(let id):
            if id.hasPrefix("loc_") { LocalRunDrawer(session: session, runID: id) }
            else if InboxRefs.isInbox(task: id) { InboxTaskDrawer(session: session, taskID: id) }
            else { TaskDrawer(session: session, taskID: id) }
        case .question(let id): InboxQuestionDrawer(session: session, requestID: id)
        case .session(let ref): InboxSessionDrawer(session: session, ref: ref)
        case .transcript(let ref): InboxTranscriptDrawer(session: session, ref: ref)
        case .agent(let name): AgentDrawer(session: session, name: name)
        case .licences: LicencesDrawer()
        case .changes: EmptyView()      // lane ia-h2 provides the changed files of a task (`ChangesDrawer`)
        case .peek(let id):
            // Scrolls like the Home drawer host does: a document can be read inline (doc ux-v4/34).
            ScrollView { EntryPeekDrawer(session: session, entryID: id).frame(maxWidth: .infinity, alignment: .leading) }.scrollIndicators(.hidden)
        case nil: EmptyView()
        }
    }

    // MARK: 路由（只清自己处理的）

    private func consume(_ r: ShellRoute?) {
        guard let r else { return }
        switch r {
        case .openMenu: session.menu.open(); session.routeHandled()
        case .closeMenu: session.menu.close(); session.routeHandled()
        case .go(let d): session.menu.open(d, reduceMotion: reduce); session.routeHandled()
        case .calendar:
            if session.menu.destination != .memory { session.menu.openNow(.memory) }
            session.menu.present(.calendar); session.routeHandled()
        case .search(let q): session.menu.openSearch(q ?? ""); session.routeHandled()
        case .pairing: session.menu.present(.pair); session.routeHandled()
        // Links and notification taps (ia-spec 3.9, lane ia-h3).
        case .open(let route): session.menu.open(route: route); session.routeHandled()
        case .request(let id): session.menu.openRequest(id); session.routeHandled()
        case .memory(let day):
            session.menu.openNow(.memory); session.menu.memoryDay = day; session.routeHandled()
        case .ask, .peek, .note:      // 不在首页时先回首页；路由留给 HomeStage 出现时消费
            if session.menu.destination != .home { session.menu.openNow(.home) }
        default: break      // `.peek .ask .note` 属于 HomeStage（WP2）
        }
    }

    // MARK: 菜单开合：触感、焦点、键盘

    private func menuToggled(_ open: Bool) {
        if open {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            if !UIAccessibility.isReduceMotionEnabled { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
            UIAccessibility.post(notification: .screenChanged, argument: nil)
            Task { await refreshCounts() }
        } else {
            UIAccessibility.post(notification: .layoutChanged, argument: nil)
        }
    }

    // MARK: 徽标计数

    private var refreshKey: String { "\(session.entries.count)-\(session.hub?.revision ?? 0)" }

    private func refreshCounts() async {
        let vault = session.store.vault
        let n = await Task.detached { ((try? vault.tasks(states: [.draft, .queued, .sent, .running])) ?? []).filter { !$0.isHarnessInternal }.count }.value
        if session.menu.activeTasks != n { session.menu.activeTasks = n }
    }

    // MARK: 审批永不漏（规格 8.2 (4)）：不在首页时，每条新审批一次 `Approval waiting · Review`

    private func toastApprovals(_ ids: [String]) {
        let menu = session.menu
        guard menu.destination != .home, menu.destination != .approvals else { return }
        let fresh = ids.filter { !menu.toastedApprovals.contains($0) }
        guard !fresh.isEmpty else { return }
        menu.toastedApprovals.formUnion(fresh)
        model.toaster.show(V4.menu("approval.waiting"), action: (V4.menu("approval.review"), { menu.openNow(.approvals) }))
    }

    #if DEBUG
    /// `-HiMenu open` / `-HiPage x`（别名 `-HiStrip open`、`-HiTab x`）/ `-HiPause menu-open:0.5` / `-HiDrawer kind[:arg]`（本 WP 的种类）。
    private func applyLaunchState() {
        let l = DebugScenes.launch
        let menu = session.menu
        // `-HiE2EDraft <text>` (presence E2E, round 5): the composer starts with this text on the REAL Home (no fixture), so a UI test can
        // send a Chinese request without typing it through the simulator keyboard.
        if let d = DebugScenes.arg("-HiE2EDraft"), session.draft.isEmpty { session.draft = d; session.refreshModeWord() }
        if let d = l.page { menu.destination = MenuState.shownPage(d) }      // `-HiPage anet` shows the Agents page, as `open` does
        if let f = DebugScenes.pauseFraction("menu-open") { menu.progress = CGFloat(f) }
        else if l.menuOpen { menu.isOpen = true }
        if let dr = l.drawer {
            switch dr.kind {
            case "search": menu.openSearch(dr.arg ?? "", inPlace: true)
            case "calendar": menu.drawer = .calendar
            case "pair": menu.drawer = .pair
            case "node": menu.openThisPhone(inPlace: true)
            case "hub": menu.openThisPhone(.hub, inPlace: true)
            case "bg": menu.openThisPhone(.background, inPlace: true)
            case "task": menu.openTask(dr.arg ?? "", inPlace: true)
            case "agent": menu.openComputer(dr.arg ?? "", inPlace: true)
            case "licences": menu.openLicences(inPlace: true)
            // ANet Inbox scenes: the first open question, or the first agent task of an Inbox.
            case "question": menu.drawer = .question(dr.arg ?? (InboxWiring.center?.questions.first?.id ?? ""))
            case "inboxtask": menu.openTask(dr.arg ?? (InboxWiring.center?.taskRefs().first ?? ""), inPlace: true)
            case "session": menu.drawer = .session(dr.arg ?? (InboxWiring.center?.sessions().first?.id ?? ""))      // the session drawer even without a session
            case "transcript": menu.openFullConversation(dr.arg ?? (InboxWiring.center?.sessions().first?.id ?? ""), inPlace: true)
            default: break      // peek / source / sent / marker 属于 WP2
            }
        }
    }
    #endif
}
