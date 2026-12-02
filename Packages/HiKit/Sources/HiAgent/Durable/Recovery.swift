import Foundation
import HiAgentCore

/// What to do with each tool call of the last assistant message when a run is picked up again (Doc12 s6.3). Pure: no I/O.
public enum ToolStep: Sendable, Equatable {
    case skip                                  // result already in the transcript
    case runNormally                           // never started: gate, validate, execute
    case replay(restarts: Int)                 // intent committed, outcome unknown, both policies say safe: same idempotency key
    case interrupted                           // intent committed, outcome unknown, not safe: error result the model can read
    case parked                                // stays parked or resumes with WakeInfo
}

public enum Recovery {
    public static let restartLimit = 5            // pi-durable agent.ts:61
    public static let retryMax = 3, retryBase: TimeInterval = 2, retryCap: TimeInterval = 60   // agent.ts:23-28

    public static func interruptedText(_ tool: String) -> String { "Tool \(tool) was interrupted and may have partially run" }

    /// `toolReplay` is the CURRENT tool's policy (nil when the tool is no longer visible): an effect is replayed only when BOTH the
    /// stored policy and the current definition say `safe` (pi-durable tool.ts:243).
    public static func plan(call: ToolCall, hasResult: Bool, row: ToolCallRecord?, toolReplay: ReplayPolicy?) -> ToolStep {
        if hasResult { return .skip }
        guard let row else { return .runNormally }
        switch row.phase {
        case .gate: return .runNormally
        case .parked: return .parked
        case .intent, .settled:
            if row.replay == .safe, toolReplay == .safe, row.restarts < restartLimit - 1 { return .replay(restarts: row.restarts + 1) }
            return .interrupted
        }
    }

    /// Provider failures that mean "try again later" rather than "this run failed" (Doc12 s9.4): the run parks on a short sleep.
    public static func isTransient(_ errorMessage: String?) -> Bool {
        guard let m = errorMessage?.lowercased() else { return false }
        return ["offline", "timed out", "timeout", "network", "connection", "http 429", "http 5", "unavailable"].contains { m.contains($0) }
    }
}
