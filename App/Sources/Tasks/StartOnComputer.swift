import Foundation
import HiCore
import HiDesign
import Observation
import SwiftUI

// Starting work on a computer from the phone (ia-spec 3.5) and the calls of contract 1.3 the task screens use (0.2).
//
// Every call into the 1.3 interface of `InboxCenter` (lane ia-h4: `features(of:)`, `projects(inbox:)`,
// `startTask(inbox:text:project:) -> InboxStartOutcome`, `watchLive(_:)`, `reportPresence(visible:focus:)`) is made in `TaskLink` below
// and nowhere else, so the app depends on that interface in one place. A control that needs a 1.3 feature appears only when the
// computer's hello declares it (0.2); without it the phone keeps today's path.

/// The contract 1.3 features the phone reads from a computer's hello.
nonisolated enum TaskFeature {
    static let start = "start"
    static let live = "live"
    static let subtasks = "subtasks"
    static let presence = "presence"
    /// Not a feature of contract 1.3 (its hello lists `live`, `presence`, `subtasks`, `start` and `delegate`), and no Inbox declares
    /// it: a computer whose runtime takes a message into the running step. *Stop and send* and "Will be read at the next step." stay
    /// absent for the tasks of other computers until a contract names this capability (ia-spec 0.2: controls appear only when they work).
    static let steer = "steer"
}

/// The phone's side of contract 1.3, in one place.
@MainActor
enum TaskLink {
    /// The features the computer's Inbox declared (empty when it is not paired or older than 1.3).
    static func features(of aid: String) -> Set<String> {
        guard let c = InboxWiring.center else { return [] }
        return c.features(of: aid)
    }

    /// The computer takes new tasks from this phone (`task.op:"new"`) and answers the `projects` query (D8).
    static func canStart(_ aid: String) -> Bool { features(of: aid).contains(TaskFeature.start) }

    /// The computer wakes waiting reads: the task screen shows a new step within 5 s.
    static func isLive(_ aid: String) -> Bool { features(of: aid).contains(TaskFeature.live) }

    /// A project a computer offers for new tasks.
    struct Project: Hashable, Identifiable {
        var id: String
        var name: String
    }

    static func projects(_ aid: String) async -> [Project] {
        guard canStart(aid), let c = InboxWiring.center else { return [] }
        let list = await c.projects(inbox: aid)
        return list.map { Project(id: $0.id, name: $0.name) }
    }

    /// How a start ended: the local id of the task the computer took, the refusal's reason code, or no answer.
    enum StartResult: Equatable {
        case started(String)
        case refused(String)
        case unavailable
    }

    static func start(_ aid: String, text: String, project: String?) async -> StartResult {
        guard let c = InboxWiring.center else { return .unavailable }
        let outcome = await c.startTask(inbox: aid, text: text, project: project)
        switch outcome {
        case .started(let id): return .started(id)
        case .refused(let code): return .refused(code)
        case .unavailable: return .unavailable
        }
    }

    /// What the task screen shows: a local session or task id (nil: an overview, or a task that is not an Inbox's). The center follows
    /// the session with waiting reads when its computer declares `live` and with today's refresh otherwise, and makes it the focus of
    /// presence; the foreground flag stays with the scene phase (`setForeground`), so leaving a task never reports the phone as away.
    /// Opening a task of an Inbox removes its result notices and the rings delivered for them (design "Audible push" 4.3.8).
    static func follow(_ ref: String?) {
        InboxWiring.center?.watchLive(ref)
        if let ref, InboxRefs.isInbox(task: ref), let client = InboxWiring.center?.client { Task { await client.opened(taskRef: ref) } }
    }

    /// The computer's runtime takes a message into the running step (*Stop and send*, "Will be read at the next step.", D3). No Inbox
    /// declares it to a phone yet, so both stay absent for tasks of other computers until one does (0.2).
    static func steers(_ aid: String?) -> Bool {
        guard let aid else { return false }
        return features(of: aid).contains(TaskFeature.steer)
    }

    /// Subtask counts of a session (contract 1.3 `children`), shown only when the computer declares `subtasks` (0.2): the subtasks that
    /// work or wait for the owner, and those done.
    static func subtasks(of s: InboxSession) -> (working: Int, done: Int)? {
        guard features(of: s.inbox).contains(TaskFeature.subtasks), let ch = s.children, ch.total > 0 else { return nil }
        return (working: ch.open, done: ch.done)
    }

    /// Open requests of a session's subtasks (they make the parent Needs you, 4.2).
    static func subtaskRequests(of s: InboxSession) -> Int { s.children?.asks.count ?? 0 }

    /// The parent of a child session (contract 1.3 `parent`, rule M6): the local id of the parent session on the same Inbox. Known
    /// whenever the session names one, whatever the features (0.2: a child is hidden when its parent is known).
    static func parent(of s: InboxSession) -> String? { s.parentRef }

    /// The parent of an agent task of an Inbox (its task object's `parent`, kept in the task meta): such a task is a subtask (M6).
    static func parent(ofTask ref: String) -> String? {
        guard let m = InboxWiring.center?.taskMeta(ref), m.isSubtask else { return nil }
        return m.parent
    }

    /// "Sending…" or "Not started: {reason}" for a task started from this phone (the task meta of lane ia-h4), nil otherwise.
    static func startNote(ofTask ref: String, computer: String) -> String? {
        guard let m = InboxWiring.center?.taskMeta(ref), m.startedHere else { return nil }
        if let code = m.refusal { return V4.tasks("task.notStarted", StartRefusalCopy.reason(code, computer: computer)) }
        return m.isSending ? V4.tasks("task.sending") : nil
    }
}

/// The owner's words for a refusal of a start (`InboxStartRefusal`, lane ia-h4), the argument of "Not started: {reason}".
@MainActor
enum StartRefusalCopy {
    static func reason(_ code: String, computer: String) -> String {
        V4.tasks(InboxStartRefusal(code: code).copyKey, computer)
    }
}

// MARK: - Where a message goes (the Send to chip)

/// The targets of the Send to chip (3.5): a note, Hi (the default), or one of the paired computers.
nonisolated enum SendTarget: Hashable, Sendable {
    case note
    case hi
    /// A computer: its id (an Inbox AID, or a hub agent's name) and its name. `inbox`: the computer takes new tasks over contract 1.3.
    case computer(id: String, name: String, inbox: Bool)

    var storageID: String {
        switch self {
        case .note: "note"
        case .hi: "hi"
        case .computer(let id, _, _): "computer:" + id
        }
    }

    var computerName: String? {
        if case .computer(_, let name, _) = self { return name }
        return nil
    }
}

@MainActor
enum SendTargets {
    nonisolated private static let storedKey = "home.sendTo"

    /// The paired computers that can take a task from this phone: hub agents, and Inboxes that declare `start`. One entry per name.
    static func computers(_ session: NoteSession) -> [SendTarget] {
        var out: [SendTarget] = []
        var names = Set<String>()
        for p in InboxWiring.center?.peers ?? [] where TaskLink.canStart(p.aid) {
            if names.insert(p.name).inserted { out.append(.computer(id: p.aid, name: p.name, inbox: true)) }
        }
        for a in session.hub?.agents ?? [] where session.isPaired {
            if names.insert(a.name).inserted { out.append(.computer(id: a.name, name: a.name, inbox: false)) }
        }
        return out
    }

    /// The last choice (the chip keeps it), or Hi when that computer is gone.
    static func stored(_ session: NoteSession) -> SendTarget {
        decode(UserDefaults.standard.string(forKey: storedKey), computers: computers(session))
    }

    static func store(_ t: SendTarget, defaults: UserDefaults = .standard) { defaults.set(t.storageID, forKey: storedKey) }

    /// The raw value `store` keeps, as read back.
    static func raw(_ defaults: UserDefaults = .standard) -> String? { defaults.string(forKey: storedKey) }

    /// A kept value read back against the computers paired now: Note, a computer that is still there, else Hi.
    nonisolated static func decode(_ raw: String?, computers: [SendTarget]) -> SendTarget {
        let raw = raw ?? "hi"
        if raw == "note" { return .note }
        if raw.hasPrefix("computer:") {
            let id = String(raw.dropFirst("computer:".count))
            if let c = computers.first(where: { if case .computer(let cid, _, _) = $0 { return cid == id }; return false }) { return c }
        }
        return .hi
    }
}

// MARK: - Tasks being started

/// Tasks sent to a computer over contract 1.3 until the computer answers (3.5): "Sending…" under Working, or Failed with the reason
/// when this phone refused before sending or the computer did not answer. The center of lane ia-h4 lists the task itself as soon as it
/// sends (`startTask`); its local id is known only from the outcome, so until then the start is this item, and the center's row for
/// the same text is left out (`shadows`). Once the computer answers, the item's id is an alias of the center's id: a screen pushed
/// on `start_…` shows that task.
@MainActor @Observable
final class PendingStarts {
    static let shared = PendingStarts()

    struct Item: Identifiable, Hashable {
        enum State: Hashable {
            case sending
            /// Refused before or by the computer, with the reason code.
            case refused(String)
            /// No answer: the task may not have arrived.
            case unavailable
        }
        var id: String
        var computerID: String
        var computer: String
        var text: String
        var project: String?
        var projectID: String?
        var state: State
        var at: Date

        var failed: Bool { state != .sending }

        /// The title the center gives the task it lists (its first line, at most 120 characters).
        var listedTitle: String { PendingStarts.listedTitle(text) }
    }

    private(set) var items: [Item] = []
    /// `start_…` -> the local id of the task the computer took (or the hub task it went to).
    private(set) var aliases: [String: String] = [:]

    func item(_ id: String) -> Item? { items.first { $0.id == id } }
    func add(_ i: Item) { items.insert(i, at: 0) }
    func set(_ id: String, _ s: Item.State) { if let i = items.firstIndex(where: { $0.id == id }) { items[i].state = s } }
    func remove(_ id: String) { items.removeAll { $0.id == id } }

    /// The start `id` became the task `to`: screens on `id` show `to` from now on.
    func resolve(_ id: String, to: String) {
        aliases[id] = to
        remove(id)
    }

    /// The id a screen shows for `id` (itself unless it is a start that became a task).
    func resolved(_ id: String) -> String { aliases[id] ?? id }

    /// A task the center lists while this phone is still sending it: the start's row stands for it.
    func shadows(title: String, inbox aid: String) -> Bool {
        items.contains { $0.state == .sending && $0.computerID == aid && $0.listedTitle == title }
    }

    nonisolated static func listedTitle(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let first = t.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? t
        return String(first.prefix(120))
    }

    /// The reason of a failed start, for "Not started: {reason}".
    static func reason(_ i: Item) -> String {
        switch i.state {
        case .sending: return ""
        case .refused(let code): return StartRefusalCopy.reason(code, computer: i.computer)
        case .unavailable: return V4.tasks("start.unavailable", i.computer)
        }
    }

    /// The rows of these tasks for the lists.
    func rows(now: Date) -> [HiTaskRow] {
        items.map { i in
            HiTaskRow(id: i.id, source: .inboxTask, title: i.text, place: i.computer, placeID: i.computerID, project: i.project,
                      derived: DerivedTaskState(state: i.failed ? .failed : .working), openRequests: 0,
                      step: nil, notSent: nil, date: i.at, unread: false, pinned: false,
                      note: i.failed ? V4.tasks("task.notStarted", Self.reason(i)) : V4.tasks("task.sending"))
        }
    }
}

/// Sending a task to a computer: over contract 1.3 when the computer declares `start` (with a project when chosen), otherwise
/// today's path through the command hub (a task sent to the hub agent, or queued while no computer is paired).
@MainActor
enum ComputerStart {
    /// Sends and returns the local id of the task to push (a hub task, or the pending start's id); nil when nothing was sent.
    @discardableResult
    static func send(_ session: NoteSession, to target: SendTarget, text: String, project: TaskLink.Project?) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, case .computer(let id, let name, let inbox) = target else { return nil }
        if inbox, TaskLink.canStart(id) {
            let pid = "start_" + UUID().uuidString.lowercased()
            PendingStarts.shared.add(.init(id: pid, computerID: id, computer: name, text: t, project: project?.name, projectID: project?.id,
                                           state: .sending, at: session.now))
            run(session, pid)
            return pid
        }
        return throughHub(session, agent: name, text: t)
    }

    /// Today's path: a task drafted for the hub agent `agent` and submitted (queued while no computer is paired).
    static func throughHub(_ session: NoteSession, agent: String, text: String) -> String? {
        guard let hub = session.hub else { return nil }
        let d = hub.draftTask(from: nil, text: text)
        hub.setAgent(d.id, agent)
        Task {
            _ = await hub.submit(d)
            session.refreshToday()
        }
        return d.id
    }

    /// The hub has an agent of this name (a computer paired through the hub as well).
    static func hubHasAgent(_ session: NoteSession, _ name: String) -> Bool {
        guard session.isPaired, let hub = session.hub else { return false }
        return hub.agents.contains { $0.name == name }
    }

    /// Sends the start `pid` (again, for *Retry*). `not_supported` with a project: once more without one (3.5); still refused: the hub
    /// path when the hub knows the computer. A refusal of the computer leaves the center's Failed row (with the reason in its meta),
    /// which the start then becomes. No answer: the sessions are read again before the start is shown as failed.
    static func run(_ session: NoteSession, _ pid: String) {
        guard let item = PendingStarts.shared.item(pid) else { return }
        PendingStarts.shared.set(pid, .sending)
        Task {
            var r = await TaskLink.start(item.computerID, text: item.text, project: item.projectID)
            if case .refused(let code) = r, InboxStartRefusal(code: code) == .notSupported, item.projectID != nil {
                r = await TaskLink.start(item.computerID, text: item.text, project: nil)
            }
            switch r {
            case .started(let ref):
                PendingStarts.shared.resolve(pid, to: ref)
                await InboxWiring.center?.refreshSessions()
                session.refreshToday()
            case .refused(let code):
                if InboxStartRefusal(code: code) == .notSupported, hubHasAgent(session, item.computer),
                   let hid = throughHub(session, agent: item.computer, text: item.text) {
                    PendingStarts.shared.resolve(pid, to: hid)
                    return
                }
                if let listed = listedFailure(session, item) {
                    PendingStarts.shared.resolve(pid, to: listed)
                } else {
                    PendingStarts.shared.set(pid, .refused(code))
                }
                HiHaptics.error()
            case .unavailable:
                await InboxWiring.center?.refreshSessions()
                PendingStarts.shared.set(pid, .unavailable)
                HiHaptics.error()
            }
        }
    }

    /// The Failed row the center listed for a start the computer refused: its task started here, on that computer, with that title.
    static func listedFailure(_ session: NoteSession, _ item: PendingStarts.Item) -> String? {
        guard let c = InboxWiring.center else { return nil }
        let failed = (try? session.store.vault.tasks(states: [.failed])) ?? []
        let mine = failed.filter { t in
            t.title == item.listedTitle && c.peer(forTask: t.id)?.aid == item.computerID && (c.taskMeta(t.id)?.refusal != nil)
        }
        return mine.max { $0.updatedAt < $1.updatedAt }?.id
    }

    /// *Retry* on a start that failed: the same start again, or, for a task the center lists as refused, a new start of its text
    /// (the refused one is archived on this phone). Returns the id to show.
    static func retry(_ session: NoteSession, _ id: String) -> String? {
        if PendingStarts.shared.item(id) != nil {
            run(session, id)
            return id
        }
        guard let c = InboxWiring.center, let peer = c.peer(forTask: id) else { return nil }
        let text = c.conversation(id).first(where: { $0.kind == .owner })?.text ?? session.hub?.task(id)?.title ?? ""
        let project = c.taskMeta(id)?.project.map { TaskLink.Project(id: $0, name: $0) }
        guard let next = send(session, to: .computer(id: peer.aid, name: peer.name, inbox: true), text: text, project: project) else { return nil }
        TaskMarks.shared.setArchived(id, true)
        return next
    }

    /// *Remove* on a start that failed: it leaves the lists of this phone.
    static func remove(_ id: String) {
        if PendingStarts.shared.item(id) != nil { PendingStarts.shared.remove(id) } else { TaskMarks.shared.setArchived(id, true) }
    }

    /// Whether the task `id` is a start that failed (a pending start, or the center's row of a refused start).
    static func failedStart(_ id: String) -> Bool {
        if let i = PendingStarts.shared.item(id) { return i.failed }
        guard let m = InboxWiring.center?.taskMeta(id) else { return false }
        return m.startedHere && m.refusal != nil
    }
}

// MARK: - New task on a computer (pushed, `Route.newTask`)

/// *New task on {computer}* (3.5): the computer fixed (or chosen when the route names none), Project when offered, the text, Send.
struct NewTaskScreen: View {
    let session: NoteSession
    let computer: String?
    @State private var target: SendTarget?
    @State private var projects: [TaskLink.Project] = []
    @State private var project: TaskLink.Project?
    @State private var text = ""
    @State private var choosing = false
    @State private var choosingProject = false
    @FocusState private var focused: Bool
    @Environment(\.scenePhase) private var phase

    private var targets: [SendTarget] { SendTargets.computers(session) }

    var body: some View {
        let _ = LanguageModel.shared.current
        let shown = target ?? resolved
        VStack(spacing: 0) {
            PushedHeader(session: session, title: shown?.computerName.map { V4.tasks("newTask.title", $0) } ?? V4.tasks("newTask.title.any"))
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if targets.isEmpty {
                        ShAlert(V4.tasks("newTask.noComputer"), icon: .laptop)
                        ShButton(V4.tasks("home.notSent.action"), variant: .outline, size: .sm) { session.menu.present(.pair) }
                    } else {
                        HStack(spacing: 8) {
                            if computer == nil {
                                ShButton(shown?.computerName ?? V4.tasks("tasks.filter"), icon: .laptop, variant: .outline, size: .sm) { choosing.toggle() }
                                    .shDropdownMenu(isPresented: $choosing) {
                                        ForEach(targets, id: \.self) { t in
                                            ShDropdownMenuItem(icon: .laptop, title: t.computerName ?? "", checked: t == shown) { select(t) }
                                        }
                                    }
                            }
                            if !projects.isEmpty {
                                ShButton(project?.name ?? V4.tasks("composer.project"), icon: .fileText, variant: .outline, size: .sm) { choosingProject.toggle() }
                                    .shDropdownMenu(isPresented: $choosingProject) {
                                        ShDropdownMenuItem(title: V4.tasks("place.noProject"), checked: project == nil) { project = nil }
                                        ForEach(projects) { p in
                                            ShDropdownMenuItem(title: p.name, checked: p == project) { project = p }
                                        }
                                    }
                            }
                            Spacer(minLength: 0)
                        }
                        ShInput(V4.tasks("newTask.placeholder"), text: $text, axis: .vertical, lines: 3...8, focus: $focused)
                        if let reason = unavailableReason(shown) {
                            Text(reason).hiType(.caption, script: .of(reason)).foregroundStyle(Color.sh.mutedForeground)
                                .accessibilityIdentifier("newTask.reason")
                        }
                        ShButton(V4.tasks("composer.send"), icon: .arrowUp, variant: .default, fill: true) { send(shown) }
                            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || shown == nil)
                            .accessibilityIdentifier("newTask.send")
                    }
                }
                .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 8).padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
        .background(Color.sh.background)
        .task(id: shown?.storageID ?? "") { await loadProjects(shown) }
        // Projects opened on the computer meanwhile appear when the app comes back.
        .onChange(of: phase) { _, p in if p == .active { Task { await loadProjects(target ?? resolved) } } }
    }

    /// The computer the route names (by id or name), else the chip's last computer, else the first one.
    private var resolved: SendTarget? {
        let all = targets
        if let computer {
            return all.first { t in
                if case .computer(let id, let name, _) = t { return id == computer || name == computer }
                return false
            }
        }
        let last = SendTargets.stored(session)
        if case .computer = last { return last }
        return all.first
    }

    /// Why Send stays off: the route names a computer that takes no new task from this phone (neither contract 1.3 `start` nor a
    /// hub agent of that name).
    private func unavailableReason(_ shown: SendTarget?) -> String? {
        guard shown == nil, let computer else { return nil }
        let name = InboxWiring.center?.peers.first(where: { $0.aid == computer })?.name ?? computer
        return V4.tasks("newTask.unavailable", name)
    }

    private func select(_ t: SendTarget) {
        target = t
        project = nil
    }

    private func loadProjects(_ t: SendTarget?) async {
        guard case .computer(let id, _, let inbox)? = t, inbox else { projects = []; return }
        projects = await TaskLink.projects(id)
    }

    private func send(_ t: SendTarget?) {
        guard let t else { return }
        guard let id = ComputerStart.send(session, to: t, text: text, project: project) else { return }
        text = ""
        focused = false
        HiHaptics.impactLight()
        session.menu.back()
        session.menu.openTask(id)
    }
}
