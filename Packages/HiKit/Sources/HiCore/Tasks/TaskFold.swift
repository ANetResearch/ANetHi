import Foundation

/// What a turn did, counted from its tool calls (ia-spec 4.1, the fold sentence and the *Changed {n} files* pill). Pure and tested
/// (`TaskFoldTests`); the app turns the counts into words ("Read 12 files, ran 3 commands").
public struct TaskFold: Hashable, Sendable {
    public enum Part: String, Sendable, Hashable, CaseIterable {
        case read, searched, ran, changed, started, used
    }

    public var read = 0
    public var searched = 0
    public var ran = 0
    /// Distinct files changed (by path), in the order first changed.
    public var changedFiles: [String] = []
    public var started = 0
    public var used = 0

    public init() {}

    public var changed: Int { changedFiles.count }

    /// The tool names of each part. Any other tool counts as *Used {n} tools*.
    public static let readTools: Set<String> = ["Read", "NotebookRead"]
    public static let searchTools: Set<String> = ["WebSearch", "WebFetch"]
    public static let runTools: Set<String> = ["Bash", "BashOutput"]
    public static let changeTools: Set<String> = ["Edit", "MultiEdit", "Write", "NotebookEdit"]
    public static let subtaskTools: Set<String> = ["Task", "Agent"]

    /// Counts tool calls given as (name, label); the label of a change is its file path.
    public static func count(_ calls: [(name: String, label: String?)]) -> TaskFold {
        var f = TaskFold()
        var seen = Set<String>()
        for c in calls {
            if readTools.contains(c.name) { f.read += 1 }
            else if searchTools.contains(c.name) { f.searched += 1 }
            else if runTools.contains(c.name) { f.ran += 1 }
            else if changeTools.contains(c.name) {
                let path = (c.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !path.isEmpty, seen.insert(path).inserted { f.changedFiles.append(path) }
            }
            else if subtaskTools.contains(c.name) { f.started += 1 }
            else { f.used += 1 }
        }
        return f
    }

    /// The counts of the sentence, in the order of 4.1, without the empty ones: at most three, then whether there is more.
    public var sentence: (parts: [(Part, Int)], more: Bool) {
        let all: [(Part, Int)] = [(.read, read), (.searched, searched), (.ran, ran), (.changed, changed), (.started, started), (.used, used)]
        let some = all.filter { $0.1 > 0 }
        return (Array(some.prefix(3)), some.count > 3)
    }
}
