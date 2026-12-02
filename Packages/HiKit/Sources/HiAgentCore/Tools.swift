import Foundation

public enum ReplayPolicy: String, Sendable, Codable { case never, safe }            // pi agent types.ts:502
public enum ToolExecutionMode: String, Sendable, Codable { case sequential, parallel }

public struct ToolAnnotations: Sendable, Hashable {
    public var readOnly: Bool, destructive: Bool, openWorld: Bool
    /// Worst-case defaults (agent-core 2.1): unannotated tools are treated as destructive and open-world.
    public init(readOnly: Bool = false, destructive: Bool = true, openWorld: Bool = true) {
        self.readOnly = readOnly; self.destructive = destructive; self.openWorld = openWorld
    }
}

public struct AgentToolResult: Sendable {
    public var content: [UserContent]
    public var details: JSONValue?
    public var isError: Bool
    /// Ends the loop after this tool batch, but only if every finalized result of the batch sets it.
    public var terminate: Bool
    public init(content: [UserContent], details: JSONValue? = nil, isError: Bool = false, terminate: Bool = false) {
        self.content = content; self.details = details; self.isError = isError; self.terminate = terminate
    }
    public init(text: String, details: JSONValue? = nil, isError: Bool = false, terminate: Bool = false) {
        self.init(content: [.text(text)], details: details, isError: isError, terminate: terminate)
    }
    static func error(_ message: String) -> AgentToolResult { AgentToolResult(content: [.text(message)], details: [:], isError: false) }
}

/// A stored sleep on signals or a deadline (pi-durable parks, Doc12 s7).
public enum Park: Sendable, Equatable {
    case signal(keys: [String], until: Date?, checkpoint: JSONValue?)
    case sleep(until: Date, checkpoint: JSONValue?)
}

public enum ToolOutcome: Sendable { case result(AgentToolResult), park(Park) }

public struct WakeInfo: Sendable, Equatable {
    public enum Reason: Sendable, Equatable { case signal(key: String, value: JSONValue), expired, due }
    public var reason: Reason
    public init(_ reason: Reason) { self.reason = reason }
}

public struct ToolInvocation: Sendable {
    public var toolCallId: String
    public var arguments: JSONObject
    /// Stable across replays; effects derive their identity from it (Doc12 s6.4).
    public var idempotencyKey: String
    public var wake: WakeInfo?
    public var checkpoint: JSONValue?
    public var onUpdate: @Sendable (AgentToolResult) -> Void
    public init(toolCallId: String, arguments: JSONObject, idempotencyKey: String? = nil, wake: WakeInfo? = nil, checkpoint: JSONValue? = nil,
                onUpdate: @escaping @Sendable (AgentToolResult) -> Void = { _ in }) {
        self.toolCallId = toolCallId; self.arguments = arguments; self.idempotencyKey = idempotencyKey ?? toolCallId
        self.wake = wake; self.checkpoint = checkpoint; self.onUpdate = onUpdate
    }
}

public protocol AgentTool: Sendable {
    var name: String { get }
    var label: String { get }
    var description: String { get }
    var parameters: JSONSchema { get }
    var annotations: ToolAnnotations { get }
    var replay: ReplayPolicy { get }
    var executionMode: ToolExecutionMode? { get }
    /// Compat shim before validation (pi types.ts:484-488).
    func prepareArguments(_ raw: JSONObject) -> JSONObject
    func execute(_ call: ToolInvocation) async throws -> ToolOutcome
}

public extension AgentTool {
    var label: String { name }
    var annotations: ToolAnnotations { ToolAnnotations() }
    var replay: ReplayPolicy { .never }
    var executionMode: ToolExecutionMode? { nil }
    func prepareArguments(_ raw: JSONObject) -> JSONObject { raw }
    var declaration: ToolDecl { ToolDecl(name: name, description: description, parameters: parameters) }
}

/// Closure-backed tool for tests and small tools.
public struct ClosureTool: AgentTool {
    public let name: String
    public let description: String
    public let parameters: JSONSchema
    public var annotations: ToolAnnotations
    public var replay: ReplayPolicy
    public var executionMode: ToolExecutionMode?
    let body: @Sendable (ToolInvocation) async throws -> ToolOutcome
    public init(name: String, description: String = "", parameters: JSONSchema = .object([:]), annotations: ToolAnnotations = ToolAnnotations(),
                replay: ReplayPolicy = .never, executionMode: ToolExecutionMode? = nil, _ body: @escaping @Sendable (ToolInvocation) async throws -> ToolOutcome) {
        self.name = name; self.description = description; self.parameters = parameters; self.annotations = annotations
        self.replay = replay; self.executionMode = executionMode; self.body = body
    }
    public func execute(_ call: ToolInvocation) async throws -> ToolOutcome { try await body(call) }
}

/// The context handed to the loop and to hooks.
public struct AgentContext: Sendable {
    public var messages: [AgentMessage]
    public var tools: [any AgentTool]
    public init(messages: [AgentMessage] = [], tools: [any AgentTool] = []) { self.messages = messages; self.tools = tools }
}

public enum GateDecision: Sendable {
    case allow
    case block(reason: String, terminate: Bool = false)
    /// NEW vs pi-agent. The gate runs again from the top after each wake (pi-durable README:788).
    case park(Park)
}

public struct BeforeToolCallContext: Sendable {
    public var assistantMessage: AssistantMessage
    public var toolCall: ToolCall
    public var args: JSONObject           // validated and coerced
    public var context: AgentContext
    public init(assistantMessage: AssistantMessage, toolCall: ToolCall, args: JSONObject, context: AgentContext) {
        self.assistantMessage = assistantMessage; self.toolCall = toolCall; self.args = args; self.context = context
    }
}
public struct AfterToolCallContext: Sendable {
    public var assistantMessage: AssistantMessage
    public var toolCall: ToolCall
    public var args: JSONObject
    public var result: AgentToolResult
    public var isError: Bool
    public var context: AgentContext
}
/// Field-by-field replace, no deep merge (pi types.ts:80-110).
public struct AfterToolOverride: Sendable {
    public var content: [UserContent]?; public var details: JSONValue?; public var isError: Bool?; public var terminate: Bool?
    public init(content: [UserContent]? = nil, details: JSONValue? = nil, isError: Bool? = nil, terminate: Bool? = nil) {
        self.content = content; self.details = details; self.isError = isError; self.terminate = terminate
    }
}

public struct PrepareNextTurnContext: Sendable {
    public var message: AssistantMessage
    public var toolResults: [ToolResultMessage]
    public var context: AgentContext
    public var newMessages: [AgentMessage]
}
public struct AgentLoopTurnUpdate: Sendable {
    public var context: AgentContext?; public var messages: [AgentMessage]?; public var model: ModelInfo?; public var thinkingLevel: ThinkingLevel?
    public init(context: AgentContext? = nil, messages: [AgentMessage]? = nil, model: ModelInfo? = nil, thinkingLevel: ThinkingLevel? = nil) {
        self.context = context; self.messages = messages; self.model = model; self.thinkingLevel = thinkingLevel
    }
}
public struct PrepareRequestContext: Sendable {
    public var context: AgentContext; public var model: ModelInfo; public var thinkingLevel: ThinkingLevel
}
public struct AgentRequestUpdate: Sendable {
    public var context: AgentContext?; public var model: ModelInfo?; public var thinkingLevel: ThinkingLevel?
    public init(context: AgentContext? = nil, model: ModelInfo? = nil, thinkingLevel: ThinkingLevel? = nil) {
        self.context = context; self.model = model; self.thinkingLevel = thinkingLevel
    }
}
public enum AgentTurnDecision: Sendable { case end, `continue` }

/// pi's `normalizeContext` result: the replayed transcript plus the tool set it declares.
public struct TranscriptContext: Sendable {
    public var messages: [Message]
    public var tools: [ToolDecl]
    public init(messages: [Message], tools: [ToolDecl]) { self.messages = messages; self.tools = tools }
}

public struct StreamOptions: Sendable {
    public var reasoning: ThinkingLevel?
    public var maxTokens: Int?
    public var sessionId: String?
    public var requestId: String
    public init(reasoning: ThinkingLevel? = nil, maxTokens: Int? = nil, sessionId: String? = nil, requestId: String = "") {
        self.reasoning = reasoning; self.maxTokens = maxTokens; self.sessionId = sessionId; self.requestId = requestId
    }
}

/// Never throws. Failures are in-band `.error` events (pi agent types.ts:21-40).
public typealias StreamFn = @Sendable (ModelInfo, TranscriptContext, StreamOptions) async -> AssistantMessageEventStream

public protocol ModelProvider: Sendable {
    func stream(model: ModelInfo, context: TranscriptContext, options: StreamOptions) async -> AssistantMessageEventStream
}

public struct AgentLoopConfig: Sendable {
    public var model: ModelInfo
    public var reasoning: ThinkingLevel?                     // nil == off
    public var convertToLlm: @Sendable ([AgentMessage]) async -> [Message]
    public var transformContext: (@Sendable ([AgentMessage]) async -> [AgentMessage])?
    public var beforeToolCall: (@Sendable (BeforeToolCallContext) async -> GateDecision)?
    public var afterToolCall: (@Sendable (AfterToolCallContext) async -> AfterToolOverride?)?
    public var finishTurn: (@Sendable (PrepareNextTurnContext) async -> AgentTurnDecision?)?
    public var prepareRequest: (@Sendable (PrepareRequestContext) async -> AgentRequestUpdate?)?
    public var prepareNextTurn: (@Sendable (PrepareNextTurnContext) async -> AgentLoopTurnUpdate?)?
    public var getSteeringMessages: (@Sendable () async -> [AgentMessage])?
    public var getFollowUpMessages: (@Sendable () async -> [AgentMessage])?
    /// Phone default is sequential (pi's is parallel, types.ts:317).
    public var toolExecution: ToolExecutionMode
    public var maxTokens: Int?
    public var sessionId: String?
    public var requestId: String
    /// Stable idempotency key per tool call (the journal overrides it with a session-scoped digest).
    public var idempotencyKey: @Sendable (_ toolCallId: String) -> String

    public init(model: ModelInfo, reasoning: ThinkingLevel? = nil,
                convertToLlm: @escaping @Sendable ([AgentMessage]) async -> [Message] = AgentLoopConfig.defaultConvert,
                toolExecution: ToolExecutionMode = .sequential, maxTokens: Int? = nil, sessionId: String? = nil, requestId: String = "") {
        self.model = model; self.reasoning = reasoning; self.convertToLlm = convertToLlm; self.toolExecution = toolExecution
        self.maxTokens = maxTokens; self.sessionId = sessionId; self.requestId = requestId; self.idempotencyKey = { $0 }
    }

    /// LLM messages pass through; custom messages become user messages (pi's convertToLlm in coding-agent does the same for custom).
    public static let defaultConvert: @Sendable ([AgentMessage]) async -> [Message] = { messages in
        messages.compactMap { m in
            switch m {
            case .llm(let l): return l
            case .custom(let c): return .user(UserMessage(c.content, timestamp: c.timestamp))
            }
        }
    }
}
