import HiCore
import HiDesign
import SwiftUI

/// The computer screen (ia-spec 3.6), pushed from the ANet tab: its state, *New task on {name}*, its tasks, *Approvals for its agent*
/// (hub agents only) and *Remove {name}* with one confirmation. Removing forgets every source of the row: the hub peer, the Inbox and
/// the ANet Local pairing. The computer's tasks stay on the computer. *New task on {name}* shows only when a source of the row takes
/// a task (`ComputerRow.taskTarget`); it pushes `Route.newTask` with that computer fixed (`NewTaskScreen`).
/// An id that no longer names a row (a removed computer, an old link) shows a neutral empty state.
struct ComputerScreen: View {
    let session: NoteSession
    let id: String
    @State private var directory = ANetDirectory.shared
    @State private var list = TaskListModel()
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
        .task(id: "\(id)-\(TaskListModel.refreshKey(session))") {
            if !directory.loaded { await directory.reload(session) }
            await list.load(session)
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
                if let target = r.taskTarget {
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

    /// The computer's tasks as Home and All tasks list them (the same rows, icons and place line): the rows whose place is one of this
    /// computer's sources (its Inbox, its hub agent), newest first, at most 20.
    @ViewBuilder private var tasksSection: some View {
        if let r = row {
            let rows = Self.rows(TaskRowsBuilder.rows(session: session, model: list), of: r)
            if !rows.isEmpty {
                TaskRowSection(session: session, title: V4.shell("anet.computer.tasks"), rows: rows)
            }
        }
    }

    /// Pure: the rows that run on a computer row, newest first, at most 20.
    static func rows(_ all: [HiTaskRow], of r: ComputerRow) -> [HiTaskRow] {
        let places = Set([r.inboxAID, r.hubName].compactMap { $0 }.filter { !$0.isEmpty })
        return Array(all.filter { places.contains($0.placeID) }.sorted { $0.date > $1.date }.prefix(20))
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
