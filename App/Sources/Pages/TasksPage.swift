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
        case .failed: .destructive
        }
    }

    var isLive: Bool { state == .sent || state == .running }

    /// `For Mac mini · 2 of 4 steps`
    var v4Detail: String {
        var parts: [String] = []
        if let a = agent, !a.isEmpty { parts.append(isInbound ? V4.node("task.from", a) : V4.pages("task.for", a)) }
        if !steps.isEmpty { parts.append(V4.pages("task.progress", doneStepCount, steps.count)) }
        if parts.isEmpty { parts.append(V4.pages(v4StateKey)) }
        return parts.joined(separator: " · ")
    }
}

/// Tasks 页（规格 8.2）：未配对时先说实话；Active | Done 两个标签；一行一个任务，点开是 Task Drawer。
struct TasksPage: View {
    let session: NoteSession
    @State private var model = PageTasksModel()
    @State private var tab: Tab = .active

    enum Tab: Hashable { case active, done }

    private var queuedCount: Int { model.active.filter { $0.state == .queued || $0.state == .draft }.count }

    var body: some View {
        let _ = LanguageModel.shared.current
        PageScaffold(session: session, title: V4.menu("tasks")) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    notice
                    ShTabs(selection: $tab, items: [.init(.active, V4.pages("tasks.active")), .init(.done, V4.pages("tasks.done"))])
                    list
                }
                .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 8).padding(.bottom, 48)
            }
            .scrollIndicators(.hidden)
        }
        .task(id: "\(session.entries.count)-\(session.hub?.revision ?? 0)-\(InboxWiring.center?.revision ?? 0)") { await model.load(session) }
        .task { await InboxWiring.center?.refreshSessions() }      // contract 1.2: the list shown fetches the recent sessions (history)
    }

    // MARK: 配对说明（未配对：排队，不是已发出）

    @ViewBuilder private var notice: some View {
        if !session.isPaired {
            VStack(alignment: .trailing, spacing: 8) {
                ShAlert(V4.pages("tasks.unpaired.t"),
                        message: queuedCount > 0 ? V4.pages("tasks.unpaired.d", queuedCount) : V4.pages("tasks.unpaired.d0"),
                        icon: .circleDashed)
                ShButton(V4.menu("pair"), variant: .outline, size: .sm) { session.menu.present(.pair) }
            }
        } else if queuedCount > 0 {
            VStack(alignment: .trailing, spacing: 8) {
                ShAlert(V4.pages("tasks.paired.t"), message: V4.pages("tasks.paired.d", queuedCount), icon: .info)
                ShButton(V4.pages("tasks.sendall"), variant: .outline, size: .sm) {
                    Task { await session.hub?.sendAllQueued(); await model.load(session) }
                }
            }
        }
    }

    // MARK: 列表

    /// 本机运行和 ANet 任务放在一起，按最近动静排；每一行标明在哪儿做（本机 / 电脑）。
    /// An ANet Inbox's Claude Code session is one row (contract 1.2): its turns are not listed on their own. Active: working or waiting
    /// for the owner; Done: idle or ended within the week.
    private var merged: [TaskListItem] {
        let anet = (tab == .active ? model.active : model.done).filter { !$0.isHarnessInternal && !model.turns.contains($0.id) }  // hrun_ pseudo tasks only carry approvals (D6)
        let weekAgo = session.now.addingTimeInterval(-7 * 86_400)
        let local = session.localAgent.runs.filter { r in
            tab == .active ? r.isActive : (!r.isActive && (r.endedAt ?? r.startedAt) > weekAgo)
        }
        let sessions = model.sessions.filter { tab == .active ? $0.isActive : (!$0.isActive && $0.updatedAt > weekAgo) }
        return (anet.map(TaskListItem.anet) + local.map(TaskListItem.local) + sessions.map(TaskListItem.session)).sorted { $0.date > $1.date }
    }

    @ViewBuilder private var list: some View {
        let rows = merged
        if model.loaded && rows.isEmpty {
            ShEmpty {
                ShEmptyHeader {
                    ShEmptyMedia(.icon(.listTodo))
                    ShEmptyTitle(tab == .active ? V4.pages("tasks.empty.t") : V4.pages("tasks.done.empty"))
                    if tab == .active { ShEmptyDescription(V4.pages("tasks.empty.d")) }
                }
            }
            .frame(maxWidth: .infinity).padding(.top, 32)
        } else {
            ShItemGroup(spacing: 8) {
                ForEach(rows) { item in
                    switch item {
                    case .anet(let t): TaskRow(task: t) { session.menu.openTask(t.id) }
                    case .local(let r): LocalTaskRow(run: r) { session.menu.openTask(r.id) }
                    case .session(let s): InboxSessionRow(record: s, now: session.now) { session.menu.openTask(s.id) }
                    }
                }
            }
        }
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

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(spacing: 0) {
            if let r = session.localAgent.run(runID) {
                ShDrawerHeader {
                    ShDrawerTitle(r.text)
                    ShDrawerDescription([V4.pages("task.local.desc"), V4.pages(r.v4StateKey)].joined(separator: " · "))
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
                    }
                    .padding(.horizontal, HomeMetrics.contentInset).padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
                footer(r)
            } else {
                ShEmpty { ShEmptyHeader { ShEmptyMedia(.icon(.listTodo)); ShEmptyTitle(V4.pages("tasks.empty.t")) } }.frame(maxHeight: .infinity)
            }
        }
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
    @State private var task: TaskRecord?
    @State private var resultText: String?
    @State private var stepsOpen = true

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(spacing: 0) {
            if let t = task {
                ShDrawerHeader {
                    ShDrawerTitle(t.title)
                    ShDrawerDescription(statusLine(t))
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if !t.steps.isEmpty { gauge(t) }
                        if !t.steps.isEmpty { steps(t) }
                        if let r = resultText, !r.isEmpty { result(r) }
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

    // T1：Tick Gauge F11
    private func gauge(_ t: TaskRecord) -> some View {
        let done = t.doneStepCount, all = max(1, t.steps.count)
        let end = t.isOpen ? session.now : t.updatedAt
        let secs = max(0, end.timeIntervalSince(t.createdAt))
        return HiChartCard(title: V4.pages("task.gauge", done, all), subtitle: nil, source: V4.pages("task.elapsed", Self.elapsed(secs))) {
            HiTickGauge(value: Double(done) / Double(all), ticks: 10)
        }
    }

    static func elapsed(_ s: TimeInterval) -> String {
        let n = Int(s.rounded())
        return String(format: "%02d:%02d", n / 60, n % 60)
    }

    private func steps(_ t: TaskRecord) -> some View {
        ShCollapsible(isOpen: $stepsOpen) {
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

    @ViewBuilder private func footer(_ t: TaskRecord) -> some View {
        if t.state == .failed {
            ShDrawerFooter {
                ShButton(V4.pages("task.retry"), variant: .outline) {
                    Task { _ = await session.hub?.retry(taskID: t.id); await load() }
                }
            }
        } else if t.isOpen {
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
