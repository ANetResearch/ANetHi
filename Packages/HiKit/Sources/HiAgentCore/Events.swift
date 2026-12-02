import Foundation

/// Provider stream events (pi-ai types.ts:856-872). `partial` is the message so far; `.done` and `.error` carry the final message.
public enum AssistantMessageEvent: Sendable {
    case start(partial: AssistantMessage)
    case textStart(Int, AssistantMessage), textDelta(Int, String, AssistantMessage), textEnd(Int, String, AssistantMessage)
    case thinkingStart(Int, AssistantMessage), thinkingDelta(Int, String, AssistantMessage), thinkingEnd(Int, String, AssistantMessage)
    case toolcallStart(Int, AssistantMessage), toolcallDelta(Int, String, AssistantMessage), toolcallEnd(Int, ToolCall, AssistantMessage)
    case done(StopReason, AssistantMessage)          // stop | length | toolUse
    case error(StopReason, AssistantMessage)         // error | aborted; message carries errorMessage

    public var partial: AssistantMessage {
        switch self {
        case .start(let m), .textStart(_, let m), .textDelta(_, _, let m), .textEnd(_, _, let m),
             .thinkingStart(_, let m), .thinkingDelta(_, _, let m), .thinkingEnd(_, _, let m),
             .toolcallStart(_, let m), .toolcallDelta(_, _, let m), .toolcallEnd(_, _, let m), .done(_, let m), .error(_, let m): m
        }
    }
    public var typeName: String {
        switch self {
        case .start: "start"; case .textStart: "text_start"; case .textDelta: "text_delta"; case .textEnd: "text_end"
        case .thinkingStart: "thinking_start"; case .thinkingDelta: "thinking_delta"; case .thinkingEnd: "thinking_end"
        case .toolcallStart: "toolcall_start"; case .toolcallDelta: "toolcall_delta"; case .toolcallEnd: "toolcall_end"
        case .done: "done"; case .error: "error"
        }
    }
}

/// A provider stream. It MUST NOT fail: request, model and runtime failures arrive as a final `.error` event
/// (contract: pi agent types.ts:21-40). A stream that ends without `.done`/`.error` is treated as an aborted or failed attempt by the loop.
public typealias AssistantMessageEventStream = AsyncStream<AssistantMessageEvent>

/// Events of one agent run (pi agent types.ts:528-551) plus `toolParked` (the one deliberate extension, Doc12 s0.3).
public enum AgentEvent: Sendable {
    case agentStart
    case agentEnd(messages: [AgentMessage])
    case turnStart
    case turnEnd(message: AgentMessage, toolResults: [ToolResultMessage])
    case messageStart(AgentMessage)
    case messageUpdate(message: AgentMessage, event: AssistantMessageEvent)
    case messageEnd(AgentMessage)
    case toolExecutionStart(toolCallId: String, toolName: String, args: JSONObject)
    case toolExecutionUpdate(toolCallId: String, toolName: String, args: JSONObject, partial: AgentToolResult)
    case toolExecutionEnd(toolCallId: String, toolName: String, result: AgentToolResult, isError: Bool, durationMs: Int?)
    /// A gate or tool parked the call. The run ends right after this event (`agentEnd` follows); the call has no result yet.
    case toolParked(toolCallId: String, toolName: String, park: Park)

    public var typeName: String {
        switch self {
        case .agentStart: "agent_start"; case .agentEnd: "agent_end"; case .turnStart: "turn_start"; case .turnEnd: "turn_end"
        case .messageStart: "message_start"; case .messageUpdate: "message_update"; case .messageEnd: "message_end"
        case .toolExecutionStart: "tool_execution_start"; case .toolExecutionUpdate: "tool_execution_update"
        case .toolExecutionEnd: "tool_execution_end"; case .toolParked: "tool_parked"
        }
    }
}
