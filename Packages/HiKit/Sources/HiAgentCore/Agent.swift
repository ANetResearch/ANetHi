import Foundation

public struct AgentOptions: Sendable {
    public var model: ModelInfo
    public var systemPrompt: String
    public var thinkingLevel: ThinkingLevel
    public var tools: [any AgentTool]
    public var messages: [AgentMessage]
    public var streamFn: StreamFn
    public var convertToLlm: @Sendable ([AgentMessage]) async -> [Message]
    public var transformContext: (@Sendable ([AgentMessage]) async -> [AgentMessage])?
    public var beforeToolCall: (@Sendable (BeforeToolCallContext) async -> GateDecision)?
    public var afterToolCall: (@Sendable (AfterToolCallContext) async -> AfterToolOverride?)?
    public var finishTurn: (@Sendable (PrepareNextTurnContext) async -> AgentTurnDecision?)?
    public var prepareRequest: (@Sendable (PrepareRequestContext) async -> AgentRequestUpdate?)?
    public var prepareNextTurn: (@Sendable (PrepareNextTurnContext) async -> AgentLoopTurnUpdate?)?
    public var toolExecution: ToolExecutionMode
    public var sessionId: String?
    public var maxTokens: Int?
    public var steeringQueue: any PendingQueue
    public var followUpQueue: any PendingQueue
    public var idempotencyKey: @Sendable (String) -> String

    public init(model: ModelInfo, streamFn: @escaping StreamFn, systemPrompt: String = "", thinkingLevel: ThinkingLevel = .off, tools: [any AgentTool] = [],
                messages: [AgentMessage] = [], toolExecution: ToolExecutionMode = .sequential, sessionId: String? = nil, maxTokens: Int? = nil,
                steeringQueue: any PendingQueue = InMemoryQueue(), followUpQueue: any PendingQueue = InMemoryQueue()) {
        self.model = model; self.streamFn = streamFn; self.systemPrompt = systemPrompt; self.thinkingLevel = thinkingLevel; self.tools = tools
        self.messages = messages; self.toolExecution = toolExecution; self.sessionId = sessionId; self.maxTokens = maxTokens
        self.steeringQueue = steeringQueue; self.followUpQueue = followUpQueue
        self.convertToLlm = AgentLoopConfig.defaultConvert; self.idempotencyKey = { $0 }
    }
}

public struct AgentSubscription: Sendable { let id: UUID }

/// Port of pi's `Agent` (packages/agent/src/agent.ts): state, listeners, queues, abort. Listeners are awaited in `order`
/// and count toward run settlement; the journal listener has order 0 so nothing is shown before it is stored (Doc12 s3.5).
public actor Agent {
    public struct State: Sendable {
        public internal(set) var systemPrompt: String
        public var model: ModelInfo
        public var thinkingLevel: ThinkingLevel
        public var tools: [any AgentTool]
        public var messages: [AgentMessage]
        public internal(set) var isStreaming = false
        public internal(set) var streamingMessage: AgentMessage?
        public internal(set) var pendingToolCalls: Set<String> = []
        public internal(set) var errorMessage: String?
        /// Set when the last run ended with a parked tool call.
        public internal(set) var parked: ParkedCall?
    }

    public enum AgentError: Error, Equatable { case busy, nothingToContinue, cannotContinueFromAssistant }

    public private(set) var state: State
    public var beforeToolCall: (@Sendable (BeforeToolCallContext) async -> GateDecision)?
    public var afterToolCall: (@Sendable (AfterToolCallContext) async -> AfterToolOverride?)?
    public var finishTurn: (@Sendable (PrepareNextTurnContext) async -> AgentTurnDecision?)?
    public var prepareRequest: (@Sendable (PrepareRequestContext) async -> AgentRequestUpdate?)?
    public var prepareNextTurn: (@Sendable (PrepareNextTurnContext) async -> AgentLoopTurnUpdate?)?
    public var convertToLlm: @Sendable ([AgentMessage]) async -> [Message]
    public var transformContext: (@Sendable ([AgentMessage]) async -> [AgentMessage])?
    public var streamFn: StreamFn
    public var toolExecution: ToolExecutionMode
    public var sessionId: String?
    public var maxTokens: Int?
    public var idempotencyKey: @Sendable (String) -> String

    private let steeringQueue: any PendingQueue
    private let followUpQueue: any PendingQueue
    private var listeners: [(id: UUID, order: Int, fn: @Sendable (AgentEvent) async -> Void)] = []
    private var activeTask: Task<Void, Never>?
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []

    public init(options o: AgentOptions) {
        var msgs = o.messages
        if let sys = Transcript.initialSystemMessage(prompt: o.systemPrompt, tools: o.tools.map(\.declaration)), !msgs.contains(where: { if case .llm(.system) = $0 { true } else { false } }) {
            msgs.insert(.llm(.system(sys)), at: 0)
        }
        state = State(systemPrompt: o.systemPrompt, model: o.model, thinkingLevel: o.thinkingLevel, tools: o.tools, messages: msgs)
        beforeToolCall = o.beforeToolCall; afterToolCall = o.afterToolCall; finishTurn = o.finishTurn
        prepareRequest = o.prepareRequest; prepareNextTurn = o.prepareNextTurn; convertToLlm = o.convertToLlm
        transformContext = o.transformContext; streamFn = o.streamFn; toolExecution = o.toolExecution
        sessionId = o.sessionId; maxTokens = o.maxTokens; idempotencyKey = o.idempotencyKey
        steeringQueue = o.steeringQueue; followUpQueue = o.followUpQueue
    }

    // MARK: listeners

    /// Listeners run in ascending `order` (ties by subscription order), each awaited before the next.
    @discardableResult
    public func subscribe(order: Int = 100, _ fn: @escaping @Sendable (AgentEvent) async -> Void) -> AgentSubscription {
        let id = UUID()
        listeners.append((id, order, fn))
        listeners.sort { $0.order < $1.order }   // stable for equal keys in practice (Swift's sort is stable since 5.x)
        return AgentSubscription(id: id)
    }
    public func unsubscribe(_ s: AgentSubscription) { listeners.removeAll { $0.id == s.id } }

    // MARK: state edits (only while idle)

    public func setTools(_ t: [any AgentTool]) { state.tools = t }
    public func setModel(_ m: ModelInfo) { state.model = m }
    public func setThinkingLevel(_ l: ThinkingLevel) { state.thinkingLevel = l }
    public func setMessages(_ m: [AgentMessage]) { state.messages = m }
    public var isRunning: Bool { activeTask != nil }

    // MARK: queues

    public func steer(_ m: AgentMessage) async { await steeringQueue.enqueue(m) }
    public func followUp(_ m: AgentMessage) async { await followUpQueue.enqueue(m) }
    public func clearSteeringQueue() async { await steeringQueue.clear() }
    public func clearFollowUpQueue() async { await followUpQueue.clear() }
    public func clearAllQueues() async { await steeringQueue.clear(); await followUpQueue.clear() }
    public func hasQueuedMessages() async -> Bool {
        if await steeringQueue.hasItems() { return true }
        return await followUpQueue.hasItems()
    }
    public func peekQueuedMessages() async -> [AgentMessage] {
        let s = await steeringQueue.peek()
        return s.isEmpty ? await followUpQueue.peek() : s
    }

    // MARK: control

    /// Cancels the current run (pi AbortController). Queues are not cleared.
    /// An abort that arrives before the run has started (the kernel's quiesce can race the first `prompt`) is latched and applied at start.
    public func abort() { if let t = activeTask { t.cancel() } else { abortLatched = true } }
    private var abortLatched = false

    public func waitForIdle() async {
        guard activeTask != nil else { return }
        await withCheckedContinuation { idleWaiters.append($0) }
    }

    public func reset() throws {
        if activeTask != nil { throw AgentError.busy }
        let baseline = state.messages.first { if case .llm(.system) = $0 { true } else { false } }
        state.messages = baseline.map { [$0] } ?? []
        state.isStreaming = false; state.streamingMessage = nil; state.pendingToolCalls = []; state.errorMessage = nil; state.parked = nil
    }

    public func prompt(_ text: String) async throws { try await prompt([.user(text)]) }
    public func prompt(_ messages: [AgentMessage]) async throws {
        if activeTask != nil { throw AgentError.busy }
        try await runPromptMessages(messages)
    }

    /// Continue from the current transcript. The last message must be a user or tool-result message, or the queues must hold messages.
    public func `continue`() async throws {
        if activeTask != nil { throw AgentError.busy }
        guard let last = state.messages.last, !state.messages.allSatisfy({ if case .llm(.system) = $0 { true } else { false } }) else { throw AgentError.nothingToContinue }
        if last.role == "assistant" {
            let steering = await steeringQueue.drain()
            if !steering.isEmpty { try await runPromptMessages(steering, skipInitialSteeringPoll: true); return }
            let follow = await followUpQueue.drain()
            if !follow.isEmpty { try await runPromptMessages(follow); return }
            throw AgentError.cannotContinueFromAssistant
        }
        try await runLifecycle { [self] emit in
            let (ctx, cfg, sf) = await self.snapshot(skipInitialSteeringPoll: false)
            return try await AgentLoop.runContinue(context: ctx, config: cfg, emit: emit, stream: sf)
        }
    }

    private func runPromptMessages(_ messages: [AgentMessage], skipInitialSteeringPoll: Bool = false) async throws {
        try await runLifecycle { [self] emit in
            let (ctx, cfg, sf) = await self.snapshot(skipInitialSteeringPoll: skipInitialSteeringPoll)
            return await AgentLoop.run(prompts: messages, context: ctx, config: cfg, emit: emit, stream: sf)
        }
    }

    private func snapshot(skipInitialSteeringPoll skip: Bool) -> (AgentContext, AgentLoopConfig, StreamFn) {
        var cfg = AgentLoopConfig(model: state.model, reasoning: state.thinkingLevel == .off ? nil : state.thinkingLevel,
                                  convertToLlm: convertToLlm, toolExecution: toolExecution, maxTokens: maxTokens, sessionId: sessionId)
        cfg.transformContext = transformContext
        cfg.beforeToolCall = beforeToolCall; cfg.afterToolCall = afterToolCall; cfg.finishTurn = finishTurn
        cfg.prepareRequest = prepareRequest; cfg.prepareNextTurn = prepareNextTurn
        cfg.idempotencyKey = idempotencyKey
        let steering = steeringQueue, follow = followUpQueue
        let skipBox = SkipBox(skip)
        cfg.getSteeringMessages = { if skipBox.take() { return [] }; return await steering.drain() }
        cfg.getFollowUpMessages = { await follow.drain() }
        return (AgentContext(messages: state.messages, tools: state.tools), cfg, streamFn)
    }

    private func runLifecycle(_ body: @escaping @Sendable (@escaping AgentEventSink) async throws -> AgentLoopResult) async throws {
        if activeTask != nil { throw AgentError.busy }
        state.isStreaming = true; state.streamingMessage = nil; state.errorMessage = nil; state.parked = nil
        let emit: AgentEventSink = { [weak self] e in await self?.processEvents(e) }
        let task = Task { [weak self] in
            do {
                let r = try await body(emit)
                await self?.noteResult(r)
            } catch {
                await self?.handleRunFailure(error, aborted: Task.isCancelled)
            }
        }
        activeTask = task
        if abortLatched { abortLatched = false; task.cancel() }
        await task.value
        finishRun()
    }

    private func noteResult(_ r: AgentLoopResult) { state.parked = r.parked }

    private func handleRunFailure(_ error: any Error, aborted: Bool) async {
        let failure = AssistantMessage(content: [.text(TextContent(""))], provider: state.model.provider, model: state.model.id, usage: .zero,
                                       stopReason: aborted ? .aborted : .error, errorMessage: errorText(error))
        let m = AgentMessage.llm(.assistant(failure))
        await processEvents(.messageStart(m)); await processEvents(.messageEnd(m))
        await processEvents(.turnEnd(message: m, toolResults: [])); await processEvents(.agentEnd(messages: [m]))
    }

    private func finishRun() {
        state.isStreaming = false; state.streamingMessage = nil; state.pendingToolCalls = []
        activeTask = nil
        let w = idleWaiters; idleWaiters = []
        for c in w { c.resume() }
    }

    /// Reduces internal state for an event, then awaits listeners in order (pi `processEvents`).
    private func processEvents(_ event: AgentEvent) async {
        switch event {
        case .messageStart(let m): state.streamingMessage = m
        case .messageUpdate(let m, _): state.streamingMessage = m
        case .messageEnd(let m): state.streamingMessage = nil; state.messages.append(m)
        case .toolExecutionStart(let id, _, _): state.pendingToolCalls.insert(id)
        case .toolExecutionEnd(let id, _, _, _, _): state.pendingToolCalls.remove(id)
        case .turnEnd(let m, _): if let a = m.assistant, let e = a.errorMessage { state.errorMessage = e }
        case .agentEnd: state.streamingMessage = nil
        default: break
        }
        let ls = listeners
        for l in ls { await l.fn(event) }
    }
}

final class SkipBox: @unchecked Sendable {
    private let lock = NSLock(); private var skip: Bool
    init(_ s: Bool) { skip = s }
    func take() -> Bool { lock.lock(); defer { lock.unlock() }; let v = skip; skip = false; return v }
}
