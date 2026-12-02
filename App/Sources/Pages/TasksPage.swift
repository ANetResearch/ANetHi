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
        .task(id: "\(session.entries.count)-\(session.hub?.revision ?? 0)") { await model.load(session) }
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

    @ViewBuilder private var list: some View {
        let rows = (tab == .active ? model.active : model.done).filter { !$0.isHarnessInternal }      // hrun_ pseudo tasks only carry approvals (D6)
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
                ForEach(rows) { t in TaskRow(task: t) { session.menu.present(.task(t.id)) } }
            }
        }
    }
}

private struct TaskRow: View {
    let task: TaskRecord
    let action: () -> Void
    var body: some View {
        ShItem(variant: .outline, size: .sm, action: action) {
            ShItemMedia(.icon(task.v4Icon))
            ShItemContent {
                ShItemTitle(task.title)
                ShItemDescription(task.v4Detail)
            }
            ShItemActions {
                
                ShBadge(V4.pages(task.v4StateKey), variant: task.v4BadgeVariant)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(task.v4Detail)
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
        VStack(alignment: .leading, spacing: 8) {
            PageLabel(V4.pages("task.result"))
            Text(text).font(.sh(.sm)).foregroundStyle(Color.sh.foreground).fixedSize(horizontal: false, vertical: true)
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
                        session.menu.drawer = nil
                    }
                }
            }
        }
    }
}
