import Foundation

/// One block of a scripted assistant response.
public enum FauxBlock: Sendable {
    case text(String)
    case thinking(String)
    case toolCall(name: String, args: JSONObject, id: String? = nil)
    /// Arguments text that is not valid JSON (provider returned garbage): becomes `argumentsError`.
    case rawToolCall(name: String, argsText: String, id: String? = nil)
}

/// One scripted model response (one provider request). Tests give the provider a list of these (Doc12 s13, spec 7.3).
public enum FauxStep: Sendable {
    case reply([FauxBlock], stop: StopReason? = nil, usage: Usage? = nil)
    case error(String)
    case abort
    /// Computed from the request (to assert on what the model was sent).
    case dynamic(@Sendable (TranscriptContext) -> FauxStep)

    public static func text(_ s: String) -> FauxStep { .reply([.text(s)]) }
    public static func toolCall(_ name: String, _ args: JSONObject = [:], id: String? = nil) -> FauxStep { .reply([.toolCall(name: name, args: args, id: id)]) }
}

/// Scripted `ModelProvider` (pi's faux provider, reduced). Emits the same event sequence a real provider does:
/// start, per block start/delta/end (one delta per block), then done or error. Never throws.
public final class FauxProvider: ModelProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var steps: [FauxStep]
    private var index = 0
    private var callCounter = 0
    private var _requests: [TranscriptContext] = []
    private var _options: [StreamOptions] = []
    public let providerName: String

    private var responder: (@Sendable (TranscriptContext) -> FauxStep)?
    public init(_ steps: [FauxStep], provider: String = "faux") { self.steps = steps; providerName = provider }
    /// Stateless variant: every request is answered from the transcript, so the script survives "process restarts" in crash tests.
    public init(provider: String = "faux", responder: @escaping @Sendable (TranscriptContext) -> FauxStep) { steps = []; providerName = provider; self.responder = responder }

    public var requests: [TranscriptContext] { lock.withLock { _requests } }
    public var requestOptions: [StreamOptions] { lock.withLock { _options } }
    public var consumed: Int { lock.withLock { index } }
    public func append(_ s: [FauxStep]) { lock.withLock { steps += s } }

    public var streamFn: StreamFn { { [self] m, c, o in await stream(model: m, context: c, options: o) } }

    public func stream(model: ModelInfo, context: TranscriptContext, options: StreamOptions) async -> AssistantMessageEventStream {
        let cancelled = Task.isCancelled
        var base = AssistantMessage(content: [], provider: providerName, model: model.id, stopReason: .pending)
        var step: FauxStep?
        lock.withLock {
            _requests.append(context); _options.append(options)
            if !cancelled { if let r = responder { step = .dynamic(r); index += 1 } else if index < steps.count { step = steps[index]; index += 1 } }
        }
        if cancelled { return Self.fail(base, .aborted, "Request was aborted") }
        while case .dynamic(let f)? = step { step = f(context) }
        guard let step else { return Self.fail(base, .error, "FauxProvider: no scripted response left") }
        switch step {
        case .abort: return Self.fail(base, .aborted, "Request was aborted")
        case .error(let m): return Self.fail(base, .error, m)
        case .dynamic: return Self.fail(base, .error, "unreachable")
        case .reply(let blocks, let stop, let usage):
            base.usage = usage ?? .zero
            let ids = blocks.map { b -> String? in
                switch b {
                case .toolCall(_, _, let id), .rawToolCall(_, _, let id): return lock.withLock { callCounter += 1; return id ?? "call_\(callCounter)" }
                default: return nil
                }
            }
            return AsyncStream { cont in
                var msg = base
                cont.yield(.start(partial: msg))
                var hasTool = false
                for (i, b) in blocks.enumerated() {
                    switch b {
                    case .text(let t):
                        msg.content.append(.text(TextContent(""))); cont.yield(.textStart(i, msg))
                        msg.content[i] = .text(TextContent(t)); cont.yield(.textDelta(i, t, msg)); cont.yield(.textEnd(i, t, msg))
                    case .thinking(let t):
                        msg.content.append(.thinking(ThinkingContent(""))); cont.yield(.thinkingStart(i, msg))
                        msg.content[i] = .thinking(ThinkingContent(t)); cont.yield(.thinkingDelta(i, t, msg)); cont.yield(.thinkingEnd(i, t, msg))
                    case .toolCall(let name, let args, _):
                        hasTool = true
                        let call = ToolCall(id: ids[i]!, name: name, arguments: args)
                        msg.content.append(.toolCall(ToolCall(id: call.id, name: name))); cont.yield(.toolcallStart(i, msg))
                        cont.yield(.toolcallDelta(i, JSONValue.object(args).canonicalString, msg))
                        msg.content[i] = .toolCall(call); cont.yield(.toolcallEnd(i, call, msg))
                    case .rawToolCall(let name, let text, _):
                        hasTool = true
                        let call = ToolCall(id: ids[i]!, name: name, arguments: [:], argumentsError: text)
                        msg.content.append(.toolCall(ToolCall(id: call.id, name: name))); cont.yield(.toolcallStart(i, msg))
                        cont.yield(.toolcallDelta(i, text, msg))
                        msg.content[i] = .toolCall(call); cont.yield(.toolcallEnd(i, call, msg))
                    }
                }
                let reason = stop ?? (hasTool ? .toolUse : .stop)
                msg.stopReason = reason
                cont.yield(.done(reason, msg))
                cont.finish()
            }
        }
    }

    private static func fail(_ base: AssistantMessage, _ reason: StopReason, _ message: String) -> AssistantMessageEventStream {
        AsyncStream { cont in
            var m = base; m.stopReason = reason; m.errorMessage = message
            cont.yield(.error(reason, m)); cont.finish()
        }
    }
}
