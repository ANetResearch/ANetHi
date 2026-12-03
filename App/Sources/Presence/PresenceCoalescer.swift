import Foundation

/// When to push the next update to the one Live Activity (doc 17 s7.2, s8.4). Pure and clock-free: callers pass `now`, so the rules are unit tests.
///
/// - First content, a different run, a change into or out of needs-attention / paused / waiting / finished, a place change, a changed approval,
///   the Stop button being armed or disarmed:
///   sent at once (the owner must not see a stale truth).
/// - Thinking <-> working <-> delegating flips: only after the new value has held for `flipHold` (a quick tool call must not flicker).
/// - Step text, progress, the "others" count: at most one update per `stepInterval`.
/// - Nothing changed: nothing is sent, except a refresh every `heartbeat` while this process still drives the run, so `staleDate`
///   (renewed by every update) does not flip a live card to "not updating" during one long request.
nonisolated struct PresenceCoalescer {
    static let stepInterval: TimeInterval = 5
    static let flipHold: TimeInterval = 1
    static let heartbeat: TimeInterval = 240

    enum Action: Equatable {
        case none
        /// Send this now. `alert`: entering needs-attention (the one update that may expand the island).
        case send(AgentPresenceAttributes.ContentState, alert: Bool)
        /// Not yet: look again at this time (call `offer` again, with the same or a newer desire).
        case wait(until: Date)
    }

    private(set) var sent: AgentPresenceAttributes.ContentState?
    private(set) var sentAt: Date?
    private var desired: AgentPresenceAttributes.ContentState?
    private var desiredSince = Date.distantPast

    /// Forget everything (the activity ended, or was replaced).
    mutating func reset() { sent = nil; sentAt = nil; desired = nil; desiredSince = .distantPast }

    /// `updatedAt` is stamped by the sender; it is not content.
    static func same(_ a: AgentPresenceAttributes.ContentState, _ b: AgentPresenceAttributes.ContentState) -> Bool {
        var x = a; x.updatedAt = b.updatedAt
        return x == b
    }

    private static func isRunningKind(_ s: PresenceState) -> Bool { s == .thinking || s == .working || s == .delegating }

    /// `canHeartbeat`: this process can still execute the run (a place that runs locally), so a refresh keeps the card honest.
    mutating func offer(_ s: AgentPresenceAttributes.ContentState, now: Date, canHeartbeat: Bool = true) -> Action {
        if desired.map({ !Self.same($0, s) }) ?? true { desired = s; desiredSince = now }
        guard let sent, let sentAt else { return .send(s, alert: false) }

        if Self.same(sent, s) {
            if canHeartbeat, now.timeIntervalSince(sentAt) >= Self.heartbeat { return .send(s, alert: false) }
            return .none
        }
        let entersAttention = s.state == .needsAttention && (sent.state != .needsAttention || sent.runID != s.runID)
        let important = s.runID != sent.runID || s.place != sent.place || s.approvalID != sent.approvalID || s.risk != sent.risk
            || s.isStopArmed != sent.isStopArmed
            // Paused and waiting say WHY in the step line (Pausing -> Stopped at a safe point, Retrying -> Waiting for the network). Held for
            // 5 s, a kill in that window left "Pausing" on the card for good (seen in the simulator E2E run).
            || (s.state == sent.state && (s.state == .paused || s.state == .waiting) && s.stepLine != sent.stepLine)
            || s.state != sent.state && !(Self.isRunningKind(s.state) && Self.isRunningKind(sent.state))
        if important { return .send(s, alert: entersAttention) }

        // minor: a flip between kinds of running, or text / progress / count only
        var at = sentAt.addingTimeInterval(Self.stepInterval)
        if s.state != sent.state { at = max(at, desiredSince.addingTimeInterval(Self.flipHold)) }
        return at <= now ? .send(s, alert: false) : .wait(until: at)
    }

    mutating func didSend(_ s: AgentPresenceAttributes.ContentState, at now: Date) { sent = s; sentAt = now }

    /// The next time `offer` could say something other than `.none` without a new desire (for the heartbeat timer).
    var nextHeartbeat: Date? { sentAt.map { $0.addingTimeInterval(Self.heartbeat) } }
}
