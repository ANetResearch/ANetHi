import Foundation
import HiCore
import Observation

/// What this phone remembers of tasks on its own (ia-spec 2.5.2 and 4.3, rule U5): pinned, archived, when each was last opened, and
/// which the owner marked unread. Kept per device in the app's defaults and never synchronised. A task of another computer keeps its
/// pin here only (a local mark). Archiving hides the row on this phone; the task stays on its computer.
@MainActor @Observable
final class TaskMarks {
    static let shared = TaskMarks()

    @ObservationIgnored private let defaults: UserDefaults
    private(set) var pinned: Set<String>
    private(set) var archived: Set<String>
    private(set) var markedUnread: Set<String>
    /// When each task was last on screen (seconds since 1970).
    private(set) var openedAt: [String: Double]
    /// When this phone began keeping read marks: tasks that ended before then count as read.
    let baseline: Date

    private static let pinnedKey = "tasks.marks.pinned"
    private static let archivedKey = "tasks.marks.archived"
    private static let unreadKey = "tasks.marks.unread"
    private static let openedKey = "tasks.marks.opened"
    private static let baselineKey = "tasks.marks.baseline"
    /// The read marks kept at most; the oldest go first.
    static let maxOpened = 500

    init(defaults: UserDefaults = .standard, now: Date = Date()) {
        self.defaults = defaults
        pinned = Set(defaults.stringArray(forKey: Self.pinnedKey) ?? [])
        archived = Set(defaults.stringArray(forKey: Self.archivedKey) ?? [])
        markedUnread = Set(defaults.stringArray(forKey: Self.unreadKey) ?? [])
        var opened: [String: Double] = [:]
        if let raw = defaults.dictionary(forKey: Self.openedKey) {
            for (k, v) in raw { if let d = v as? Double { opened[k] = d } }
        }
        openedAt = opened
        let b = defaults.double(forKey: Self.baselineKey)
        if b > 0 {
            baseline = Date(timeIntervalSince1970: b)
        } else {
            baseline = now
            defaults.set(now.timeIntervalSince1970, forKey: Self.baselineKey)
        }
    }

    func isPinned(_ id: String) -> Bool { pinned.contains(id) }
    func isArchived(_ id: String) -> Bool { archived.contains(id) }

    /// Unread by rules U1-U4: Done or Failed since it was last opened, or marked unread.
    func isUnread(_ id: String, state: TaskDisplayState, changedAt: Date) -> Bool {
        TaskUnread.isUnread(state: state, changedAt: changedAt, openedAt: openedAt[id].map { Date(timeIntervalSince1970: $0) },
                            baseline: baseline, markedUnread: markedUnread.contains(id))
    }

    /// The task screen shows the task in the foreground (U1, U3): it is read, and a mark set by *Mark as unread* is cleared.
    func opened(_ id: String, at now: Date = Date()) {
        openedAt[id] = now.timeIntervalSince1970
        if openedAt.count > Self.maxOpened {
            let keep = openedAt.sorted { $0.value > $1.value }.prefix(Self.maxOpened)
            var trimmed: [String: Double] = [:]
            for (k, v) in keep { trimmed[k] = v }
            openedAt = trimmed
        }
        markedUnread.remove(id)
        save()
    }

    func setPinned(_ id: String, _ on: Bool) {
        if on { pinned.insert(id) } else { pinned.remove(id) }
        save()
    }

    func markUnread(_ id: String) {
        markedUnread.insert(id)
        save()
    }

    func setArchived(_ id: String, _ on: Bool) {
        if on { archived.insert(id); pinned.remove(id) } else { archived.remove(id) }
        save()
    }

    private func save() {
        defaults.set(Array(pinned).sorted(), forKey: Self.pinnedKey)
        defaults.set(Array(archived).sorted(), forKey: Self.archivedKey)
        defaults.set(Array(markedUnread).sorted(), forKey: Self.unreadKey)
        defaults.set(openedAt, forKey: Self.openedKey)
    }
}
