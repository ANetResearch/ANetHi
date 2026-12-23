import Foundation

/// Which part of the phone a task row comes from (ia-spec 2.4.4, row key `{place, source, id}`): a task of the vault (a task of Hi sent
/// to a computer), an agent task of an Inbox (`inbt_`), a session of an Inbox (`inbs_`) or a run of Hi on this phone (`loc_`).
public enum TaskRowSource: String, Codable, Sendable, Hashable, CaseIterable {
    case vault
    case inboxTask = "inbox-task"
    case inboxSession = "inbox-session"
    case hiRun = "hi-run"

    /// The source of a local id, read from its prefix.
    public static func of(id: String) -> TaskRowSource {
        if id.hasPrefix("inbs_") { return .inboxSession }
        if id.hasPrefix("inbt_") { return .inboxTask }
        if id.hasPrefix("loc_") { return .hiRun }
        return .vault
    }
}

/// The identity of one row: where the task runs, its source and its local id. Two candidates with the same key are one row.
public struct TaskRowKey: Hashable, Sendable, Codable {
    /// "phone", or the computer's id (an Inbox AID or a hub agent's name).
    public var place: String
    public var source: TaskRowSource
    public var id: String
    public init(place: String, source: TaskRowSource, id: String) { self.place = place; self.source = source; self.id = id }
}

/// One candidate row before the merge rules apply.
public struct TaskRowCandidate: Hashable, Sendable {
    public var key: TaskRowKey
    /// The session this task is a turn of (an `inbt_` task of an Inbox session), when known.
    public var turnOf: String?
    /// The parent of a child session (subagents, workflow agents; contract 1.3 `parent`), when known.
    public var parent: String?
    /// Last activity: rows are listed newest first.
    public var date: Date
    public init(key: TaskRowKey, turnOf: String? = nil, parent: String? = nil, date: Date) {
        self.key = key; self.turnOf = turnOf; self.parent = parent; self.date = date
    }
}

/// The merge rules of the phone (ia-spec 2.4.4, rules M5 and M6) as pure functions, tested in `TaskMergeTests`.
///
/// - **M5** A vault row whose id starts with `inbt_` and that is a turn of a session the phone knows is that session's turn, not a row.
///   An agent task of an Inbox that belongs to no session stays a row of its own.
/// - **M6** Child sessions (every session with a parent) are never rows; their requests are listed under the parent.
/// - Candidates with the same key are one row (the newest wins); the result is sorted newest first, then by id.
public enum TaskMerge {
    /// Whether a candidate is a row, given the ids of the sessions the phone lists.
    public static func isRow(_ c: TaskRowCandidate, sessions: Set<String>) -> Bool {
        if let p = c.parent, !p.isEmpty { return false }                                         // M6
        if c.key.source == .inboxTask, let s = c.turnOf, sessions.contains(s) { return false }    // M5
        return true
    }

    /// The rows of a list: the merge rules applied, duplicates folded, newest first.
    public static func rows(_ candidates: [TaskRowCandidate]) -> [TaskRowCandidate] {
        let sessions = Set(candidates.filter { $0.key.source == .inboxSession }.map(\.key.id))
        var best: [TaskRowKey: TaskRowCandidate] = [:]
        for c in candidates where isRow(c, sessions: sessions) {
            if let b = best[c.key], b.date >= c.date { continue }
            best[c.key] = c
        }
        return best.values.sorted { $0.date != $1.date ? $0.date > $1.date : $0.key.id < $1.key.id }
    }
}

/// The unread rules of the phone (ia-spec 4.3, U1-U5) as a pure function. A task is unread when it entered Done or Failed after it was
/// last opened on this phone, or when the owner marked it unread. Needs you and Working are never unread (U2). `openedAt`: when the
/// task screen last showed this task in the foreground; nil when it was never opened, in which case `baseline` (when this phone began
/// keeping read marks) stands in, so tasks that ended before then are read.
public enum TaskUnread {
    public static func isUnread(state: TaskDisplayState, changedAt: Date, openedAt: Date?, baseline: Date, markedUnread: Bool) -> Bool {
        guard state == .done || state == .failed else { return false }
        if markedUnread { return true }
        return changedAt > (openedAt ?? baseline)
    }
}

/// The groups of All tasks (ia-spec 3.4): Working (Needs you and Working), Recent (Done and Failed of the last 7 days) and Earlier.
public enum TaskListGroup: String, Sendable, Hashable, CaseIterable {
    case working, recent, earlier

    public static let recentDays: Double = 7

    public static func of(state: TaskDisplayState, date: Date, now: Date) -> TaskListGroup {
        switch state {
        case .needsYou, .working: return .working
        case .done, .failed: return now.timeIntervalSince(date) <= recentDays * 86_400 ? .recent : .earlier
        }
    }
}
