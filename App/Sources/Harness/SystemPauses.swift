import Foundation

/// Runs the SYSTEM paused (the continued-processing task expired, or was cancelled from the system UI: the two cannot be told apart),
/// as opposed to the owner's own Pause on the run card. Owner decision 2026-12-05: a task interrupted that way continues by itself the
/// next time Hi is opened; a task the owner paused in Hi stays paused. Persisted, because the app is usually killed in between.
nonisolated final class SystemPauses: @unchecked Sendable {
    static let shared = SystemPauses(defaults: .standard)
    static let key = "hi.systemPausedRuns.v1"

    private let lock = NSLock()
    private let defaults: UserDefaults

    init(defaults: UserDefaults) { self.defaults = defaults }

    var all: Set<String> { lock.withLock { Set(defaults.stringArray(forKey: Self.key) ?? []) } }

    func add(_ runID: String) { mutate { $0.insert(runID) } }
    func remove(_ runID: String) { mutate { $0.remove(runID) } }
    func contains(_ runID: String) -> Bool { all.contains(runID) }

    private func mutate(_ f: (inout Set<String>) -> Void) {
        lock.withLock {
            var s = Set(defaults.stringArray(forKey: Self.key) ?? [])
            f(&s)
            defaults.set(s.sorted(), forKey: Self.key)
        }
    }
}
