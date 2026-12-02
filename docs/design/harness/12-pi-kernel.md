# 12 - The pi kernel in Swift: spec for the resident on-phone harness

Status: design, not implemented. Scope: the agent core of the ANet Hi harness. It ports pi's agent kernel to Swift and wraps it in a durable layer so a turn survives suspension and kill. The native ANet node/protocol is a separate doc and appears here only as the `ANetClient` boundary.

Conventions. `pi:` paths are under `/data/projs/anet-ios/refs/pi/packages/`. `app:` paths are under `/data/projs/anet-ios/`. Every pi claim carries `file:line`. A claim I did not verify says "unverified". Verified-on-Mac claims cite the iPhoneOS27.2 SDK headers I grepped over `ssh mac`.

Relation to earlier work. `docs/design/ANetHi-agent-core.md` already fixed these: A1 (rewrite pi's core in Swift, no JS runtime), A4 (one `PolicyEngine.authorize` at the `beforeToolCall` position), A5 (T0-T3), A6 (collected content is data, tainted turns), A7 (DeepSeek default). Its section 1.4 names the modules `AgentCore / ProviderKit / SessionStore / PolicyKit / PrivacyBridge / HiTools`. This doc keeps those names and adds the piece that doc lacks: **durability and residency** (`HarnessKit`). The user's new request ("resident, can keep running by itself") is what makes that piece mandatory.

---

## 0. Findings in one page

1. pi has two layers, and the resident requirement needs both. `packages/agent` is an in-memory loop with no persistence (`pi:agent/src/agent.ts:193`, state is an in-process `MutableAgentState`). `packages/durable` is a separate, experimental durable harness (`pi:durable/README.md:3`, "Experimental. The API changes without notice") built on commits, tasks, checkpoints, signals and sleeps. The loop alone cannot survive a kill. The durable package solves exactly that, but it is built on its own `chord` document store, task scheduler and ~5.4k lines of TypeScript. **We port its semantics, not its code**: a small journal in SQLite, a recovery routine, parks (sleep/signal), and a replay policy per tool.
2. The loop is small and already shaped for recovery. `runAgentLoopContinue` resumes from any transcript whose last message is not an assistant message (`pi:agent/src/agent-loop.ts:137-158`; `Agent.continue()` same rule, `pi:agent/src/agent.ts:393-424`). `runToolCall` is exported to run one call through validate/before/execute/after without events (`pi:agent/src/agent-loop.ts:793-822`). Those two functions are the recovery seams; no change to the loop is needed.
3. The only deliberate extension to the pi loop contract: `beforeToolCall` may **park** the call, not only block it (pi-agent's `BeforeToolCallResult` has `block/reason/terminate`, `pi:agent/src/types.ts:66-77`; pi-durable's `beforeTool` can return `{sleep:{signals,until}}`, `pi:durable/README.md:786-818`). Approvals need this, and they must survive a restart.
4. iOS cannot run a resident process. "Resident" must be built from: a durable journal, a recoverable run, and a set of wake sources (foreground, `beginBackgroundTask`, BGTaskScheduler, iOS 26 `BGContinuedProcessingTask`, local notifications). `BGContinuedProcessingTask` exists in the installed SDK (`BGTask.h:124-146`, `BGTaskRequest.h:93-158`, iOS 26.0, user-initiated, must show progress, may be expired if it looks stalled). Current `UIBackgroundModes` is only `[audio, screen-capture]` (`app:project.yml:71`), so there is **no** BG task entitlement or identifier today.
5. Privacy is the hardest part to make durable. `RedactionSession` keeps its placeholder table only in memory (`app:Packages/HiKit/Sources/HiCore/Privacy.swift:177-189`), and `redact` does not consult previously seen originals first (`Privacy.swift:193-229`). A resumed run would mint different placeholders and corrupt the model's view of its own history. Needed: a persisted table, a restore initializer, and a "known originals first" pass. Specified in section 8.
6. The existing `ChatClient` is text-only (`app:Packages/HiKit/Sources/HiLLM/ChatClient.swift:28-34`, `ChatMessage{role,content:String}`) and has no `tools`, `tool_calls`, `reasoning_content` or `usage`. DeepSeek tool calling needs a new provider (section 9). `HiBrain`'s redact-then-`verifyOutbound` shape (`app:Packages/HiKit/Sources/HiLLM/HiBrain.swift:54-55`, `:107-118`) is the template for the privacy boundary and is kept.
7. `CommandHub`/`ApprovalPolicy`/`TrustLevel` are reusable as the human-facing half (approval cards, T0-T3, Face ID, grants), but they assume every approval belongs to a `TaskRecord` (`ApprovalRecord.taskID: String`, non-optional, `app:Packages/HiKit/Sources/HiCore/Stream/Records.swift:90`). Local-agent approvals need a pseudo-task or a schema change (section 11).

---

## 1. Concept map: what to port, what to drop

| pi concept | pi source | Swift type (module) | Decision |
|---|---|---|---|
| Message union: system/user/assistant/toolResult | `pi:ai/src/types.ts:589-687` | `Message` (AgentCore) | Port exactly, JSON-compatible |
| Content blocks text/thinking/image/toolCall | `pi:ai/src/types.ts:438-479` | `TextContent, ThinkingContent, ImageContent, ToolCall` | Port; `toolCall.argumentsError` kept |
| `Usage`, `StopReason` | `types.ts:481-517` | `Usage`, `StopReason` | Port; drop `deferred` and `cacheWrite1h` |
| Mid-conversation `SystemMessage{sections,toolsAdded,toolsRemoved}` | `types.ts:589-605`, `agent-loop.ts:342-388` | `SystemMessage` | Port (transcript bookkeeping); wire form differs, section 9.3 |
| `AssistantMessageEvent` stream | `types.ts:856-872` | `AssistantMessageEvent`, `AssistantMessageEventStream` | Port |
| `StreamFn` contract (never throws; errors in-band) | `pi:agent/src/types.ts:21-40` | `ModelProvider.stream` | Port; contract is load-bearing |
| `AgentEvent` | `pi:agent/src/types.ts:528-551` | `AgentEvent` | Port exactly |
| `AgentTool`, `AgentToolResult` | `types.ts:424-512` | `AgentTool` protocol, `AgentToolResult` | Port; add `annotations`, `park` outcome |
| `AgentLoopConfig` hooks | `types.ts:193-340` | `AgentLoopConfig` | Port all hooks used; see 3.4 |
| Turn loop (outer follow-up, inner steering/tools) | `agent-loop.ts:172-336` | `AgentLoop.run` | Port line for line |
| Parallel/sequential tool execution, terminate hint | `agent-loop.ts:518-700` | `ToolPipeline` | Port; default **sequential** on phone |
| `length` truncation fails every tool call | `agent-loop.ts:300-312`, `:488-516` | `failToolCallsFromTruncatedMessage` | Port |
| `Agent` (state, listeners, queues, abort) | `pi:agent/src/agent.ts:193-623` | `actor Agent` | Port |
| `PendingMessageQueue` steering/followUp, `QueueMode` | `agent.ts:149-190`, `types.ts:55` | `PendingMessageQueue` | Port; **persisted** (5.3) |
| `proxy.ts` (server-routed stream fn) | `pi:agent/src/proxy.ts:1-398` | none | **Drop.** Hi talks to DeepSeek directly (decision A7 in agent-core says "our gateway"; see risk R8) |
| Session JSONL tree: `id/parentId`, entries | `pi:coding-agent/src/core/session-manager.ts:41-197` | `SessionEntry`, `SessionStore` | Port the entry model; storage is SQLite, JSONL is import/export |
| `buildContextEntries`, compaction entry, `firstKeptEntryId` | `session-manager.ts:476-520` | `SessionStore.buildContext` | Port |
| `branch`, `branchWithSummary`, `resetLeaf` | `session-manager.ts:1618-1660` | `SessionStore.branch*` | Port; UI exposes only "edit and resend" and "retry" |
| Compaction (cut points, thresholds, summary) | `pi:coding-agent/src/core/compaction/compaction.ts:120-130, 267-269, 397-480, 861-` | `Compactor` | Port with phone budgets (7) |
| Durable: intent committed before effect, `replay: safe/never` | `pi:durable/README.md:339`, `pi:durable/src/harness/tool.ts:238-266` | `DurableTool`, `ReplayPolicy` | Port semantics |
| Durable: crash loop budget (`restartLimit`=5, retry 3x, 2s..60s) | `pi:durable/src/harness/agent.ts:23-28, 61` | `RestartBudget` | Port constants as defaults |
| Durable: sleeps and signals (parks) | `pi:durable/README.md:140-262, 395-436` | `Park`, `SignalStore`, `WakeScheduler` | Port minimal |
| Durable: `onWake` host-armed alarm for evictable hosts | `pi:durable/README.md:166-212` | `WakeHost` | Port; **this is the iOS pattern** |
| Durable: idempotent `submit` by `requestId` | `pi:durable/README.md:125-134` | `RunInbox.submit(requestId:)` | Port |
| Durable: task graph, nested tool calls, codemode, MCP, subagents, forks, documents/chord, telemetry | `pi:durable/README.md:369-394, 459-472, 876-975` | none | **Drop** (not needed by a single-agent phone harness) |
| Extensions system (jiti loader, hooks) | `pi:coding-agent/src/core/extensions/*` | none | **Drop.** Fixed set of in-binary hooks; agent-core 1.2 point 3 and App Review 2.5.2 concern |
| coding-agent tools (bash/edit/read/grep) | `pi:coding-agent/src/core/tools/*` | none | **Drop.** Hi has no shell or FS (agent-core A3) |
| pi-ai provider catalog (20+ APIs) | `pi:ai/src/api/*` | `DeepSeekProvider` only (+ `FauxProvider` for tests) | Port one |

---

## 2. Module layout and concurrency model

New SwiftPM targets in `app:Packages/HiKit/Package.swift` (currently `HiCore, HiLLM, HiTokenizer, HiPrivacyModel`):

```
AgentCore    pure Swift 6, Foundation only, no Apple-only frameworks: messages, events, loop, Agent, tools, JSONSchema
ProviderKit  ModelProvider protocol, DeepSeekProvider (URLSession), FauxProvider, SSE parser          deps: AgentCore, HiCore
SessionStore SQLite journal + session tree + compaction + JSONL import/export                         deps: AgentCore, HiCore(sqlite helpers)
HarnessKit   DurableTool, Recovery, Parks/Signals, WakeScheduler, RunInbox, HarnessRuntime actor      deps: AgentCore, SessionStore, ProviderKit, PolicyKit, PrivacyBridge
PolicyKit    TrustLevel (reuse), PolicyEngine.authorize, grants glue to CommandHub
PrivacyBridge RedactingRequestGuard, tool arg/result guards                                           deps: HiCore (Privacy.swift)
HiTools      the nine Hi tools                                                                       deps: AgentCore, HiCore (Vault, CommandHub), PolicyKit
```
`AgentCore` must compile and test on Linux (the dev loop is Linux then rsync to Mac, per `scripts/mac.sh`); it therefore uses `Foundation` only and `swift-corelibs` compatible APIs. `ProviderKit` uses `FoundationNetworking` on Linux for tests only; production uses `URLSession.bytes`. Unverified: that `URLSession.bytes` exists in swift-corelibs-foundation; the FauxProvider does not need it, and the SSE parser takes `AsyncSequence<UInt8>` so it is testable without URLSession.

Concurrency (Swift 6 strict):
- `Agent` is an `actor`. All value types are `Sendable` structs/enums. No `@unchecked Sendable` in AgentCore.
- pi's `AbortSignal` becomes **task cancellation**. `Agent.abort()` cancels the stored run `Task`. Every hook and tool must treat `Task.isCancelled`/`try Task.checkCancellation()` as pi treats `signal.aborted`. `prepareToolCall` returns an error result "Operation aborted" if aborted, so every tool call still gets a result (`pi:agent/src/agent-loop.ts:715-722`). The port keeps that invariant: **every `toolCall` in a committed assistant message ends with exactly one `toolResult` entry**, even on abort, error, validation failure, or recovery.
- One `HarnessRuntime` actor per process owns one `Agent` per session and serializes all journal writes. Extensions (Share, Intents, widgets) never run the harness; they enqueue inputs through the existing App Group spool (`app:Packages/HiKit/Sources/HiCore/HiPaths.swift:9-12`) and the main app drains them (single writer, no cross-process locking; pi-durable has the same rule, `pi:durable/README.md:1054`).

---

## 3. AgentCore: types and signatures

### 3.1 JSON and messages

```swift
public indirect enum JSONValue: Sendable, Hashable, Codable {
    case null, bool(Bool), int(Int64), double(Double), string(String), array([JSONValue]), object([String: JSONValue])
}
public typealias JSONObject = [String: JSONValue]

public struct TextContent: Sendable, Hashable, Codable { public var text: String }            // type:"text"
public struct ThinkingContent: Sendable, Hashable, Codable {
    public var thinking: String
    public var signature: String?     // pi: thinkingSignature (types.ts:450-458). DeepSeek: unused, see 9.2
    public var redacted: Bool
}
public struct ImageContent: Sendable, Hashable, Codable { public var data: Data; public var mimeType: String } // see rule: never sent, 8.5
public struct ToolCall: Sendable, Hashable, Codable {
    public var id: String; public var name: String
    public var arguments: JSONObject
    public var argumentsError: String?   // set when complete args text was not a JSON object; arguments == [:] (types.ts:466-479)
}
public enum AssistantBlock: Sendable, Hashable, Codable { case text(TextContent), thinking(ThinkingContent), toolCall(ToolCall) }

public enum StopReason: String, Sendable, Codable { case pending, stop, length, toolUse, error, aborted }

public struct Usage: Sendable, Hashable, Codable {
    public var input, output, cacheRead, cacheWrite: Int
    public var reasoning: Int?          // subset of output (types.ts:481-516)
    public var totalTokens: Int
    public var cost: Cost               // catalog-derived; Cost{input,output,cacheRead,cacheWrite,total: Double}
}

public struct ToolDecl: Sendable, Hashable, Codable { public var name: String; public var description: String; public var parameters: JSONSchema }

public struct SystemMessage: Sendable, Hashable, Codable {
    public var content: String
    public var sections: [String: String?]   // name -> text, nil removes (types.ts:589-605)
    public var toolsAdded: [ToolDecl]; public var toolsRemoved: [String]
    public var timestamp: Date
}
public struct UserMessage: Sendable, Hashable, Codable { public var content: [UserContent]; public var timestamp: Date }
public enum UserContent: Sendable, Hashable, Codable { case text(TextContent), image(ImageContent) }

public struct AssistantMessage: Sendable, Hashable, Codable {
    public var content: [AssistantBlock]
    public var provider: String; public var model: String
    public var responseId: String?
    public var usage: Usage
    public var stopReason: StopReason
    public var errorMessage: String?
    public var thinkingLevel: ThinkingLevel
    public var timestamp: Date; public var durationMs: Int?
}
public struct ToolResultMessage: Sendable, Hashable, Codable {
    public var toolCallId: String; public var toolName: String
    public var content: [UserContent]       // what the model sees
    public var details: JSONValue?          // UI/audit only, never sent (types.ts:668-685)
    public var isError: Bool
    public var timestamp: Date; public var durationMs: Int?
}
public enum Message: Sendable, Hashable, Codable { case system(SystemMessage), user(UserMessage), assistant(AssistantMessage), toolResult(ToolResultMessage) }

/// pi extends AgentMessage by TS declaration merging (pi:agent/src/types.ts:355-372). Swift has no such thing:
/// one open case, same shape as pi's CustomMessageEntry (session-manager.ts:159-166).
public struct CustomMessage: Sendable, Hashable, Codable {
    public var customType: String           // "hi.wake", "hi.approval_result", "hi.notice", "hi.memory_context"
    public var content: [UserContent]; public var details: JSONValue?
    public var display: Bool; public var timestamp: Date
}
public enum AgentMessage: Sendable, Hashable, Codable { case llm(Message), custom(CustomMessage) }

public enum ThinkingLevel: String, Sendable, Codable { case off, minimal, low, medium, high, xhigh, max }  // types.ts:349
```
Codable layout: encode with a `role`/`type` discriminator and the same field names as pi so `SessionStore.exportJSONL` produces files pi's `parseSessionEntries` accepts (`pi:coding-agent/src/core/session-manager.ts:355`). Dates encode as epoch milliseconds (pi uses numbers, `types.ts:603`). `AgentCore` has golden tests against pi-generated JSONL (agent-core 1.3 point 1: goldens are made on the dev box only, never in the app or CI `npm install`).

### 3.2 Events and the provider stream

```swift
public enum AssistantMessageEvent: Sendable {
    case start(partial: AssistantMessage)
    case textStart(Int, AssistantMessage), textDelta(Int, String, AssistantMessage), textEnd(Int, String, AssistantMessage)
    case thinkingStart(Int, AssistantMessage), thinkingDelta(Int, String, AssistantMessage), thinkingEnd(Int, String, AssistantMessage)
    case toolcallStart(Int, AssistantMessage), toolcallDelta(Int, String, AssistantMessage), toolcallEnd(Int, ToolCall, AssistantMessage)
    case done(StopReason, AssistantMessage)          // stop | length | toolUse
    case error(StopReason, AssistantMessage)         // error | aborted; message carries errorMessage
}   // mirrors pi:ai/src/types.ts:856-872

public struct AssistantMessageEventStream: AsyncSequence, Sendable {
    public typealias Element = AssistantMessageEvent
    public func makeAsyncIterator() -> AsyncStream<AssistantMessageEvent>.Iterator
    public func result() async -> AssistantMessage     // final message; resolved by done/error
}

public struct StreamOptions: Sendable {
    public var reasoning: ThinkingLevel?; public var maxTokens: Int?; public var sessionId: String?
    public var maxRetryDelay: Duration?; public var requestId: String      // see 9.5, used for transport tagging
}

public protocol ModelProvider: Sendable {
    /// MUST NOT throw. Request/model/runtime failures are returned as an in-band .error event with stopReason
    /// .error or .aborted and errorMessage set (contract: pi:agent/src/types.ts:21-40).
    func stream(model: ModelInfo, context: TranscriptContext, options: StreamOptions) async -> AssistantMessageEventStream
}
public typealias StreamFn = @Sendable (ModelInfo, TranscriptContext, StreamOptions) async -> AssistantMessageEventStream

public struct ModelInfo: Sendable, Hashable { public var id: String; public var provider: String; public var reasoning: Bool
    public var contextWindow: Int; public var maxTokens: Int; public var cost: ModelCost; public var compat: ModelCompat }
/// pi normalizeContext folds systemPrompt+tools into the leading SystemMessage and brands the result (pi:ai/src/types.ts:821-854).
public struct TranscriptContext: Sendable { public var messages: [Message] }
```
The brand trick in pi (`transcriptContextBrand`) guarantees a raw context cannot reach a provider by accident. We reuse the idea for privacy: `RedactedContext` (section 8) is the **only** type `DeepSeekProvider.stream` accepts, so un-redacted text cannot compile into a request. `TranscriptContext` is internal to AgentCore; `ModelProvider` takes `RedactedTranscript` (wrapper with an `internal init`).

### 3.3 Tools

```swift
public struct ToolAnnotations: Sendable, Hashable {       // agent-core 2.1: worst-case defaults
    public var readOnly = false, destructive = true, openWorld = true
}
public enum ReplayPolicy: String, Sendable { case never, safe }        // pi:agent/src/types.ts:502
public enum ToolExecutionMode: String, Sendable { case sequential, parallel }

public struct AgentToolResult: Sendable {                               // pi:agent/src/types.ts:424-446
    public var content: [UserContent]; public var details: JSONValue?
    public var isError = false; public var terminate = false
}
public enum Park: Sendable {                                            // ported from pi-durable parks, pi:durable/README.md:395-436
    case signal(keys: [String], until: Date?, checkpoint: JSONValue?)
    case sleep(until: Date, checkpoint: JSONValue?)
}
public enum ToolOutcome: Sendable { case result(AgentToolResult), park(Park) }

public struct WakeInfo: Sendable { public enum Reason: Sendable { case signal(key: String, value: JSONValue), expired, due } ; public var reason: Reason }

public struct ToolInvocation: Sendable {
    public var toolCallId: String
    public var arguments: JSONObject                // already validated and rehydrated (8.4)
    public var idempotencyKey: String               // "hi:" + sha256(sessionId + ":" + toolCallId) hex, stable across replays
    public var wake: WakeInfo?; public var checkpoint: JSONValue?   // set when re-executed after a park
    public var onUpdate: @Sendable (AgentToolResult) -> Void
}

public protocol AgentTool: Sendable {
    var name: String { get }; var label: String { get }; var description: String { get }
    var parameters: JSONSchema { get }
    var annotations: ToolAnnotations { get }
    var replay: ReplayPolicy { get }                // default .never
    var executionMode: ToolExecutionMode? { get }   // per-tool override (types.ts:508-511)
    var minTrust: TrustLevel { get }                // visibility floor, section 10
    func prepareArguments(_ raw: JSONValue) -> JSONValue            // compat shim before validation (types.ts:484-488)
    func execute(_ call: ToolInvocation) async throws -> ToolOutcome
}
```
`JSONSchema` is a Codable subset: `type` (object/string/integer/number/boolean/array), `properties`, `required`, `enum`, `items`, `minimum/maximum`, `minLength/maxLength`, `additionalProperties:false`, `description`. `JSONSchemaValidator.validate(_:against:) -> Result<JSONObject, [ValidationIssue]>` coerces numeric strings to numbers only where pi's `validateToolArguments` does (not verified here; port its tests). On validation failure the loop returns an error toolResult with the issue list (`pi:agent/src/agent-loop.ts:708-780`), so the model self-corrects.

### 3.4 Loop configuration

```swift
public enum GateDecision: Sendable {                // pi BeforeToolCallResult + durable beforeTool sleep
    case allow
    case block(reason: String, terminate: Bool = false)
    case park(Park)                                 // NEW vs pi-agent. Re-runs from the top after each wake (pi:durable/README.md:786-818)
}
public struct AfterToolOverride: Sendable { public var content: [UserContent]?; public var details: JSONValue?
    public var isError: Bool?; public var terminate: Bool? }       // field-by-field replace, no deep merge (types.ts:80-110)

public struct AgentLoopConfig: Sendable {
    public var model: ModelInfo; public var reasoning: ThinkingLevel?
    public var convertToLlm: @Sendable ([AgentMessage]) async -> [Message]
    public var transformContext: (@Sendable ([AgentMessage]) async -> [AgentMessage])?       // compaction view, pruning
    public var beforeToolCall: (@Sendable (BeforeToolCallContext) async -> GateDecision)?
    public var afterToolCall:  (@Sendable (AfterToolCallContext) async -> AfterToolOverride?)?
    public var finishTurn: (@Sendable (AgentTurnContext) async -> AgentTurnDecision?)?
    public var prepareRequest: (@Sendable (PrepareRequestContext) async -> AgentRequestUpdate?)?
    public var prepareNextTurn: (@Sendable (PrepareNextTurnContext) async -> AgentLoopTurnUpdate?)?
    public var getSteeringMessages: (@Sendable () async -> [AgentMessage])?
    public var getFollowUpMessages: (@Sendable () async -> [AgentMessage])?
    public var toolExecution: ToolExecutionMode            // phone default .sequential; pi default is parallel (types.ts:317)
}
```
Contracts carried over verbatim: `convertToLlm`, `transformContext`, `getSteeringMessages`, `getFollowUpMessages` must not throw (pi:agent/src/types.ts:231-306). Hooks `beforeToolCall`/`afterToolCall` receive an already-validated `args` (types.ts:56-58 comment: "Validated tool arguments").

Why default sequential: pi's parallel mode emits `tool_execution_end` in completion order but result messages in source order (`pi:agent/src/types.ts:41-46`). On a phone with one SQLite writer and approvals that park, sequential removes the reorder bookkeeping in recovery (6.4) at little cost: Hi tools are fast local reads, and the slow ones (`send_task`, `request_approval`) park anyway.

### 3.5 The loop and `Agent`

`AgentLoop.run(prompts:context:config:emit:streamFn:)` and `AgentLoop.runContinue(context:config:emit:streamFn:)` are line-for-line ports of `runAgentLoop`/`runAgentLoopContinue` and `runLoop` (`pi:agent/src/agent-loop.ts:111-336`). Behaviors that must be preserved (each gets a unit test against a FauxProvider script):

1. Steering polled once at start (`:179`), after each turn (`:317`), and again after `prepareNextTurn` if nothing was polled (`:200-203`).
2. Follow-ups polled only when the inner loop would otherwise stop (`:322-328`).
3. `error`/`aborted` assistant message is terminal: `finishTurn`, `turn_end`, `agent_end`, return (`:251-264`).
4. `stopReason == .length` with tool calls: every call fails with an error result, none executes (`:270-282`, `:488-516`).
5. `finishTurn` may return `.end` or `.continue` (`:155-165`, `:307-336`).
6. `terminate` only ends the batch if **every** finalized result sets it (`:690-692`).

```swift
public actor Agent {
    public struct State: Sendable {
        public private(set) var systemPrompt: String          // derived from leading system message
        public var model: ModelInfo; public var thinkingLevel: ThinkingLevel
        public var tools: [any AgentTool]; public var messages: [AgentMessage]
        public private(set) var isStreaming: Bool; public private(set) var streamingMessage: AgentMessage?
        public private(set) var pendingToolCalls: Set<String>; public private(set) var errorMessage: String?
    }
    public init(options: AgentOptions)
    public var state: State { get }
    public func subscribe(order: Int, _ listener: @escaping @Sendable (AgentEvent) async -> Void) -> Subscription
    public func prompt(_ input: AgentInput) async throws        // throws .busy if running (agent.ts:380-391)
    public func `continue`() async throws                       // last message must not be assistant, or drains queues (agent.ts:393-424)
    public func steer(_ m: AgentMessage); public func followUp(_ m: AgentMessage)
    public func abort()                                         // cancels the run Task
    public func waitForIdle() async
    public func reset() throws
    public var steeringMode: QueueMode; public var followUpMode: QueueMode     // default .oneAtATime (agent.ts:243-244)
}
```
Listener order is part of the contract: pi awaits listeners in subscription order and counts them toward run settlement (`pi:agent/src/agent.ts:575-616`, doc at `:196-213`). The port gives listeners an explicit `order`; **the journal listener has order 0 and is awaited before any UI listener**, so nothing is shown before it is stored (pi-durable's rule, `pi:durable/README.md:92`). `handleRunFailure` (`agent.ts:536-562`) is ported: a thrown error becomes a synthetic assistant message with `stopReason .error/.aborted` plus `message_start/message_end/turn_end/agent_end`.

---

## 4. Session store and branching

SQLite, **separate file** `harness.sqlite` in `HiPaths.vaultDirectory()` (`HiPaths.swift:26-34`: Application Support, excluded from backup). Not in the App Group (extensions do not run the harness) and not in `vault.sqlite` (avoid `Vault.schemaVersion` coupling, `Vault.swift:36`). `PRAGMA journal_mode=WAL` as Vault does (`Vault.swift:27`) plus `synchronous=FULL` for the journal (pi-durable's own SQLite default is NORMAL and warns the newest commit may be lost on power loss, `pi:durable/README.md:1029`; the phone can be killed by jetsam at any time and we prefer losing nothing). Data-protection class: the iOS default is complete-until-first-user-authentication (Vault sets none, grep of `FileProtection` in `Packages/` and `App/` found no explicit setting), which allows a background wake while locked after the first unlock. Do not raise it to `.complete`: that would make every locked-screen BG task fail to open the DB. Unverified on device.

```sql
CREATE TABLE h_session(
  id TEXT PRIMARY KEY, created_at REAL NOT NULL, header TEXT NOT NULL,         -- JSON SessionHeader (pi:session-manager.ts:43-50, version 3)
  leaf_id TEXT, model TEXT NOT NULL, thinking TEXT NOT NULL, trust INTEGER NOT NULL DEFAULT 1);
CREATE TABLE h_entry(
  session_id TEXT NOT NULL, seq INTEGER NOT NULL, id TEXT NOT NULL, parent_id TEXT,   -- append-only; seq is the commit order
  type TEXT NOT NULL, ts REAL NOT NULL, body TEXT NOT NULL,                          -- JSON, pi entry shapes (session-manager.ts:57-197)
  wire TEXT, wire_ver INTEGER,                                                       -- memoized redacted wire form, 8.3
  PRIMARY KEY(session_id, seq), UNIQUE(session_id, id));
CREATE INDEX h_entry_parent ON h_entry(session_id, parent_id);
```
Entry types ported: `message`, `thinking_level_change`, `model_change`, `usage`, `compaction`, `branch_summary`, `custom`, `custom_message`, `context_edit`, `label`, `session_info` (`pi:coding-agent/src/core/session-manager.ts:64-197`). Added Hi-specific `custom` types: `hi.trust_change` (level, grantId, reason; persists "档位状态进会话" like agent-core 3.8), `hi.wake_scheduled`, `hi.notice`.

```swift
public struct SessionEntry: Sendable, Codable { public var id: String; public var parentId: String?; public var timestamp: Date; public var kind: Kind
    public enum Kind: Sendable, Codable { case message(AgentMessage), thinkingLevelChange(ThinkingLevel), modelChange(provider: String, modelId: String),
        usage(UsageEntry), compaction(CompactionEntry), branchSummary(BranchSummaryEntry), custom(customType: String, data: JSONValue?),
        customMessage(CustomMessage), contextEdit(targetId: String, replacement: [UserContent]??), label(targetId: String, label: String?), sessionInfo(name: String?) } }

public actor SessionStore {
    public func open(_ id: String) throws -> SessionHandle
    /// Appends and advances leaf in ONE transaction (see 6.2 for what else joins that transaction).
    public func append(_ kind: SessionEntry.Kind, to s: SessionHandle, also: (Transaction) throws -> Void = { _ in }) throws -> SessionEntry
    public func buildContext(_ s: SessionHandle, leaf: String? = nil) throws -> SessionContext   // messages + thinking + model, compaction applied
    public func branch(_ s: SessionHandle, from entryId: String) throws                          // leaf := entryId; next append becomes its child (session-manager.ts:1618-1624)
    public func branchWithSummary(_ s: SessionHandle, from: String, summary: String) throws
    public func children(of id: String) throws -> [SessionEntry]
    public func exportJSONL(_ s: SessionHandle) throws -> Data
    public static func importJSONL(_ d: Data) throws -> SessionHandle                           // runs pi's v1->v3 migrations (session-manager.ts:286-350)
}
```
`buildContext` follows `buildContextEntries` exactly (`session-manager.ts:476-520`): walk leaf to root; if the path has a compaction entry, emit `[compaction, entries from firstKeptEntryId up to the compaction, entries after it]`, dropping stale system messages before the kept range.

Branching in the Hi UI: a single human "stream" does not show a tree. Two product-level uses only: (a) **retry** a failed/aborted turn = `branch(from: parentOfFailedAssistant)`, (b) **edit and resend** a user message = `branch(from: parentOfThatUserEntry)`. The tree keeps the abandoned branch for audit. Everything else (labels, fork-to-new-session, `/tree` navigation) is not exposed.

---

## 5. Turn flow, queues, abort

### 5.1 One input, end to end

```
UI / Share / Intent / wake / peer reply
  -> RunInbox.submit(requestId, input)                    (idempotent by requestId, durable)
  -> if session idle:  agent.prompt(msgs) else: agent.steer(msg)  or  agent.followUp(msg)   (chosen by input.kind, 5.2)
  -> AgentLoop: turn_start
       -> transformContext (compaction view)  -> convertToLlm -> PrivacyBridge.prepare -> provider.stream
       -> assistant message streamed; message_end committed
       -> for each toolCall: gate (policy) -> [park?] -> DurableTool.execute -> toolResult committed
       -> finishTurn, turn_end; poll steering; loop while toolCalls or steering
  -> follow-up poll; agent_end; session idle
```

### 5.2 Which queue a new input uses

pi: `steer` is injected after the current turn's tools finish and tool calls of the current assistant message are **not** skipped (`pi:agent/src/types.ts:287-293`); `followUp` waits until the agent would stop (`:299-306`).

| Input while a run is active | Queue | Why |
|---|---|---|
| User types a new message in the Hi box | steer | They are correcting course (`steer` means "interrupt after this turn") |
| Peer reply / ANet task event (`ANetEvent.step/finished/failed`, `Contracts.swift:68-73`) | follow-up | Information, must not disturb the current thought |
| Wake fired while a run is active | follow-up (`hi.wake` custom message) | Same |
| Approval decision | **signal**, not a message | It unparks a gate (section 7) |

Both modes default `.oneAtATime` (`agent.ts:255-256`), meaning one queued message is delivered per drain point. `Agent.peekQueuedMessages` is ported for the UI's "queued" chip (`agent.ts:339-342`).

### 5.3 Persisted queues

```sql
CREATE TABLE h_queue(
  id TEXT PRIMARY KEY, session_id TEXT NOT NULL, kind TEXT NOT NULL CHECK(kind IN('steer','followUp')),
  seq INTEGER NOT NULL, message TEXT NOT NULL, request_id TEXT UNIQUE, enqueued_at REAL NOT NULL,
  delivered_entry_id TEXT);                       -- set in the SAME transaction that appends the user entry
```
`PendingMessageQueue.drain()` in the port is `HarnessQueue.drain()`: one transaction that (1) picks the oldest undelivered row(s) by mode, (2) appends the message entry, (3) sets `delivered_entry_id`. A crash between enqueue and drain leaves the row undelivered; after restart it is drained normally. A crash cannot deliver twice, because delivery is the same transaction as the entry.

### 5.4 Abort

- `Agent.abort()` cancels the run `Task`. The provider stream's `URLSession.bytes` iteration is cancelled with it; `DeepSeekProvider` converts cancellation into an in-band `.error(.aborted, ...)` (contract in 3.2).
- Tools see cancellation. A tool that cannot be cancelled mid-effect (`send_task`) finishes its current atomic effect, then the result is recorded (success is not turned into "aborted" after the fact).
- A parked tool call receives `abort` as a signal, runs its `cancel` if any (pi-durable runs `cancel` for parked calls, `pi:durable/README.md:429-430`), and its result is `Tool X was aborted` (`pi:durable/src/harness/tool.ts:271-283`).
- `abort()` does not clear the queues (pi does not either; `clearAllQueues` is separate, `agent.ts:326-340`). The Hi "Stop" button calls `abort()` and then `clearAllQueues()`; "Pause trust" (T0 lock) additionally expires parked approvals (agent-core 3.2).

---

## 6. Durability: surviving suspension and kill

### 6.1 What "durable" means here

Every fact the loop needs to continue is in `harness.sqlite` before the UI sees it:

| Fact | Where | Committed |
|---|---|---|
| user / assistant / toolResult messages | `h_entry` | at `message_end`, by the journal listener (order 0) |
| queued steer/follow-up | `h_queue` | at enqueue |
| intent to run a tool call (final args, replay policy, idempotency key) | `h_tool_call` | before `execute()` |
| a park (keys, deadline, checkpoint) | `h_tool_call` + `h_signal` + `h_wake` | before the run releases the process |
| redaction table | `h_redaction` | at each new finding (8.2) |
| run phase and restart counters | `h_run` | at each phase change |

```sql
CREATE TABLE h_run(
  id TEXT PRIMARY KEY, session_id TEXT NOT NULL, request_id TEXT UNIQUE,
  origin TEXT NOT NULL,                      -- 'user' | 'wake' | 'peer' | 'share' | 'intent'
  state TEXT NOT NULL,                       -- 'running' | 'parked' | 'done' | 'failed'
  phase TEXT NOT NULL,                       -- 'request' | 'tools' | 'idle'   (what was in flight at last commit)
  attempt INTEGER NOT NULL DEFAULT 0,        -- provider attempt for this phase, retry budget
  restarts INTEGER NOT NULL DEFAULT 0,       -- unclean restarts, 6.5
  quiesced INTEGER NOT NULL DEFAULT 0,       -- 1 = we stopped cleanly on iOS background (6.6); does not count as a crash
  trust_cap INTEGER NOT NULL,                -- min trust the run may use, 10.4
  started_at REAL NOT NULL, updated_at REAL NOT NULL);
CREATE TABLE h_tool_call(
  run_id TEXT NOT NULL, tool_call_id TEXT NOT NULL, name TEXT NOT NULL, args TEXT NOT NULL,   -- args as validated + rehydrated
  replay TEXT NOT NULL, idem_key TEXT NOT NULL,
  phase TEXT NOT NULL,                       -- 'gate' | 'intent' | 'parked' | 'settled'
  checkpoint TEXT, result_entry_id TEXT, restarts INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY(run_id, tool_call_id));
CREATE TABLE h_signal(key TEXT PRIMARY KEY, kind TEXT NOT NULL, value TEXT, delivered_at REAL, expires_at REAL);
CREATE TABLE h_wake(id TEXT PRIMARY KEY, run_id TEXT, at REAL NOT NULL, reason TEXT NOT NULL, armed INTEGER NOT NULL DEFAULT 0, fired_at REAL);
CREATE TABLE h_redaction(session_id TEXT NOT NULL, placeholder TEXT NOT NULL, kind TEXT NOT NULL, original TEXT NOT NULL,
  PRIMARY KEY(session_id, placeholder));
```

### 6.2 The `DurableTool` decorator

pi-durable gets its crash semantics by making each tool call its own task (`pi:durable/src/harness/tool.ts:150-300`). We get the same by **wrapping** every `AgentTool` in `DurableTool`, so the loop stays untouched:

```swift
struct DurableTool: AgentTool {                        // forwards name/schema/annotations; overrides execute
    let inner: any AgentTool; let journal: Journal
    func execute(_ call: ToolInvocation) async throws -> ToolOutcome {
        // 1. commit intent (final args, replay policy, idem key) -- phase 'intent'. pi: commitIntent, tool.ts:207
        try await journal.recordIntent(call, replay: inner.replay)
        // 2. run the effect
        let out = try await inner.execute(call)
        // 3. park -> commit park (keys, until, checkpoint) in the same transaction as the phase change to 'parked'
        //    result -> the loop appends the toolResult entry; the same transaction sets h_tool_call.phase='settled'
        return out
    }
}
```
Step 3's "same transaction" is achieved by the journal listener: it handles `message_end` for the toolResult by calling `SessionStore.append(..., also: { tx in tx.settle(toolCallId) })`. There is a window between the effect finishing and the toolResult entry committing; that window is exactly what `replay` policy exists for (6.4).

### 6.3 Recovery on launch and on every wake

`HarnessRuntime.recover()` runs at process start and before any wake-driven run. Algorithm (derived from pi-durable's phase recovery, `pi:durable/src/harness/tool.ts:238-300` and generation's `interrupted`, `pi:durable/src/harness/generation.ts:570-607`):

```
for run in h_run where state in ('running','parked'):
    session = open(run.session_id); ctx = buildContext(session)
    last = ctx.messages.last
    if run.state == 'parked':
        if every parked gate has its signal or deadline passed -> resume tools step (below)
        else -> stay parked, re-arm wake (7.3). DONE
    if last is .toolResult or .user or .custom:                       // request phase was in flight
        count_restart_if_unclean(run)                                  // 6.5
        mark attempt as failed; no partial assistant entry is in context (partials are never committed)
        agent.continue()                                               // new provider request, same transcript
    elif last is .assistant with toolCalls:
        for call in last.toolCalls in source order:
            row = h_tool_call[run, call.id]
            if result entry exists for call.id: continue
            switch row?.phase:
              nil or 'gate':      run call through runToolCall (gate, validate, execute)    // never started
              'intent':           // effect may have started
                  if row.replay == 'safe' && tool.replay == 'safe' && row.restarts < restartLimit-1:
                       re-execute with the SAME idempotencyKey
                  else append toolResult(isError: true, "Tool X was interrupted and may have partially run")
              'parked':           stay parked or resume with WakeInfo
              'settled':          result lost? append from checkpoint if present else interrupted error
        then agent.continue()
    elif last is .assistant without toolCalls and stopReason == stop:
        poll follow-up queue; if empty -> run.state = 'done'
    elif last is .assistant with stopReason error/aborted: run.state = 'failed' (surface to user, 6.5)
```
Key invariants: (1) the model never sees a toolCall without a toolResult (needed by every OpenAI-compatible API); (2) an unknown-outcome effect is replayed only when **both** the stored policy and the current tool definition say `safe`, which is pi-durable's rule (`tool.ts:243`); (3) results appended during recovery may not be in assistant source order, so `convertToLlm` sorts the toolResults that follow an assistant message by that message's toolCall order before building the wire body.

### 6.4 Idempotent effects: what each Hi tool does on replay

This is the contract that makes `replay: .safe` honest. Every effect derives its identity from `idempotencyKey`, so a second run is an upsert, never a duplicate.

| Tool | Effect | Identity | replay |
|---|---|---|---|
| `memory_search`, `memory_read`, `check_approvals`, `list_peers` | read | none | safe |
| `capture_note` | `Vault.upsert(MemoryItem)` (`Vault.swift:141`, upsert) | `MemoryItem.id = "mem_" + idempotencyKey.prefix(24)` | safe |
| `create_task` | `TaskRecord` row, state `.draft` | `task_<idempotencyKey.prefix(24)>` | safe |
| `request_approval` | `ApprovalRecord` row + signal | `appr_<idempotencyKey.prefix(24)>` | safe (rerun finds the row) |
| `ask` | pending question row + signal | key = `toolCallId` | safe |
| `schedule_wake` | `h_wake` row | `wake_<idempotencyKey.prefix(24)>` | safe |
| `send_task` | `ANetClient.submit(TaskSubmission)` (`Contracts.swift:61-71, 85`) | `TaskSubmission.taskID` = id of the draft | **never** until the ANet submit is proven idempotent on `taskID` by the node doc and a test against a locally built hub; then `safe` |

`send_task` is the only effect with an external, non-reversible consequence. Treat the protocol-idempotency question as an open dependency (R3).

### 6.5 Restart budget, crash loops, clean vs unclean

- Constants from pi-durable: `restartLimit = 5` (`pi:durable/src/harness/agent.ts:61`), retries `maxRetries 3, baseDelay 2000ms, maxDelay 60000ms` (`agent.ts:23-28`).
- iOS suspension kills the process **routinely**. That is not a crash loop. So `h_run.quiesced` is set to 1 in the background handler (6.6) just before we stop; `recover()` adds to `restarts` only when `quiesced == 0` (died mid-phase without saying goodbye: jetsam, crash, force-quit). After 5 unclean restarts in a row the run ends `failed` with an assistant message `stopReason .error`, `errorMessage: "restart_limit"`, a notification, and the run does not auto-resume. This mirrors pi-durable's `restart_limit` (`pi:durable/README.md:339`).
- A provider request that was in flight at death counts as one failed attempt with backoff, not as a free retry (README `Failures and Recovery`, `pi:durable/README.md:263-271`). Partial assistant text is dropped; the UI shows the partial only live.

### 6.6 iOS residency: wake sources

Four honest facts, then the design.
- Verified in the SDK: `BGContinuedProcessingTask` (iOS 26.0) runs a user-initiated workload "even if the app is backgrounded", must report progress through `NSProgress`, shows a system Live Activity-like UI, can be expired by the scheduler if it appears stalled, and its `earliestBeginDate` is ignored (always "now"). Submission requires a foreground app. Strategy `.fail` or `.queue`; queued requests are cancelled when the user removes the app from the switcher. Identifiers use a wildcard `<bundle>.<context>.*` and handlers must be registered before launch finishes (`BGTask.h:118-146`, `BGTaskRequest.h:93-158`, `BGTaskScheduler.h:71-80`).
- Unverified on device: how long such a task actually keeps running, and whether network streaming to DeepSeek is permitted for its whole duration.
- Classic `BGAppRefreshTask`/`BGProcessingTask` give no deadline guarantee; they are best-effort and the system may never run them. `UIApplication.beginBackgroundTask` gives a short grace period (order of tens of seconds, unverified).
- There is no APNs path: the project is closed and has no push server, and the rule is not to contact external ANet services. So a peer cannot wake the phone; the phone polls or holds a connection while it is alive.

Design, `WakeHost` (the pi-durable `onWake` pattern: the harness reports `{active: Bool, at: Date?}` and the host arms whatever alarms it has, `pi:durable/README.md:166-212`):

| Situation | Mechanism | What the harness does |
|---|---|---|
| App foreground | normal; `scenePhase == .active` | Runs freely. SSE streaming |
| User sends a task then leaves the app | `BGContinuedProcessingTaskRequest(identifier: "chat.anet.hi.run.<runId>", title, subtitle)` submitted from the foreground send action, strategy `.fail` (so we know immediately and fall through) | `NSProgress` = completed turns / expected turns, updated per `turn_end`; if expired -> `quiesce()` |
| Leaving app with no continued task | `beginBackgroundTask` on `scenePhase == .background` | Finish the in-flight request if it ends in budget; at expiration handler call `quiesce()` |
| Run parked on approval or `ask` | local notification (`UNNotificationRequest`) with the approval card id; `Live Activity` via the existing `LiveActivityBridge` (`app:App/Sources/LiveActivityBridge.swift:1-20`) | Nothing runs; the signal arrives when the user acts in app/notification action |
| `schedule_wake(at)` | `BGAppRefreshTaskRequest(earliestBeginDate: at)` **and** a local notification at `at` as the guaranteed floor | On BG launch: `recover()` then run the wake. If only the notification fires: user taps, app opens, `recover()` sees `h_wake.at <= now` and runs |
| Cold launch (any) | `application(_:didFinishLaunching)` / scene connect | `HarnessRuntime.recover()` before the UI binds |

`quiesce()`: stop issuing new requests, cancel the in-flight provider task (it becomes an aborted attempt), set `h_run.quiesced = 1`, commit, `endBackgroundTask`. A BG-woken run that needs a provider request while the OS allows only a short window can use a **background `URLSession` upload task** with the request body in a file and `stream:false`; the result is delivered to the app delegate even after the app was terminated. That is how pi-durable's deferred responses work (`generation.ts` poll phase, `pi:durable/src/harness/generation.ts:330-366`). Unverified: DeepSeek non-stream latency for long outputs, and the delegate relaunch path. Treat as phase 2; phase 1 only runs requests while the app is foreground or in a continued task.

Needed project changes (not done here): `UIBackgroundModes` += `processing`, `fetch`; `BGTaskSchedulerPermittedIdentifiers` = `chat.anet.hi.harness.resume`, `chat.anet.hi.run.*`; `UNUserNotificationCenter` authorization; registration of all BG handlers before `didFinishLaunching` returns (`BGTaskScheduler.h:80`).

---

## 7. Parks, signals, wakes

### 7.1 Why parks

Approvals and `ask` can take hours. Holding a process (or a Task) for that is impossible on iOS. pi-durable's answer is a stored sleep on a signal key plus a deadline (`pi:durable/README.md:214-262`); the call's slot becomes `sleeping`, no code runs, and a signal later wakes it. We port exactly that, scoped to tool calls:

```swift
public actor SignalStore {
    public func deliver(key: String, kind: String, value: JSONValue) async -> DeliverResult   // delivered | duplicate | closed | notFound
    public func read(key: String) async -> SignalState?                                       // .value(JSONValue) | .expired
}
```
Result vocabulary and semantics are pi's (`pi:durable/README.md:256`, "Results" bullet): `duplicate` means the first value wins (a double tap on Allow), `closed` means the run or deadline is gone. Values are small (a decision and a scope), never large payloads (`pi:durable/README.md:259`, "Small values").

### 7.2 A gated call, step by step

```
beforeToolCall(call):
   decision = PolicyEngine.authorize(call, trust: effectiveTrust(run), taint: run.tainted, grant: ...)
   .allow   -> execute
   .block   -> error toolResult(reason) (model can re-plan)
   .ask     -> approvalId = "appr_" + digest(call.name + canonical(call.args))     // approval binds to the arguments it saw (README:815)
               upsert ApprovalRecord(id, taskID: pseudoTask(run), payload: redacted preview)   // idempotent
               key = "approval:" + approvalId;  until = memoized now+24h                       // D5 default 24h, Records.swift:108
               state = SignalStore.read(key)
               nil      -> return .park(.signal(keys:[key], until: until))                     // run goes 'parked'
               .expired -> .block("No approval in time")                                       // EXPIRED == denied, never auto-approve (CommandHub doc)
               .value{allow:true, scope} -> .allow   (scope task/timed: write Grant via CommandHub path, 11)
               .value{allow:false} -> .block("Not approved by user")
```
Every wake reruns the gate from the top (pi: "Every wake runs the call's checks again from the top", `pi:durable/README.md:788`), so gate code must be idempotent and deadlines memoized (`api.memo` in pi; our `h_signal.expires_at` written once).

### 7.3 Wake scheduling

`HarnessRuntime.wake() -> (active: Bool, at: Date?)`: `active` if any run is `running` or a signal/deadline is due; `at` = min of `h_wake.at` and parked `until`. Whenever it changes the runtime calls `WakeHost.arm(...)` (6.6). Early wakes are harmless, a missed one strands work (pi comment, `pi:durable/README.md:195-196`), so `WakeHost` always arms the notification floor and re-derives alarms on every app activation.

---

## 8. Privacy: every outbound prompt passes the PrivacyEngine

Existing machinery: `RegexDetector`, `FinanceModelDetector` (`HiPrivacyModel`), `RedactionSession` (stable placeholders per session, `Privacy.swift:167-229`), `StreamRehydrator` (`:263-296`), `verifyOutbound` (`:236-250`), `SensitivePolicy.sendRedactedSensitive` (`:149-153`). `HiBrain` already does redact -> `verifyOutbound` -> stream -> rehydrate (`HiBrain.swift:107-118`). The harness must do the same for **every** request, including multi-turn tool use, compaction summaries and the title/intent calls.

### 8.1 Rules

1. The transcript in `harness.sqlite` is stored **raw** (on-device, same sensitivity as Vault). The wire form is derived at the last moment and never stored in `h_entry.body`.
2. The only path to the network is `RedactingRequestGuard.prepare(_:) -> RedactedTranscript`, and `ModelProvider.stream` accepts only `RedactedTranscript` (3.2).
3. After the full request body (messages + tools + params) is serialized, `RedactionSession.verifyOutbound([bodyString])` runs. A violation throws `OutboundViolation`; the turn ends with an assistant message `stopReason .error`, `errorMessage: "outbound_blocked"`, and **no request leaves the device** (HiBrain maps the same case to `.blocked`, `HiBrain.swift:129`).
4. Model output is rehydrated before it is stored or shown: text through `StreamRehydrator` per delta; tool-call **arguments** at `toolcall_end` (placeholders in args would otherwise be fed to local tools as literal `⟦PHONE_1⟧`).
5. Tool results are redacted on the way back to the model, like memory snippets in `askEvents` (`HiBrain.swift:107-112`), per tool result, with `allowSensitive == false` replacing a whole result that has a sensitive-category finding by a stub line (`HiBrain.swift:107-111`).
6. Hard floor from agent-core H1/H2: never send P0 raw text or raw media. Concretely: `ImageContent` in any outgoing message is dropped by the guard and replaced by a text stub; `memory_read` returns derived text only (`contentText/userText`, trimmed), never a file path or bytes.
7. Tool schemas and the system prompt are static strings audited by a unit test (no user data may be interpolated into them); they are still passed through `verifyOutbound` with the body.

### 8.2 Persisting the placeholder table (required change to `Privacy.swift`)

```swift
// HiCore, additive, non-breaking
extension RedactionSession {
    public convenience init(policy: SensitivePolicy, detectors: [any PrivacyDetector], restoring: [PrivacyFinding])
    public var snapshot: [PrivacyFinding] { get }               // all findings in creation order
    public var onNewFinding: (@Sendable (PrivacyFinding) -> Void)? { get set }   // harness persists to h_redaction in the same txn as the entry
}
```
`init(restoring:)` rebuilds `byOriginal`, `byPlaceholder` and **counters** (max index per `PrivacyKind`) so new placeholders continue the sequence. Today `counters` start at zero each session (`Privacy.swift:182`), so a restored session without this would reissue `⟦PHONE_1⟧` for a different number.

`redact` needs a "known originals first" pre-pass (today it only runs detectors, `Privacy.swift:193-197`): before detection, replace every known original (longest first, canonical-form match per `canonical`, `:216-224`) with its placeholder, then run detectors on the remainder. Without it, a detector that misses "Zhang Wei" in message 1 but catches it in message 5 would give the model both the raw and the placeholder form of the same person, and a restored session could leak what a previous session had redacted.

One redaction session per harness session (`h_session.id`), restored from `h_redaction` at open. The mapping is local only (never sent, never in `ANetEvent`), as `HiBrain` states ("占位符映射只在本函数内存里", `HiBrain.swift:94`); now it lives on disk in the same protection class as the vault.

### 8.3 Wire memoization

Re-running the Core ML finance detector over a long transcript on every request is too slow. `h_entry.wire` caches each entry's redacted form with `wire_ver` = size of the redaction table when computed. Invalidate only entries whose raw text contains an original added after `wire_ver` (a substring check against the new findings, cheap). Stable wire text also keeps DeepSeek's prefix cache hits: the catalog prices cache reads at 0.006 vs 0.3 per M input tokens for `deepseek-flash` (`pi:ai/catalog/providers/deepseek.ts`, MODELS), so unstable prefixes cost real money. Order wire content for cache: static system prompt and the fixed, sorted tool list first, volatile sections last.

### 8.4 Tool arguments

`validateToolArguments` runs on the **rehydrated** arguments (they are real values for local execution); the argument digest used by approvals is computed over the redacted form shown to the user (`ApprovalPayloadInfo.preview`, `ApprovalModel.swift:13-19`), so the approval card never displays more than the model saw plus the local resolution of its own placeholders.

### 8.5 Compaction and titling calls

`Compactor` summarization input goes through the same guard; the summary text returned is rehydrated before being stored in the compaction entry (consistent with rule 1). Existing `HiBrain.guessIntent` and `askEvents` keep working through `ChatClient` unchanged in phase 1; in phase 2 they become one-turn runs on the same guard so there is exactly one outbound path (R6).

---

## 9. DeepSeek provider on the existing client

### 9.1 What to reuse from `ChatClient`

Reuse `LLMConfig` and `LLMConfig.deepSeek(apiKey:)` (`ChatClient.swift:6-26`, `fastModel: "deepseek-flash"`, `strongModel: "deepseek-v4-pro"`), `endpoint(_:_:)` (`:156`), the Bearer header, the 90 s timeout, and `URLSession.bytes` SSE reading (`:83-92`). The key comes from `LLMConfig` as today (Info.plist `HiDeepSeekKey`, from the gitignored `Config/Secrets.xcconfig`, `app:project.yml:78`); it is never printed or logged. `ChatClient.makeRequest` and `delta` are text-only and are **not** extended; `complete/stream` stay for the legacy callers. Make `endpoint` `public` so `DeepSeekProvider` shares URL handling. `LLMFlavor.anthropic` is not supported by the harness.

### 9.2 Wire format (OpenAI-compatible chat completions, DeepSeek flavor)

Request body, modeled on `pi:ai/src/api/openai-completions.ts` and the DeepSeek provider catalog:
```json
{ "model": "deepseek-flash",
  "messages": [ {"role":"system","content":"..."},
                {"role":"user","content":"..."},
                {"role":"assistant","content":null,"reasoning_content":"...","tool_calls":[{"id":"call_1","type":"function","function":{"name":"memory_search","arguments":"{\"query\":\"...\"}"}}]},
                {"role":"tool","tool_call_id":"call_1","content":"..."} ],
  "tools": [ {"type":"function","function":{"name":"memory_search","description":"...","parameters":{...}}} ],
  "tool_choice": "auto", "stream": true, "stream_options": {"include_usage": true},
  "max_tokens": 4096, "thinking": {"type":"enabled"} }
```
Per pi's DeepSeek compat (`pi:ai/catalog/providers/deepseek.ts`, compat block): `supportsStore:false` (do not send `store`), `maxTokensField:"max_tokens"`, `requiresReasoningContentOnAssistantMessages:true`, `thinkingFormat:"deepseek"`, `supportsStrictMode:true`. Code references: `include_usage` at `openai-completions.ts:759`; thinking toggle `{thinking:{type:"enabled"|"disabled"}}` at `:851-857`; `reasoning_content` forced to `""` on assistant messages when required at `:1296-1307`; assistant messages with neither content nor tool_calls are skipped at `:1310-1318`.

Therefore the replay rule: every historical assistant message sent back must carry `reasoning_content` (the stored `ThinkingContent.thinking`, redacted again, or `""`). That is why `thinking` blocks are persisted (3.1) even though the UI hides them.

SSE parsing (`StreamingToolCallDelta`, `openai-completions.ts:570-600`): `delta.content` -> text block; `delta.reasoning_content` -> thinking block (pi also accepts the `reasoning` alias, `:505-524`); `delta.tool_calls[i]` accumulates per `index`: first chunk carries `id` and `function.name`, later chunks append `function.arguments` text. Finish at stream end: parse each arguments buffer as JSON; if it is not a JSON object, emit `ToolCall(arguments: [:], argumentsError: <text>)` and the loop's validation fails with that text (`types.ts:466-479`). `finish_reason`: `stop -> .stop`, `length -> .length`, `tool_calls -> .toolUse`, anything else -> `.error` (pi maps at `openai-completions.ts:1518` onward). Usage from the final chunk (`include_usage`): input/output/total; cache hit and miss token counts are DeepSeek-specific fields, **unverified here**: confirm field names against a live call on the dev box before relying on `Usage.cacheRead`.

### 9.3 Mid-conversation system messages and tool changes

pi's `declareToolChanges` writes `SystemMessage{toolsAdded,toolsRemoved}` into the transcript when the executable tool set changes (`pi:agent/src/agent-loop.ts:342-388`), and the DeepSeek catalog enables plain mid-conversation system text only for `deepseek-v4-pro` (`catalog/providers/deepseek.ts` `finalize`), not `deepseek-flash`. Our wire rule:
- The OpenAI `tools` array in each request is **always the current visible set** (stable order: sorted by name). Tool changes need no mid-conversation message on the wire.
- A transcript `SystemMessage` that is not the leading one is sent as a `system` message for `deepseek-v4-pro`, and for `deepseek-flash` folded into the next user message as a `[system update]` block, because flash does not accept it mid-conversation per the catalog. The `declareToolChanges` messages themselves carry only a one-line note, since the `tools` array already tells the model.
- Trust changes alter the visible set (10.1) and therefore bust the prompt cache once; they are rare by design.

### 9.4 Errors, retry, overflow

In-band failure per the `StreamFn` contract. HTTP 401/403: `.error`, no retry, surface "model not configured". 429, 5xx, `URLError.timedOut/networkConnectionLost`: retry with 2 s base, x2, max 60 s, up to 3 (pi-durable defaults, `agent.ts:23-28`); honor `Retry-After`. 400 with a context-length message: trigger one compaction and retry once (`pi:durable/README.md:735`). Offline: `.error` with `errorMessage: "offline"`; the run parks with a `sleep(until: now+60s)` rather than failing, up to the restart budget, because "resident" means being patient.

### 9.5 Model choice

Default `deepseek-flash` for every turn; `deepseek-v4-pro` through `prepareRequest` (`types.ts:173-190`) only when the user taps "think harder" or a turn ended with an argument-validation failure twice in a row. No automatic upgrade on cost grounds.

---

## 10. Trust, policy and the Hi tool set

### 10.1 One decision point

`PolicyEngine.authorize` is the single `beforeToolCall` (agent-core A4). Inputs: tool annotations (worst-case defaults), `effectiveTrust` (`CommandHub.effectiveTrust`, `CommandHub.swift:109-113`, which already drops an expired T3 to T1), taint flag (agent-core 2.4/A6), active grant (`TrustGrant`, `TaskModel.swift:28-45`), `HiLock.isOn` (`HiPaths.swift:42-48`). Output: `GateDecision`. Visibility is enforced twice: the tool is absent from the `tools` array below its `minTrust`, and `authorize` still checks, so a hallucinated call to a hidden tool returns "Tool X not found" (the loop's behavior, `agent-loop.ts:728-735`).

`TrustLevel` already exists: `lookOnly=0, askEveryStep=1, trustedForTask=2, autopilot=3` (`TaskModel.swift:7-14`). The harness reuses it; it does not add levels.

### 10.2 The nine tools

All names are snake_case (OpenAI tool-name safe; agent-core's dotted names like `memory.search` are not valid in many OpenAI-compatible validators, unverified for DeepSeek, so use underscores). Parameters are JSON Schema objects with `additionalProperties:false`.

| Tool | Parameters (required in bold) | Result to model | ann (RO/D/OW) | minTrust | replay | Implementation |
|---|---|---|---|---|---|---|
| `memory_search` | **query**: string (<=200), `since`: ISO date, `until`: ISO date, `limit`: int 1..8 (default 5) | numbered redacted snippets `[n] date kind text` + ids in `details` | R / - / - | T0 | safe | `HiBrain.retrieve` (`HiBrain.swift:180-194`) -> `Vault.search` (`Vault.swift:193`), snippet cap 1200 chars as `askEvents` does |
| `memory_read` | **id**: string | full derived text of one memory (<=4000 chars), no asset paths | R / - / - | T0 | safe | `Vault.get(id:)` (`Vault.swift:181`) |
| `capture_note` | **text**: string, `title`: string (<=16), `url`: string | `saved: <id>` | - / - / - | T1 | safe | same pipeline as the Hi box Remember (agent-core 2.2), provenance `agent_generated` |
| `ask` | **question**: string, `options`: [string] (<=4), `timeout_minutes`: int (default 60) | the user's answer | R / - / - | T0 | safe | parks on `ask:<toolCallId>`; surfaces as an Activity card (existing Stage "StageAnswer"-style surface; UI owner decides) |
| `create_task` | **text**: string, `agent`: string, `due`: ISO date, `source_memory_id`: string | `draft: <taskId>` | - / - / - | T1 | safe | `CommandHub.draftTask(from:text:)` (`CommandHub.swift:117-123`); **draft only, never sends** |
| `send_task` | **task_id**: string, `trust`: int 0..3 (cap) | `queued` / `sent: <remoteId>` / `failed: <reason>` | - / - / **OW** | T1 | never (see 6.4) | `CommandHub.submit(_ draft:)` (`CommandHub.swift:167-176`): unpaired -> `.queued` (never SENT, doc comment at `CommandHub.swift:165`); locked -> `.queued` |
| `check_approvals` | `state`: waiting\|all | list of `{id, summary, risk, state, expiresAt}` | R / - / - | T0 | safe | `CommandHub.pending` and `vault.approval(id:)` |
| `request_approval` | **summary**: string, **category**: send\|calendar\|files, `detail`: string, `risk`: 0..2 | `allowed(scope)` / `denied` / `expired` | - / - / OW | T1 | safe | section 10.3 |
| `schedule_wake` | **at**: ISO date-time, **reason**: string (<=120), `recurring`: never | `scheduled: <wakeId>` | - / - / - | T1 | safe | `h_wake` row + `WakeHost` (7.3) |

Not provided (agent cannot): delete or edit memories, export, change trust or grants, read credentials, arbitrary HTTP (agent-core 2.1 "刻意没有"). `list_peers` is deliberately omitted from the nine; the target agent is chosen from `CommandHub.agents` (`CommandHub.swift:24`) by the UI, or via `create_task.agent` as a free string matched on `AgentInfo.name` (`Contracts.swift:46-50`). If real routing needs discovery, add it with the node doc.

### 10.3 `request_approval` at each trust level

An approval is a request to the human for a specific action by the agent; it is not a way for the agent to grant itself rights.

| Level | Effect |
|---|---|
| T0 (Look only / `HiLock.isOn`) | Tool is invisible. If reached anyway: block "Hi is locked". Pending approvals are expired with reason `downgraded` (agent-core 3.2) |
| T1 (Ask every time, default) | Always parks for a human decision. Card shows `ApprovalPayloadInfo` (`ApprovalModel.swift:5-19`). Allowed scopes `ApprovalPolicy.allowedScopes` = `[once, task, timed]`, or `[once]` if `requiresHold` (`ApprovalModel.swift:49-52`) |
| T2 (Trusted for this task) | If a task-scope grant covers `(category)` and the request is not `requiresHold`: `ApprovalPolicy.autoScope` returns `.task` (`ApprovalModel.swift:62-69`): auto-resolved, written to the audit log, no park. Otherwise as T1 |
| T3 (Autopilot) | Same via `TrustGrant.covers(agent:category:at:)` (`TaskModel.swift:43-47`): auto-resolved as `.timed` within the grant; out-of-scope or expired -> T1 behavior |
| Any level | `risk >= 2` or `kind == .p0raw` -> park, hold-to-confirm, `[once]` only, never auto (`ApprovalModel.swift:45`, agent-core H1/H4). Tainted turns -> park with a warning (H3). No standing grants for sensitive categories (H10) |

Because `ApprovalPolicy.autoScope` takes a `TaskRecord` (`ApprovalModel.swift:62`), local-agent approvals attach to a **pseudo task** `TaskRecord(id: "hrun_<runId>", title: <run goal>, state: .running, trust: effective level)` created by the harness, hidden from the Activity list (`deletedAt` semantics, `TaskModel.swift:54-58`). That avoids touching `ApprovalRecord.taskID` (R7).

### 10.4 Trust for wake-driven and unattended runs

A run started by a wake or a peer event has `h_run.trust_cap = min(trust at scheduling, trust at firing)`, and `origin != 'user'`. Unattended runs can never obtain a human answer, so any gate that would park simply leaves the run parked and posts a notification; nothing external executes. There is no path by which time passing raises trust: T2 falls back when the task ends or after 24 h, T3 has a mandatory expiry <= 24 h (`TrustGrant.maxDuration`, `TaskModel.swift:28`).

---

## 11. What from existing code is kept, wrapped, replaced

| Existing | Verdict | Detail |
|---|---|---|
| `LLMConfig`, `LLMConfig.deepSeek` (`ChatClient.swift:6-26`) | **keep** | Provider config source |
| `ChatClient.complete/stream` (`:48-80`) | **keep** (legacy) | Used by `HiBrain` until phase 2 |
| `ChatClient.makeRequest`, `delta` (`:112-154`) | keep, not extended | Text-only; `DeepSeekProvider` builds its own body |
| `ChatClient.endpoint` (`:156`) | **wrap** | Make public, share |
| `HiBrain.guessIntent`, `askEvents`, `retrieve` (`HiBrain.swift:50-194`) | **keep**, `retrieve` becomes the core of `memory_search` | Phase 2: `askEvents` re-implemented as a one-turn harness run so there is one outbound path |
| `HiBrain.makeSession`, redact + `verifyOutbound` pattern | **keep as template**; the harness guard generalizes it | |
| `RedactionSession`, `StreamRehydrator`, `verifyOutbound` (`Privacy.swift`) | **keep + extend** | Add restore init, snapshot, known-first pass, finding callback (8.2) |
| `CommandHub` (`Agent/CommandHub.swift`) | **keep**; becomes the host of `create_task`, `send_task`, approvals UI, grants, Face ID | Gains `HarnessApprovalBridge` that delivers `SignalStore.deliver` on `decide(...)` (`CommandHub.swift:242`) |
| `TrustLevel`, `TrustChange`, `TrustGrant`, `ApprovalPolicy`, `OneOffSuggestion` | **keep, unchanged** | Single source of trust semantics |
| `ANetClient` (`Contracts.swift:76-84`), `UnpairedANetClient`, `DemoANetClient` | **keep**; `send_task` goes through it | The native node implements `ANetClient`; protocol doc is separate |
| `ApprovalRecord` (`Records.swift:85-111`) | keep; pseudo-task workaround (10.3) | Optional later: make `taskID` optional with a migration |
| `Vault` kv, tasks, approvals tables | **keep**; harness data lives in its own DB | `trust.grant.<taskID>` kv keys stay (`CommandHub.swift:103`) |
| `ChatMessage{role,content}` | **replace** for the harness with `AgentCore.Message`; keep for legacy | |
| `AskEvent` (`Stream/AskEvent.swift:8-13`) | **wrap**: the UI keeps consuming it; an adapter maps `AgentEvent` -> `AskEvent` for Ask turns | |
| `ANetHi-agent-core.md` section 2.2 Auto router | **keep**; Router stays a one-shot classifier (`guessIntent`), the Execute path just produces a draft (`create_task`) | |
| `LiveActivityBridge` (`App/Sources/LiveActivityBridge.swift`) | **wrap**: add `HarnessActivity` for parked-on-approval and continued-task progress | |
| `HiLock` (`HiPaths.swift:42-48`) | **keep**; `PolicyEngine` reads it as T0 | |

New code, files (all new): `Packages/HiKit/Sources/AgentCore/{Messages,Events,Tools,JSONSchema,AgentLoop,Agent,Queue}.swift`; `ProviderKit/{ModelProvider,DeepSeekProvider,SSE,FauxProvider}.swift`; `SessionStore/{Schema,SessionStore,Compactor,JSONLCodec}.swift`; `HarnessKit/{HarnessRuntime,DurableTool,Recovery,SignalStore,WakeHost,RunInbox}.swift`; `PolicyKit/PolicyEngine.swift`; `PrivacyBridge/RedactingRequestGuard.swift`; `HiTools/*.swift`; tests under `Packages/HiKit/Tests/{AgentCoreTests,HarnessKitTests}`.

---

## 12. Compaction

Port `prepareCompaction/findCutPoint/compact` (`pi:coding-agent/src/core/compaction/compaction.ts:861-1000, 448-480`) with these decisions.

- Trigger: `shouldCompact(contextTokens, window, settings) = contextTokens > window - reserveTokens` (`compaction.ts:267-269`). pi's defaults are `reserveTokens 16384, keepRecentTokens 20000` (`:126-130`) against the model's real window; DeepSeek's catalog window is 1,000,000 tokens (`catalog/providers/deepseek.ts`), which would defer compaction to ~984k tokens: far too late for latency and cost on a phone. Hi defines a **working budget** `contextBudget = 64_000` tokens and compacts when `contextTokens > contextBudget - reserve(8_000)`, keeping `keepRecentTokens = 12_000`. These three numbers are initial guesses, not measured; they are `HarnessSettings` fields to calibrate against real cost per turn (R9).
- Counting: use the last assistant `usage.input` plus an estimate for later messages (`estimateContextTokens`, `compaction.ts:196-225`). pi's `estimateTokens` is chars/4 and says it overestimates (`:296-311`); that is wrong for Chinese, where one character is often about one token. Our estimator counts each CJK scalar as 1 and other text as chars/4.
- Cut points: only at user or assistant messages, never at a toolResult, and a cut at an assistant-with-toolCalls keeps its results (`compaction.ts:389-407`); a split turn gets a turn-prefix summary (`:892-919`).
- Summary call: through the privacy guard (8.5), model `deepseek-flash`, `thinking disabled`. Result stored as a `compaction` entry with `firstKeptEntryId`, `tokensBefore`, `usage`; older entries stay (append-only, `session-manager.ts:91-104`).
- Timing: never mid-turn. Run in `prepareNextTurn` (`types.ts:181-190`, `agent-loop.ts:185-199`: "Preparation can be long-running (for example, compaction)"), which is already between turns. If a compaction fails the turn proceeds uncompacted unless the context overflow error recurs (then one retry, 9.4).
- Durable: compaction is a journal operation `h_run.phase = 'compact'` with a checkpoint (cut point chosen, request sent); on recovery re-issue the summary request (pure, idempotent: the entry is appended only once, keyed by `firstKeptEntryId`).

---

## 13. Tests that make the port trustworthy

1. **Golden event streams.** A Node-side script (dev box only, not shipped) drives pi's faux provider through ~20 scripts (text only, tool call, parallel calls, `length` truncation, abort during tool, steering mid-run, follow-up, compaction) and records `AgentEvent` JSON plus the session JSONL. `AgentCoreTests` replays each script with `FauxProvider` and diffs events and entries (agent-core 1.3).
2. **Crash injection.** `HarnessKitTests` runs a script with a `CrashPoint` enum (`afterUserCommit, midRequest, afterAssistantCommit, afterIntent, afterEffectBeforeResult, afterResultBeforeNextRequest, duringPark, afterSignalBeforeWake`) and "kills" by dropping all in-memory state and re-opening the SQLite file. For each point assert: no duplicate effect for `.safe` tools (count calls through the idempotency key), `interrupted` result for `.never` tools, every toolCall has exactly one toolResult, the transcript is a valid OpenAI message sequence, `restarts` only increments when `quiesced == 0`.
3. **Privacy.** Property tests: for random transcripts with injected secrets, the serialized body never contains an original (`verifyOutbound`); after restore the placeholders are identical; known-first pass catches a value a detector missed earlier.
4. **Policy matrix.** A table-driven test over tools x T0..T3 x taint x lock x grant expiry, asserting `GateDecision`.
5. **Live DeepSeek** stays in the existing opt-in test (`Packages/HiKit/Tests/HiCoreTests/DeepSeekLiveTests.swift`), extended with one tool-call round trip; the key is read from the environment, never printed.

---

## 14. Riskiest unknowns

| # | Risk | Why it matters | Cheapest way to settle |
|---|---|---|---|
| R1 | How long a `BGContinuedProcessingTask` keeps a streaming DeepSeek request alive, and whether it is allowed to be used for a headless agent loop with little visible progress (the header says tasks that appear stalled may be expired, `BGTask.h:118-123`) | This is the whole "keeps running by itself" claim on a stock iOS | One-day spike on a real device: a task that issues 10 sequential requests with the screen locked |
| R2 | Real behavior of background `URLSession` upload tasks as the fallback transport (relaunch, delivery after kill) | Without it, nothing runs while the app is suspended | Device spike; phase 2 |
| R3 | `send_task` idempotency on the ANet protocol (submit by `taskID` twice) | Decides whether `replay` can be `safe`; otherwise a crash after submit but before result means "interrupted" and a human must check | Test against a locally built hub; blocked on the node doc (do not touch public hub) |
| R4 | `RedactionSession` change (restore + known-first) alters redaction output for existing callers | `HiBrain` and tests rely on current behavior | Make the pre-pass opt-in on `init(restoring:)`; keep default path identical; run `HiCoreTests` |
| R5 | DeepSeek specifics not verified: cache hit/miss usage field names, parallel tool calls, strict mode with our schema subset, mid-conversation system acceptance on `deepseek-flash` | Wrong assumption = 400s at runtime | Live probe on the dev box with the existing key plumbing, before writing `DeepSeekProvider` |
| R6 | Two outbound paths (legacy `ChatClient` + harness) during migration | A bypass of the guard is a privacy bug | Phase-2 migration; until then a test that greps the app target for `session.bytes`/`data(for:)` outside `ProviderKit` and `ChatClient` |
| R7 | Pseudo-task approvals leak into Activity/pending counts | Confusing UI, wrong header counts (`CommandHub.pending`) | Filter by id prefix `hrun_`; or migrate `ApprovalRecord.taskID` to optional |
| R8 | Agent-core A7 says the model is reached "through our gateway; App holds no key", while the code today ships the key in Info.plist (`project.yml:78`, `HiDeepSeekKey`) | Key extraction from the binary; also affects what a resident BG run can authenticate with | Product decision; the provider takes a `GatewayAuth` closure so either works |
| R9 | Compaction budgets (64k / 8k / 12k) and CJK token estimator are guesses | Cost and quality | Log `usage` per turn into the audit table; tune after a week of dogfood |
| R10 | `BGTaskScheduler`/`UIBackgroundModes`/notification permission additions touch `project.yml` and App Review | A 2.5.4-style background-mode review question for a non-media app is plausible (unverified) | Keep `audio` justified by recording; request only `processing`+`fetch`; describe honestly |
| R11 | Single-writer assumption: Share extension and Intents run in other processes and cannot run the harness | Their "Ask" intents would have no agent | They enqueue to the spool; the app drains; intents that need an answer open the app |

---

## 15. Build order (so each step is testable on Linux first)

1. `AgentCore` + `FauxProvider` + golden tests (Linux). 2. `SessionStore` + JSONL round trip + compaction (Linux). 3. `HarnessKit` recovery with crash injection (Linux, SQLite). 4. `PrivacyBridge` + `Privacy.swift` additions + property tests. 5. `DeepSeekProvider` after R5 probe. 6. `HiTools` + `PolicyEngine` wired to `CommandHub`. 7. `WakeHost`, BG identifiers, notifications; device spikes R1/R2. 8. Phase 2: route `HiBrain` through the harness; background URLSession transport. Nothing here requires touching the Hi UI beyond the approval/answer surfaces that already exist.
