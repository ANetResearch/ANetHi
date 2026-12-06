import Foundation
import HiCore

/// Kernel `RunStatus` -> what the Live Activity shows (doc 17 s3, s7, s8; owner decisions D1, D5, D6 in s12.1). Pure: no ActivityKit, no clock,
/// no UI state, so every rule below is a unit test.
///
/// `PresenceState` is ambiguous in this module (the widget contract and HiCore each have one, same eight raw values): the kernel's is always `HiCore.PresenceState`.
nonisolated enum PresenceMapper {
    // MARK: D6 - which run the one activity shows

    /// needs attention > working / thinking / delegating > waiting > paused. Finished runs are never shown by selection (the bridge ends the card for those).
    static func rank(_ p: HiCore.PresenceState) -> Int {
        switch p {
        case .needsAttention: 4
        case .thinking, .working, .delegating: 3
        case .waiting: 2
        case .paused: 1
        case .completed, .failed: 0
        }
    }

    struct Selection: Equatable {
        var shown: RunStatus
        /// Other unfinished runs besides `shown`.
        var others: Int
    }

    /// `statuses` in the order the runs were first seen (oldest first): within one rank the oldest run wins, so the card does not flap between two busy runs.
    static func select(_ statuses: [RunStatus]) -> Selection? {
        let open = statuses.filter { !$0.isFinished }
        guard !open.isEmpty else { return nil }
        var best = open[0]
        for s in open.dropFirst() where rank(s.presence) > rank(best.presence) { best = s }
        return Selection(shown: best, others: open.count - 1)
    }

    // MARK: content

    struct Context {
        var place: ExecutionPlace = .localForeground
        /// The computer a delegated run waits on.
        var computerName: String?
        var networkLost = false
        var showTask = false
        var allowOnceFromLockScreen = true
        /// Risk (0 low, 1 medium, 2 high) of a waiting approval; nil when unknown.
        var approvalRisk: (String) -> Int? = { _ in nil }
        /// The run whose Stop was tapped once and waits for the second tap (doc 17 s7.4).
        var stopArmedRun: String?
        /// "Reading page 2": which time the run is in its current counted step (`PresenceStepTally`); nil = say it without a number.
        var stepOrdinal: (RunStatus) -> Int? = { _ in nil }
        var now = Date()
    }

    static func appState(_ p: HiCore.PresenceState) -> PresenceState { PresenceState(rawValue: p.rawValue) ?? .waiting }

    static func queuedInForeground(_ s: RunStatus, _ c: Context) -> Bool {
        s.presence == .waiting && s.step == .queued && c.place == .localForeground && !c.networkLost
    }

    /// What the card says for `s`. `others` = other unfinished runs.
    static func content(for s: RunStatus, others: Int, _ c: Context) -> AgentPresenceAttributes.ContentState {
        var state = appState(s.presence)
        // The place is honest first: when nothing executes here any more, the card must not say "working".
        let suspended = c.place == .suspendedCheckpointed
        if suspended, state.isRunning { state = .waiting }
        // Queued while the app is on screen means "about to be driven" (autoStart picks it up within milliseconds): saying "Waiting to
        // continue" for that blink made the card flap waiting / thinking at every start and resume.
        if Self.queuedInForeground(s, c) { state = .thinking }

        var approval: String?, risk = 0
        if s.presence == .needsAttention, case .approval(let id) = s.step, c.allowOnceFromLockScreen, let r = c.approvalRisk(id) {
            approval = id; risk = r
        }
        // A failed run gets no bar: its "planned" equals "done" at the end, and a full bar reads as success.
        let progress: AgentPresenceAttributes.ContentState.Progress? = s.presence == .failed ? nil : (s.progress.done > 0 || s.isFinished)
            ? .init(done: s.progress.done, total: max(s.progress.planned, s.progress.done)) : nil
        // Where code runs, not where the task is headed: `send_task` is executed by this phone (it drafts a task for the computer), and no
        // hand-off exists yet (G3), so a delegating run is still "On this iPhone". `delegatedRemote` is shown only once the place really is remote.
        let place = PlaceTracker.presencePlace(c.place, computer: c.computerName)
        // The badge already says Thinking; "Working on your task / Working on it" said the same thing twice.
        // Same for a finished run: "Your task is done / Done".
        let thinkingOnly = (state == .thinking && (s.step == .model || Self.queuedInForeground(s, c))) || s.step == .finished(.done)
        return AgentPresenceAttributes.ContentState(
            state: state, taskTitle: PresenceCopy.title(s, state: state, showTask: c.showTask),
            stepLine: thinkingOnly ? "" : PresenceCopy.step(s, place: c.place, networkLost: c.networkLost, ordinal: c.stepOrdinal(s)),
            progress: progress, place: place, runID: s.run.raw, updatedAt: c.now,
            controls: .all, approvalID: approval, risk: risk, others: others,
            stopArmed: c.stopArmedRun == s.run.raw && !s.isFinished)
    }
}

/// The words (doc 17 s7.1: "title: already localized and, by default, generic"). English first, zh-Hans in `V4Home.xcstrings`.
nonisolated enum PresenceCopy {
    static func title(_ s: RunStatus, state: PresenceState, showTask: Bool) -> String {
        if showTask, case .user = s.origin {
            let t = LocalAgent.userText(fromGoal: s.goal).trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { return t }
        }
        return genericTitle(state)
    }

    /// The task line, cut to what a Lock Screen holds.
    static func clipTitle(_ text: String) -> String { PresenceLimits.clip(LocalAgent.userText(fromGoal: text), PresenceLimits.taskTitle, bytes: 200) }

    static func genericTitle(_ state: PresenceState) -> String {
        switch state {
        case .needsAttention: V4.home("presence.title.attention")
        case .paused: V4.home("presence.title.paused")
        case .completed: V4.home("presence.title.done")
        case .failed: V4.home("presence.title.failed")
        case .thinking, .working, .delegating, .waiting: V4.home("presence.title.work")
        }
    }

    /// The key of the step line (also what tests pin). `nil` = verbatim text, none.
    static func stepKey(_ s: RunStatus, place: ExecutionPlace, networkLost: Bool) -> String {
        switch s.step {
        case .model: return "run.step.think"
        case .tool(let name): return RunStepNames.keys[name].map { "run.step." + $0 } ?? "run.step.think"
        // The only delegating step today is the `send_task` tool: say what it does (drafts and sends a task to the computer through the hub).
        case .delegate(let name): return RunStepNames.keys[name].map { "run.step." + $0 } ?? "presence.step.delegate"
        case .approval: return "run.step.approval"
        case .question: return "presence.step.question"
        case .paused: return s.stopping ? "presence.step.pausing" : "presence.step.paused"
        case .sleeping: return networkLost ? "presence.step.offline" : (place == .suspendedCheckpointed ? "presence.step.later" : "presence.step.retry")
        case .queued:
            if networkLost { return "presence.step.offline" }
            return place == .suspendedCheckpointed ? "presence.step.later" : "presence.step.queued"
        case .finished(.done): return "presence.step.done"
        case .finished(.stopped): return "run.stopped"
        case .finished(.failed(let reason)): return RunStepNames.failureKey(reason)
        }
    }

    /// `ordinal`: the step's count in this run (`PresenceStepTally`), said only where the catalog has a numbered form ("Reading page 2").
    static func step(_ s: RunStatus, place: ExecutionPlace, networkLost: Bool, ordinal: Int? = nil) -> String {
        // A run the system no longer lets execute says so, whatever the kernel last did.
        if place == .suspendedCheckpointed, [.thinking, .working, .delegating, .waiting].contains(s.presence) { return V4.home("presence.step.later") }
        let key = stepKey(s, place: place, networkLost: networkLost)
        if let n = ordinal, n > 0, let numbered = numberedKeys[key] { return V4.home(numbered, n) }
        return V4.home(key)
    }

    /// Steps that repeat within one research run and read better counted. Keep it short: only steps the owner watches repeat.
    static let numberedKeys: [String: String] = ["run.step.fetch": "run.step.fetch.n"]
}

/// Counts how many times each run has entered a counted step (`PresenceCopy.numberedKeys`: today `web_fetch`), from the statuses the
/// bridge sees, so the ticker can say "Reading page 1" -> "Reading page 2". Pure, no clock. A run first seen part-way (adopted after a
/// relaunch: `progress.done > 0`) is never numbered: a count that started late would be wrong, and the plain "Reading a page" is not.
/// The payload does not grow: the number is part of the step text the card already carries.
nonisolated struct PresenceStepTally {
    static let countedTools: Set<String> = ["web_fetch"]

    private struct Run { var exact: Bool; var last: RunStep?; var counts: [String: Int] = [:] }
    private var runs: [String: Run] = [:]

    mutating func note(_ s: RunStatus) {
        let id = s.run.raw
        var r = runs[id] ?? Run(exact: s.progress.done == 0, last: nil)
        // A repeated status of the same step is not a new entry; tool -> model -> tool is.
        if s.step != r.last, case .tool(let name) = s.step, Self.countedTools.contains(name) { r.counts[name, default: 0] += 1 }
        r.last = s.step
        runs[id] = r
    }

    func ordinal(_ s: RunStatus) -> Int? {
        guard let r = runs[s.run.raw], r.exact, case .tool(let name) = s.step, Self.countedTools.contains(name) else { return nil }
        return r.counts[name]
    }

    mutating func forget(_ runID: String) { runs[runID] = nil }
}
