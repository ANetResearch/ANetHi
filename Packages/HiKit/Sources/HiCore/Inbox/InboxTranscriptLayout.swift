import Foundation

/// One row of the conversation view: a turn's header, an entry, or a tool call with the subagent work folded under it. Subagent
/// entries whose Task or Agent call is not among the entries held form a row of their own (`entry` nil).
public struct InboxTranscriptRow: Identifiable, Sendable, Hashable {
    public var id: String
    /// A turn begins here (its number).
    public var turn: Int?
    public var entry: InboxTranscriptEntry?
    /// Subagent entries (`sub`) folded under this Task or Agent call, oldest first.
    public var children: [InboxTranscriptEntry]
    public init(id: String, turn: Int? = nil, entry: InboxTranscriptEntry? = nil, children: [InboxTranscriptEntry] = []) {
        self.id = id; self.turn = turn; self.entry = entry; self.children = children
    }
}

/// How the compact transcript is laid out on the phone (pure, unit tested). Entries in `seq` order; a header where the turn changes;
/// subagent entries under the latest Task or Agent call before them; roles the phone does not know (thinking among them, should an
/// Inbox ever send one) never appear.
public enum InboxTranscriptLayout {
    /// The tools whose calls run a subagent.
    public static let subagentTools: Set<String> = ["Task", "Agent"]
    static let roles: Set<String> = [InboxTranscriptEntry.user, InboxTranscriptEntry.agent, InboxTranscriptEntry.toolRole, InboxTranscriptEntry.event]

    public static func rows(_ entries: [InboxTranscriptEntry]) -> [InboxTranscriptRow] {
        var out: [InboxTranscriptRow] = []
        var turn: Int?
        var parent: Int?          // index in `out` of the latest subagent call
        var orphans: Int?         // index in `out` of the row collecting subagent work without its call
        for e in entries.sorted(by: { $0.seq < $1.seq }) where roles.contains(e.role) {
            if e.isSub {
                if let p = parent { out[p].children.append(e) }
                else if let o = orphans { out[o].children.append(e) }
                else { out.append(InboxTranscriptRow(id: "sub-\(e.seq)", children: [e])); orphans = out.count - 1 }
                continue
            }
            if let t = e.turn, t != turn {
                turn = t
                out.append(InboxTranscriptRow(id: "turn-\(t)-\(e.seq)", turn: t))
                parent = nil; orphans = nil
            }
            out.append(InboxTranscriptRow(id: "e-\(e.seq)", entry: e))
            if e.role == InboxTranscriptEntry.toolRole, let name = e.tool?.name, subagentTools.contains(name) { parent = out.count - 1 }
            orphans = nil
        }
        return out
    }
}
