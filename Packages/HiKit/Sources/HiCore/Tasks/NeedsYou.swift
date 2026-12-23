import Foundation

/// The Needs you count of the phone (ia-spec 3.2.1, rule C5): the number of open requests the owner can answer on this phone. The Home
/// tab badge, the widget and the Live Activity show it; unread tasks never add to it (rule U8).
///
/// ```
/// count = vault and Inbox approvals   (NoteSession.pendingApprovalsSorted)
///       + Inbox questions             (InboxCenter.pendingQuestions())
///       + questions of Hi to the owner (runs of Hi waiting for an answer)
/// ```
///
/// Requests are counted once by id: an Inbox request that is also listed as a vault approval is one request (rule M5). Tasks queued on
/// the phone are not requests and are never counted.
public enum NeedsYou {
    /// The count of distinct, non-empty request ids across the three sources.
    public static func phoneCount(approvals: [String], inboxQuestions: [String], hiQuestions: [String]) -> Int {
        requestIDs(approvals: approvals, inboxQuestions: inboxQuestions, hiQuestions: hiQuestions).count
    }

    /// The distinct request ids in the order given (approvals, then Inbox questions, then questions of Hi); the first occurrence wins.
    public static func requestIDs(approvals: [String], inboxQuestions: [String], hiQuestions: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for id in approvals + inboxQuestions + hiQuestions where !id.isEmpty {
            if seen.insert(id).inserted { out.append(id) }
        }
        return out
    }
}
