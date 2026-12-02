import Foundation

// Message model. JSON layout follows pi-ai (packages/ai/src/types.ts) so session export is readable by pi.
// Timestamps are epoch milliseconds.

public enum ThinkingLevel: String, Sendable, Codable, Hashable { case off, minimal, low, medium, high, xhigh, max }

public enum StopReason: String, Sendable, Codable, Hashable { case pending, stop, length, toolUse, error, aborted }

public struct TextContent: Sendable, Hashable, Codable {
    public var text: String
    public init(_ text: String) { self.text = text }
    enum CodingKeys: String, CodingKey { case type, text }
    public init(from d: any Decoder) throws { text = try d.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .text) }
    public func encode(to e: any Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self); try c.encode("text", forKey: .type); try c.encode(text, forKey: .text)
    }
}

public struct ThinkingContent: Sendable, Hashable, Codable {
    public var thinking: String
    public var signature: String?
    public var redacted: Bool
    public init(_ thinking: String, signature: String? = nil, redacted: Bool = false) { self.thinking = thinking; self.signature = signature; self.redacted = redacted }
    enum CodingKeys: String, CodingKey { case type, thinking, thinkingSignature, redacted }
    public init(from d: any Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        thinking = try c.decode(String.self, forKey: .thinking)
        signature = try c.decodeIfPresent(String.self, forKey: .thinkingSignature)
        redacted = try c.decodeIfPresent(Bool.self, forKey: .redacted) ?? false
    }
    public func encode(to e: any Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode("thinking", forKey: .type); try c.encode(thinking, forKey: .thinking)
        try c.encodeIfPresent(signature, forKey: .thinkingSignature)
        if redacted { try c.encode(true, forKey: .redacted) }
    }
}

/// Images are never sent by the DeepSeek provider (spec 8.1 rule 6); the type exists for transcript fidelity.
public struct ImageContent: Sendable, Hashable, Codable {
    public var data: Data
    public var mimeType: String
    public init(data: Data, mimeType: String) { self.data = data; self.mimeType = mimeType }
    enum CodingKeys: String, CodingKey { case type, data, mimeType }
    public init(from d: any Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        data = Data(base64Encoded: try c.decode(String.self, forKey: .data)) ?? Data()
        mimeType = try c.decode(String.self, forKey: .mimeType)
    }
    public func encode(to e: any Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode("image", forKey: .type); try c.encode(data.base64EncodedString(), forKey: .data); try c.encode(mimeType, forKey: .mimeType)
    }
}

public struct ToolCall: Sendable, Hashable, Codable {
    public var id: String
    public var name: String
    public var arguments: JSONObject
    /// Set when the complete arguments text was not a JSON object; `arguments` is then empty (pi types.ts:466-479).
    public var argumentsError: String?
    public init(id: String, name: String, arguments: JSONObject = [:], argumentsError: String? = nil) {
        self.id = id; self.name = name; self.arguments = arguments; self.argumentsError = argumentsError
    }
    enum CodingKeys: String, CodingKey { case type, id, name, arguments, argumentsError }
    public init(from d: any Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id); name = try c.decode(String.self, forKey: .name)
        arguments = try c.decodeIfPresent(JSONObject.self, forKey: .arguments) ?? [:]
        argumentsError = try c.decodeIfPresent(String.self, forKey: .argumentsError)
    }
    public func encode(to e: any Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode("toolCall", forKey: .type); try c.encode(id, forKey: .id); try c.encode(name, forKey: .name)
        try c.encode(arguments, forKey: .arguments); try c.encodeIfPresent(argumentsError, forKey: .argumentsError)
    }
}

public enum UserContent: Sendable, Hashable, Codable {
    case text(TextContent), image(ImageContent)
    public static func text(_ s: String) -> UserContent { .text(TextContent(s)) }
    enum K: String, CodingKey { case type }
    public init(from d: any Decoder) throws {
        let t = try d.container(keyedBy: K.self).decode(String.self, forKey: .type)
        self = t == "image" ? .image(try ImageContent(from: d)) : .text(try TextContent(from: d))
    }
    public func encode(to e: any Encoder) throws {
        switch self { case .text(let t): try t.encode(to: e); case .image(let i): try i.encode(to: e) }
    }
    public var plainText: String { if case .text(let t) = self { t.text } else { "" } }
}

public extension Array where Element == UserContent {
    var joinedText: String { map(\.plainText).joined() }
}

public enum AssistantBlock: Sendable, Hashable, Codable {
    case text(TextContent), thinking(ThinkingContent), toolCall(ToolCall)
    enum K: String, CodingKey { case type }
    public init(from d: any Decoder) throws {
        switch try d.container(keyedBy: K.self).decode(String.self, forKey: .type) {
        case "thinking": self = .thinking(try ThinkingContent(from: d))
        case "toolCall": self = .toolCall(try ToolCall(from: d))
        default: self = .text(try TextContent(from: d))
        }
    }
    public func encode(to e: any Encoder) throws {
        switch self { case .text(let t): try t.encode(to: e); case .thinking(let t): try t.encode(to: e); case .toolCall(let t): try t.encode(to: e) }
    }
}

public struct Cost: Sendable, Hashable, Codable {
    public var input = 0.0, output = 0.0, cacheRead = 0.0, cacheWrite = 0.0, total = 0.0
    public init() {}
    enum CodingKeys: String, CodingKey { case input, output, cacheRead, cacheWrite, total }
    public init(from d: any Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        input = try c.decodeIfPresent(Double.self, forKey: .input) ?? 0; output = try c.decodeIfPresent(Double.self, forKey: .output) ?? 0
        cacheRead = try c.decodeIfPresent(Double.self, forKey: .cacheRead) ?? 0; cacheWrite = try c.decodeIfPresent(Double.self, forKey: .cacheWrite) ?? 0
        total = try c.decodeIfPresent(Double.self, forKey: .total) ?? 0
    }
}

public struct Usage: Sendable, Hashable, Codable {
    public var input = 0, output = 0, cacheRead = 0, cacheWrite = 0
    public var reasoning: Int?
    public var totalTokens = 0
    public var cost = Cost()
    public init(input: Int = 0, output: Int = 0, cacheRead: Int = 0, cacheWrite: Int = 0, reasoning: Int? = nil, totalTokens: Int? = nil) {
        self.input = input; self.output = output; self.cacheRead = cacheRead; self.cacheWrite = cacheWrite; self.reasoning = reasoning
        self.totalTokens = totalTokens ?? (input + output + cacheRead + cacheWrite)
    }
    public static let zero = Usage()
    enum CodingKeys: String, CodingKey { case input, output, cacheRead, cacheWrite, reasoning, totalTokens, cost }
    public init(from d: any Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        input = try c.decodeIfPresent(Int.self, forKey: .input) ?? 0; output = try c.decodeIfPresent(Int.self, forKey: .output) ?? 0
        cacheRead = try c.decodeIfPresent(Int.self, forKey: .cacheRead) ?? 0; cacheWrite = try c.decodeIfPresent(Int.self, forKey: .cacheWrite) ?? 0
        reasoning = try c.decodeIfPresent(Int.self, forKey: .reasoning)
        totalTokens = try c.decodeIfPresent(Int.self, forKey: .totalTokens) ?? (input + output + cacheRead + cacheWrite)
        cost = try c.decodeIfPresent(Cost.self, forKey: .cost) ?? Cost()
    }
}

public struct ToolDecl: Sendable, Hashable, Codable {
    public var name: String
    public var description: String
    public var parameters: JSONSchema
    public init(name: String, description: String, parameters: JSONSchema) { self.name = name; self.description = description; self.parameters = parameters }
}

public struct SystemMessage: Sendable, Hashable, Codable {
    public var content: String
    /// Named sections; nil value removes the section (pi types.ts:589-605).
    public var sections: [String: String?]?
    public var toolsAdded: [ToolDecl]
    public var toolsRemoved: [String]
    public var timestamp: Date
    public init(content: String = "", sections: [String: String?]? = nil, toolsAdded: [ToolDecl] = [], toolsRemoved: [String] = [], timestamp: Date = Date()) {
        self.content = content; self.sections = sections; self.toolsAdded = toolsAdded; self.toolsRemoved = toolsRemoved; self.timestamp = timestamp
    }
    enum CodingKeys: String, CodingKey { case role, content, sections, toolsAdded, toolsRemoved, timestamp }
    struct NameRef: Codable { var name: String }
    public init(from d: any Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        if let s = try? c.decode(String.self, forKey: .content) { content = s }
        else { content = (try? c.decode([TextContent].self, forKey: .content))?.map(\.text).joined() ?? "" }
        sections = try c.decodeIfPresent([String: String?].self, forKey: .sections)
        toolsAdded = try c.decodeIfPresent([ToolDecl].self, forKey: .toolsAdded) ?? []
        toolsRemoved = (try c.decodeIfPresent([NameRef].self, forKey: .toolsRemoved) ?? []).map(\.name)
        timestamp = Millis.decode(try c.decodeIfPresent(Double.self, forKey: .timestamp) ?? 0)
    }
    public func encode(to e: any Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode("system", forKey: .role); try c.encode(content, forKey: .content)
        try c.encodeIfPresent(sections, forKey: .sections)
        if !toolsAdded.isEmpty { try c.encode(toolsAdded, forKey: .toolsAdded) }
        if !toolsRemoved.isEmpty { try c.encode(toolsRemoved.map { NameRef(name: $0) }, forKey: .toolsRemoved) }
        try c.encode(Millis.encode(timestamp), forKey: .timestamp)
    }
}

public struct UserMessage: Sendable, Hashable, Codable {
    public var content: [UserContent]
    public var timestamp: Date
    public init(_ content: [UserContent], timestamp: Date = Date()) { self.content = content; self.timestamp = timestamp }
    public init(text: String, timestamp: Date = Date()) { self.init([.text(text)], timestamp: timestamp) }
    enum CodingKeys: String, CodingKey { case role, content, timestamp }
    public init(from d: any Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        if let s = try? c.decode(String.self, forKey: .content) { content = [.text(s)] }
        else { content = try c.decode([UserContent].self, forKey: .content) }
        timestamp = Millis.decode(try c.decodeIfPresent(Double.self, forKey: .timestamp) ?? 0)
    }
    public func encode(to e: any Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode("user", forKey: .role); try c.encode(content, forKey: .content); try c.encode(Millis.encode(timestamp), forKey: .timestamp)
    }
}

public struct AssistantMessage: Sendable, Hashable, Codable {
    public var content: [AssistantBlock]
    public var provider: String
    public var model: String
    public var responseId: String?
    public var usage: Usage
    public var stopReason: StopReason
    public var errorMessage: String?
    public var thinkingLevel: ThinkingLevel
    public var timestamp: Date
    public var durationMs: Int?
    public init(content: [AssistantBlock] = [], provider: String = "", model: String = "", responseId: String? = nil, usage: Usage = .zero,
                stopReason: StopReason = .stop, errorMessage: String? = nil, thinkingLevel: ThinkingLevel = .off, timestamp: Date = Date(), durationMs: Int? = nil) {
        self.content = content; self.provider = provider; self.model = model; self.responseId = responseId; self.usage = usage
        self.stopReason = stopReason; self.errorMessage = errorMessage; self.thinkingLevel = thinkingLevel; self.timestamp = timestamp; self.durationMs = durationMs
    }
    public var toolCalls: [ToolCall] { content.compactMap { if case .toolCall(let t) = $0 { t } else { nil } } }
    public var text: String { content.compactMap { if case .text(let t) = $0 { t.text } else { nil } }.joined() }
    public var thinkingText: String { content.compactMap { if case .thinking(let t) = $0 { t.thinking } else { nil } }.joined() }

    enum CodingKeys: String, CodingKey { case role, content, provider, model, responseId, usage, stopReason, errorMessage, thinkingLevel, timestamp, durationMs }
    public init(from d: any Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        content = try c.decodeIfPresent([AssistantBlock].self, forKey: .content) ?? []
        provider = try c.decodeIfPresent(String.self, forKey: .provider) ?? ""
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        responseId = try c.decodeIfPresent(String.self, forKey: .responseId)
        usage = try c.decodeIfPresent(Usage.self, forKey: .usage) ?? .zero
        stopReason = try c.decodeIfPresent(StopReason.self, forKey: .stopReason) ?? .stop
        errorMessage = try c.decodeIfPresent(String.self, forKey: .errorMessage)
        thinkingLevel = try c.decodeIfPresent(ThinkingLevel.self, forKey: .thinkingLevel) ?? .off
        timestamp = Millis.decode(try c.decodeIfPresent(Double.self, forKey: .timestamp) ?? 0)
        durationMs = try c.decodeIfPresent(Int.self, forKey: .durationMs)
    }
    public func encode(to e: any Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode("assistant", forKey: .role); try c.encode(content, forKey: .content)
        try c.encode(provider, forKey: .provider); try c.encode(model, forKey: .model)
        try c.encodeIfPresent(responseId, forKey: .responseId); try c.encode(usage, forKey: .usage)
        try c.encode(stopReason, forKey: .stopReason); try c.encodeIfPresent(errorMessage, forKey: .errorMessage)
        try c.encode(thinkingLevel, forKey: .thinkingLevel)
        try c.encode(Millis.encode(timestamp), forKey: .timestamp); try c.encodeIfPresent(durationMs, forKey: .durationMs)
    }
}

public struct ToolResultMessage: Sendable, Hashable, Codable {
    public var toolCallId: String
    public var toolName: String
    public var content: [UserContent]
    /// UI and audit only; never sent to the model.
    public var details: JSONValue?
    public var isError: Bool
    public var timestamp: Date
    public var durationMs: Int?
    public init(toolCallId: String, toolName: String, content: [UserContent], details: JSONValue? = nil, isError: Bool = false, timestamp: Date = Date(), durationMs: Int? = nil) {
        self.toolCallId = toolCallId; self.toolName = toolName; self.content = content; self.details = details
        self.isError = isError; self.timestamp = timestamp; self.durationMs = durationMs
    }
    enum CodingKeys: String, CodingKey { case role, toolCallId, toolName, content, details, isError, timestamp, durationMs }
    public init(from d: any Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        toolCallId = try c.decode(String.self, forKey: .toolCallId); toolName = try c.decode(String.self, forKey: .toolName)
        content = try c.decodeIfPresent([UserContent].self, forKey: .content) ?? []
        details = try c.decodeIfPresent(JSONValue.self, forKey: .details)
        isError = try c.decodeIfPresent(Bool.self, forKey: .isError) ?? false
        timestamp = Millis.decode(try c.decodeIfPresent(Double.self, forKey: .timestamp) ?? 0)
        durationMs = try c.decodeIfPresent(Int.self, forKey: .durationMs)
    }
    public func encode(to e: any Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode("toolResult", forKey: .role); try c.encode(toolCallId, forKey: .toolCallId); try c.encode(toolName, forKey: .toolName)
        try c.encode(content, forKey: .content); try c.encodeIfPresent(details, forKey: .details); try c.encode(isError, forKey: .isError)
        try c.encode(Millis.encode(timestamp), forKey: .timestamp); try c.encodeIfPresent(durationMs, forKey: .durationMs)
    }
}

public enum Message: Sendable, Hashable, Codable {
    case system(SystemMessage), user(UserMessage), assistant(AssistantMessage), toolResult(ToolResultMessage)
    enum K: String, CodingKey { case role }
    public init(from d: any Decoder) throws {
        switch try d.container(keyedBy: K.self).decode(String.self, forKey: .role) {
        case "system": self = .system(try SystemMessage(from: d))
        case "assistant": self = .assistant(try AssistantMessage(from: d))
        case "toolResult": self = .toolResult(try ToolResultMessage(from: d))
        default: self = .user(try UserMessage(from: d))
        }
    }
    public func encode(to e: any Encoder) throws {
        switch self {
        case .system(let m): try m.encode(to: e); case .user(let m): try m.encode(to: e)
        case .assistant(let m): try m.encode(to: e); case .toolResult(let m): try m.encode(to: e)
        }
    }
    public var role: String {
        switch self { case .system: "system"; case .user: "user"; case .assistant: "assistant"; case .toolResult: "toolResult" }
    }
}

/// pi extends AgentMessage by declaration merging; Swift has one open case with the shape of pi's custom message (role "custom").
public struct CustomMessage: Sendable, Hashable, Codable {
    public var customType: String        // "hi.wake", "hi.approval_result", "hi.notice", "hi.memory_context"
    public var content: [UserContent]
    public var details: JSONValue?
    public var display: Bool
    public var timestamp: Date
    public init(customType: String, content: [UserContent], details: JSONValue? = nil, display: Bool = true, timestamp: Date = Date()) {
        self.customType = customType; self.content = content; self.details = details; self.display = display; self.timestamp = timestamp
    }
    enum CodingKeys: String, CodingKey { case role, customType, content, details, display, timestamp }
    public init(from d: any Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        customType = try c.decode(String.self, forKey: .customType)
        if let s = try? c.decode(String.self, forKey: .content) { content = [.text(s)] }
        else { content = try c.decodeIfPresent([UserContent].self, forKey: .content) ?? [] }
        details = try c.decodeIfPresent(JSONValue.self, forKey: .details)
        display = try c.decodeIfPresent(Bool.self, forKey: .display) ?? true
        timestamp = Millis.decode(try c.decodeIfPresent(Double.self, forKey: .timestamp) ?? 0)
    }
    public func encode(to e: any Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode("custom", forKey: .role); try c.encode(customType, forKey: .customType); try c.encode(content, forKey: .content)
        try c.encodeIfPresent(details, forKey: .details); try c.encode(display, forKey: .display); try c.encode(Millis.encode(timestamp), forKey: .timestamp)
    }
}

public enum AgentMessage: Sendable, Hashable, Codable {
    case llm(Message), custom(CustomMessage)
    enum K: String, CodingKey { case role }
    public init(from d: any Decoder) throws {
        if try d.container(keyedBy: K.self).decode(String.self, forKey: .role) == "custom" { self = .custom(try CustomMessage(from: d)) }
        else { self = .llm(try Message(from: d)) }
    }
    public func encode(to e: any Encoder) throws {
        switch self { case .llm(let m): try m.encode(to: e); case .custom(let m): try m.encode(to: e) }
    }
    public var role: String { switch self { case .llm(let m): m.role; case .custom: "custom" } }
    public static func user(_ text: String, at: Date = Date()) -> AgentMessage { .llm(.user(UserMessage(text: text, timestamp: at))) }
    public var assistant: AssistantMessage? { if case .llm(.assistant(let a)) = self { a } else { nil } }
    public var toolResult: ToolResultMessage? { if case .llm(.toolResult(let t)) = self { t } else { nil } }
}

public struct ModelCost: Sendable, Hashable, Codable {
    public var input = 0.0, output = 0.0, cacheRead = 0.0, cacheWrite = 0.0      // USD per million tokens
    public init(input: Double = 0, output: Double = 0, cacheRead: Double = 0, cacheWrite: Double = 0) {
        self.input = input; self.output = output; self.cacheRead = cacheRead; self.cacheWrite = cacheWrite
    }
}

public struct ModelInfo: Sendable, Hashable, Codable {
    public var id: String
    public var provider: String
    public var reasoning: Bool
    public var contextWindow: Int
    public var maxTokens: Int
    public var cost: ModelCost
    /// Provider accepts a `system` message after the first message (probe 12a: deepseek-flash does; we still fold by default).
    public var acceptsMidSystem: Bool
    public init(id: String, provider: String, reasoning: Bool = false, contextWindow: Int = 128_000, maxTokens: Int = 8192, cost: ModelCost = .init(), acceptsMidSystem: Bool = false) {
        self.id = id; self.provider = provider; self.reasoning = reasoning; self.contextWindow = contextWindow; self.maxTokens = maxTokens
        self.cost = cost; self.acceptsMidSystem = acceptsMidSystem
    }
}
