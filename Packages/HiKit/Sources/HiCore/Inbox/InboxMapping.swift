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

    /// Notification presentation by priority (design 4.4): 0 silent (in the app only), 1 a normal notification, 2 a time-sensitive one.
    public enum Presentation: String, Sendable { case silent, normal, timeSensitive }
    public static func presentation(priority: Int) -> Presentation {
        switch priority { case ..<1: .silent; case 1: .normal; default: .timeSensitive }
    }
}
