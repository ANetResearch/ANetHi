import Foundation
import HiCore
import HiDesign
import SwiftUI

// The header of a pushed screen (ia-spec 3.1: every pushed screen shows a visible Back, chevron-left and the previous title) and the
// task header with its menu (4.1 T1, 2.5.2 as the phone supports it).

struct PushedHeader<Trailing: View>: View {
    let session: NoteSession
    let title: String
    let subtitle: String?
    let trailing: Trailing
    /// The title of the screen below, as `RouteHost` reads it from the tab that holds this screen (the same label as `BackBar`).
    @Environment(\.hiBackTitle) private var routeBackTitle

    init(session: NoteSession, title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.session = session; self.title = title; self.subtitle = subtitle; self.trailing = trailing()
    }

    var body: some View {
        let back = routeBackTitle.isEmpty ? BackTitle.previous(session) : routeBackTitle
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 0) {
                ShButton(variant: .ghost, size: .sm, action: { BackTitle.goBack(session) }) {
                    HStack(spacing: 4) {
                        Icon(.chevronLeft, size: 16)
                        Text(back).lineLimit(1)
                    }
                }
                .accessibilityLabel(V4.tasks("nav.back.a11y", back))
                .accessibilityIdentifier("nav.back")
                Spacer(minLength: 0)
                trailing
            }
            .frame(height: 44)
            .padding(.leading, HomeMetrics.contentInset - 12).padding(.trailing, 8)
            HiTextStack(.title, above: .caption) {
                Text(title).hiType(.title, strong: true, script: .of(title)).foregroundStyle(Color.sh.foreground)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)      // the conversation stays the main surface
                    .accessibilityAddTraits(.isHeader)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).hiType(.caption, script: .of(subtitle)).foregroundStyle(Color.sh.mutedForeground)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, HomeMetrics.contentInset)
        }
        .padding(.bottom, 8)
    }
}

extension PushedHeader where Trailing == EmptyView {
    init(session: NoteSession, title: String, subtitle: String? = nil) {
        self.init(session: session, title: title, subtitle: subtitle, trailing: { EmptyView() })
    }
}

/// The label of Back outside `RouteHost` (a debug scene that shows a screen alone): the title of the screen below, or the tab's name at
/// the root of a tab. Inside the tab navigation the label comes from `RouteHost` (`hiBackTitle`).
@MainActor
enum BackTitle {
    static func previous(_ session: NoteSession) -> String {
        let path = session.menu.path
        guard path.count >= 2 else { return V4.shell(session.menu.tab.titleKey) }
        switch path[path.count - 2] {
        case .requests: return V4.tasks("requests.title")
        case .allTasks: return V4.tasks("tasks.title")
        case .computer(let id): return InboxWiring.center?.peers.first(where: { $0.aid == id })?.name ?? id
        case .task(let id): return TaskTitle.of(id, session: session) ?? V4.tasks("nav.back")
        default: return V4.tasks("nav.back")
        }
    }

    /// Back: one screen down the tab's path; at the root (a screen shown outside the tab navigation), Home.
    static func goBack(_ session: NoteSession) {
        HiHaptics.selection()
        if session.menu.path.isEmpty { session.menu.openNow(.home) } else { session.menu.back() }
    }
}

/// The title of a task by its local id, from whichever source holds it.
@MainActor
enum TaskTitle {
    static func of(_ routeID: String, session: NoteSession) -> String? {
        let id = PendingStarts.shared.resolved(routeID)
        if id.hasPrefix("start_") { return PendingStarts.shared.item(id)?.text }
        if id.hasPrefix("loc_") { return session.localAgent.run(id)?.text }
        if InboxRefs.isInbox(session: id) { return InboxWiring.center?.session(id).map(InboxSessionText.title) }
        return session.hub?.task(id)?.title
    }
}

// MARK: - The task menu (2.5.2 on the phone: Pin, Mark as unread, Stop, Archive; Copy task ID is not offered on the phone)

struct TaskMenuButton: View {
    let session: NoteSession
    let row: HiTaskRow
    let canStop: Bool
    let onStop: () -> Void
    @State private var open = false
    private var marks: TaskMarks { .shared }

    var body: some View {
        ShButton(icon: .ellipsis, variant: .ghost, size: .icon) { open.toggle() }
            .accessibilityLabel(V4.tasks("nav.more"))
            .accessibilityIdentifier("task.menu")
            .shDropdownMenu(isPresented: $open, anchor: .trigger, align: .end) {
                let pinned = marks.isPinned(row.id)
                ShDropdownMenuItem(icon: .pin, title: V4.tasks(pinned ? "task.menu.unpin" : "task.menu.pin")) { marks.setPinned(row.id, !pinned) }
                if row.state == .done || row.state == .failed {
                    ShDropdownMenuItem(icon: .circleDashed, title: V4.tasks("task.menu.markUnread")) {
                        marks.markUnread(row.id)
                        session.menu.back()
                    }
                }
                // 2.5.2: one divider, then Stop (while it works) and Archive.
                ShDropdownMenuSeparator()
                if canStop {
                    ShDropdownMenuItem(icon: .stop, title: V4.tasks("task.menu.stop")) { onStop() }
                }
                ShDropdownMenuItem(icon: .archive, title: V4.tasks("task.menu.archive")) { archive() }
            }
    }

    /// How long *Undo* stays after Archive (2.5.2).
    static let undoTime: Duration = .seconds(8)

    /// Archive hides the task on this phone, with *Undo* in a toast for 8 s (2.5.2).
    private func archive() {
        let id = row.id
        marks.setArchived(id, true)
        session.menu.back()
        session.model.toaster.show(ShToast(V4.tasks("task.archived"), actionTitle: V4.tasks("task.undo"), action: { TaskMarks.shared.setArchived(id, false) }),
                                   duration: Self.undoTime)
    }
}
