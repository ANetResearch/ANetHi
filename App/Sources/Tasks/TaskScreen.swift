import Foundation
import HiCore
import HiDesign
import SwiftUI

// The task screen of the phone (ia-spec 3.3, 4.1): one pushed screen for every source, with the shared header (T1), the conversation
// of the source (T2: today's drawer bodies, embedded without their own header, request list and footer), the open requests at the end
// (T3), the pill row (T4) and one composer (T6).

/// The screens of the task routes of the tab navigation (`RouteHost` shows it for them): `Route.task`, `.fullConversation`,
/// `.requests`, `.allTasks` and `.newTask`. `RouteHost` sends no other route here.
struct TaskRouteScreen: View {
    let session: NoteSession
    let route: Route

    static func handles(_ r: Route) -> Bool {
        switch r {
        case .task, .fullConversation, .requests, .allTasks, .newTask: true
        default: false
        }
    }

    var body: some View {
        switch route {
        case .task(let id): TaskScreen(session: session, routeID: id)
        case .fullConversation(let ref): FullConversationScreen(session: session, ref: ref)
        case .requests: ApprovalsPage(session: session, pushed: true)
        case .allTasks: TasksPage(session: session, pushed: true)
        case .newTask(let computer): NewTaskScreen(session: session, computer: computer)
        default: EmptyView()
        }
    }
}

struct TaskScreen: View {
    let session: NoteSession
    /// The id the route names. A task being started (`start_…`) becomes the computer's task once it answers (`PendingStarts`).
    let routeID: String
    @State private var list = TaskListModel()
    @State private var requests = RequestListModel()
    @State private var draft = ""
    @State private var sending = false
    @State private var note: String?
    @State private var stepsOpen = false
    @State private var foldOpen = false
    @State private var sendMenuOpen = false
    @FocusState private var composing: Bool
    @Environment(\.scenePhase) private var phase

    init(session: NoteSession, routeID: String) {
        self.session = session
        self.routeID = routeID
        // A vault task lists its steps in its body, opened (the Steps pill closes and opens that list); other sources list them on demand.
        _stepsOpen = State(initialValue: TaskRowSource.of(id: PendingStarts.shared.resolved(routeID)) == .vault)
    }

    /// The task shown: the route's id, or the task a start became.
    private var taskID: String { PendingStarts.shared.resolved(routeID) }
    private var isStart: Bool { taskID.hasPrefix("start_") }
    private var source: TaskRowSource { isStart ? .inboxTask : TaskRowSource.of(id: taskID) }

    var body: some View {
        let _ = LanguageModel.shared.current
        let row = currentRow
        VStack(spacing: 0) {
            PushedHeader(session: session, title: row?.title ?? TaskTitle.of(taskID, session: session) ?? "", subtitle: headerLine(row)) {
                if let row, !isStart {
                    TaskMenuButton(session: session, row: row, canStop: canStop(row)) { stop() }
                }
            }
            ShSeparator()      // the edge between the fixed header and the scrolled conversation
            conversation
                .padding(.top, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            VStack(spacing: 0) {
                PillRow(pills: pills(row), onSteps: { withAnimation(Motion.td.smoothOut(Motion.td.fast)) { stepsOpen.toggle() } },
                        onChanges: { session.menu.present(.changes(taskID)) })
                composer(row)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { BottomChrome.shared.setTask(routeID, $0) }
        }
        .background(Color.sh.background)
        .task(id: TaskListModel.refreshKey(session)) { await reload() }
        // Following the task on screen (waiting reads, presence focus) is decided by the root from the screen on top (`V4Root.liveFocus`).
        .onAppear { markOpened() }
        .onChange(of: row?.state) { _, _ in markOpened() }
        // Returning to the task (a screen above it closed) or to its tab (the tabs stay mounted) is opening it again.
        .onChange(of: session.menu.path) { _, _ in markOpened() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("task.screen")
    }

    // MARK: Data

    private func reload() async {
        await list.load(session)
        await requests.load(session, items: RequestListModel.items(session))
    }

    private var currentRow: HiTaskRow? {
        TaskRowsBuilder.rows(session: session, model: list).first { $0.id == taskID }
    }

    /// Opening the task is the one interaction that clears unread (U3); a task that ends while it is on screen does not become unread (U1).
    /// On screen means the top screen of the selected tab: the tabs stay mounted, so this screen lives on under another tab or under a
    /// screen pushed above it, and a change there is not seen by the owner.
    private func markOpened() {
        guard phase == .active else { return }
        guard session.menu.path.last == .task(routeID) else { return }
        TaskMarks.shared.opened(taskID, at: session.now)
    }

    private var inboxSession: InboxSession? {
        guard let c = InboxWiring.center else { return nil }
        if source == .inboxSession { return c.session(taskID) }
        if source == .inboxTask { return c.session(forTask: taskID) }
        return nil
    }

    private var inboxAID: String? {
        if let s = inboxSession { return s.inbox }
        if source == .inboxTask { return InboxWiring.center?.peer(forTask: taskID)?.aid ?? PendingStarts.shared.item(taskID)?.computerID }
        return nil
    }

    /// "{place} · {project} · {state}" (T1).
    private func headerLine(_ row: HiTaskRow?) -> String? {
        guard let row else { return nil }
        var state = V4.tasks(row.state.labelKey)
        if row.derived.canContinue { state += " · " + V4.tasks(TaskDisplayState.canContinueKey) }
        return V4.tasks("task.placeLine", row.place, row.project ?? V4.tasks("place.noProject"), state)
    }

    // MARK: T2 + T3: the conversation, the requests at its end

    @ViewBuilder private var conversation: some View {
        let extra = AnyView(trailer)
        if isStart {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    pendingStart
                    trailer
                }
                .padding(.horizontal, HomeMetrics.contentInset)
            }
            .scrollIndicators(.hidden)
        } else if source == .hiRun {
            LocalRunDrawer(session: session, runID: taskID, embedded: true, extra: extra)
        } else if source == .inboxSession {
            InboxSessionDrawer(session: session, ref: taskID, embedded: true, extra: extra)
        } else if source == .inboxTask {
            InboxTaskDrawer(session: session, taskID: taskID, embedded: true, extra: extra)
        } else {
            TaskDrawer(session: session, taskID: taskID, embedded: true, extra: extra, stepsOpenBinding: $stepsOpen)
        }
    }

    /// What follows the conversation: the fold of its tool calls, a failed start's *Retry* and *Remove*, the steps (from the Steps
    /// pill), the open requests of this task, *Full conversation*.
    private var trailer: some View {
        let mine = RequestListModel.items(session).filter { belongs($0) }
        return VStack(alignment: .leading, spacing: 12) {
            if !isStart { foldGroup }
            if !isStart, ComputerStart.failedStart(taskID) { startActions }
            if stepsOpen, source != .vault, let steps = stepsOfTask, !steps.isEmpty {
                ShItemGroup(spacing: 4) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { _, s in
                        ShItem(variant: .default, size: .xs) {
                            ShItemMedia(.icon(TaskDrawer.icon(s.state)))
                            ShItemContent { ShItemTitle(s.title) }
                        }
                    }
                }
            }
            ForEach(mine) { item in
                RequestCard(session: session, item: item, info: requests.info[item.id], inTask: true) { Task { await reload() } }
            }
            if let s = inboxSession, s.transcriptAllowed {
                ShItem(variant: .default, size: .xs, action: { session.menu.openFullConversation(s.id) }) {
                    ShItemContent { ShItemTitle(V4.tasks("task.fullConversation")) }
                    ShItemActions { Icon(.chevronRight, size: 16).foregroundStyle(Color.sh.mutedForeground) }
                }
                .accessibilityIdentifier("task.fullConversation")
            }
        }
    }

    private func belongs(_ item: PendingItem) -> Bool {
        if item.id == taskID { return true }
        guard let owner = requests.info[item.id]?.taskID else { return false }
        if owner == taskID { return true }
        if let s = inboxSession, owner == s.id { return true }
        return false
    }

    @ViewBuilder private var pendingStart: some View {
        if let p = PendingStarts.shared.item(taskID) {
            OwnerMessage(text: p.text)
            Text(currentRow?.detail ?? V4.tasks("task.sending")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
            if p.failed { startActions }
        }
    }

    /// A start that failed: *Retry* sends it again, *Remove* takes it off this phone's lists.
    private var startActions: some View {
        HStack(spacing: 8) {
            ShButton(V4.tasks("start.retry"), variant: .outline, size: .sm) {
                HiHaptics.impactLight()
                if let next = ComputerStart.retry(session, taskID), next != taskID {
                    session.menu.back()
                    session.menu.openTask(next)
                }
            }
            .accessibilityIdentifier("task.start.retry")
            ShButton(V4.tasks("start.remove"), variant: .ghost, size: .sm) {
                ComputerStart.remove(taskID)
                session.menu.back()
            }
            .accessibilityIdentifier("task.start.remove")
            Spacer(minLength: 0)
        }
    }

    /// The tool calls of the task in one sentence (4.1: "Read 12 files, ran 3 commands"), one line per call when opened.
    @ViewBuilder private var foldGroup: some View {
        let calls = source == .inboxSession || source == .inboxTask ? ChangedFiles.calls(taskID) : []
        if let sentence = FoldWords.sentence(TaskFold.count(calls)) {
            VStack(alignment: .leading, spacing: 4) {
                ShButton(variant: .ghost, size: .sm, action: { withAnimation(Motion.td.smoothOut(Motion.td.fast)) { foldOpen.toggle() } }) {
                    HStack(spacing: 4) {
                        Icon(foldOpen ? .chevronDown : .chevronRight, size: 16).foregroundStyle(Color.sh.mutedForeground)
                        Text(sentence).hiType(.caption, script: .of(sentence)).foregroundStyle(Color.sh.mutedForeground)
                            .lineLimit(2).multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, -12)
                .accessibilityValue(V4.tasks(foldOpen ? "task.fold.open" : "task.fold.closed"))
                .accessibilityIdentifier("task.fold")
                if foldOpen {
                    ForEach(Array(calls.enumerated()), id: \.offset) { _, c in
                        let line = [ToolLabel.name(c.name), c.label ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                        Text(line).hiType(.caption, script: .of(line)).foregroundStyle(Color.sh.mutedForeground).lineLimit(1)
                            .padding(.leading, 20)
                    }
                }
            }
        }
    }

    // MARK: T4: pills

    /// The steps of the task's plan (the latest turn of a session): without the waiting line, as the conversation lists them.
    private var stepsOfTask: [TaskStep]? {
        let ref = inboxSession?.latestTaskRef ?? taskID
        guard let t = session.hub?.task(ref) else { return nil }
        let plan = t.steps.filter { $0.state != .waiting }
        return plan.isEmpty ? nil : plan
    }

    /// The pills (4.1 T4). Steps: one count (`TaskStepCount`), from the task's plan, else from the row the lists show.
    private func pills(_ row: HiTaskRow?) -> TaskPills {
        var p = TaskPills()
        if let s = inboxSession { p.subtasks = TaskLink.subtasks(of: s) }
        if let c = stepsOfTask.flatMap({ TaskStepCount.of($0) }) ?? row?.stepCount {
            p.steps = (current: c.current, total: c.total)
        }
        if source == .inboxSession || source == .inboxTask { p.changedFiles = ChangedFiles.fold(taskID).changed }
        return p
    }

    // MARK: T6: the composer

    private enum Accepts { case say(target: String, resume: Bool), inboxTask, run }

    private var accepts: Accepts? {
        if source == .hiRun {
            guard let r = session.localAgent.run(taskID), r.isActive else { return nil }
            return .run
        }
        if let s = inboxSession {
            if s.state == .ended && !s.resumable { return nil }
            guard let target = s.latestTaskRef ?? InboxWiring.center?.turns(s.id).last?.id else { return nil }
            return .say(target: target, resume: !s.isActive && s.resumable)
        }
        if source == .inboxTask, !isStart, InboxWiring.center?.peer(forTask: taskID)?.takesTaskTexts ?? false { return .inboxTask }
        return nil
    }

    private func canStop(_ row: HiTaskRow) -> Bool {
        guard row.state == .working || row.state == .needsYou else { return false }
        switch source {
        case .hiRun: return session.localAgent.run(taskID)?.isActive ?? false
        case .inboxSession: return inboxSession?.latestTaskRef != nil
        case .inboxTask, .vault: return session.hub?.task(taskID)?.isOpen ?? false
        }
    }

    @ViewBuilder private func composer(_ row: HiTaskRow?) -> some View {
        if let a = accepts {
            let working = row.map { $0.state == .working || $0.state == .needsYou } ?? false
            let empty = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            VStack(alignment: .leading, spacing: 8) {
                if let note {
                    Text(note).hiType(.caption, script: .of(note)).foregroundStyle(Color.sh.mutedForeground)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(alignment: .bottom, spacing: 8) {
                    ShInput(V4.tasks("task.composer.placeholder"), text: $draft, axis: .vertical, lines: 1...5, focus: $composing)
                        .accessibilityIdentifier("task.composer")
                    if empty && working && (row.map { canStop($0) } ?? false) {
                        ShButton(icon: .stop, variant: .default, size: .iconLg, shape: .pill) { stop() }
                            .accessibilityLabel(V4.tasks("composer.stop"))
                            .accessibilityIdentifier("task.stop")
                    } else {
                        sendButton(a, empty: empty, stopAndSend: !empty && working && canStopAndSend(row))
                    }
                }
            }
            .padding(.horizontal, HomeMetrics.chromeInset).padding(.bottom, HomeMetrics.chromeInset).padding(.top, 4)
        } else if !isStart {
            Text(V4.tasks("task.notAllowed")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, HomeMetrics.contentInset).padding(.vertical, 12)
        }
    }

    /// A run of Hi asks the owner: the composer sends the answer (6.1 *Send answer*).
    private var answeringRun: Bool {
        guard source == .hiRun, let r = session.localAgent.run(taskID) else { return false }
        if case .asking = r.phase { return true }
        return false
    }

    /// *Stop and send* (T6): in the Send button's menu (long press, or the VoiceOver action) while the task works, when its runtime
    /// takes a message into the running step and the task can be stopped.
    private func canStopAndSend(_ row: HiTaskRow?) -> Bool {
        guard let row, source != .hiRun, canStop(row) else { return false }
        return TaskLink.steers(inboxAID)
    }

    @ViewBuilder private func sendButton(_ a: Accepts, empty: Bool, stopAndSend: Bool) -> some View {
        let button = ShButton(icon: .arrowUp, variant: .default, size: .iconLg, shape: .pill, loading: sending) { send(a, stopFirst: false) }
            .disabled(empty)
            .accessibilityLabel(V4.tasks(answeringRun ? "request.sendAnswer" : "composer.send"))
            .accessibilityIdentifier("task.send")
        if stopAndSend {
            button
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in HiHaptics.selection(); sendMenuOpen = true })
                .shDropdownMenu(isPresented: $sendMenuOpen, anchor: .trigger, align: .end) {
                    ShDropdownMenuItem(icon: .stop, title: V4.tasks("task.stopAndSend")) { sendMenuOpen = false; send(a, stopFirst: true) }
                        .accessibilityIdentifier("task.stopAndSend")
                }
                .accessibilityAction(named: V4.tasks("task.stopAndSend")) { send(a, stopFirst: true) }
        } else {
            button
        }
    }

    private func send(_ a: Accepts, stopFirst: Bool) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sending, !text.isEmpty else { return }
        sending = true; note = nil
        let wasWorking = currentRow.map { $0.state == .working } ?? false
        Task {
            if stopFirst { await stopNow() }
            var ok = false
            switch a {
            case .run:
                if case .asking? = session.localAgent.run(taskID)?.phase { ok = await session.answerRun(taskID, text) }
                else { ok = await session.redirectRun(taskID, text) }
                // A run of Hi takes a message at its next turn boundary (D3 on the phone's own runtime).
                if ok, wasWorking { note = V4.tasks("task.nextStep") }
            case .say(let target, let resume):
                if let c = InboxWiring.center {
                    let o = await c.say(target, text, resume: resume)
                    switch o {
                    case .input, .followUp, .resumed: ok = true
                    default: ok = false
                    }
                    note = InboxSessionText.say(o, computer: inboxSession.map(InboxSessionText.computer) ?? "")
                    if ok, wasWorking, !stopFirst, TaskLink.steers(inboxAID) { note = V4.tasks("task.nextStep") }
                    // The resumed session is followed and read again: its id, not the turn's (an `inbt_` row's id is a turn).
                    if case .resumed = o, let sid = inboxSession?.id { _ = await c.openSession(sid) }
                }
            case .inboxTask:
                if let c = InboxWiring.center {
                    let o = await c.say(taskID, text)
                    ok = o == .input || o == .followUp
                    note = InboxFeedback.say(o)
                }
            }
            sending = false
            if ok { draft = ""; HiHaptics.success() } else { HiHaptics.error() }
            await reload()
        }
    }

    private func stop() {
        HiHaptics.impactLight()
        Task { await stopNow(); await reload() }
    }

    private func stopNow() async {
        switch source {
        case .hiRun: _ = await session.cancelTask(taskID)
        case .inboxSession:
            if let ref = inboxSession?.latestTaskRef { _ = await InboxWiring.center?.cancel(ref) }
        case .inboxTask: await session.hub?.cancel(taskID: taskID)
        case .vault: _ = await session.cancelTask(taskID)
        }
    }
}

// MARK: - Full conversation (pushed, `Route.fullConversation`)

struct FullConversationScreen: View {
    let session: NoteSession
    let ref: String

    var body: some View {
        let _ = LanguageModel.shared.current
        let title = InboxWiring.center?.session(ref).map(InboxSessionText.title) ?? V4.tasks("task.fullConversation")
        VStack(spacing: 0) {
            PushedHeader(session: session, title: V4.tasks("task.fullConversation"), subtitle: title)
            ShSeparator()      // the edge between the fixed header and the scrolled conversation
            InboxTranscriptDrawer(session: session, ref: ref, embedded: true)
                .padding(.top, 8)
                .frame(maxHeight: .infinity)
        }
        .background(Color.sh.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("task.fullConversation.screen")
    }
}
