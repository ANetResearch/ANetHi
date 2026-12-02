import Foundation

public typealias AgentEventSink = @Sendable (AgentEvent) async -> Void

/// Result of one loop run.
public struct AgentLoopResult: Sendable {
    public var messages: [AgentMessage]
    /// Set when a gate or tool parked a call: the run ended with that call unresolved.
    public var parked: ParkedCall?
}
public struct ParkedCall: Sendable, Equatable { public var toolCallId: String; public var toolName: String; public var park: Park }

public struct ToolFailure: Error, LocalizedError, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

func errorText(_ e: any Error) -> String {
    if e is CancellationError { return "Operation aborted" }
    if let l = e as? LocalizedError, let d = l.errorDescription { return d }
    return String(describing: e)
}

/// Line-for-line port of pi's `runAgentLoop` / `runAgentLoopContinue` / `runLoop` (packages/agent/src/agent-loop.ts).
/// pi's AbortSignal is Swift task cancellation: `Task.isCancelled`.
public enum AgentLoop {
    public static func run(prompts: [AgentMessage], context: AgentContext, config: AgentLoopConfig, emit: @escaping AgentEventSink,
                           stream: @escaping StreamFn) async -> AgentLoopResult {
        let initial = declareToolChanges(context, prompts)
        var newMessages = initial
        var current = context
        current.messages += initial
        await emit(.agentStart)
        await emit(.turnStart)
        for m in initial { await emit(.messageStart(m)); await emit(.messageEnd(m)) }
        return await runLoop(&current, &newMessages, config, emit, stream)
    }

    /// The last message must convert to a `user` or `toolResult` message (not checked here, as in pi).
    public static func runContinue(context: AgentContext, config: AgentLoopConfig, emit: @escaping AgentEventSink,
                                   stream: @escaping StreamFn) async throws -> AgentLoopResult {
        guard let last = context.messages.last else { throw ToolFailure("Cannot continue: no messages in context") }
        if last.role == "assistant" { throw ToolFailure("Cannot continue from message role: assistant") }
        var current = context
        var newMessages: [AgentMessage] = []
        await emit(.agentStart)
        await emit(.turnStart)
        return await runLoop(&current, &newMessages, config, emit, stream)
    }

    // MARK: loop

    private static func runLoop(_ currentContext: inout AgentContext, _ newMessages: inout [AgentMessage], _ initialConfig: AgentLoopConfig,
                                _ emit: @escaping AgentEventSink, _ streamFn: @escaping StreamFn) async -> AgentLoopResult {
        var config = initialConfig
        var lastCompletedTurn: PrepareNextTurnContext?
        var explicitContinuation = false
        var pendingMessages: [AgentMessage] = await config.getSteeringMessages?() ?? []

        while true {
            var hasMoreToolCalls = true
            while hasMoreToolCalls || !pendingMessages.isEmpty {
                var preparedMessages: [AgentMessage] = []
                if let last = lastCompletedTurn {
                    if let update = await config.prepareNextTurn?(last) {
                        currentContext = update.context ?? currentContext
                        preparedMessages = update.messages ?? []
                        config.model = update.model ?? config.model
                        if let t = update.thinkingLevel { config.reasoning = t == .off ? nil : t }
                    }
                    // Preparation can be long-running (for example, compaction). Pick up steering queued while it ran, but only
                    // poll again if the earlier poll returned nothing (one-at-a-time mode must not deliver two messages).
                    if pendingMessages.isEmpty { pendingMessages = await config.getSteeringMessages?() ?? [] }
                    await emit(.turnStart)
                }

                for m in declareToolChanges(currentContext, preparedMessages + pendingMessages) {
                    await emit(.messageStart(m)); await emit(.messageEnd(m))
                    currentContext.messages.append(m); newMessages.append(m)
                }
                pendingMessages = []

                if let u = await config.prepareRequest?(PrepareRequestContext(context: currentContext, model: config.model, thinkingLevel: config.reasoning ?? .off)) {
                    currentContext = u.context ?? currentContext
                    config.model = u.model ?? config.model
                    if let t = u.thinkingLevel { config.reasoning = t == .off ? nil : t }
                }

                let message = await streamAssistantResponse(&currentContext, config, emit, streamFn)
                newMessages.append(.llm(.assistant(message)))

                if message.stopReason == .error || message.stopReason == .aborted {
                    let turn = PrepareNextTurnContext(message: message, toolResults: [], context: currentContext, newMessages: newMessages)
                    lastCompletedTurn = turn
                    _ = await config.finishTurn?(turn)
                    await emit(.turnEnd(message: .llm(.assistant(message)), toolResults: []))
                    await emit(.agentEnd(messages: newMessages))
                    return AgentLoopResult(messages: newMessages, parked: nil)
                }

                let toolCalls = message.toolCalls
                var toolResults: [ToolResultMessage] = []
                hasMoreToolCalls = false
                if !toolCalls.isEmpty {
                    // A "length" stop means the output hit the token limit: arguments may be truncated, so fail every call.
                    let batch = message.stopReason == .length
                        ? await failToolCallsFromTruncatedMessage(toolCalls, emit)
                        : await executeToolCalls(currentContext, message, config, emit)
                    toolResults += batch.messages
                    hasMoreToolCalls = !batch.terminate
                    for r in toolResults { currentContext.messages.append(.llm(.toolResult(r))); newMessages.append(.llm(.toolResult(r))) }
                    if let parked = batch.parked {
                        await emit(.toolParked(toolCallId: parked.toolCallId, toolName: parked.toolName, park: parked.park))
                        await emit(.agentEnd(messages: newMessages))
                        return AgentLoopResult(messages: newMessages, parked: parked)
                    }
                }

                let turn = PrepareNextTurnContext(message: message, toolResults: toolResults, context: currentContext, newMessages: newMessages)
                lastCompletedTurn = turn
                let decision = await config.finishTurn?(turn)
                await emit(.turnEnd(message: .llm(.assistant(message)), toolResults: toolResults))

                if decision == .end {
                    await emit(.agentEnd(messages: newMessages))
                    return AgentLoopResult(messages: newMessages, parked: nil)
                }
                explicitContinuation = decision == .continue
                pendingMessages = await config.getSteeringMessages?() ?? []
                if hasMoreToolCalls || !pendingMessages.isEmpty { explicitContinuation = false }
            }

            // Agent would stop here. Check for follow-up messages.
            let followUps = await config.getFollowUpMessages?() ?? []
            if !followUps.isEmpty { explicitContinuation = false; pendingMessages = followUps; continue }
            // No natural request was selected, so fulfil the continuation decision with one context-only turn.
            if explicitContinuation { explicitContinuation = false; continue }
            break
        }
        await emit(.agentEnd(messages: newMessages))
        return AgentLoopResult(messages: newMessages, parked: nil)
    }

    // MARK: tool declarations

    /// Declares tool loadout changes to the model (pi agent-loop.ts:342-388).
    static func declareToolChanges(_ context: AgentContext, _ pendingMessages: [AgentMessage]) -> [AgentMessage] {
        var systemIndex = -1
        for i in stride(from: pendingMessages.count - 1, through: 0, by: -1) {
            if case .llm(.system) = pendingMessages[i] { systemIndex = i; break }
        }
        var pending: SystemMessage?
        if systemIndex >= 0, case .llm(.system(let s)) = pendingMessages[systemIndex] { pending = s }
        var baseline = pendingMessages
        if let p = pending { baseline[systemIndex] = .llm(.system(withToolChanges(p, .init(toolsAdded: [], toolsRemoved: [])))) }
        let changes = Transcript.toolStateChanges(previous: Transcript.currentTools(context.messages + baseline), current: context.tools.map(\.declaration))
        let unchanged = changes.toolsAdded.isEmpty && changes.toolsRemoved.isEmpty
        if let p = pending {
            if unchanged && p.toolsAdded.isEmpty && p.toolsRemoved.isEmpty { return pendingMessages }
            baseline[systemIndex] = .llm(.system(withToolChanges(p, changes)))
            return baseline
        }
        if unchanged { return pendingMessages }
        let update = withToolChanges(SystemMessage(content: "", timestamp: Date()), changes)
        let insertAt = pendingMessages.firstIndex { if case .llm(.system) = $0 { false } else { true } } ?? pendingMessages.count
        var out = pendingMessages
        out.insert(.llm(.system(update)), at: insertAt)
        return out
    }

    private static func withToolChanges(_ m: SystemMessage, _ c: Transcript.ToolStateChanges) -> SystemMessage {
        var r = m; r.toolsAdded = c.toolsAdded; r.toolsRemoved = c.toolsRemoved; return r
    }

    // MARK: assistant response

    private static func streamAssistantResponse(_ context: inout AgentContext, _ config: AgentLoopConfig, _ emit: @escaping AgentEventSink,
                                                _ streamFn: @escaping StreamFn) async -> AssistantMessage {
        var messages = context.messages
        if let t = config.transformContext { messages = await t(messages) }
        let llm = await config.convertToLlm(messages)
        let tctx = Transcript.normalize(llm)
        let response = await streamFn(config.model, tctx, StreamOptions(reasoning: config.reasoning, maxTokens: config.maxTokens,
                                                                         sessionId: config.sessionId, requestId: config.requestId))
        let level = config.reasoning ?? .off
        var addedPartial = false
        var partial: AssistantMessage?

        func finish(_ final: AssistantMessage) async -> AssistantMessage {
            var m = final; m.thinkingLevel = level
            if addedPartial { context.messages[context.messages.count - 1] = .llm(.assistant(m)) }
            else {
                context.messages.append(.llm(.assistant(m)))
                await emit(.messageStart(.llm(.assistant(m))))
            }
            await emit(.messageEnd(.llm(.assistant(m))))
            return m
        }

        for await event in response {
            switch event {
            case .start(let p):
                partial = p
                context.messages.append(.llm(.assistant(p))); addedPartial = true
                await emit(.messageStart(.llm(.assistant(p))))
            case .done(_, let m), .error(_, let m):
                return await finish(m)
            default:
                if partial != nil {
                    let p = event.partial
                    partial = p
                    context.messages[context.messages.count - 1] = .llm(.assistant(p))
                    await emit(.messageUpdate(message: .llm(.assistant(p)), event: event))
                }
            }
        }
        // Stream ended without a result (cancelled consumer or a provider that broke its contract).
        var m = partial ?? AssistantMessage(provider: config.model.provider, model: config.model.id)
        m.stopReason = Task.isCancelled ? .aborted : .error
        m.errorMessage = Task.isCancelled ? "Request was aborted" : "Provider stream ended without a result"
        return await finish(m)
    }

    // MARK: tools

    struct ExecutedBatch { var messages: [ToolResultMessage]; var terminate: Bool; var parked: ParkedCall? = nil }

    private static func failToolCallsFromTruncatedMessage(_ calls: [ToolCall], _ emit: @escaping AgentEventSink) async -> ExecutedBatch {
        var out: [ToolResultMessage] = []
        for call in calls {
            await emit(.toolExecutionStart(toolCallId: call.id, toolName: call.name, args: call.arguments))
            let f = Finalized(call: call, result: AgentToolResult.error("Tool call \"\(call.name)\" was not executed: the response hit the output token limit, so its arguments may be truncated. Re-issue the tool call with complete arguments."), isError: true, durationMs: nil)
            await emitEnd(f, emit)
            let m = resultMessage(f)
            await emit(.messageStart(.llm(.toolResult(m)))); await emit(.messageEnd(.llm(.toolResult(m))))
            out.append(m)
        }
        return ExecutedBatch(messages: out, terminate: false)
    }

    struct Finalized { var call: ToolCall; var result: AgentToolResult; var isError: Bool; var durationMs: Int? }

    private static func executeToolCalls(_ context: AgentContext, _ assistant: AssistantMessage, _ config: AgentLoopConfig,
                                         _ emit: @escaping AgentEventSink) async -> ExecutedBatch {
        let calls = assistant.toolCalls
        let hasSequential = calls.contains { c in context.tools.first { $0.name == c.name }?.executionMode == .sequential }
        if config.toolExecution == .sequential || hasSequential {
            return await executeSequential(context, assistant, calls, config, emit)
        }
        return await executeParallel(context, assistant, calls, config, emit)
    }

    private static func executeSequential(_ context: AgentContext, _ assistant: AssistantMessage, _ calls: [ToolCall], _ config: AgentLoopConfig,
                                          _ emit: @escaping AgentEventSink) async -> ExecutedBatch {
        var finalizedCalls: [Finalized] = []
        var messages: [ToolResultMessage] = []
        for call in calls {
            await emit(.toolExecutionStart(toolCallId: call.id, toolName: call.name, args: call.arguments))
            let prep = await prepareToolCall(context, assistant, call, config, tools: context.tools)
            let finalized: Finalized
            switch prep {
            case .immediate(let r, let isErr):
                finalized = Finalized(call: call, result: r, isError: isErr, durationMs: nil)
            case .parked(let p):
                return ExecutedBatch(messages: messages, terminate: false, parked: ParkedCall(toolCallId: call.id, toolName: call.name, park: p))
            case .prepared(let tool, let args):
                let executed = await executePrepared(tool, call, args, config, onUpdate: updateSink(call, emit))
                if case .park(let p) = executed.outcome {
                    return ExecutedBatch(messages: messages, terminate: false, parked: ParkedCall(toolCallId: call.id, toolName: call.name, park: p))
                }
                finalized = await finalizeExecuted(context, assistant, call, args, executed, config)
            }
            await emitEnd(finalized, emit)
            let m = resultMessage(finalized)
            await emit(.messageStart(.llm(.toolResult(m)))); await emit(.messageEnd(.llm(.toolResult(m))))
            finalizedCalls.append(finalized); messages.append(m)
        }
        return ExecutedBatch(messages: messages, terminate: shouldTerminate(finalizedCalls))
    }

    /// Parallel mode: `tool_execution_end` in completion order, result messages in source order (pi agent types.ts:41-46).
    /// Tools that park are not supported here: the park becomes an error result.
    private static func executeParallel(_ context: AgentContext, _ assistant: AssistantMessage, _ calls: [ToolCall], _ config: AgentLoopConfig,
                                        _ emit: @escaping AgentEventSink) async -> ExecutedBatch {
        enum Entry: Sendable { case done(Finalized), run(ToolCall, any AgentTool, JSONObject) }
        var entries: [Entry] = []
        for call in calls {
            await emit(.toolExecutionStart(toolCallId: call.id, toolName: call.name, args: call.arguments))
            switch await prepareToolCall(context, assistant, call, config, tools: context.tools) {
            case .immediate(let r, let e):
                let f = Finalized(call: call, result: r, isError: e, durationMs: nil)
                await emitEnd(f, emit); entries.append(.done(f))
            case .parked:
                let f = Finalized(call: call, result: AgentToolResult.error("Tool \(call.name) cannot park in parallel mode"), isError: true, durationMs: nil)
                await emitEnd(f, emit); entries.append(.done(f))
            case .prepared(let tool, let args): entries.append(.run(call, tool, args))
            }
        }
        let ordered: [Finalized] = await withTaskGroup(of: (Int, Finalized).self) { group in
            for (i, e) in entries.enumerated() {
                switch e {
                case .done(let f): group.addTask { (i, f) }
                case .run(let call, let tool, let args):
                    group.addTask {
                        if Task.isCancelled {
                            let f = Finalized(call: call, result: AgentToolResult.error("Operation aborted"), isError: true, durationMs: nil)
                            await emitEnd(f, emit); return (i, f)
                        }
                        var executed = await executePrepared(tool, call, args, config, onUpdate: updateSink(call, emit))
                        if case .park = executed.outcome {
                            executed.outcome = .result(AgentToolResult.error("Tool \(call.name) cannot park in parallel mode")); executed.isError = true
                        }
                        let f = await finalizeExecuted(context, assistant, call, args, executed, config)
                        await emitEnd(f, emit)
                        return (i, f)
                    }
                }
            }
            var arr = [Finalized?](repeating: nil, count: entries.count)
            for await (i, f) in group { if case .done = entries[i] { continue }; arr[i] = f }
            for (i, e) in entries.enumerated() { if case .done(let f) = e { arr[i] = f } }
            return arr.compactMap { $0 }
        }
        var messages: [ToolResultMessage] = []
        for f in ordered {
            let m = resultMessage(f)
            await emit(.messageStart(.llm(.toolResult(m)))); await emit(.messageEnd(.llm(.toolResult(m))))
            messages.append(m)
        }
        return ExecutedBatch(messages: messages, terminate: shouldTerminate(ordered))
    }

    private static func shouldTerminate(_ f: [Finalized]) -> Bool { !f.isEmpty && f.allSatisfy { $0.result.terminate } }

    enum Preparation { case prepared(any AgentTool, JSONObject), immediate(AgentToolResult, isError: Bool), parked(Park) }

    static func prepareToolCall(_ context: AgentContext, _ assistant: AssistantMessage, _ call: ToolCall, _ config: AgentLoopConfig,
                                tools: [any AgentTool]) async -> Preparation {
        if Task.isCancelled { return .immediate(AgentToolResult.error("Operation aborted"), isError: true) }
        guard let tool = tools.first(where: { $0.name == call.name }) else {
            return .immediate(AgentToolResult.error("Tool \(call.name) not found"), isError: true)
        }
        var prepared = call
        let args = tool.prepareArguments(call.arguments)
        if args != call.arguments { prepared.arguments = args }
        if let e = prepared.argumentsError { return .immediate(AgentToolResult.error("Invalid arguments for tool \"\(call.name)\": \(e)"), isError: true) }
        let validated: JSONObject
        switch JSONSchemaValidator.validate(prepared.arguments, against: tool.parameters) {
        case .failed(let issues):
            return .immediate(AgentToolResult.error(JSONSchemaValidator.failureMessage(tool: call.name, issues: issues, received: call.arguments)), isError: true)
        case .ok(let v): validated = v
        }
        if let before = config.beforeToolCall {
            let d = await before(BeforeToolCallContext(assistantMessage: assistant, toolCall: call, args: validated, context: context))
            if Task.isCancelled { return .immediate(AgentToolResult.error("Operation aborted"), isError: true) }
            switch d {
            case .allow: break
            case .block(let reason, let terminate):
                var r = AgentToolResult.error(reason.isEmpty ? "Tool execution was blocked" : reason)
                if terminate { r.terminate = true }
                return .immediate(r, isError: true)
            case .park(let p): return .parked(p)
            }
        }
        return .prepared(tool, validated)
    }

    struct Executed { var outcome: ToolOutcome; var isError: Bool; var durationMs: Int }

    private static func updateSink(_ call: ToolCall, _ emit: @escaping AgentEventSink) -> @Sendable (AgentToolResult) -> Void {
        { partial in Task { await emit(.toolExecutionUpdate(toolCallId: call.id, toolName: call.name, args: call.arguments, partial: partial)) } }
    }

    private static func executePrepared(_ tool: any AgentTool, _ call: ToolCall, _ args: JSONObject, _ config: AgentLoopConfig,
                                        onUpdate: @escaping @Sendable (AgentToolResult) -> Void) async -> Executed {
        let start = ContinuousClock.now
        func ms() -> Int { let d = ContinuousClock.now - start; return Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000) }
        do {
            let out = try await tool.execute(ToolInvocation(toolCallId: call.id, arguments: args, idempotencyKey: config.idempotencyKey(call.id), onUpdate: onUpdate))
            switch out {
            case .result(let r): return Executed(outcome: out, isError: r.isError, durationMs: ms())
            case .park: return Executed(outcome: out, isError: false, durationMs: ms())
            }
        } catch {
            return Executed(outcome: .result(AgentToolResult.error(errorText(error))), isError: true, durationMs: ms())
        }
    }

    private static func finalizeExecuted(_ context: AgentContext, _ assistant: AssistantMessage, _ call: ToolCall, _ args: JSONObject,
                                         _ executed: Executed, _ config: AgentLoopConfig) async -> Finalized {
        guard case .result(var result) = executed.outcome else { return Finalized(call: call, result: AgentToolResult.error("parked"), isError: true, durationMs: executed.durationMs) }
        var isError = executed.isError
        if let after = config.afterToolCall, let o = await after(AfterToolCallContext(assistantMessage: assistant, toolCall: call, args: args, result: result, isError: isError, context: context)) {
            result.content = o.content ?? result.content
            result.details = o.details ?? result.details
            result.terminate = o.terminate ?? result.terminate
            isError = o.isError ?? isError
        }
        return Finalized(call: call, result: result, isError: isError, durationMs: executed.durationMs)
    }

    /// Runs one call through argument preparation, validation, the gate, execution and the after-hook. Emits no events and adds no
    /// messages (pi `runToolCall`). Recovery uses it to finish calls of an interrupted assistant message. Never throws for tool failures.
    public static func runToolCall(_ call: ToolCall, assistant: AssistantMessage, context: AgentContext, config: AgentLoopConfig,
                                   wake: WakeInfo? = nil, checkpoint: JSONValue? = nil) async -> ToolCallOutcome {
        switch await prepareToolCall(context, assistant, call, config, tools: context.tools) {
        case .immediate(let r, let e): return .finished(AgentToolResult(content: r.content, details: r.details, isError: e, terminate: r.terminate), isError: e, durationMs: nil)
        case .parked(let p): return .parked(p)
        case .prepared(let tool, let args):
            let start = ContinuousClock.now
            do {
                let out = try await tool.execute(ToolInvocation(toolCallId: call.id, arguments: args, idempotencyKey: config.idempotencyKey(call.id), wake: wake, checkpoint: checkpoint))
                let d = ContinuousClock.now - start
                let ms = Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000)
                switch out {
                case .park(let p): return .parked(p)
                case .result(let r):
                    let f = await finalizeExecuted(context, assistant, call, args, Executed(outcome: out, isError: r.isError, durationMs: ms), config)
                    return .finished(f.result, isError: f.isError, durationMs: ms)
                }
            } catch {
                return .finished(AgentToolResult.error(errorText(error)), isError: true, durationMs: nil)
            }
        }
    }

    public enum ToolCallOutcome: Sendable { case finished(AgentToolResult, isError: Bool, durationMs: Int?), parked(Park) }

    // MARK: result plumbing

    private static func emitEnd(_ f: Finalized, _ emit: AgentEventSink) async {
        await emit(.toolExecutionEnd(toolCallId: f.call.id, toolName: f.call.name, result: f.result, isError: f.isError, durationMs: f.durationMs))
    }

    private static func resultMessage(_ f: Finalized) -> ToolResultMessage {
        ToolResultMessage(toolCallId: f.call.id, toolName: f.call.name, content: f.result.content, details: f.result.details, isError: f.isError,
                          timestamp: Date(), durationMs: f.durationMs)
    }

    public static func toolResultMessage(call: ToolCall, result: AgentToolResult, isError: Bool, durationMs: Int? = nil) -> ToolResultMessage {
        resultMessage(Finalized(call: call, result: result, isError: isError, durationMs: durationMs))
    }
}
