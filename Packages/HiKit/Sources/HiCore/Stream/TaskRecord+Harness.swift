import Foundation

public extension TaskRecord {
    /// A task a peer sent to this phone (`in_` + interaction id).
    var isInbound: Bool { id.hasPrefix("in_") }
    /// Hidden pseudo-task that carries approvals of local agent runs (`hrun_` + run id, D6). Filtered out of Tasks.
    var isHarnessInternal: Bool { id.hasPrefix("hrun_") }
}
