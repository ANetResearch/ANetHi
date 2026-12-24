import Foundation
import HiCore
import HiDesign
import Observation
import SwiftUI

// Request cards (ia-spec 3.2 item 2, 3.3, 3.4, 4.1 T3): one card per open request, the same on Home, in All requests and at the end of
// the task screen. Approvals: *Allow once*, *Allow in this task*, *Deny*; a high-risk approval needs the 0.6 s hold and offers only
// *Allow once* (rule of 1.2, `ApprovalPolicy.requiresHold`). Questions show their options and *Answer…*, which opens the question form.
// A question of Hi (a run of Hi asks the owner) opens its task, where the composer answers it.

/// What a card says of its request beside the request itself: its task, where it runs, its kind.
struct RequestInfo: Hashable {
    enum Kind: Hashable { case approval, question, plan }
    var kind: Kind
    /// The local id of the task the request belongs to (a vault task, an `inbt_` task, the session of that task, a run of Hi).
    var taskID: String?
    var taskTitle: String?
    var place: String?
    var isLocal = false

    var kindLabel: String {
        switch kind {
        case .approval: V4.tasks("kind.approval")
        case .question: V4.tasks("kind.question")
        case .plan: V4.tasks("kind.plan")
        }
    }
}

/// The open requests the owner can answer on this phone, oldest first (decision 4 of the integrator), with what each belongs to.
@MainActor @Observable
final class RequestListModel {
    private(set) var info: [String: RequestInfo] = [:]

    /// Approvals (vault and Inbox) and Inbox questions, deduplicated by id (M5), oldest first; then the questions of Hi.
    static func items(_ session: NoteSession) -> [PendingItem] {
        var seen = Set<String>()
        var out: [PendingItem] = []
        for p in session.waiting where (p.kind != .approval || session.stage.localDecisions[p.id] == nil) && seen.insert(p.id).inserted {
            out.append(p)
        }
        // The Inbox questions also when no hub lists them in the tray (the count reads the same source, so list and count agree).
        for q in InboxWiring.center?.pendingQuestions() ?? [] where seen.insert(q.id).inserted { out.append(q) }
        for r in session.localAgent.runs {
            guard case .asking(let q) = r.phase, seen.insert(r.id).inserted else { continue }
            out.append(PendingItem(id: r.id, kind: .clarify, title: q, agent: nil, risk: 0, since: r.startedAt))
        }
        // Oldest request first, whatever its source (decision 4 of the integrator): the questions of Hi take their place by age too.
        out.sort { $0.since != $1.since ? $0.since < $1.since : $0.id < $1.id }
        return out
    }

    /// The Needs you count of the phone (3.2.1): `NeedsYou.phoneCount` over the three sources of the spec (the approvals of
    /// `pendingApprovalsSorted`, the Inbox questions of `InboxCenter.pendingQuestions()` and of the pending tray, the runs of Hi that
    /// ask); queued tasks never count. The one implementation: the Home tab badge (`NoteSession.needsYouCount`) and Home read it.
    static func count(_ session: NoteSession) -> Int {
        let asking = session.localAgent.runs.compactMap { r -> String? in if case .asking = r.phase { return r.id } else { return nil } }
        let questions = session.waiting.filter { $0.kind == .clarify }.map(\.id) + (InboxWiring.center?.pendingQuestions() ?? []).map(\.id)
        return NeedsYou.phoneCount(approvals: session.pendingApprovalsSorted.map(\.id), inboxQuestions: questions, hiQuestions: asking)
    }

    /// The count over plain values (tested with the shared fixture's `phoneCount` case): approvals not decided here, then the
    /// questions of the Inboxes, then the runs of Hi that ask; queued items are not requests.
    /// The widget counts with the same function (`LiveActivityBridge.needsYouCount`), so the badge, Home and the widget agree.
    static func count(pending: [PendingItem], decided: Set<String>, askingRuns: [String]) -> Int {
        LiveActivityBridge.needsYouCount(pending, decided: decided, askingRuns: askingRuns)
    }

    func load(_ session: NoteSession, items: [PendingItem]) async {
        let vault = session.store.vault
        let center = InboxWiring.center
        var out: [String: RequestInfo] = [:]
        let vaultIDs = items.filter { $0.kind == .approval && !InboxRefs.isInbox(request: $0.id) }.map(\.id)
        // A vault approval names its task: the card says which task asks and where it runs (2.4.1), read from the vault when the
        // hub does not hold the task.
        let owners = await Task.detached { () -> [String: (task: String, title: String?, agent: String?)] in
            var map: [String: (task: String, title: String?, agent: String?)] = [:]
            for id in vaultIDs {
                guard let a = (try? vault.approval(id: id)) ?? nil else { continue }
                let t = a.taskID.hasPrefix("hrun_") ? nil : ((try? vault.task(id: a.taskID)) ?? nil)
                map[id] = (a.taskID, t?.title, t?.agent)
            }
            return map
        }.value
        for p in items {
            if p.id.hasPrefix("loc_") {
                out[p.id] = RequestInfo(kind: .question, taskID: p.id, taskTitle: session.localAgent.run(p.id)?.text, place: V4.tasks("place.thisPhone"), isLocal: true)
            } else if InboxRefs.isInbox(request: p.id), let r = center?.request(p.id) {
                let kind: RequestInfo.Kind = !r.isApproval ? .question : (r.ask?.form == InboxAsk.formPlan ? .plan : .approval)
                let turnSession = r.taskRef.flatMap { center?.session(forTask: $0) }
                var taskID = turnSession?.id ?? r.taskRef
                var title = taskID.flatMap { TaskTitle.of($0, session: session) }
                // M6: a subtask's request is listed under its parent, "{parent title} › {subtask title}".
                if let child = turnSession, let parent = TaskLink.parent(of: child) {
                    let parentTitle = TaskTitle.of(parent, session: session)
                    if let pt = parentTitle, let ct = title { title = V4.tasks("request.subtaskOf", pt, ct) } else if let pt = parentTitle { title = pt }
                    taskID = parent
                } else if let ref = r.taskRef, let meta = center?.taskMeta(ref), meta.isSubtask, let pt = meta.parentTitle {
                    title = title.map { V4.tasks("request.subtaskOf", pt, $0) } ?? pt
                    if let parent = meta.parent { taskID = parent }
                }
                let place = turnSession.map(InboxSessionText.computer) ?? center?.peers.first(where: { $0.aid == r.inbox })?.name ?? p.agent
                out[p.id] = RequestInfo(kind: kind, taskID: taskID, taskTitle: title, place: place)
            } else {
                let owner = owners[p.id]
                let taskID = owner?.task
                let local = taskID?.hasPrefix("hrun_") ?? false
                let title = local ? nil : (taskID.flatMap { session.hub?.task($0)?.title } ?? InboxMapping.nonEmptyText(owner?.title))
                let place = local ? V4.tasks("place.thisPhone") : (InboxMapping.nonEmptyText(p.agent) ?? InboxMapping.nonEmptyText(owner?.agent))
                out[p.id] = RequestInfo(kind: p.kind == .approval ? .approval : .question, taskID: local ? nil : taskID,
                                        taskTitle: title, place: place, isLocal: local)
            }
        }
        info = out
    }
}

/// One request card.
struct RequestCard: View {
    let session: NoteSession
    let item: PendingItem
    let info: RequestInfo?
    /// On the task screen the task is known: the head names the kind only.
    var inTask = false
    var onAnswered: () -> Void = {}
    @State private var busy = false
    @State private var done: String?
    @State private var error: String?

    private var risky: Bool { item.risk >= 2 || (InboxWiring.center?.request(item.id)?.ask?.isHighRisk ?? false) }
    private var isApproval: Bool { item.kind == .approval }

    var body: some View {
        let _ = LanguageModel.shared.current
        let age = TaskTime.short(item.since, now: session.now)
        ShItem(variant: .outline, size: .default) {
            ShItemContent {
                // 2.4.1: "{kind} · {task title}" with the age, then the place line, then the request itself.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(head).hiType(.caption, strong: true, script: .of(head)).foregroundStyle(Color.sh.mutedForeground).lineLimit(2)
                    Spacer(minLength: 8)
                    Text(verbatim: age).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).monospacedDigit()
                }
                HiTextStack(.caption, above: .callout) {
                    if !meta.isEmpty {
                        Text(meta).hiType(.caption, script: .of(meta)).foregroundStyle(Color.sh.mutedForeground)
                    }
                    Text(MarkdownPlain.line(item.title)).hiType(.callout, script: .of(item.title)).foregroundStyle(Color.sh.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let done {
                    Text(done).hiType(.caption, strong: true, script: .of(done)).foregroundStyle(Color.sh.foreground).padding(.top, 8)
                } else {
                    // One row when all actions fit; else the positive actions on one row and the other answer (Deny, Other answer)
                    // under them, as the mock-ups draw it; one action per row only when even that does not fit (large text sizes).
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { primaryActions; secondaryActions }
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) { primaryActions }
                            HStack(spacing: 8) { secondaryActions }
                        }
                        VStack(alignment: .leading, spacing: 8) { primaryActions; secondaryActions }
                    }
                    .padding(.top, 8)
                }
                if let error {
                    // 6.1: the error line is muted text, never red (red is not a state colour).
                    Text(error).hiType(.caption, script: .of(error)).foregroundStyle(Color.sh.mutedForeground)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("request.error")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("request." + item.id)
    }

    /// "{kind} · {task title}", or the agent's name for a request no task claims (C4).
    private var head: String {
        let kind = info?.kindLabel ?? (isApproval ? V4.tasks("kind.approval") : V4.tasks("kind.question"))
        if inTask { return kind }
        let owner = info?.taskTitle ?? item.agent
        return [kind, owner].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The place, how long it waits, and when it expires.
    private var meta: String {
        var parts: [String] = []
        if !inTask, let p = info?.place, !p.isEmpty { parts.append(p) }
        if let exp = item.expiresAt { parts.append(V4.pages("approvals.expires", PageFormat.long(exp.timeIntervalSince(session.now)))) }
        return parts.joined(separator: " · ")
    }

    // MARK: Actions

    private var isPlan: Bool { info?.kind == .plan }

    /// The answers that act: *Allow once* and *Allow in this task* (or the hold, or *Accept plan*); a question's options or *Answer…*.
    @ViewBuilder private var primaryActions: some View {
        if isApproval {
            if risky {
                HoldToApproveButton(title: V4.tasks("request.hold"), menu: session.menu) { decide(true, scope: .once) }
            } else if isPlan {
                // A plan is accepted as a whole (6.1 *Accept plan*); it has no task scope.
                ShButton(V4.tasks("request.acceptPlan"), variant: .default, size: .sm, loading: busy) { decide(true, scope: .once) }
                    .accessibilityIdentifier("request.acceptPlan")
            } else {
                ShButton(V4.tasks("request.allowOnce"), variant: .default, size: .sm, loading: busy) { decide(true, scope: .once) }
                    .accessibilityIdentifier("request.allowOnce")
                if let scope = taskScope {
                    ShButton(V4.tasks("request.allowTask"), variant: .outline, size: .sm) { decide(true, scope: scope) }
                        .accessibilityIdentifier("request.allowTask")
                }
            }
        } else if item.id.hasPrefix("loc_") {
            ShButton(V4.tasks("requests.answer"), variant: .default, size: .sm) { session.menu.openTask(item.id) }
        } else if quickOptions.isEmpty {
            answerButton
        } else {
            ForEach(quickOptions, id: \.index) { o in
                ShButton(o.label, variant: .outline, size: .sm, loading: busy) { choose(o.index) }
            }
        }
    }

    /// The other answer: *Deny* of an approval; *Other answer* beside a question's options.
    @ViewBuilder private var secondaryActions: some View {
        if isApproval {
            ShButton(V4.tasks("request.deny"), variant: .ghost, size: .sm) { decide(false, scope: .once) }
                .disabled(busy)
                .accessibilityIdentifier("request.deny")
        } else if !item.id.hasPrefix("loc_"), !quickOptions.isEmpty {
            answerButton
        }
    }

    /// With options shown, the form is for another answer (6.1 *Other answer*); without, it is the way to answer.
    private var answerButton: some View {
        ShButton(V4.tasks(quickOptions.isEmpty ? "requests.answer" : "request.otherAnswer"), variant: quickOptions.isEmpty ? .default : .ghost, size: .sm) {
            session.menu.openRequest(item.id, isQuestion: true)
        }
        .accessibilityIdentifier("request.answer")
    }

    /// *Allow in this task*: the scope the request allows (an Inbox request's `session` scope, a vault approval's `task` scope).
    private var taskScope: ApprovalScope? {
        if InboxRefs.isInbox(request: item.id) {
            guard let inbox = session.hub?.inbox else { return nil }
            let s = inbox.scopes(for: item.id, channel: .inApp)
            if s.contains(.session) { return .session }
            return s.contains(.task) ? .task : nil
        }
        return item.id.hasPrefix("hrun_") ? nil : .task
    }

    /// A single-choice question of an Inbox shows up to three options as buttons; other forms open the question form.
    struct QuickOption: Hashable { var index: Int; var label: String }

    private var quickOptions: [QuickOption] {
        guard let a = InboxWiring.center?.request(item.id)?.ask, !a.isHighRisk else { return [] }
        let form = a.form ?? ""
        guard form != InboxAsk.formQuestions, form != InboxAsk.formMulti, a.freeBytes == 0 || !a.options.isEmpty else { return [] }
        let opts = a.options.indices.filter { $0 != a.deny }.map { QuickOption(index: $0, label: a.options[$0]) }
        return opts.count <= 3 ? opts : []
    }

    private func decide(_ allow: Bool, scope: ApprovalScope) {
        guard !busy else { return }
        busy = true; error = nil
        if allow { HiHaptics.success() }
        let at = PageFormat.time(session.now)
        Task {
            var ok = true
            if let hub = session.hub, !session.isFixture {
                let o = await hub.resolve(item.id, allow ? .allow : .deny, scope: allow ? scope : .once, channel: .inApp)
                if case .refused(let r) = o {
                    ok = false
                    error = RequestRefusalCopy.text(r, place: info?.place ?? item.agent)
                }
                session.refreshToday()
            } else {
                await session.decide(item.id, allow: allow)
            }
            busy = false
            guard ok else { HiHaptics.error(); return }
            done = !allow ? V4.tasks("request.done.denied", at) : (scope == .once ? V4.tasks("request.done.allowedOnce", at) : V4.tasks("request.done.allowedTask", at))
            onAnswered()
        }
    }

    private func choose(_ i: Int) {
        guard !busy, let c = InboxWiring.center else { return }
        busy = true; error = nil
        let at = PageFormat.time(session.now)
        Task {
            let o = await c.answer(item.id, .choose(choice: i, choices: nil, text: nil, values: nil))
            busy = false
            session.refreshToday()
            switch o {
            case .accepted:
                HiHaptics.success()
                done = V4.tasks("request.done.answered", at)
                onAnswered()
            default:
                HiHaptics.error()
                error = InboxFeedback.message(o)
            }
        }
    }
}

/// Why an answer to a request did not apply, in the owner's terms: the same words for an approval of the phone, of a hub task and of
/// an Inbox (only "not responding" names the computer).
@MainActor
enum RequestRefusalCopy {
    static func text(_ r: ApprovalRefusal, place: String?) -> String {
        switch r {
        case .notFound, .notWaiting: V4.tasks("request.refused.gone")
        case .expired: V4.tasks("request.refused.expired")
        case .needsHold: V4.tasks("request.refused.needsHold")
        case .scopeNotAllowed: V4.tasks("request.refused.scope")
        case .authFailed: V4.tasks("request.refused.auth")
        case .unavailable: V4.tasks("start.unavailable", place.flatMap { $0.isEmpty ? nil : $0 } ?? V4.tasks("place.computer"))
        }
    }
}

// MARK: - Press and hold to allow (0.6 s, `ApprovalPolicy.requiresHold`)

/// `ShProgress(.ring)` fills in 0.6 s, the haptics tighten, success at the end; letting go cancels. VoiceOver and Switch Control: two
/// activations (the first arms, the second confirms).
struct HoldToApproveButton: View {
    let title: String
    let menu: MenuState
    let onConfirm: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var progress: Double = 0
    @State private var ticker: Task<Void, Never>?
    @State private var armed = false

    /// The hold of ia-spec 1.2 (one hold of 0.6 s on both apps, `hik:HiCore/Agent/ApprovalModel.swift`).
    static let duration = 0.6

    init(title: String, menu: MenuState, onConfirm: @escaping () -> Void) {
        self.title = title; self.menu = menu; self.onConfirm = onConfirm
        #if DEBUG
        _progress = State(initialValue: DebugScenes.pauseFraction("hold-approve") ?? 0)
        #endif
    }

    var body: some View {
        ShButton(variant: .outline, size: .default, action: {}) {
            HStack(spacing: 8) {
                ShProgress(value: progress, style: .ring(diameter: 18))
                Text(armed ? V4.pages("approve.again") : title)
            }
        }
        .allowsHitTesting(false)
        .overlay {
            Color.clear.contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in begin() }.onEnded { _ in cancel() })
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(armed ? V4.pages("approve.again") : title)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("request.hold")
        .accessibilityAction { activateAssistive() }
    }

    private func begin() {
        guard ticker == nil else { return }
        menu.holdingApprove = true
        let start = ProcessInfo.processInfo.systemUptime
        ticker = Task { @MainActor in
            var last = 0.0
            while !Task.isCancelled {
                let t = ProcessInfo.processInfo.systemUptime - start
                let p = min(1, t / Self.duration)
                progress = p
                if t - last >= 0.10 - 0.06 * p { if !reduce { Haptics.select() }; last = t }
                if p >= 1 {
                    Haptics.success()
                    finish()
                    onConfirm()
                    return
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func cancel() {
        guard ticker != nil else { return }
        ticker?.cancel()
        finish()
        withAnimation(Motion.td.smoothOut(Motion.td.quick)) { progress = 0 }
    }

    private func finish() {
        ticker = nil
        menu.holdingApprove = false
    }

    private func activateAssistive() {
        if armed { armed = false; onConfirm(); return }
        armed = true
        Task { @MainActor in try? await Task.sleep(for: .seconds(5)); armed = false }
    }
}

extension NoteSession {
    /// The Needs you count of the phone (ia-spec 3.2.1): the badge of the Home tab (`V4Root`) and the count on Home.
    var needsYouCount: Int { RequestListModel.count(self) }
}
