import Foundation
import HiCore
import HiDesign
import SwiftUI

// The task screen of the phone (ia-spec 3.3, 4.1): one pushed screen for every source, with the shared header (T1), the conversation
// of the source (T2: today's drawer bodies, embedded without their own header, request list and footer), the open requests at the end
// (T3), the pill row (T4) and one composer (T6).

/// The screens this lane registers for the routes of the tab navigation (lane ia-h1 calls it from its push destinations):
/// `Route.task`, `.fullConversation`, `.requests`, `.allTasks` and `.newTask`. Other routes are not this lane's and draw nothing.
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
        case .task(let id): TaskScreen(session: session, taskID: id)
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
    let taskID: String
    @State private var list = TaskListModel()
    @State private var requests = RequestListModel()
    @State private var draft = ""
    @State private var sending = false
    @State private var note: String?
    @State private var stepsOpen = false
    @FocusState private var composing: Bool
    @Environment(\.scenePhase) private var phase

    private var source: TaskRowSource { taskID.hasPrefix("start_") ? .inboxTask : TaskRowSource.of(id: taskID) }

    var body: some View {
        let _ = LanguageModel.shared.current
        let row = currentRow
        VStack(spacing: 0) {
            PushedHeader(session: session, title: row?.title ?? TaskTitle.of(taskID, session: session) ?? "", subtitle: headerLine(row)) {
                if let row, !taskID.hasPrefix("start_") {
                    TaskMenuButton(session: session, row: row, canStop: canStop(row)) { stop() }
                }
            }
            conversation
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            PillRow(pills: pills, onSteps: { withAnimation(Motion.td.smoothOut(Motion.td.fast)) { stepsOpen.toggle() } },
                    onChanges: { session.menu.present(.changes(taskID)) })
            composer(row)
        }
        .background(Color.sh.background)
        .task(id: TaskListModel.refreshKey(session)) { await reload() }
        .task {
            await TaskLink.follow(followRef, inbox: inboxAID)
            await TaskLink.presence(visible: true, focus: followRef)
        }
        .onDisappear {
            let ref = inboxAID
            Task {
                await TaskLink.follow(nil, inbox: ref)
                await TaskLink.presence(visible: false, focus: nil)
            }
        }
        .onAppear { markOpened() }
        .onChange(of: row?.state) { _, _ in markOpened() }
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
    private func markOpened() {
        guard phase == .active else { return }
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

    /// The session or task the live read follows and presence names.
    private var followRef: String? { source == .inboxSession || source == .inboxTask ? taskID : nil }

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
        if taskID.hasPrefix("start_") {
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
            TaskDrawer(session: session, taskID: taskID, embedded: true, extra: extra)
        }
    }

    /// What follows the conversation: the steps (from the Steps pill), the open requests of this task, *Full conversation*.
    private var trailer: some View {
        let mine = RequestListModel.items(session).filter { belongs($0) }
        return VStack(alignment: .leading, spacing: 12) {
            if stepsOpen, let steps = stepsOfTask, !steps.isEmpty {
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
            HStack {
                Spacer(minLength: 48)
                Text(p.text).hiType(.callout, script: .of(p.text)).foregroundStyle(Color.sh.foreground)
                    .padding(12)
                    .shCard()
            }
            Text(currentRow?.detail ?? V4.tasks("task.sending")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
        }
    }

    // MARK: T4: pills

    private var stepsOfTask: [TaskStep]? {
        let ref = inboxSession?.latestTaskRef ?? taskID
        guard let t = session.hub?.task(ref), !t.steps.isEmpty else { return nil }
        return t.steps
    }

    private var pills: TaskPills {
        var p = TaskPills()
        if let s = inboxSession { p.subtasks = TaskLink.subtasks(of: s) }
        if let steps = stepsOfTask {
            let done = steps.filter { $0.state == .done }.count
            p.steps = (current: min(steps.count, done + 1), total: steps.count)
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
        if source == .inboxTask, !taskID.hasPrefix("start_"), InboxWiring.center?.peer(forTask: taskID)?.takesTaskTexts ?? false { return .inboxTask }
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
                    if !empty, working, TaskLink.steers(inboxAID) {
                        ShButton(V4.tasks("task.stopAndSend"), variant: .outline, size: .sm) { send(a, stopFirst: true) }
                    }
                    if empty && working && (row.map { canStop($0) } ?? false) {
                        ShButton(icon: .stop, variant: .default, size: .iconLg, shape: .pill) { stop() }
                            .accessibilityLabel(V4.tasks("composer.stop"))
                            .accessibilityIdentifier("task.stop")
                    } else {
                        ShButton(icon: .arrowUp, variant: .default, size: .iconLg, shape: .pill, loading: sending) { send(a, stopFirst: false) }
                            .disabled(empty)
                            .accessibilityLabel(V4.tasks("composer.send"))
                            .accessibilityIdentifier("task.send")
                    }
                }
            }
            .padding(.horizontal, HomeMetrics.chromeInset).padding(.bottom, HomeMetrics.chromeInset).padding(.top, 4)
        } else if !taskID.hasPrefix("start_") {
            Text(V4.tasks("task.notAllowed")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, HomeMetrics.contentInset).padding(.vertical, 12)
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
                    if ok, wasWorking, TaskLink.steers(inboxAID) { note = V4.tasks("task.nextStep") }
                    if case .resumed = o { _ = await c.openSession(taskID) }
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
            InboxTranscriptDrawer(session: session, ref: ref, embedded: true)
                .frame(maxHeight: .infinity)
        }
        .background(Color.sh.background)
        .accessibilityIdentifier("task.fullConversation.screen")
    }
}
