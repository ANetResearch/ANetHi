import HiCore
import HiDesign
import SwiftUI

/// One task of a computer, as the computer screen lists it: a task of Hi sent to its hub agent, an agent task of its Inbox, or a
/// session of its Inbox (contract 1.2).
nonisolated struct ComputerTaskItem: Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var state: TaskDisplayState
    var updatedAt: Date
}

/// The computer screen (ia-spec 3.6), pushed from the ANet tab: its state, *New task on {name}*, its tasks, *Approvals for its agent*
/// (hub agents only) and *Remove {name}* with one confirmation. Removing forgets every source of the row: the hub peer, the Inbox and
/// the ANet Local pairing. The computer's tasks stay on the computer.
struct ComputerScreen: View {
    let session: NoteSession
    let id: String
    @State private var directory = ANetDirectory.shared
    @State private var tasks: [ComputerTaskItem] = []
    @State private var removing = false
    @State private var busy = false

    private var row: ComputerRow? { directory.computer(id) }
    private var name: String { row?.name ?? id }

    var body: some View {
        let _ = LanguageModel.shared.current
        PushedScreen(session: session) {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    header
                    ShButton(V4.shell("anet.computer.newTask", name), icon: .plus, variant: .outline, fill: true) {
                        session.menu.push(.newTask(computer: id))
                    }
                    .accessibilityIdentifier("anet.computer.newTask")
                    tasksSection
                    if let r = row, let hub = r.hubName {
                        AgentApprovals(session: session, name: hub, displayName: r.name)
                    }
                    if row != nil {
                        ShButton(V4.shell("anet.computer.remove", name), variant: .outline, loading: busy) { removing = true }
                            .accessibilityHint(V4.shell("anet.computer.removeConfirm", name))
                            .accessibilityIdentifier("anet.computer.remove")
                    }
                }
                .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 8).padding(.bottom, 48)
            }
            .scrollIndicators(.hidden)
        }
        .task(id: "\(id)-\(session.entries.count)-\(InboxWiring.center?.revision ?? 0)") {
            if !directory.loaded { await directory.reload(session) }
            await loadTasks()
        }
        .shAlertDialog(
            isPresented: $removing,
            title: V4.shell("anet.computer.removeTitle", name), description: V4.shell("anet.computer.removeBody", name), cancel: V4.pages("common.cancel"),
            action: ShAlertAction(V4.shell("anet.device.remove"), role: .destructive) { remove() })
    }

    private var header: some View {
        HiTextStack(.title, above: .caption) {
            HiText(name, .title, strong: true).accessibilityAddTraits(.isHeader)
            HiText(row.map { ANetDirectory.stateLine($0, now: session.now) } ?? V4.shell("anet.notResponding"), .caption, ink: .muted)
        }
    }

    // MARK: Tasks

    @ViewBuilder private var tasksSection: some View {
        if !tasks.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                PageLabel(V4.shell("anet.computer.tasks"))
                ShItemGroup(spacing: 8) {
                    ForEach(tasks) { t in
                        ShItem(variant: .outline, size: .sm, action: { session.menu.openTask(t.id) }) {
                            ShItemMedia(.icon(Self.icon(t.state)))
                            ShItemContent { ShItemTitle(t.title) }
                            ShItemActions { ShBadge(V4.tasks(t.state.labelKey), variant: Self.badge(t.state)) }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    /// Neutral marks only: red is never a status colour (ia-spec 0, item 10).
    static func icon(_ s: TaskDisplayState) -> LucideIcon {
        switch s {
        case .needsYou: .hourglass
        case .working: .loaderCircle
        case .done: .circleCheck
        case .failed: .circleAlert
        }
    }

    static func badge(_ s: TaskDisplayState) -> ShBadgeVariant {
        switch s {
        case .needsYou, .working: .secondary
        case .done, .failed: .outline
        }
    }

    private func loadTasks() async {
        guard let r = row else { tasks = []; return }
        let vault = session.store.vault
        let since = session.now.addingTimeInterval(-90 * 86_400)
        let center = InboxWiring.center
        let prefix: String? = r.inboxAID.flatMap { aid in center?.peers.first { $0.aid == aid } }.map { InboxRefs.taskPrefix($0.key) }
        let turns = center?.turnTaskRefs() ?? []
        let hubName = r.hubName
        let sessions: [ComputerTaskItem] = (center?.sessions() ?? []).filter { $0.inbox == r.inboxAID }.map { s in
            let lastTurn: TaskRecord.State? = s.latestTaskRef.flatMap { ref in ((try? vault.task(id: ref)) ?? nil)?.state }
            let state = deriveTaskState(.inboxSession(s.info, lastTurn: lastTurn)).state
            return ComputerTaskItem(id: s.id, title: InboxSessionText.title(s), state: state, updatedAt: s.updatedAt)
        }
        let records = await Task.detached { () -> [ComputerTaskItem] in
            let all = (try? vault.tasks(from: since)) ?? []
            return all.filter { t in
                if t.isHarnessInternal || turns.contains(t.id) { return false }
                if InboxRefs.isInbox(task: t.id) { return prefix.map { t.id.hasPrefix($0) } ?? false }
                return hubName != nil && t.agent == hubName
            }
            .map { ComputerTaskItem(id: $0.id, title: $0.title, state: deriveTaskState(.vaultTask($0.state)).state, updatedAt: $0.updatedAt) }
        }.value
        tasks = Array((records + sessions).sorted { $0.updatedAt > $1.updatedAt }.prefix(20))
    }

    // MARK: Remove

    private func remove() {
        guard let r = row, !busy else { return }
        busy = true
        Task {
            if let aid = r.hubAID, NodeModel.shared.computers.contains(where: { $0.aid == aid }) {
                await NodeModel.shared.unpair(aid: aid)
                await session.hub?.refreshAgents()
            }
            if let aid = r.inboxAID { await InboxWiring.center?.remove(aid) }
            if let local = r.localID, let lr = LocalComputers.shared.rows.first(where: { $0.id == local }) {
                _ = await LocalComputers.shared.remove(lr, alsoInbox: false)
            }
            session.hub?.reload()
            session.refreshToday()
            await directory.reload(session)
            busy = false
            Haptics.success()
            session.menu.back()
        }
    }
}
