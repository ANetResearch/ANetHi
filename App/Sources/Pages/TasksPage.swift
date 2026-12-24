import HiCore
import HiDesign
import SwiftUI

// MARK: - 任务状态的呈现（图标 / 徽标 / 说明）

extension TaskRecord {
    var v4Icon: LucideIcon {
        switch state {
        case .draft, .queued: .circleDashed
        case .sent, .running: .loaderCircle
        case .done: .circleCheck
        case .failed: .circleAlert
        case .cancelled: .circleX
        }
    }

    var v4StateKey: String {
        switch state {
        case .draft, .queued: "task.queued"
        case .sent, .running: "task.running"
        case .done: "task.done"
        case .failed: "task.failed"
        case .cancelled: "task.cancelled"
        }
    }

    var v4BadgeVariant: ShBadgeVariant {
        switch state {
        case .draft, .queued, .cancelled: .outline
        case .sent, .running, .done: .secondary
        case .failed: .outline      // ia-spec 3.4: red means "needs you" only
        }
    }

    var isLive: Bool { state == .sent || state == .running }

    /// `For Mac mini · 2 of 4 steps`
    var v4Detail: String {
        var parts: [String] = []
        if let a = agent, !a.isEmpty { parts.append(isInbound ? V4.node("task.from", a) : V4.pages("task.for", a)) }
        if let c = TaskStepCount.of(steps) { parts.append(V4.tasks("task.step", c.current, c.total)) }
        if parts.isEmpty { parts.append(V4.pages(v4StateKey)) }
        return parts.joined(separator: " · ")
    }
}

/// All tasks (ia-spec 3.4): every task the phone knows, in the groups Working (Needs you and Working), Recent (ended within 7 days)
/// and Earlier, newest first, with the computer filter when two or more computers have tasks. Pushed from *All tasks* on Home; also
/// the menu destination of the old shell. The rows are Home's rows (`TaskRowsBuilder`), so both lists say the same thing.
struct TasksPage: View {
    let session: NoteSession
    /// Pushed from Home in the tab navigation: Back in the header instead of the menu trigger.
    var pushed = false
    @State private var list = TaskListModel()
    @State private var filter: String?
    @State private var filterOpen = false

    var body: some View {
        let _ = LanguageModel.shared.current
        let rows = TaskRowsBuilder.rows(session: session, model: list)
        let places = TaskRowsBuilder.places(rows)
        Group {
            if pushed {
                VStack(spacing: 0) {
                    PushedHeader(session: session, title: V4.tasks("tasks.title")) { filterButton(places) }
                    content(rows)
                }
                .background(Color.sh.background)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("tasks.screen")
            } else {
                PageScaffold(session: session, title: V4.tasks("tasks.title")) { filterButton(places) } content: { content(rows) }
            }
        }
        .task(id: TaskListModel.refreshKey(session)) { await list.load(session) }
        .task { await InboxWiring.center?.refreshSessions() }      // contract 1.2: the list shown fetches the recent sessions (history)
    }

    @ViewBuilder private func filterButton(_ places: [(id: String, name: String)]) -> some View {
        if places.count >= 2 {
            ShButton(icon: .laptop, variant: .ghost, size: .icon) { filterOpen.toggle() }
                .accessibilityLabel(V4.tasks("tasks.filter"))
                .accessibilityValue(filter.flatMap { f in places.first(where: { $0.id == f })?.name } ?? V4.tasks("tasks.filter.all"))
                .accessibilityIdentifier("tasks.filter")
                .shDropdownMenu(isPresented: $filterOpen, anchor: .trigger, align: .end) {
                    ShDropdownMenuItem(title: V4.tasks("tasks.filter.all"), checked: filter == nil) { filter = nil; filterOpen = false }
                    ForEach(places, id: \.id) { p in
                        ShDropdownMenuItem(title: p.name, checked: filter == p.id) { filter = p.id; filterOpen = false }
                    }
                }
        }
    }

    private func content(_ all: [HiTaskRow]) -> some View {
        let now = session.now
        let rows = filter.map { f in all.filter { $0.placeID == f } } ?? all
        let working = rows.filter { TaskListGroup.of(state: $0.state, date: $0.date, now: now) == .working }
        let recent = rows.filter { TaskListGroup.of(state: $0.state, date: $0.date, now: now) == .recent }
        let earlier = rows.filter { TaskListGroup.of(state: $0.state, date: $0.date, now: now) == .earlier }
        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if list.loaded && rows.isEmpty {
                    ShEmpty {
                        ShEmptyHeader {
                            ShEmptyMedia(.icon(.listTodo))
                            ShEmptyTitle(V4.tasks("tasks.empty"))
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.top, 32)
                }
                if !working.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        // The way to send the tasks queued on the phone, where they are listed (6.11 "Not sent: …").
                        NotSentNotice(session: session, rows: working) { await list.load(session) }
                        TaskRowSection(session: session, title: V4.tasks("home.working"), rows: working)
                    }
                }
                if !recent.isEmpty { TaskRowSection(session: session, title: V4.tasks("home.recent"), rows: recent) }
                if !earlier.isEmpty { TaskRowSection(session: session, title: V4.tasks("tasks.earlier"), rows: earlier) }
            }
            .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 8).padding(.bottom, 48)
        }
        .scrollIndicators(.hidden)
    }
}

/// Tasks 页的一行：ANet 任务（在电脑上做）或本机运行。
enum TaskListItem: Identifiable {
    case anet(TaskRecord), local(LocalAgent.Run), session(InboxSession)
    var id: String { switch self { case .anet(let t): t.id; case .local(let r): r.id; case .session(let s): s.id } }
    var date: Date { switch self { case .anet(let t): t.updatedAt; case .local(let r): r.endedAt ?? r.startedAt; case .session(let s): s.updatedAt } }
}

extension LocalAgent.Run {
    var v4Icon: LucideIcon {
        switch phase {
        case .working: .loaderCircle
        case .waiting, .asking: .hourglass
        case .done: .circleCheck
        case .failed: .circleAlert
        case .stopped: .circleX
        case .paused: .pause
        }
    }
    var v4StateKey: String {
        switch phase {
        case .working: "task.running"
        case .waiting: "task.waiting"
        case .asking: "task.asking"
        case .done: "task.done"
        case .failed: "task.failed"
        case .stopped: "task.cancelled"
        case .paused: "task.paused"
        }
    }
    var v4BadgeVariant: ShBadgeVariant {
        switch phase {
        case .working, .waiting, .asking, .done, .paused: .secondary
        case .failed, .stopped: .outline        // red only means "waiting for you": a run that ended is not that
        }
    }
}

/// 「在哪儿做」：描述行的第一个词（本机 / 电脑）。
enum PlaceWord {
    static func prefix(phone: Bool, _ detail: String) -> String { V4.pages(phone ? "task.place.phone" : "task.place.computer") + " · " + detail }
}

private struct TaskRow: View {
    let task: TaskRecord
    let action: () -> Void
    var body: some View {
        ShItem(variant: .outline, size: .sm, action: action) {
            ShItemMedia(.icon(task.v4Icon))
            ShItemContent {
                ShItemTitle(task.title)
                ShItemDescription(PlaceWord.prefix(phone: false, task.v4Detail))
            }
            ShItemActions {
                ShBadge(V4.pages(task.v4StateKey), variant: task.v4BadgeVariant)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(PlaceWord.prefix(phone: false, task.v4Detail))
    }
}

private struct LocalTaskRow: View {
    let run: LocalAgent.Run
    let action: () -> Void
    var body: some View {
        let detail = run.isActive && run.phase == .working ? V4.render(RunStepNames.sentence(tool: run.tool)) : V4.pages(run.v4StateKey)
        ShItem(variant: .outline, size: .sm, action: action) {
            ShItemMedia(.icon(run.v4Icon))
            ShItemContent {
                ShItemTitle(run.text)
                ShItemDescription(PlaceWord.prefix(phone: true, detail))
            }
            ShItemActions {
                ShBadge(V4.pages(run.v4StateKey), variant: run.v4BadgeVariant)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(PlaceWord.prefix(phone: true, detail))
    }
}

// MARK: - 本机运行的抽屉

struct LocalRunDrawer: View {
    let session: NoteSession
    let runID: String
    /// Shown inside the task screen (ia-spec 3.3): no header and no footer of its own; `extra` follows the content.
    var embedded = false
    var extra: AnyView? = nil

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(spacing: 0) {
            if let r = session.localAgent.run(runID) {
                if !embedded {
                    ShDrawerHeader {
                        ShDrawerTitle(r.text)
                        ShDrawerDescription([V4.pages("task.local.desc"), V4.pages(r.v4StateKey)].joined(separator: " · "))
                    }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if r.isActive, r.phase == .working { PageLabel(V4.render(RunStepNames.sentence(tool: r.tool))) }
                        if case .asking(let q) = r.phase {
                            HiTextStack(.caption, above: .callout) { PageLabel(V4.home("run.asks")); MarkdownLineText(q, style: MarkdownStyle.inline(.callout)) }
                        }
                        if case .failed(let why) = r.phase { Text(V4.home(RunStepNames.failureKey(why))).hiType(.caption).foregroundStyle(Color.sh.mutedForeground) }
                        if !r.result.isEmpty {
                            HiTextStack(.caption, above: .body) {
                                PageLabel(V4.pages("task.result"))
                                MarkdownTextBlocks(text: r.result)      // model Markdown, rendered (doc 36 "markdown")
                                    .padding(.leading, 16)
                                    .overlay(alignment: .leading) { ShSeparator(vertical: true) }
                            }
                        }
                        if let extra { extra }
                    }
                    .padding(.horizontal, HomeMetrics.contentInset).padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
                if embedded { embeddedFooter(r) } else { footer(r) }
            } else {
                ShEmpty { ShEmptyHeader { ShEmptyMedia(.icon(.listTodo)); ShEmptyTitle(V4.pages("tasks.empty.t")) } }.frame(maxHeight: .infinity)
            }
        }
    }

    /// In the task screen the composer stops and answers; what stays is Keep and Copy of a finished result, and Retry.
    @ViewBuilder private func embeddedFooter(_ r: LocalAgent.Run) -> some View {
        if !r.isActive { footer(r) }
    }

    @ViewBuilder private func footer(_ r: LocalAgent.Run) -> some View {
        if r.isActive {
            ShDrawerFooter { ShButton(V4.home("run.stop"), variant: .ghost) { session.stopRun(r.id) } }
        } else if r.phase == .done, !r.result.isEmpty {
            ShDrawerFooter {
                HStack(spacing: 12) {
                    if r.keptID == nil { ShButton(V4.home("run.keep"), variant: .default) { session.keepRun(r.id) } }
                    ShButton(V4.home("run.copy"), variant: .outline) { session.copyRun(r.id) }
                }
            }
        } else if case .failed = r.phase {
            ShDrawerFooter {
                ShButton(V4.home("retry"), variant: .outline) { session.menu.close(.task(runID)); session.startTask(r.text, place: .phone) }      // pushed: the failed run's screen closes
            }
        }
    }
}

// MARK: - Task Drawer

struct TaskDrawer: View {
    let session: NoteSession
    let taskID: String
    /// Shown inside the task screen (ia-spec 3.3): no header of its own; `extra` follows the content.
    var embedded = false
    var extra: AnyView? = nil
    /// The task screen's Steps pill opens and closes the list (4.1 T4: one list of steps, the pill is its control).
    var stepsOpenBinding: Binding<Bool>? = nil
    @State private var task: TaskRecord?
    @State private var resultText: String?
    @State private var stepsOpen = true

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(spacing: 0) {
            if let t = task {
                if !embedded {
                    ShDrawerHeader {
                        ShDrawerTitle(t.title)
                        ShDrawerDescription(statusLine(t))
                    }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        elapsedLine(t)
                        if !t.steps.isEmpty { steps(t) }
                        if let r = resultText, !r.isEmpty { result(r) }
                        if let extra { extra }
                    }
                    .padding(.horizontal, HomeMetrics.contentInset).padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
                footer(t)
            } else {
                ShEmpty {
                    ShEmptyHeader {
                        ShEmptyMedia(.icon(.listTodo))
                        ShEmptyTitle(V4.pages("tasks.empty.t"))
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
        .task(id: session.hub?.revision ?? 0) { await load() }
    }

    private func load() async {
        let vault = session.store.vault
        let id = taskID
        let (t, text) = await Task.detached { () -> (TaskRecord?, String?) in
            let rec = (try? vault.task(id: id)) ?? nil
            let txt = rec?.resultMemoryID.flatMap { ((try? vault.get(id: $0)) ?? nil).flatMap { [$0.userText, $0.contentText].compactMap { $0 }.first { !$0.isEmpty } } }
            return (rec, txt)
        }.value
        task = t; resultText = text
    }

    private func statusLine(_ t: TaskRecord) -> String {
        [t.agent.flatMap { $0.isEmpty ? nil : (t.isInbound ? V4.node("task.from", $0) : V4.pages("task.for", $0)) }, V4.pages(t.v4StateKey)].compactMap { $0 }.joined(separator: " · ")
    }

    /// How long the task has run ("Elapsed 2 hours"). The step count is the Steps pill of the task screen (4.1 T4), not a gauge here.
    private func elapsedLine(_ t: TaskRecord) -> some View {
        let end = t.isOpen ? session.now : t.updatedAt
        let line = V4.pages("task.elapsed", PageFormat.elapsed(max(0, end.timeIntervalSince(t.createdAt))))
        return Text(line).hiType(.caption, script: .of(line)).foregroundStyle(Color.sh.mutedForeground)
    }

    private func steps(_ t: TaskRecord) -> some View {
        ShCollapsible(isOpen: stepsOpenBinding ?? $stepsOpen) {
            PageLabel(V4.pages("task.steps"))
        } content: {
            ShItemGroup(spacing: 4) {
                ForEach(Array(t.steps.enumerated()), id: \.offset) { _, s in
                    ShItem(variant: .default, size: .xs) {
                        ShItemMedia(.icon(Self.icon(s.state)))
                        ShItemContent { ShItemTitle(s.title) }
                    }
                }
            }
        }
    }

    static func icon(_ s: TaskStep.State) -> LucideIcon {
        switch s {
        case .pending: .circleDashed
        case .running: .loaderCircle
        case .waiting: .hourglass
        case .done: .circleCheck
        case .failed: .circleAlert
        }
    }

    private func result(_ text: String) -> some View {
        HiTextStack(.caption, above: .body) {
            PageLabel(V4.pages("task.result"))
            MarkdownTextBlocks(text: text)
                .padding(.leading, 16)
                .overlay(alignment: .leading) { ShSeparator(vertical: true) }
        }
    }

    /// *Retry* of a failed task. Stopping an open task is *Stop* in the task menu of the task screen (3.3, `task.menu.stop`); the
    /// drawer shown alone keeps its *Cancel*.
    @ViewBuilder private func footer(_ t: TaskRecord) -> some View {
        if t.state == .failed {
            ShDrawerFooter {
                ShButton(V4.pages("task.retry"), variant: .outline) {
                    Task { _ = await session.hub?.retry(taskID: t.id); await load() }
                }
            }
        } else if t.isOpen, !embedded {
            ShDrawerFooter {
                ShButton(V4.pages("task.cancel"), variant: .ghost) {
                    Task {
                        if t.isLive { await session.hub?.cancel(taskID: t.id) } else { session.hub?.withdraw(t.id) }
                        session.menu.close(.task(taskID))      // pushed: the cancelled task's screen closes, on whichever tab holds it
                    }
                }
            }
        }
    }
}
