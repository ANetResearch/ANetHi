import Foundation
import HiAgentCore

/// Builds the message list a provider receives from the stored transcript (Doc12 s6.3 invariant 3 and 9.2):
/// custom messages become user messages, failed/aborted assistant attempts are dropped, and the toolResults after an assistant
/// message are put in that message's toolCall order. A call without a result gets a synthetic error result: the model never sees a
/// toolCall without a toolResult, whatever happened before.
public enum WireTranscript {
    public static func convert(_ messages: [AgentMessage]) -> [Message] {
        var base: [Message] = []
        for m in messages {
            switch m {
            case .custom(let c): base.append(.user(UserMessage(c.content, timestamp: c.timestamp)))
            case .llm(.assistant(let a)) where a.stopReason == .error || a.stopReason == .aborted: continue
            case .llm(let l): base.append(l)
            }
        }
        var out: [Message] = []
        var i = 0
        while i < base.count {
            guard case .assistant(let a) = base[i], !a.toolCalls.isEmpty else {
                if case .toolResult = base[i] { i += 1; continue }      // orphan result (its call was dropped): never send
                out.append(base[i]); i += 1; continue
            }
            out.append(base[i]); i += 1
            var results: [String: ToolResultMessage] = [:]
            while i < base.count, case .toolResult(let r) = base[i] { if results[r.toolCallId] == nil { results[r.toolCallId] = r }; i += 1 }
            for c in a.toolCalls {
                out.append(.toolResult(results[c.id] ?? ToolResultMessage(toolCallId: c.id, toolName: c.name, content: [.text("Tool \(c.name) has no recorded result.")], isError: true)))
            }
        }
        return out
    }

    /// Structural check of the OpenAI chat sequence (used by tests and as a last guard): first non-system message is a user message,
    /// every assistant tool call is answered by exactly one tool result directly after it, and no tool result stands alone.
    public static func validate(_ messages: [Message]) -> [String] {
        var problems: [String] = []
        var seenNonSystem = false
        var pending: [String] = []
        for (i, m) in messages.enumerated() {
            switch m {
            case .system: break
            case .user:
                if !pending.isEmpty { problems.append("#\(i): user message while \(pending.count) tool call(s) unanswered") ; pending = [] }
                seenNonSystem = true
            case .assistant(let a):
                if !pending.isEmpty { problems.append("#\(i): assistant message while \(pending.count) tool call(s) unanswered"); pending = [] }
                if !seenNonSystem { problems.append("#\(i): assistant before any user message") }
                seenNonSystem = true
                pending = a.toolCalls.map(\.id)
            case .toolResult(let r):
                if let idx = pending.firstIndex(of: r.toolCallId) { pending.remove(at: idx) } else { problems.append("#\(i): tool result \(r.toolCallId) without a pending call") }
            }
        }
        if !pending.isEmpty { problems.append("end: \(pending.count) tool call(s) without a result") }
        return problems
    }
}
