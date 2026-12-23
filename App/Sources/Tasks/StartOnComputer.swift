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
    static let steer = "steer"
}

/// The phone's side of contract 1.3, in one place.
@MainActor
enum TaskLink {
    /// The features the computer's Inbox declared (empty when it is not paired or older than 1.3).
    static func features(of aid: String) -> Set<String> {
        guard let c = InboxWiring.center else { return [] }
        return Set(c.features(of: aid))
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

    enum StartResult: Equatable { case started, refused, unavailable }

    static func start(_ aid: String, text: String, project: String?) async -> StartResult {
        guard let c = InboxWiring.center else { return .unavailable }
        let outcome = await c.startTask(inbox: aid, text: text, project: project)
        switch outcome {
        case .started: return .started
        case .refused: return .refused
        case .unavailable: return .unavailable
        @unknown default: return .unavailable
        }
    }

    /// The task screen shows a session or task of `aid` (nil `ref`: it left). With `live` the screen follows waiting reads and shows a
    /// new step within 5 s; without it nothing changes, and today's refresh intervals apply (0.2).
    static func follow(_ ref: String?, inbox aid: String?) async {
        guard let aid, isLive(aid), let c = InboxWiring.center else { return }
        await c.watchLive(ref)
    }

    /// The computer's runtime takes a message into the running step (*Stop and send*, "Will be read at the next step.", D3). No Inbox
    /// declares it to a phone yet, so both stay absent for tasks of other computers until one does (0.2).
    static func steers(_ aid: String?) -> Bool {
        guard let aid else { return false }
        return features(of: aid).contains(TaskFeature.steer)
    }

    /// Tells the computers that declared `presence` what this phone shows (focus: the session or task on screen), so a result of the
    /// task on screen does not alert the phone again.
    static func presence(visible: Bool, focus: String?) async {
        guard let c = InboxWiring.center, c.peers.contains(where: { features(of: $0.aid).contains(TaskFeature.presence) }) else { return }
        await c.reportPresence(visible: visible, focus: focus)
    }

    /// Subtask counts of a session (contract 1.3 `children`), shown only when the computer declares `subtasks`. Lane ia-h4 decodes the
    /// session's `children`; until that member exists the phone has no count, and the pill stays absent (0.2).
    static func subtasks(of s: InboxSession) -> (working: Int, done: Int)? {
        guard features(of: s.inbox).contains(TaskFeature.subtasks) else { return nil }
        return nil
    }

    /// The parent of a child session (contract 1.3 `parent`; rule M6). Read from the decoded session once lane ia-h4 provides it.
    static func parent(of s: InboxSession) -> String? {
        guard features(of: s.inbox).contains(TaskFeature.subtasks) else { return nil }
        return nil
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
    private static let storedKey = "home.sendTo"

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
        let raw = UserDefaults.standard.string(forKey: storedKey) ?? "hi"
        if raw == "note" { return .note }
        if raw.hasPrefix("computer:") {
            let id = String(raw.dropFirst("computer:".count))
            if let c = computers(session).first(where: { if case .computer(let cid, _, _) = $0 { return cid == id }; return false }) { return c }
        }
        return .hi
    }

    static func store(_ t: SendTarget) { UserDefaults.standard.set(t.storageID, forKey: storedKey) }
}

// MARK: - Tasks being started

/// Tasks sent to a computer over contract 1.3 until the computer lists them (3.5): "Sending…" under Working, or Failed with the reason.
@MainActor @Observable
final class PendingStarts {
    static let shared = PendingStarts()

    struct Item: Identifiable, Hashable {
        enum State: Hashable { case sending, refused, unavailable }
        var id: String
        var computerID: String
        var computer: String
        var text: String
        var project: String?
        var state: State
        var at: Date
    }

    private(set) var items: [Item] = []

    func item(_ id: String) -> Item? { items.first { $0.id == id } }
    func add(_ i: Item) { items.insert(i, at: 0) }
    func set(_ id: String, _ s: Item.State) { if let i = items.firstIndex(where: { $0.id == id }) { items[i].state = s } }
    func remove(_ id: String) { items.removeAll { $0.id == id } }

    /// The rows of these tasks for the lists.
    func rows(now: Date) -> [HiTaskRow] {
        items.map { i in
            let failed = i.state != .sending
            let reason = i.state == .refused ? V4.tasks("start.refused") : V4.tasks("start.unavailable", i.computer)
            return HiTaskRow(id: i.id, source: .inboxTask, title: i.text, place: i.computer, placeID: i.computerID, project: i.project,
                             derived: DerivedTaskState(state: failed ? .failed : .working), openRequests: 0,
                             step: nil, notSent: nil, date: i.at, unread: false, pinned: false,
                             note: failed ? V4.tasks("task.notStarted", reason) : V4.tasks("task.sending"))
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
            PendingStarts.shared.add(.init(id: pid, computerID: id, computer: name, text: t, project: project?.name, state: .sending, at: session.now))
            Task {
                let r = await TaskLink.start(id, text: t, project: project?.id)
                switch r {
                case .started:
                    await InboxWiring.center?.refreshSessions()
                    PendingStarts.shared.remove(pid)
                    session.refreshToday()
                case .refused: PendingStarts.shared.set(pid, .refused); HiHaptics.error()
                case .unavailable: PendingStarts.shared.set(pid, .unavailable); HiHaptics.error()
                }
            }
            return pid
        }
        guard let hub = session.hub else { return nil }
        let d = hub.draftTask(from: nil, text: t)
        hub.setAgent(d.id, name)
        Task {
            _ = await hub.submit(d)
            session.refreshToday()
        }
        return d.id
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
