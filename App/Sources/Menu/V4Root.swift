import HiCore
import HiDesign
import SwiftUI
import UIKit

/// The root of ANet Hi (`init(model:session:)` frozen). Obligations: `.hiLanguage()`, `.v3DebugHooks(session:)`, forwarding
/// `scenePhase`, `session.start()`, consuming its own `session.route` cases (`.openMenu .closeMenu .go .calendar .search .pairing
/// .memory(day:)`, clearing only those), and the `-HiPage` / `-HiDrawer` launch arguments.
///
/// Structure (ia-spec 3.1): three tabs, Home, Memory and ANet, each a `ShStack` with its own push path (`MenuState`), above the
/// `ShTabBar`; one drawer host for the drawers that remain (`MenuDrawer`); the toast host. The Home root is `HomeList` (3.2). The tab
/// bar hides while the keyboard is up and on the screens that have a composer or a long reading surface (a task, Full conversation).
struct V4Root: View {
    let model: AppModel
    @State private var session: NoteSession
    /// 抽屉关闭动画期间还要继续画内容，所以记住最后一个。
    @State private var shownDrawer: MenuDrawer?
    @State private var directory = ANetDirectory.shared
    @State private var keyboard = ShKeyboard.shared
    @State private var chrome = BottomChrome.shared
    @State private var tabBarHeight: CGFloat = 0
    /// The approval notice on screen and the task of its request: it leaves once that task comes into view.
    @State private var approvalToast: (toast: UUID, task: String?)?
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduce

    init(model: AppModel, session: NoteSession? = nil) {
        self.model = model
        _session = State(initialValue: session ?? NoteSession(model: model))
    }

    var body: some View {
        let menu = session.menu
        let _ = LanguageModel.shared.current
        VStack(spacing: 0) {
            ZStack {
                ForEach(HiTab.allCases, id: \.self) { t in
                    tabStack(t)
                        .opacity(menu.tab == t ? 1 : 0)
                        .allowsHitTesting(menu.tab == t)
                        .accessibilityHidden(menu.tab != t)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if showsTabBar { tabBar }
        }
        .background(Color.sh.background)
        .background { drawerHost }
        .shToaster(model.toaster, bottomInset: toastInset)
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
        .onChange(of: menu.tab) { _, _ in tabChanged() }
        .onChange(of: liveFocus, initial: true) { _, ref in TaskLink.follow(ref) }
        .onChange(of: menu.drawer) { _, d in if let d { shownDrawer = d } }
        .onChange(of: session.pendingApprovalsSorted.map(\.id), initial: true) { _, ids in toastApprovals(ids) }
        .onChange(of: menu.destination) { _, _ in toastApprovals(session.pendingApprovalsSorted.map(\.id)) }
        .onChange(of: menu.path) { _, p in dismissApprovalToastInView(p.last) }
        .onReceive(NotificationCenter.default.publisher(for: HiRoutes.openArchiveNotification)) { _ in session.menu.open(.settings, reduceMotion: reduce) }
        .onReceive(NotificationCenter.default.publisher(for: IntentEngine.stateDidChange)) { _ in Task { @MainActor in session.intentEngineChanged() } }
        .task(id: refreshKey) { await refreshCounts() }
        .task {
            SettingsLedger.shared.model = model
            await session.start()
            await directory.reload(session)
            #if DEBUG
            applyLaunchState()
            #endif
        }
        .v3DebugHooks(session: session)
    }

    // MARK: Tabs

    @ViewBuilder private func tabStack(_ t: HiTab) -> some View {
        let menu = Bindable(session.menu)
        switch t {
        case .home:
            ShStack(path: menu.homePath) { HomeList(session: session) } destination: { r in RouteHost(session: session, route: r, tab: .home) }
        case .memory:
            ShStack(path: menu.memoryPath) { MemoryTab(session: session) } destination: { r in RouteHost(session: session, route: r, tab: .memory) }
        case .anet:
            ShStack(path: menu.anetPath) { ANetTab(session: session) } destination: { r in RouteHost(session: session, route: r, tab: .anet) }
        }
    }

    /// Hidden while the software keyboard is up, and on a task and Full conversation (integrator decision 1).
    private var showsTabBar: Bool {
        if HomeMetrics.keyboardUp(overlap: keyboard.overlap) { return false }
        switch session.menu.path.last {
        case .task?, .fullConversation?: return false
        default: return true
        }
    }

    private var tabBar: some View {
        let count = needsYouCount
        return ShTabBar(items: [
            ShTabBarItem(id: HiTab.home, title: V4.shell("tab.home"), icon: .home, badge: count,
                         badgeLabel: count == 1 ? V4.shell("tab.home.badge.one") : V4.shell("tab.home.badge", count), identifier: "tab.home"),
            ShTabBarItem(id: HiTab.memory, title: V4.shell("tab.memory"), icon: .memory, identifier: "tab.memory"),
            ShTabBarItem(id: HiTab.anet, title: V4.shell("tab.anet"), icon: .network, dot: directory.loaded && directory.noneConnected,
                         dotLabel: V4.shell("tab.anet.noComputer"), identifier: "tab.anet"),
        ], selection: session.menu.tab) { t in
            session.menu.selectTab(t)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tabBarHeight = $0 }
        .transition(.opacity)
    }

    /// How far a toast is lifted (ia-spec 3.1-3.3 never cover the tab bar or the composer): the tab bar when it shows, plus the
    /// composer of the screen on top (Home's root, a task).
    private var toastInset: CGFloat {
        let bar = showsTabBar ? tabBarHeight : 0
        switch session.menu.path.last {
        case nil: return bar + (session.menu.tab == .home ? chrome.home : 0)
        case .task(let id)?: return bar + chrome.task(id)
        default: return bar
        }
    }

    /// The Needs you count of the Home tab (ia-spec 3.2.1): the one count of the phone, which Home shows too.
    private var needsYouCount: Int { session.needsYouCount }

    /// The task or conversation on top of the selected tab, as the Inbox center follows it (contract 1.3: waiting reads with `live`,
    /// today's refresh without, and the focus of presence); nil for any other screen. One place decides it, so pushing Full
    /// conversation over a task, going back, or switching tabs never leaves a stale watch (screens of other tabs stay mounted).
    private var liveFocus: String? {
        switch session.menu.path.last {
        case .task(let id)?:
            let shown = PendingStarts.shared.resolved(id)
            return InboxRefs.isInbox(session: shown) || InboxRefs.isInbox(task: shown) ? shown : nil
        case .fullConversation(let ref)?: return ref
        default: return nil
        }
    }

    private func tabChanged() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        UIAccessibility.post(notification: .screenChanged, argument: nil)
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
        case .pair: PairDrawer(session: session)
        case .question(let id): InboxQuestionDrawer(session: session, requestID: id)
        case .changes(let id): ChangesDrawer(session: session, taskID: id)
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
        case .openMenu, .closeMenu: session.routeHandled()      // no menu since the tab bar (ia-spec 3.1)
        case .go(let d): session.menu.open(d, reduceMotion: reduce); session.routeHandled()
        case .calendar:
            session.menu.openNow(.memory)      // the calendar opens over Notes
            session.menu.present(.calendar); session.routeHandled()
        case .search(let q): session.menu.openSearch(q ?? ""); session.routeHandled()
        case .pairing: session.menu.present(.pair); session.routeHandled()
        // Links and notification taps (ia-spec 3.9, lane ia-h3).
        case .open(let route): session.menu.open(route: route); session.routeHandled()
        case .request(let id): session.menu.openRequest(id); session.routeHandled()
        case .memory(let day):
            session.menu.openNow(.memory); session.menu.memoryDay = day; session.routeHandled()
        case .ask, .peek, .note:      // Home's own routes: return to the Home root; `HomeList` consumes them
            if session.menu.destination != .home { session.menu.openNow(.home) }
        }
    }

    // MARK: 徽标计数

    private var refreshKey: String { "\(session.entries.count)-\(session.hub?.revision ?? 0)-\(InboxWiring.center?.revision ?? 0)" }

    private func refreshCounts() async {
        let vault = session.store.vault
        let n = await Task.detached { ((try? vault.tasks(states: [.draft, .queued, .sent, .running])) ?? []).filter { !$0.isHarnessInternal }.count }.value
        if session.menu.activeTasks != n { session.menu.activeTasks = n }
        directory.refresh(session)      // memory only: the tab dot; the ANet tab reads the vault, Keychain and Inboxes while it shows
    }

    // MARK: 审批永不漏（规格 8.2 (4)）：不在首页时，每条新审批一次 `Approval waiting · Review`

    /// One notice per new approval while Home and All requests are not on screen (an approval they showed is not new). An approval
    /// whose task is on top (the task screen, or its Full conversation) is already in view, at the end of that task (3.3): it gets no
    /// notice. *Review* opens the request's task with the request in view, or All requests when the phone does not know the task.
    private func toastApprovals(_ ids: [String]) {
        let menu = session.menu
        // Home and All requests list every request: what they showed is not announced again when the owner moves on.
        guard menu.destination != .home, menu.destination != .approvals else { menu.toastedApprovals.formUnion(ids); return }
        let fresh = ids.filter { !menu.toastedApprovals.contains($0) }
        guard !fresh.isEmpty else { return }
        menu.toastedApprovals.formUnion(fresh)
        let owners = Dictionary(fresh.map { ($0, taskOf(request: $0)) }, uniquingKeysWith: { a, _ in a })
        let top = resolvedTop(menu.path.last)
        guard let id = fresh.first(where: { !MenuState.requestInView(task: owners[$0] ?? nil, top: top) }) else { return }
        let task = owners[id] ?? nil
        let toast = ShToast(V4.menu("approval.waiting"), actionTitle: V4.menu("approval.review"), action: { menu.openRequest(id, task: task) })
        approvalToast = (toast.id, task)
        model.toaster.show(toast, duration: .seconds(6))
    }

    /// The notice leaves when the owner opens the request's task meanwhile: the request is then in view (3.3).
    private func dismissApprovalToastInView(_ top: Route?) {
        guard let shown = approvalToast else { return }
        guard model.toaster.current?.id == shown.toast else { approvalToast = nil; return }
        if MenuState.requestInView(task: shown.task, top: resolvedTop(top)) {
            model.toaster.dismiss()
            approvalToast = nil
        }
    }

    /// The route on top with a start resolved to the task it became.
    private func resolvedTop(_ top: Route?) -> Route? {
        if case .task(let shown)? = top { return .task(PendingStarts.shared.resolved(shown)) }
        return top
    }

    /// The task a request belongs to as the phone lists it: what `MenuState.task(ofRequest:)` knows (a run of Hi, an Inbox request),
    /// else the vault approval's task (never the `hrun_` pseudo task of a run of Hi).
    private func taskOf(request id: String) -> String? {
        if let t = MenuState.task(ofRequest: id) { return t }
        guard !InboxRefs.isInbox(request: id), let a = (try? session.store.vault.approval(id: id)) ?? nil, !a.taskID.hasPrefix("hrun_") else { return nil }
        return a.taskID
    }

    #if DEBUG
    /// `-HiPage x`（别名 `-HiTab x`）/ `-HiDrawer kind[:arg]`. Pages open through the aliases of 3.1 (`anet`, `agents`: the ANet tab);
    /// the kinds that became pushed screens push them.
    private func applyLaunchState() {
        let l = DebugScenes.launch
        let menu = session.menu
        // `-HiE2EDraft <text>` (presence E2E, round 5): the composer starts with this text on the REAL Home (no fixture), so a UI test can
        // send a Chinese request without typing it through the simulator keyboard.
        if let d = DebugScenes.arg("-HiE2EDraft"), session.draft.isEmpty { session.draft = d; session.refreshModeWord() }
        if let d = l.page { menu.destination = d }
        if let dr = l.drawer {
            switch dr.kind {
            case "search": menu.openSearch(dr.arg ?? "")
            case "calendar": menu.drawer = .calendar
            case "pair": menu.drawer = .pair
            case "node": menu.openThisPhone()
            case "hub": menu.openThisPhone(.hub)
            case "bg": menu.openThisPhone(.background)
            case "task": menu.openTask(dr.arg ?? "")
            case "agent": menu.openComputer(dr.arg ?? "")
            case "licences": menu.openLicences()
            // ANet Inbox scenes: the first open question, or the first agent task of an Inbox.
            case "question": menu.drawer = .question(dr.arg ?? (InboxWiring.center?.questions.first?.id ?? ""))
            case "inboxtask": menu.openTask(dr.arg ?? (InboxWiring.center?.taskRefs().first ?? ""))
            case "session": menu.openTask(dr.arg ?? (InboxWiring.center?.sessions().first?.id ?? "inbs_"))      // the session screen even without a session
            case "transcript": menu.openFullConversation(dr.arg ?? (InboxWiring.center?.sessions().first?.id ?? ""))
            default: break      // peek / source / sent / marker 属于 WP2
            }
        }
    }
    #endif
}
