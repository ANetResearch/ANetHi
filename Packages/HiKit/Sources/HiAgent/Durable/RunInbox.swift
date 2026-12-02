import Foundation
import HiAgentCore
import HiCore

/// Durable, idempotent entry of work (Doc12 s5.1): one transaction creates the run, its session and the leading system message.
/// A second `submit` with the same request id returns the first run.
public final class RunInbox: @unchecked Sendable {
    let journal: Journal
    let store: SessionStore
    public init(journal: Journal, store: SessionStore) { self.journal = journal; self.store = store }

    public func submit(_ input: HarnessInput, system: SystemMessage?) throws -> (run: RunRecord, isNew: Bool) {
        try journal.database.db.transaction {
            if let r = try journal.run(requestID: input.requestID) { return (r, false) }
            let runID = "run_" + String(UUID().uuidString.lowercased().prefix(12))
            let sessionID = "sess_" + runID
            let cap = min(3, max(0, input.trustCap))
            let (run, isNew) = try journal.createRun(id: runID, sessionID: sessionID, requestID: input.requestID, origin: input.origin, trustCap: cap, tainted: input.tainted, goal: input.text)
            guard isNew else { return (run, false) }
            let h = try store.createSession(id: sessionID, trust: cap)
            if let system { try store.append(.message(.llm(.system(system))), to: h) }
            return (run, true)
        }
    }
}
