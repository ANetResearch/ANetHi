import Foundation
import HiAgentCore
import HiCore

/// The only request type `DeepSeekProvider` accepts (Doc12 s3.2, s8.1 rule 2). Its initializer is internal to HiAgent and only the
/// `RedactingRequestGuard` calls it, so un-redacted text cannot compile into a request.
public struct RedactedTranscript: Sendable {
    public let messages: [Message]
    public let tools: [ToolDecl]
    /// Runs `verifyOutbound` on the serialized request body: the provider calls it with the exact bytes it is about to send.
    public let verifyBody: @Sendable (String) throws -> Void
    /// How many placeholders the model is allowed to see (for diagnostics and tests).
    public let findingCount: Int
    init(messages: [Message], tools: [ToolDecl], findingCount: Int, verifyBody: @escaping @Sendable (String) throws -> Void) {
        self.messages = messages; self.tools = tools; self.findingCount = findingCount; self.verifyBody = verifyBody
    }
}

public enum OutboundBlocked: Error, Sendable, Equatable, CustomStringConvertible {
    case blocked(kind: String)
    public var description: String { "outbound_blocked" }
}
