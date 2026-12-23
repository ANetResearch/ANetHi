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
/// the ANet Local pairing. The computer's tasks stay on the computer. *New task on {name}* shows only when a screen with the computer
/// fixed renders `Route.newTask` (`RouteHost.newTaskFixesComputer`) and a source of the row takes a task (`ComputerRow.taskTarget`).
/// An id that no longer names a row (a removed computer, an old link) shows a neutral empty state.
struct ComputerScreen: View {
    let session: NoteSession
    let id: String
    @State private var directory = ANetDirectory.shared
    @State private var tasks: [ComputerTaskItem] = []
    @State private var removing = false
    @State private var busy = false

    private var row: ComputerRow? { directory.computer(id) }
    private var name: String { row?.name ?? "" }

    var body: some View {
        let _ = LanguageModel.shared.current
        PushedScreen(session: session) {
            if let r = row {
                content(r)
            } else if directory.loaded {
                gone
            }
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

    private func content(_ r: ComputerRow) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                header(r)
                if RouteHost.newTaskFixesComputer, let target = r.taskTarget {
                    ShButton(V4.shell("anet.computer.newTask", r.name), icon: .plus, variant: .outline, fill: true) {
                        session.menu.push(.newTask(computer: target))
                    }
                    .accessibilityIdentifier("anet.computer.newTask")
                }
                tasksSection
                if let hub = r.hubName {
                    AgentApprovals(session: session, name: hub, displayName: r.name)
                }
                ShButton(V4.shell("anet.computer.remove", r.name), variant: .outline, loading: busy) { removing = true }
                    .accessibilityHint(V4.shell("anet.computer.removeConfirm", r.name))
                    .accessibilityIdentifier("anet.computer.remove")
            }
            .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 8).padding(.bottom, 48)
        }
        .scrollIndicators(.hidden)
    }

    private func header(_ r: ComputerRow) -> some View {
        HiTextStack(.title, above: .caption) {
            HiText(r.name, .title, strong: true).accessibilityAddTraits(.isHeader)
            HiText(ANetDirectory.stateLine(r, now: session.now), .caption, ink: .muted)
        }
    }

    /// The row is gone: no raw id, no actions.
    private var gone: some View {
        ShEmpty(icon: .laptop, title: V4.shell("anet.computer.gone"), message: V4.shell("anet.computer.gone.d"))
            .frame(maxWidth: .infinity)
            .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 96)
            .accessibilityIdentifier("anet.computer.gone")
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

    /// Forgets every source of the row. The screen then closes on the tab that holds it, even when the owner switched tabs meanwhile.
    /// When the ANet Local pairing could not be removed (`LocalComputers.remove` returned false), the screen stays and says so.
    private func remove() {
        guard let r = row, !busy else { return }
        busy = true
        let route = Route.computer(id)
        Task {
            if let aid = r.hubAID, NodeModel.shared.computers.contains(where: { $0.aid == aid }) {
                await NodeModel.shared.unpair(aid: aid)
                await session.hub?.refreshAgents()
            }
            if let aid = r.inboxAID { await InboxWiring.center?.remove(aid) }
            var kept = false
            if let local = r.localID, let lr = LocalComputers.shared.rows.first(where: { $0.id == local }) {
                kept = !(await LocalComputers.shared.remove(lr, alsoInbox: false))
            }
            session.hub?.reload()
            session.refreshToday()
            await directory.reload(session, force: true)
            busy = false
            if kept {
                Haptics.error()
                PresenceWiring.toast(V4.node("local.settings.failed"))
                return
            }
            Haptics.success()
            session.menu.close(route)
        }
    }
}
