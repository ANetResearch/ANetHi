import Foundation
import HiCore
import HiDesign
import Observation
import SwiftUI

// One task row on the phone (ia-spec 2.3.2 and 3.2): Home's Working and Recent, All tasks and a computer's tasks read the same rows,
// built from every source (vault tasks, Inbox tasks, Inbox sessions, runs of Hi), merged by `TaskMerge` (M5, M6) and stated by
// `deriveTaskState` (4.2).

/// One row: what the list shows of a task.
struct HiTaskRow: Identifiable, Hashable {
    var id: String
    var source: TaskRowSource
    var title: String
    /// "This phone" or the computer's name.
    var place: String
    /// The computer's id for the filter (an Inbox AID or a hub agent's name); "phone" for this phone.
    var placeID: String
    var project: String?
    var derived: DerivedTaskState
    var openRequests: Int
    /// The current step ("Step 3 of 5"), or what the run of Hi does now.
    var step: String?
    /// Why a task queued on the phone was not sent; such a task is listed under Working and is not counted (3.2).
    var notSent: String?
    var date: Date
    var unread: Bool
    var pinned: Bool
    /// A line that replaces the detail (a task being started: "Sending…", "Not started: …").
    var note: String? = nil
    /// A vault task queued on the phone (`TaskRecord.State.queued`): *Send all* sends it once a computer is paired (P7).
    var queued = false
    /// Subtasks that work or wait (contract 1.3 `children`, with the computer's `subtasks` feature).
    var subtasksWorking = 0
    /// The steps of the task's plan (`TaskStepCount`): the same count as the task screen's Steps pill.
    var stepCount: TaskStepCount? = nil

    var state: TaskDisplayState { derived.state }

    /// One detail, in the order of precedence of 2.3.2: requests, subtasks working, the step, Can continue; "Not sent: …" for a task
    /// queued on the phone.
    var detail: String? {
        if let note { return note }
        if let notSent { return V4.tasks("home.detail.notSent", notSent) }
        if state == .needsYou, openRequests > 0 { return openRequests == 1 ? V4.tasks("task.requests.one") : V4.tasks("task.requests", openRequests) }
        if subtasksWorking > 0, state == .working || state == .needsYou {
            return subtasksWorking == 1 ? V4.tasks("task.subtasksWorking.one") : V4.tasks("task.subtasksWorking", subtasksWorking)
        }
        if let step, state == .working || state == .needsYou { return step }
        if derived.canContinue { return V4.tasks(TaskDisplayState.canContinueKey) }
        return nil
    }

    /// "{place} · {project} · {detail}"
    var placeLine: String {
        [place, project, detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Neutral state icons (2.3.2): Needs you, Working (static with reduced motion), Done, Failed.
    func icon(reduceMotion: Bool) -> LucideIcon { state.icon(reduceMotion: reduceMotion) }
}

extension TaskDisplayState {
    /// The one icon of each state (2.3.2, integrator decision 3), on Home, All tasks and a computer's screen: Needs you `circle-dot`,
    /// Working `loader` (static `circle-dashed` with reduced motion), Done `circle-check`, Failed `circle-x`. Neutral, never red.
    func icon(reduceMotion: Bool) -> LucideIcon {
        switch self {
        case .needsYou: .circleDot
        case .working: reduceMotion ? .circleDashed : .loaderCircle
        case .done: .circleCheck
        case .failed: .circleX
        }
    }
}

/// One count of a task's steps (4.1 T4), read by the Steps pill, the row's "Step 3 of 5" and All tasks, so they never disagree. The
/// steps are the items of the task's plan: the waiting line an Inbox adds while a request is open is not one of them. The current step
/// is the first that is not done; when all are done it is the last.
nonisolated struct TaskStepCount: Hashable, Sendable {
    var current: Int
    var total: Int

    static func of(_ steps: [TaskStep]) -> TaskStepCount? {
        let plan = steps.filter { $0.state != .waiting }
        guard !plan.isEmpty else { return nil }
        let done = plan.filter { $0.state == .done }.count
        return TaskStepCount(current: min(plan.count, done + 1), total: plan.count)
    }
}

// MARK: - Loading

/// The vault and Inbox data the rows are built from. One load serves Home, All tasks and a computer's tasks.
@MainActor @Observable
final class TaskListModel {
    var tasks: [TaskRecord] = []
    /// Waiting approvals of the vault, by the id of their task.
    var approvalsByTask: [String: Int] = [:]
    var sessions: [InboxSession] = []
    var loaded = false
    /// Tasks that ended within this many days are loaded (Recent is 7 days; All tasks shows Earlier).
    static let days: Double = 90

    func load(_ session: NoteSession) async {
        let vault = session.store.vault
        let since = session.now.addingTimeInterval(-Self.days * 86_400)
        let (t, a) = await Task.detached { () -> ([TaskRecord], [String: Int]) in
            let open = (try? vault.tasks(states: [.draft, .queued, .sent, .running])) ?? []
            let ended = (try? vault.tasks(states: [.done, .failed, .cancelled], from: since)) ?? []
            var map: [String: Int] = [:]
            for ap in (try? vault.approvals(states: [.waiting], from: since)) ?? [] { map[ap.taskID, default: 0] += 1 }
            return (open + ended, map)
        }.value
        tasks = t.filter { !$0.isHarnessInternal }      // `hrun_` pseudo tasks only carry approvals of runs of Hi (D6)
        approvalsByTask = a
        sessions = InboxWiring.center?.sessions() ?? []
        loaded = true
    }

    /// A key that changes whenever a source changes: views reload with `.task(id:)`.
    static func refreshKey(_ session: NoteSession) -> String {
        "\(session.entries.count)-\(session.hub?.revision ?? 0)-\(InboxWiring.center?.revision ?? 0)-\(session.localAgent.runs.count)"
    }
}

// MARK: - Building rows

@MainActor
enum TaskRowsBuilder {
    /// Every row the phone shows, merged and newest first; archived rows are left out, pinned rows lead.
    static func rows(session: NoteSession, model: TaskListModel, marks: TaskMarks = .shared) -> [HiTaskRow] {
        let center = InboxWiring.center
        let turns = center?.turnTaskRefs() ?? []
        let now = session.now
        var built: [String: HiTaskRow] = [:]
        var candidates: [TaskRowCandidate] = []

        func add(_ r: HiTaskRow, turnOf: String? = nil, parent: String? = nil) {
            if marks.isArchived(r.id) { return }
            built[r.id] = r
            candidates.append(TaskRowCandidate(key: TaskRowKey(place: r.placeID, source: r.source, id: r.id), turnOf: turnOf, parent: parent, date: r.date))
        }

        for t in model.tasks {
            let source = TaskRowSource.of(id: t.id)
            let open = source == .inboxTask ? (center?.store.requests(taskRef: t.id).filter { $0.state == .open && $0.expiresAt > now }.count ?? 0)
                                            : (model.approvalsByTask[t.id] ?? 0)
            let derived = deriveTaskState(TaskStateInput.vaultTask(t.state, openRequests: open))
            let peer = source == .inboxTask ? center?.peer(forTask: t.id) : nil
            let place = peer?.name ?? InboxMapping.nonEmptyText(t.agent) ?? V4.tasks("place.computer")
            let placeID = peer?.aid ?? InboxMapping.nonEmptyText(t.agent) ?? "computer"
            // A task this phone is still starting is the start's row (`PendingStarts`), not a second one.
            if source == .inboxTask, let aid = peer?.aid, PendingStarts.shared.shadows(title: t.title, inbox: aid) { continue }
            var notSent: String?
            if t.state == .queued || t.state == .draft { notSent = notSentReason(session) }
            let turnOf = turns.contains(t.id) ? center?.session(forTask: t.id)?.id : nil
            let note = source == .inboxTask ? TaskLink.startNote(ofTask: t.id, computer: place) : nil
            let project = source == .inboxTask ? InboxMapping.nonEmptyText(center?.taskMeta(t.id)?.project) : nil
            add(HiTaskRow(id: t.id, source: source, title: t.title, place: place, placeID: placeID, project: project, derived: derived,
                          openRequests: open, step: stepLine(t), notSent: notSent, date: t.updatedAt,
                          unread: marks.isUnread(t.id, state: derived.state, changedAt: t.updatedAt), pinned: marks.isPinned(t.id),
                          note: note, queued: t.state == .queued, stepCount: TaskStepCount.of(t.steps)),
                turnOf: turnOf, parent: source == .inboxTask ? TaskLink.parent(ofTask: t.id) : nil)
        }

        for s in model.sessions {
            let latest = s.latestTaskRef.flatMap { session.hub?.task($0) }
            var open = 0
            if let c = center {
                for turn in c.turns(s.id) { open += c.store.requests(taskRef: turn.id).filter { $0.state == .open && $0.expiresAt > now }.count }
            }
            // 4.2: a subtask that works keeps its parent Working, and a subtask's open request makes it Needs you.
            let subtasks = TaskLink.subtasks(of: s)
            let childAsks = TaskLink.subtaskRequests(of: s)
            var input = TaskStateInput.inboxSession(s.info, lastTurn: latest?.state, openRequests: open + childAsks)
            if (subtasks?.working ?? 0) > 0 { input.running = true }
            let derived = deriveTaskState(input)
            let step = s.state == .working ? (InboxMapping.nonEmptyText(s.info.last?.tool) ?? InboxMapping.nonEmptyText(s.info.last?.step)) : nil
            add(HiTaskRow(id: s.id, source: .inboxSession, title: InboxSessionText.title(s), place: InboxSessionText.computer(s), placeID: s.inbox,
                          project: InboxMapping.nonEmptyText(s.info.label), derived: derived,
                          openRequests: max(open, s.info.waiting?.count ?? 0) + childAsks,
                          step: step, notSent: nil, date: s.updatedAt,
                          unread: marks.isUnread(s.id, state: derived.state, changedAt: s.updatedAt), pinned: marks.isPinned(s.id),
                          subtasksWorking: subtasks?.working ?? 0, stepCount: latest.flatMap { TaskStepCount.of($0.steps) }),
                parent: TaskLink.parent(of: s))
        }

        for r in session.localAgent.runs {
            let derived = deriveTaskState(runInput(r))
            let date = r.endedAt ?? r.startedAt
            let step = r.phase == .working ? V4.render(RunStepNames.sentence(tool: r.tool)) : nil
            add(HiTaskRow(id: r.id, source: .hiRun, title: r.text, place: V4.tasks("place.thisPhone"), placeID: "phone", project: nil, derived: derived,
                          openRequests: derived.state == .needsYou ? 1 : 0, step: step, notSent: nil, date: date,
                          unread: marks.isUnread(r.id, state: derived.state, changedAt: date), pinned: marks.isPinned(r.id)))
        }

        let merged = PendingStarts.shared.rows(now: now).filter { !marks.isArchived($0.id) } + TaskMerge.rows(candidates).compactMap { built[$0.key.id] }
        return merged.filter(\.pinned) + merged.filter { !$0.pinned }
    }

    /// Why a task queued on the phone is not sent: Hi is locked, no computer is paired, or it waits for *Send all* (P7: sending queued
    /// tasks is the owner's act).
    static func notSentReason(_ session: NoteSession) -> String { notSentReason(locked: HiLock.isOn, paired: session.isPaired) }

    static func notSentReason(locked: Bool, paired: Bool) -> String {
        if locked { return V4.tasks("home.detail.locked") }
        return paired ? V4.tasks("home.detail.ready") : V4.tasks("home.detail.noComputer")
    }

    /// A run of Hi (4.2): asking the owner is Needs you; working, waiting or paused is Working; failed or stopped is Failed.
    static func runInput(_ r: LocalAgent.Run) -> TaskStateInput {
        switch r.phase {
        case .asking: TaskStateInput(openRequests: 1, running: true)
        case .working, .waiting, .paused: TaskStateInput(running: true)
        case .done: TaskStateInput(outcome: .ok)
        case .failed: TaskStateInput(outcome: .error)
        case .stopped: TaskStateInput(outcome: .stopped)
        }
    }

    /// "Step 3 of 5" while a vault task has steps (`TaskStepCount`, the count of the Steps pill).
    static func stepLine(_ t: TaskRecord) -> String? {
        guard let c = TaskStepCount.of(t.steps) else { return nil }
        return V4.tasks("task.step", c.current, c.total)
    }

    /// The computers rows run on, for the filter of All tasks (2 or more): id and name, this phone first.
    static func places(_ rows: [HiTaskRow]) -> [(id: String, name: String)] {
        var seen = Set<String>()
        var out: [(id: String, name: String)] = []
        for r in rows.sorted(by: { ($0.placeID == "phone" ? 0 : 1, $0.place) < ($1.placeID == "phone" ? 0 : 1, $1.place) }) where seen.insert(r.placeID).inserted {
            out.append((r.placeID, r.place))
        }
        return out
    }
}

// MARK: - The row

/// `(icon) Title ......... time` over `Place · Project · detail` (2.3.2). Bold with a 6 pt strong-neutral dot while unread (U6); a pin
/// after the title when pinned. Neutral everywhere: red is never a state colour.
struct HiTaskRowView: View {
    let row: HiTaskRow
    let now: Date
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let line = row.placeLine
        let time = TaskTime.short(row.date, now: now)
        ShItem(variant: .default, size: .xs, action: action) {
            // The state icon sits on the content inset (the list pulls the row out by `HomeMetrics.rowInset`); the unread dot sits in
            // the margin before it.
            Icon(row.icon(reduceMotion: reduce), size: 16)
                .foregroundStyle(row.state == .needsYou ? Color.sh.foreground : Color.sh.mutedForeground)
                .overlay(alignment: .leading) {
                    if row.unread {
                        Circle().fill(Color.sh.foreground).frame(width: 6, height: 6).offset(x: -10)      // lint-ui:allow unread dot, strong neutral (ia-spec U6)
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(row.title).hiType(.callout, strong: row.unread, script: .of(row.title)).foregroundStyle(Color.sh.foreground).lineLimit(1)
                    if row.pinned { Icon(.pin, size: 12).foregroundStyle(Color.sh.mutedForeground) }
                    Spacer(minLength: 8)
                    Text(verbatim: time).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).monospacedDigit()
                }
                if !line.isEmpty { detailLine }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Icon(.chevronRight, size: 16).foregroundStyle(Color.sh.mutedForeground)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.a11yLabel(row, line: line, time: time))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
        .accessibilityIdentifier("task.row." + row.id)
    }

    /// "{place} · {project} · {detail}" on one line: the detail (a path, a step) is shortened in its middle, the place and project
    /// at their end only when the detail alone cannot make room.
    private var detailLine: some View {
        let head = [row.place, row.project].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        let detail = row.detail.flatMap { $0.isEmpty ? nil : $0 }
        return HStack(spacing: 0) {
            if !head.isEmpty {
                Text(detail == nil ? head : head + " · ").hiType(.caption, script: .of(head)).foregroundStyle(Color.sh.mutedForeground)
                    .lineLimit(1).layoutPriority(1)
            }
            if let detail {
                Text(detail).hiType(.caption, script: .of(detail)).foregroundStyle(Color.sh.mutedForeground)
                    .lineLimit(1).truncationMode(.middle)
            }
        }
    }
}

extension HiTaskRowView {
    /// What VoiceOver reads for a row: the title, Unread and Pinned when they apply (the dot and the pin are not read), the state, the
    /// place line and the time.
    static func a11yLabel(_ row: HiTaskRow, line: String, time: String) -> String {
        var parts = [row.title]
        if row.unread { parts.append(V4.tasks("task.a11y.unread")) }
        if row.pinned { parts.append(V4.tasks("task.a11y.pinned")) }
        parts += [V4.tasks(row.state.labelKey), line, time]
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// The time of a row (2.3.2): relative under one hour ("2m"), the clock today, the weekday this week, the date otherwise.
enum TaskTime {
    static func short(_ d: Date, now: Date, calendar: Calendar = .current) -> String {
        let s = now.timeIntervalSince(d)
        if s >= 0 && s < 3_600 { return V4.tasks("time.minutes", max(1, Int(s / 60))) }
        if calendar.isDate(d, inSameDayAs: now) { return PageFormat.time(d) }
        if s >= 0 && s < 6 * 86_400 { return d.formatted(.dateTime.weekday(.abbreviated).locale(.hi)) }
        return PageFormat.dayShort(d)
    }
}

// MARK: - Tasks not sent

/// The notice over the tasks queued on the phone (3.2 item 3), on Home and in All tasks: without a computer, "{n} tasks are not sent.
/// Pair a computer to send them. [Pair a computer]"; with one, "{n} tasks are not sent yet. [Send all]" (P7: queued tasks go out when
/// the owner says so, never by themselves). Nothing while Hi is locked (the rows say why) or when no task waits.
struct NotSentNotice: View {
    let session: NoteSession
    /// The rows of the list the notice heads.
    let rows: [HiTaskRow]
    /// After *Send all*: the list reloads.
    var onSent: () async -> Void = {}
    @State private var sendingAll = false

    var body: some View {
        let _ = LanguageModel.shared.current
        let notSent = rows.filter { $0.notSent != nil }.count
        let queued = rows.filter(\.queued).count
        if notSent > 0, !session.isPaired {
            VStack(alignment: .trailing, spacing: 8) {
                ShAlert(notSent == 1 ? V4.tasks("home.notSent.one") : V4.tasks("home.notSent", notSent), icon: .circleDashed)
                ShButton(V4.tasks("home.notSent.action"), variant: .outline, size: .sm) { session.menu.present(.pair) }
            }
        } else if queued > 0, !HiLock.isOn {
            VStack(alignment: .trailing, spacing: 8) {
                ShAlert(queued == 1 ? V4.tasks("home.queued.one") : V4.tasks("home.queued", queued), icon: .circleDashed)
                ShButton(V4.tasks("home.queued.action"), variant: .outline, size: .sm, loading: sendingAll) { sendAll() }
                    .accessibilityIdentifier("home.sendAll")
            }
        }
    }

    /// *Send all*: the tasks queued on the phone go to their computers (`CommandHub.sendAllQueued`).
    private func sendAll() {
        guard !sendingAll, let hub = session.hub else { return }
        sendingAll = true
        HiHaptics.impactLight()
        Task {
            await hub.sendAllQueued()
            session.refreshToday()
            await onSent()
            sendingAll = false
        }
    }
}

// MARK: - A section of rows

/// A labelled group of rows (Working, Recent, Earlier).
struct TaskRowSection: View {
    let session: NoteSession
    let title: String
    let rows: [HiTaskRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            PageLabel(title)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { r in
                    HiTaskRowView(row: r, now: session.now) { session.menu.openTask(r.id) }
                }
            }
            .padding(.horizontal, -HomeMetrics.rowInset)      // one content inset: the state icons under the heading
        }
    }
}
