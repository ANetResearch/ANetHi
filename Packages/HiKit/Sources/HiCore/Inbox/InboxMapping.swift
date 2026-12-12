import Foundation

// How messages of an ANet Inbox become what ANetHi already shows (design 6.2): an agent task is a `TaskRecord` whose steps come from the
// milestones; an approval, a confirmation or a plan is an `ApprovalRecord` (pending tray kind `approval`); a choice, a multi-select or a
// question is a pending tray item of kind `clarify`; a result ends the task; agent and owner texts are the task's conversation.
// Pure functions: no IO, unit tested.

/// Words written into the Vault (task steps, conversation lines) in the language of the moment; the app passes its own.
public struct InboxTexts: Sendable {
    public var waiting = "Waiting for you"
    public var untitled = "Agent task"
    public var started = "Started"
    public var allowed = "Allowed"
    public var denied = "Denied"
    public var answered = "Answered"
    public var expired = "Expired"
    public var withdrawn = "Withdrawn by the agent"
    public var skipped = "Skipped"
    /// `on <device>`: who decided, when it was not this phone.
    public var onDevice: @Sendable (String) -> String = { "on \($0)" }
    public var thisPhone = "this phone"
    public init() {}
}

public enum InboxMapping {
    /// `Claude Code · ink-mac`: the agent, and the computer when known.
    public static func agentLabel(agent: String?, app: String?, host: String?) -> String? {
        let who = nonEmpty(agent) ?? appName(app)
        let h = nonEmpty(host)
        switch (who, h) {
        case let (w?, h?): return w == h ? w : "\(w) · \(h)"
        case let (w?, nil): return w
        case let (nil, h?): return h
        default: return nil
        }
    }

    static func appName(_ app: String?) -> String? {
        switch app ?? "" {
        case "claude-code": "Claude Code"
        case "anet-one": "ANet One"
        case "": nil
        default: app
        }
    }

    /// The trimmed text, or nil when there is none.
    public static func nonEmptyText(_ s: String?) -> String? { nonEmpty(s) }

    static func nonEmpty(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    /// The task title: the task object's, else the message's title, else its text's first line, else a placeholder.
    public static func taskTitle(_ m: InboxMessage, texts: InboxTexts) -> String {
        if let t = nonEmpty(m.task?.title) { return t }
        if let t = nonEmpty(m.title) { return t }
        if let line = nonEmpty(m.text?.split(separator: "\n", maxSplits: 1).first.map(String.init)) { return String(line.prefix(120)) }
        return texts.untitled
    }

    /// A status's state as the task's state. `queued` stays sent; `waiting` is running with a waiting step.
    public static func taskState(status s: String) -> TaskRecord.State? {
        switch s {
        case "queued": .sent
        case "running", "waiting": .running
        case "done": .done
        case "failed": .failed
        case "cancelled", "canceled": .cancelled
        default: nil
        }
    }

    /// A result's state as the task's state.
    public static func taskState(result s: String) -> TaskRecord.State {
        switch s {
        case "done": .done
        case "cancelled", "canceled": .cancelled
        default: .failed
        }
    }

    /// The step a status names: its text, with `n of m` when it counts.
    public static func stepTitle(_ s: InboxStatus) -> String? {
        guard let step = nonEmpty(s.step) else { return nil }
        if let n = s.n, let of = s.of, of > 0 { return "\(step) (\(n)/\(of))" }
        return step
    }

    /// Applies a status to the task's steps (design 4.4: progress replaces the last step; a milestone closes the running step and opens a
    /// new one; waiting adds the waiting line; resumed closes it).
    public static func apply(_ s: InboxStatus, to steps: [TaskStep], texts: InboxTexts) -> [TaskStep] {
        var out = steps
        func closeRunning() { out = out.map { var x = $0; if x.state == .running { x.state = .done }; return x } }
        func closeWaiting() { out = out.map { var x = $0; if x.state == .waiting { x.state = .done }; return x } }
        let ev = s.ev ?? (s.state == "waiting" ? "waiting" : "milestone")
        switch ev {
        case "started":
            if let t = stepTitle(s) { closeRunning(); out.append(TaskStep(title: t, state: .running)) }
        case "step":
            guard let t = stepTitle(s) else { break }
            if let i = out.lastIndex(where: { $0.state == .running }) { out[i].title = t } else { out.append(TaskStep(title: t, state: .running)) }
        case "milestone":
            guard let t = stepTitle(s) else { break }
            closeWaiting()
            if out.last?.title == t, out.last?.state == .running { break }
            closeRunning()
            out.append(TaskStep(title: t, state: .running))
        case "waiting":
            if !out.contains(where: { $0.state == .waiting }) { out.append(TaskStep(title: texts.waiting, state: .waiting)) }
        case "resumed":
            closeWaiting()
            out.removeAll { $0.title == texts.waiting && $0.state == .done }
        default: break
        }
        if s.state == "done" { out = out.map { var x = $0; if x.state == .running || x.state == .waiting { x.state = .done }; return x } }
        return out
    }

    /// Ends the steps of a task that ended: running and waiting lines become done, or failed when the task failed or was cancelled.
    public static func finish(_ steps: [TaskStep], state: TaskRecord.State) -> [TaskStep] {
        steps.map { var x = $0; if x.state == .running || x.state == .waiting { x.state = state == .done ? .done : .failed }; return x }
    }

    /// The approval record of a request (`ApprovalRecord`): high risk and raw private content are risk 2 and need the hold.
    public static func approval(_ m: InboxMessage, id: String, taskID: String?, now: Date) -> ApprovalRecord? {
        guard let a = m.ask, a.isApproval else { return nil }
        let info = ApprovalPayloadInfo(category: a.category, detail: nonEmpty(a.detail), reason: nonEmpty(a.reason), preview: nonEmpty(a.preview))
        let created = Date(timeIntervalSince1970: TimeInterval(m.at))
        let expires = Date(timeIntervalSince1970: TimeInterval(a.expires))
        return ApprovalRecord(id: id, taskID: taskID ?? "", summary: summary(m), risk: a.isHighRisk ? 2 : min(max(a.risk, 0), 2),
                              kind: a.kind == "p0raw" ? .p0raw : .normal, payload: info.encoded(), state: expires <= now ? .expired : .waiting,
                              expiresAt: expires, createdAt: min(created, now))
    }

    /// The one line a request is shown by.
    public static func summary(_ m: InboxMessage) -> String {
        nonEmpty(m.text) ?? nonEmpty(m.title) ?? nonEmpty(m.ask?.questions?.first?.text) ?? ""
    }

    /// How a decision reads in the conversation and in the tray history.
    public static func outcome(of a: InboxAsk, choice: Int?, texts: InboxTexts) -> (state: String, line: String) {
        guard let c = choice else { return ("chosen", texts.answered) }
        if c == a.deny { return a.isApproval ? ("denied", texts.denied) : ("denied", texts.skipped) }
        if a.isApproval { return ("allowed", texts.allowed) }
        let label = c >= 0 && c < a.options.count ? a.options[c] : texts.answered
        return ("chosen", label)
    }

    // MARK: Sessions (contract 1.2)

    /// A preview of at most `bytes` bytes on one line, cut at a character boundary with an ellipsis.
    public static func preview(_ s: String?, bytes: Int = 300) -> String? {
        guard let t = nonEmpty(s) else { return nil }
        let line = t.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        guard line.utf8.count > bytes else { return line }
        return InboxPolicy.clip(line, bytes: max(0, bytes - 3)) + "…"
    }

    /// A session first seen in a message of one of its turns (before `sessions` described it).
    public static func newSession(_ sid: String, from m: InboxMessage) -> InboxSessionInfo {
        InboxSessionInfo(id: sid, thread: m.thread, app: m.task?.app, agent: m.agent, host: m.task?.host,
                         title: m.task?.origin == "system" ? nil : nonEmpty(m.task?.title), state: InboxSessionInfo.working,
                         started: m.task?.started ?? m.at, updated: m.at)
    }

    /// The session after one message about its turn `taskID`: its state, latest turn, counters and previews (what `sessions` would say).
    /// `working` while a turn runs, `waiting` while a request is open, `idle` once the turn has a result; an ended session stays ended
    /// until a turn starts again (a resumed session).
    public static func session(_ s0: InboxSessionInfo, after m: InboxMessage, taskID: String?) -> InboxSessionInfo {
        var s = s0
        var last = s.last ?? InboxSessionLast()
        let at = m.at
        s.updated = max(s.updated ?? 0, at)
        if let n = m.task?.turn {
            if n >= (s.turns ?? 0), let taskID { s.task = taskID }
            s.turns = max(s.turns ?? 0, n)
        } else if s.task == nil, let taskID {
            s.task = taskID
        }
        if s.title == nil, m.task?.origin != "system", let t = nonEmpty(m.task?.title) { s.title = t }
        var waiting = s.waiting ?? []
        func settle() { s.state = waiting.isEmpty ? InboxSessionInfo.working : InboxSessionInfo.waiting }
        switch m.kind {
        case InboxKind.status:
            guard let st = m.status else { break }
            let ev = st.ev ?? (st.state == "waiting" ? "waiting" : "milestone")
            switch st.state {
            case "done", "failed", "cancelled", "canceled":
                if s.state != InboxSessionInfo.ended { s.state = InboxSessionInfo.idle }
                last.tool = nil; waiting = []
            default:
                switch ev {
                case "started":
                    waiting = []
                    last.prompt = preview(m.task?.prompt) ?? (m.task?.origin == "system" ? nonEmpty(m.task?.title) : last.prompt)
                    last.reply = nil; last.step = nil; last.tool = nil
                    s.state = InboxSessionInfo.working
                    s.resumable = false
                case "waiting":
                    if let a = st.ask, !waiting.contains(a) { waiting.append(a) }
                    s.state = InboxSessionInfo.waiting
                case "resumed":
                    waiting = []; settle()
                case "step":
                    last.tool = stepTitle(st) ?? last.tool
                    if s.state != InboxSessionInfo.ended { settle() }
                default:
                    last.step = stepTitle(st) ?? last.step
                    if s.state != InboxSessionInfo.ended { settle() }
                }
            }
            last.at = at
        case InboxKind.ask:
            if !waiting.contains(m.id) { waiting.append(m.id) }
            s.state = InboxSessionInfo.waiting
            last.at = at
        case InboxKind.close:
            if let a = m.replyTo { waiting.removeAll { $0 == a } }
            if s.state == InboxSessionInfo.waiting { settle() }
        case InboxKind.result:
            waiting = []
            last.reply = preview(m.text) ?? last.reply
            last.tool = nil
            last.at = at
            if s.state != InboxSessionInfo.ended { s.state = InboxSessionInfo.idle }
        case InboxKind.text, InboxKind.notice:
            last.at = at
        default:
            break
        }
        s.waiting = waiting.isEmpty ? nil : waiting
        s.last = last
        return s
    }

    /// The turn after one of its messages: number, title, prompt and origin from the task object; the start, the end and the result.
    public static func turn(_ t0: InboxTurnInfo, after m: InboxMessage) -> InboxTurnInfo {
        var t = t0
        if let o = m.task {
            if let n = o.turn { t.n = n }
            if let p = nonEmpty(o.prompt) { t.prompt = p }
            if let g = nonEmpty(o.origin) { t.origin = g }
            if let title = nonEmpty(o.title) { t.title = title }
            if let s = o.started { t.started = s }
        }
        switch m.kind {
        case InboxKind.status:
            if m.status?.ev == "started" { t.started = t.started ?? m.at; t.state = "running" }
            if let st = m.status?.state, ["done", "failed", "cancelled"].contains(st) { t.state = st; t.ended = t.ended ?? m.at }
            else if t.state == nil { t.state = "running" }
        case InboxKind.ask:
            var w = t.waiting ?? []
            if !w.contains(m.id) { w.append(m.id) }
            t.waiting = w
        case InboxKind.close:
            if let a = m.replyTo { t.waiting?.removeAll { $0 == a } }
        case InboxKind.result:
            t.state = m.result?.state ?? "done"
            t.ended = m.at
            if let r = nonEmpty(m.text) { t.result = r }
            t.waiting = nil
        default:
            break
        }
        t.started = t.started ?? m.at
        return t
    }

    /// A turn's state as a task's state: ended turns are done, failed or cancelled; anything else runs.
    public static func taskState(turn s: String?, ended: Int64?) -> TaskRecord.State {
        switch s ?? "" {
        case "done", "idle", "ended", "ok": .done
        case "failed", "error": .failed
        case "cancelled", "canceled": .cancelled
        case "": (ended ?? 0) > 0 ? .done : .running
        default: (ended ?? 0) > 0 ? .done : .running
        }
    }

    /// Notification presentation by priority (design 4.4): 0 silent (in the app only), 1 a normal notification, 2 a time-sensitive one.
    public enum Presentation: String, Sendable { case silent, normal, timeSensitive }
    public static func presentation(priority: Int) -> Presentation {
        switch priority { case ..<1: .silent; case 1: .normal; default: .timeSensitive }
    }
}
