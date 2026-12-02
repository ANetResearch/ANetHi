import Foundation
import HiAgentCore

/// Pure functions over a list of entries: port of pi's `sessionEntryToContextMessages`, `buildSessionPath`, `buildContextEntries`,
/// `buildSessionContext` (session-manager.ts:393-600). `context_edit` entries are decoded but never applied (Hi does not produce them).
public enum SessionProjection {
    public static let compactionSummaryPrefix = "The conversation history before this point was compacted into the following summary:\n\n<summary>\n"
    public static let compactionSummarySuffix = "\n</summary>"
    public static let branchSummaryPrefix = "The following is a summary of a branch that this conversation came back from:\n\n<summary>\n"
    public static let branchSummarySuffix = "</summary>"

    /// Which entry ends the path. `.last` is pi's `undefined`, `.none` its `null`.
    public enum Leaf: Sendable, Equatable { case last, none, id(String) }

    public static func contextMessages(_ entry: SessionEntry) -> [AgentMessage] {
        switch entry.kind {
        case .message(let m): return [m]
        case .customMessage(var c):
            c.timestamp = entry.timestamp
            return [.custom(c)]
        case .branchSummary(let b):
            guard !b.summary.isEmpty else { return [] }
            return [.llm(.user(UserMessage(text: branchSummaryPrefix + b.summary + branchSummarySuffix, timestamp: entry.timestamp)))]
        case .compaction(let c):
            let summary = AgentMessage.llm(.user(UserMessage(text: compactionSummaryPrefix + c.summary + compactionSummarySuffix, timestamp: entry.timestamp)))
            return c.systemMessage.map { [.llm(.system($0)), summary] } ?? [summary]
        default: return []
        }
    }

    public static func path(_ entries: [SessionEntry], leaf: Leaf = .last) -> [SessionEntry] {
        var index: [String: SessionEntry] = [:]
        for e in entries { index[e.id] = e }
        let start: SessionEntry?
        switch leaf {
        case .none: return []
        case .id(let id): start = index[id] ?? entries.last
        case .last: start = entries.last
        }
        var out: [SessionEntry] = []
        var cur = start
        var seen = Set<String>()
        while let c = cur, seen.insert(c.id).inserted { out.append(c); cur = c.parentId.flatMap { index[$0] } }
        return out.reversed()
    }

    /// The active, compaction-aware entry list: the latest compaction entry, then the kept range from `firstKeptEntryId`
    /// (minus stale system messages), then everything after the compaction.
    public static func contextEntries(_ entries: [SessionEntry], leaf: Leaf = .last) -> [SessionEntry] {
        let p = path(entries, leaf: leaf)
        var compaction: (entry: SessionEntry, c: CompactionEntry)?
        for e in p { if case .compaction(let c) = e.kind { compaction = (e, c) } }
        guard let (cEntry, c) = compaction, let cIdx = p.firstIndex(where: { $0.id == cEntry.id }) else { return p }
        var out: [SessionEntry] = [cEntry]
        var foundFirstKept = false
        for i in 0..<cIdx {
            let e = p[i]
            if e.id == c.firstKeptEntryId { foundFirstKept = true }
            var isSystem = false
            if case .message(.llm(.system)) = e.kind { isSystem = true }
            if foundFirstKept && !isSystem { out.append(e) }
        }
        if cIdx + 1 < p.count { out += p[(cIdx + 1)...] }
        return out
    }

    public static func settings(_ path: [SessionEntry]) -> (ThinkingLevel, (provider: String, modelId: String)?) {
        var thinking = ThinkingLevel.off
        var model: (provider: String, modelId: String)?
        for e in path {
            switch e.kind {
            case .thinkingLevelChange(let l): thinking = l
            case .modelChange(let p, let m): model = (p, m)
            case .message(.llm(.assistant(let a))): model = (a.provider, a.model)
            default: break
            }
        }
        return (thinking, model)
    }

    public static func context(_ entries: [SessionEntry], leaf: Leaf = .last) -> SessionContext {
        let p = path(entries, leaf: leaf)
        let (thinking, model) = settings(p)
        let ce = contextEntries(entries, leaf: leaf)
        // Only the newest compaction (index 0) contributes a checkpoint and summary.
        var messages: [AgentMessage] = []
        for (i, e) in ce.enumerated() {
            if case .compaction = e.kind, i > 0 { continue }
            messages += contextMessages(e)
        }
        return SessionContext(messages: messages, thinkingLevel: thinking, model: model)
    }
}
