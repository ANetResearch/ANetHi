import Foundation

// The wake of an ANet Inbox (contract 1.1, "Waking a phone that fetches"; Inbox `internal/core/wake.go`). A phone that fetches its
// messages (feature `pull`) is never called with them; so that a request reaches it before its next scheduled fetch, the Inbox sends the
// phone's node one `message.send/1` call whose arguments are `{"kind":"wake","n":<n>}`: no id, text, thread or file. `n` counts the wakes
// sent to that phone and says nothing about what waits. The phone fetches with `inbox.query/1` op `sync`; it does not show, store or
// forward the call, and the Inbox does not read its answer.
//
// What makes a call a wake is the capability and `kind` alone. Every other member of the arguments is ignored, as the contract asks of
// receivers, and never read as content; `n` is read only so that debug builds can log it.

public enum InboxWake {
    public static let capability = "message.send/1"
    public static let kind = "wake"
    /// A TaskDoc that calls a capability names it in `requires` (type `capability`) and carries the arguments in the context `args`
    /// (Go `capabilityCall`).
    static let requireType = "capability", argsKey = "args"

    /// The capability a delegation calls and its arguments ("{}" when it carries none); nil for an ordinary task.
    public static func capabilityCall(_ doc: TaskDoc) -> (capability: String, args: String)? {
        guard let t = doc.tasks.first, let req = t.requires.first(where: { $0.type == requireType }) else { return nil }
        return (req.id, t.contexts.first { $0.key == argsKey }?.value ?? "{}")
    }

    /// A wake: `n` when it is a positive integer, nil otherwise (the wake counts all the same).
    public struct Wake: Equatable, Sendable {
        public var n: UInt64?
        public init(n: UInt64?) { self.n = n }
    }

    /// The wake a capability call is, or nil when it is anything else.
    public static func read(capability: String, args: String) -> Wake? {
        guard capability == Self.capability,
              let o = (try? JSONSerialization.jsonObject(with: Data(args.utf8))) as? [String: Any],
              o["kind"] as? String == kind else { return nil }
        return Wake(n: counter(o["n"]))
    }

    /// The wake a TaskDoc calls for, or nil.
    public static func read(_ doc: TaskDoc) -> Wake? {
        guard let c = capabilityCall(doc) else { return nil }
        return read(capability: c.capability, args: c.args)
    }

    /// Whether the body of an `anet.delegate/1` message is a wake, read without checking its signatures. Only for a decision that holds
    /// either way: the notification extension leaves such a message unannounced; the node verifies it before it acts on it.
    public static func isWake(delegateBody: [UInt8]) -> Bool {
        guard let req = try? DelegateReq.unmarshal(delegateBody), let doc = try? TaskDoc.decode(req.taskDoc) else { return false }
        return read(doc) != nil
    }

    static func counter(_ v: Any?) -> UInt64? {
        guard let num = v as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() else { return nil }
        let d = num.doubleValue
        guard d >= 1, d <= 9_007_199_254_740_991, d.rounded() == d else { return nil }
        return UInt64(d)
    }
}
