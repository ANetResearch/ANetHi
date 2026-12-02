import Foundation
@testable import HiAgentCore

/// Replays the scenario `input` of a pi golden through the Swift loop and normalizes events the same way tools/pi-golden/gen.mjs does.
final class Box<T>: @unchecked Sendable {
    private let lock = NSLock(); private var v: T
    init(_ v: T) { self.v = v }
    func with<R>(_ f: (inout T) -> R) -> R { lock.lock(); defer { lock.unlock() }; return f(&v) }
    var value: T { get { lock.withLock { v } } set { lock.withLock { v = newValue } } }
}

enum GoldenError: Error { case missing(String) }

func goldenURL(_ name: String) throws -> URL {
    guard let base = Bundle.module.resourceURL?.appendingPathComponent("Goldens/\(name).json") else { throw GoldenError.missing(name) }
    return base
}

func goldenNames() -> [String] {
    guard let dir = Bundle.module.resourceURL?.appendingPathComponent("Goldens"),
          let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
    return files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
}

private func objSchema(_ props: [String: JSONSchema], _ required: [String]) -> JSONSchema { .object(props, required: required) }

func goldenTools(_ names: [String], abort: @escaping @Sendable () -> Void) -> [any AgentTool] {
    names.map { n -> any AgentTool in
        switch n {
        case "echo": ClosureTool(name: "echo", description: "echo text", parameters: objSchema(["text": .string()], ["text"])) { c in
            .result(AgentToolResult(text: "echo:" + (c.arguments["text"]?.stringValue ?? ""), details: [:])) }
        case "term": ClosureTool(name: "term", description: "terminating", parameters: objSchema(["text": .string()], ["text"])) { c in
            .result(AgentToolResult(text: "term:" + (c.arguments["text"]?.stringValue ?? ""), details: [:], terminate: true)) }
        case "noterm": ClosureTool(name: "noterm", description: "not terminating", parameters: objSchema(["text": .string()], ["text"])) { c in
            .result(AgentToolResult(text: "noterm:" + (c.arguments["text"]?.stringValue ?? ""), details: [:])) }
        case "fail": ClosureTool(name: "fail", description: "always fails", parameters: objSchema([:], [])) { _ in throw ToolFailure("boom") }
        case "waitAbort": ClosureTool(name: "waitAbort", description: "aborts the run then waits", parameters: objSchema([:], [])) { _ in
            abort()
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(2)) }
            throw ToolFailure("aborted") }
        default: fatalError("unknown golden tool \(n)")
        }
    }
}

func fauxSteps(_ script: [JSONValue]) -> [FauxStep] {
    script.map { s in
        if let e = s["error"]?.stringValue { return .error(e) }
        if s["abort"]?.boolValue == true { return .abort }
        let blocks: [FauxBlock] = (s["blocks"]?.arrayValue ?? []).map { b in
            if let t = b["text"]?.stringValue { return .text(t) }
            if let t = b["thinking"]?.stringValue { return .thinking(t) }
            if let c = b["toolCall"] { return .toolCall(name: c["name"]?.stringValue ?? "", args: c["args"]?.objectValue ?? [:], id: c["id"]?.stringValue) }
            let c = b["rawToolCall"]!
            return .rawToolCall(name: c["name"]?.stringValue ?? "", argsText: c["argsText"]?.stringValue ?? "", id: c["id"]?.stringValue)
        }
        let stop: StopReason? = s["stop"]?.stringValue.flatMap { StopReason(rawValue: $0) }
        return .reply(blocks, stop: stop)
    }
}

// MARK: normalization (mirror of nmsg / nevent in gen.mjs)

func nmsg(_ m: AgentMessage, partial: Bool = false) -> JSONValue {
    guard case .llm(let l) = m else { return ["role": "custom"] }
    switch l {
    case .system(let s):
        var o: JSONObject = ["role": "system", "content": .string(s.content)]
        if !s.toolsAdded.isEmpty { o["toolsAdded"] = .array(s.toolsAdded.map { .string($0.name) }) }
        if !s.toolsRemoved.isEmpty { o["toolsRemoved"] = .array(s.toolsRemoved.map { .string($0) }) }
        return .object(o)
    case .user(let u): return ["role": "user", "text": .string(u.content.joinedText)]
    case .assistant(let a):
        var o: JSONObject = ["role": "assistant", "content": .array(a.content.map { b in
            switch b {
            case .text(let t): ["type": "text", "text": .string(t.text)]
            case .thinking(let t): ["type": "thinking", "thinking": .string(t.thinking)]
            case .toolCall(let c): ["type": "toolCall", "id": .string(c.id), "name": .string(c.name), "arguments": .object(c.arguments)]
            }
        })]
        if !partial {
            o["stopReason"] = .string(a.stopReason.rawValue)
            if let e = a.errorMessage, !e.isEmpty { o["errorMessage"] = .string(e) }
        }
        return .object(o)
    case .toolResult(let t):
        return ["role": "toolResult", "toolCallId": .string(t.toolCallId), "toolName": .string(t.toolName), "isError": .bool(t.isError), "text": .string(t.content.joinedText)]
    }
}

func nevent(_ e: AgentEvent) -> JSONValue? {
    switch e {
    case .agentStart: return ["type": "agent_start"]
    case .turnStart: return ["type": "turn_start"]
    case .agentEnd(let ms): return ["type": "agent_end", "messages": .array(ms.map { nmsg($0) })]
    case .turnEnd(let m, let rs): return ["type": "turn_end", "message": nmsg(m), "toolResults": .array(rs.map { nmsg(.llm(.toolResult($0))) })]
    case .messageStart(let m): return ["type": "message_start", "message": nmsg(m, partial: m.role == "assistant")]
    case .messageEnd(let m): return ["type": "message_end", "message": nmsg(m)]
    case .messageUpdate(_, let ev):
        var o: JSONObject = ["type": "message_update", "event": .string(ev.typeName)]
        switch ev {
        case .textStart(let i, _), .textEnd(let i, _, _), .thinkingStart(let i, _), .thinkingEnd(let i, _, _), .toolcallStart(let i, _), .toolcallDelta(let i, _, _), .toolcallEnd(let i, _, _): o["contentIndex"] = .int(Int64(i))
        case .textDelta(let i, let d, _), .thinkingDelta(let i, let d, _): o["contentIndex"] = .int(Int64(i)); o["delta"] = .string(d)
        default: break
        }
        return .object(o)
    case .toolExecutionStart(let id, let name, let args): return ["type": "tool_execution_start", "toolCallId": .string(id), "toolName": .string(name), "args": .object(args)]
    case .toolExecutionEnd(let id, let name, let r, let isErr, _):
        return ["type": "tool_execution_end", "toolCallId": .string(id), "toolName": .string(name), "isError": .bool(isErr), "text": .string(r.content.joinedText)]
    case .toolExecutionUpdate, .toolParked: return nil
    }
}

struct GoldenRun { var events: [JSONValue]; var requests: [JSONValue]; var entries: [JSONValue] }

func runGolden(_ input: JSONValue) async -> GoldenRun {
    let box = Box<Task<AgentLoopResult, Never>?>(nil)
    let events = Box<[JSONValue]>([])
    let abort: @Sendable () -> Void = { box.value?.cancel() }
    let toolNames = (input["tools"]?.arrayValue ?? []).compactMap(\.stringValue)
    let undeclared = Set((input["undeclared"]?.arrayValue ?? []).compactMap(\.stringValue))
    let tools = goldenTools(toolNames, abort: abort)
    let declared = tools.filter { !undeclared.contains($0.name) }.map(\.declaration)
    let provider = FauxProvider(fauxSteps(input["script"]?.arrayValue ?? []))
    let model = ModelInfo(id: "faux-1", provider: "faux")
    var config = AgentLoopConfig(model: model)
    let steering = (input["steering"]?.arrayValue ?? []).map { ($0.arrayValue ?? []).compactMap(\.stringValue) }
    let follow = (input["followUps"]?.arrayValue ?? []).map { ($0.arrayValue ?? []).compactMap(\.stringValue) }
    let sp = Box(0), fp = Box(0), np = Box(0)
    config.getSteeringMessages = { let i = sp.with { let v = $0; $0 += 1; return v }; return i < steering.count ? steering[i].map { .user($0) } : [] }
    config.getFollowUpMessages = { let i = fp.with { let v = $0; $0 += 1; return v }; return i < follow.count ? follow[i].map { .user($0) } : [] }
    if let p = input["prepareNextTurn"] {
        let at = p["atCall"]?.intValue ?? 0, keep = p["keepLast"]?.intValue ?? 1, summary = p["summary"]?.stringValue ?? ""
        config.prepareNextTurn = { turn in
            let k = np.with { let v = $0; $0 += 1; return v }
            guard k == at else { return nil }
            let ms = turn.context.messages
            let kept = Array(ms[max(1, ms.count - keep)...])
            return AgentLoopTurnUpdate(context: AgentContext(messages: [ms[0], .user(summary)] + kept, tools: turn.context.tools))
        }
    }
    let sys = Transcript.initialSystemMessage(prompt: "You are a test.", tools: declared)
    let ctx = AgentContext(messages: sys.map { [.llm(.system($0))] } ?? [], tools: tools)
    let emit: AgentEventSink = { e in if let n = nevent(e) { events.with { $0.append(n) } } }
    let task = Task { await AgentLoop.run(prompts: [.user(input["prompt"]?.stringValue ?? "")], context: ctx, config: config, emit: emit, stream: provider.streamFn) }
    box.value = task
    _ = await task.value
    var entries: [JSONValue] = []
    var parent: JSONValue = .null
    for e in events.value where e["type"]?.stringValue == "message_end" {
        let id = "e\(entries.count + 1)"
        entries.append(["type": "message", "id": .string(id), "parentId": parent, "message": e["message"]!])
        parent = .string(id)
    }
    let reqs: [JSONValue] = provider.requests.map { r in .array(r.messages.map { nmsg(.llm($0)) }) }
    return GoldenRun(events: events.value, requests: reqs, entries: entries)
}
