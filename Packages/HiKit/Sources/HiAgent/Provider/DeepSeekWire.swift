import Foundation
import HiAgentCore

/// Request body and stream parsing for the DeepSeek chat-completions API. Pure functions: the network lives in `DeepSeekProvider`.
/// Facts come from the live probe in `docs/design/harness/12a-deepseek-probe.md`.
enum DeepSeekWire {
    static func body(model: ModelInfo, messages: [Message], tools: [ToolDecl], options: StreamOptions) throws -> Data {
        var wire: [[String: Any]] = []
        var pendingSystem: [String] = []
        var seenFirst = false
        func flushToEnd() { if !pendingSystem.isEmpty { wire.append(["role": "user", "content": pendingSystem.joined(separator: "\n\n")]); pendingSystem = [] } }
        for m in messages {
            switch m {
            case .system(let s):
                if !seenFirst { wire.append(["role": "system", "content": s.content]) }
                else if model.acceptsMidSystem { wire.append(["role": "system", "content": s.content]) }
                else if !s.content.isEmpty { pendingSystem.append("[system notice]\n" + s.content) }
            case .user(let u):
                var text = u.content.joinedText
                if !pendingSystem.isEmpty { text = pendingSystem.joined(separator: "\n\n") + "\n\n" + text; pendingSystem = [] }
                wire.append(["role": "user", "content": text])
            case .assistant(let a):
                var o: [String: Any] = ["role": "assistant", "reasoning_content": a.thinkingText]
                let t = a.text
                if a.toolCalls.isEmpty { o["content"] = t } else {
                    o["content"] = t.isEmpty ? NSNull() : t
                    o["tool_calls"] = a.toolCalls.map { c -> [String: Any] in
                        ["id": c.id, "type": "function", "function": ["name": c.name, "arguments": JSONValue.object(c.arguments).canonicalString]]
                    }
                }
                wire.append(o)
            case .toolResult(let r):
                wire.append(["role": "tool", "tool_call_id": r.toolCallId, "content": r.content.joinedText])
            }
            seenFirst = true
        }
        flushToEnd()
        var body: [String: Any] = [
            "model": model.id, "messages": wire, "stream": true, "stream_options": ["include_usage": true],
            "max_tokens": options.maxTokens ?? model.maxTokens,
            "thinking": ["type": (options.reasoning ?? .off) == .off ? "disabled" : "enabled"],
        ]
        if !tools.isEmpty {
            let enc = JSONEncoder()
            body["tools"] = try tools.sorted { $0.name < $1.name }.map { t -> [String: Any] in
                let params = try JSONSerialization.jsonObject(with: enc.encode(t.parameters))
                return ["type": "function", "function": ["name": t.name, "description": t.description, "parameters": params]]
            }
        }
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}

/// Folds chunks into pi-shaped assistant events. One instance per response.
struct DeepSeekStreamParser {
    private enum Open { case none, text(Int), thinking(Int) }
    private var msg: AssistantMessage
    private var open: Open = .none
    private var started = false
    private var toolBlock: [Int: Int] = [:]          // tool index -> content index
    private var toolArgs: [Int: String] = [:]
    private var finish: String?
    private(set) var finished = false

    init(model: ModelInfo, now: Date = Date()) {
        msg = AssistantMessage(provider: model.provider, model: model.id, stopReason: .pending, timestamp: now)
    }

    mutating func feed(_ payload: String) -> [AssistantMessageEvent] {
        guard let d = payload.data(using: .utf8), case .object(let root)? = try? JSONValue.parse(d) else { return [] }
        var ev: [AssistantMessageEvent] = []
        if !started { started = true; msg.responseId = root["id"]?.stringValue; ev.append(.start(partial: msg)) }
        if case .object(let u)? = root["usage"] { msg.usage = Self.usage(u) }
        guard case .array(let choices)? = root["choices"], case .object(let c)? = choices.first else { return ev }
        if case .object(let delta)? = c["delta"] {
            if let r = delta["reasoning_content"]?.stringValue, !r.isEmpty { ev += thinking(r) }
            if let t = delta["content"]?.stringValue, !t.isEmpty { ev += text(t) }
            if case .array(let calls)? = delta["tool_calls"] { for case .object(let tc) in calls { ev += tool(tc) } }
        }
        if let f = c["finish_reason"]?.stringValue { finish = f }
        return ev
    }

    /// Call when the stream ended (with `[DONE]` or EOF).
    mutating func end() -> [AssistantMessageEvent] {
        var ev = closeOpen()
        finished = true
        for (idx, blockIdx) in toolBlock.sorted(by: { $0.value < $1.value }) {
            guard case .toolCall(var call) = msg.content[blockIdx] else { continue }
            let raw = toolArgs[idx] ?? ""
            if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { call.arguments = [:] }
            else if let d = raw.data(using: .utf8), case .object(let o)? = try? JSONValue.parse(d) { call.arguments = o }
            else { call.arguments = [:]; call.argumentsError = "Tool arguments are not a valid JSON object" }
            msg.content[blockIdx] = .toolCall(call)
            ev.append(.toolcallEnd(blockIdx, call, msg))
        }
        switch finish {
        case "stop": msg.stopReason = .stop; ev.append(.done(.stop, msg))
        case "length": msg.stopReason = .length; ev.append(.done(.length, msg))
        case "tool_calls": msg.stopReason = .toolUse; ev.append(.done(.toolUse, msg))
        case nil:
            msg.stopReason = .error; msg.errorMessage = "Provider stream ended without a result"; ev.append(.error(.error, msg))
        case let other?:
            msg.stopReason = .error; msg.errorMessage = "Provider stopped: \(other)"; ev.append(.error(.error, msg))
        }
        return ev
    }

    // MARK: blocks

    private mutating func closeOpen() -> [AssistantMessageEvent] {
        defer { open = .none }
        switch open {
        case .none: return []
        case .text(let i): if case .text(let t) = msg.content[i] { return [.textEnd(i, t.text, msg)] }; return []
        case .thinking(let i): if case .thinking(let t) = msg.content[i] { return [.thinkingEnd(i, t.thinking, msg)] }; return []
        }
    }

    private mutating func thinking(_ s: String) -> [AssistantMessageEvent] {
        var ev: [AssistantMessageEvent] = []
        if case .thinking(let i) = open {
            if case .thinking(var t) = msg.content[i] { t.thinking += s; msg.content[i] = .thinking(t) }
            return [.thinkingDelta(i, s, msg)]
        }
        ev += closeOpen()
        msg.content.append(.thinking(ThinkingContent("")))
        let i = msg.content.count - 1; open = .thinking(i)
        ev.append(.thinkingStart(i, msg))
        if case .thinking(var t) = msg.content[i] { t.thinking = s; msg.content[i] = .thinking(t) }
        ev.append(.thinkingDelta(i, s, msg))
        return ev
    }

    private mutating func text(_ s: String) -> [AssistantMessageEvent] {
        var ev: [AssistantMessageEvent] = []
        if case .text(let i) = open {
            if case .text(let t) = msg.content[i] { msg.content[i] = .text(TextContent(t.text + s)) }
            return [.textDelta(i, s, msg)]
        }
        ev += closeOpen()
        msg.content.append(.text(TextContent("")))
        let i = msg.content.count - 1; open = .text(i)
        ev.append(.textStart(i, msg))
        msg.content[i] = .text(TextContent(s))
        ev.append(.textDelta(i, s, msg))
        return ev
    }

    private mutating func tool(_ tc: JSONObject) -> [AssistantMessageEvent] {
        var ev: [AssistantMessageEvent] = []
        let idx = tc["index"]?.intValue ?? 0
        let fn: JSONObject = { if case .object(let o)? = tc["function"] { return o } else { return [:] } }()
        if toolBlock[idx] == nil {
            ev += closeOpen()
            msg.content.append(.toolCall(ToolCall(id: tc["id"]?.stringValue ?? "call_\(idx)", name: fn["name"]?.stringValue ?? "")))
            toolBlock[idx] = msg.content.count - 1
            toolArgs[idx] = ""
            ev.append(.toolcallStart(msg.content.count - 1, msg))
        } else if case .toolCall(var c) = msg.content[toolBlock[idx]!] {
            if let id = tc["id"]?.stringValue, !id.isEmpty { c.id = id }
            if let n = fn["name"]?.stringValue, !n.isEmpty { c.name = n }
            msg.content[toolBlock[idx]!] = .toolCall(c)
        }
        if let a = fn["arguments"]?.stringValue, !a.isEmpty {
            toolArgs[idx, default: ""] += a
            ev.append(.toolcallDelta(toolBlock[idx]!, a, msg))
        }
        return ev
    }

    static func usage(_ u: JSONObject) -> Usage {
        let prompt = u["prompt_tokens"]?.intValue ?? 0
        let hit = u["prompt_cache_hit_tokens"]?.intValue ?? { if case .object(let d)? = u["prompt_tokens_details"] { return d["cached_tokens"]?.intValue } else { return nil } }() ?? 0
        let miss = u["prompt_cache_miss_tokens"]?.intValue ?? max(0, prompt - hit)
        let out = u["completion_tokens"]?.intValue ?? 0
        let reasoning: Int? = { if case .object(let d)? = u["completion_tokens_details"] { return d["reasoning_tokens"]?.intValue } else { return nil } }()
        return Usage(input: miss, output: out, cacheRead: hit, cacheWrite: 0, reasoning: reasoning, totalTokens: u["total_tokens"]?.intValue)
    }
}
