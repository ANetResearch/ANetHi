import Foundation
import HiAgentCore
import HiCore
@testable import HiAgent

final class TestClock: @unchecked Sendable {
    private let lock = NSLock(); private var t: Date
    init(_ t: Date = Date(timeIntervalSince1970: 1_800_000_000)) { self.t = t }
    var now: Date { lock.withLock { t } }
    func advance(_ s: TimeInterval) { lock.withLock { t = t.addingTimeInterval(s) } }
}

/// Counts effect executions per idempotency key (what a tool that writes through its key would do).
final class EffectLog: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    private(set) var order: [String] = []
    func record(_ key: String, _ name: String) { lock.withLock { counts[key, default: 0] += 1; order.append(name) } }
    var executions: Int { lock.withLock { counts.values.reduce(0, +) } }
    var distinct: Int { lock.withLock { counts.count } }
    var keys: [String] { lock.withLock { Array(counts.keys) } }
}

struct TestTool: HiTool {
    var name: String
    var replay: ReplayPolicy = .never
    var minTrust: TrustLevel = .askEveryStep
    var parameters: JSONSchema = .object(["text": .string()], required: [])
    var description: String { "test tool \(name)" }
    var annotations: ToolAnnotations { ToolAnnotations(readOnly: false, destructive: false, openWorld: false) }
    let body: @Sendable (ToolInvocation) async throws -> ToolOutcome
    func execute(_ call: ToolInvocation) async throws -> ToolOutcome { try await body(call) }

    static func effect(_ name: String, replay: ReplayPolicy, log: EffectLog) -> TestTool {
        TestTool(name: name, replay: replay) { c in
            log.record(c.idempotencyKey, name)
            return .result(AgentToolResult(text: "done:\(c.arguments["text"]?.stringValue ?? "")"))
        }
    }
}

/// One kernel over one database file. `reopen()` is "the process died and came back": new connection, new kernel, same file.
final class Rig: @unchecked Sendable {
    let url: URL
    let clock: TestClock
    let log = EffectLog()
    var tools: [TestTool]
    var gate: (@Sendable (RunContext, SignalStore) -> (@Sendable (BeforeToolCallContext) async -> GateDecision)?)?
    var responder: @Sendable (TranscriptContext) -> FauxStep
    var summarizer: Summarizer?
    var trust: TrustLevel = .askEveryStep
    var db: HarnessDatabase
    var kernel: HarnessKernel!
    var crash: CrashHook?
    var maxTurns = 24
    var promptEnvironment: (@Sendable () -> PromptEnvironment)?
    var compaction = CompactionSettings(enabled: false)
    var provider: FauxProvider!
    let events = Box<[HarnessEvent]>([])
    var collector: Task<Void, Never>?

    init(tools: [TestTool], responder: @escaping @Sendable (TranscriptContext) -> FauxStep, url: URL = tempDB(), clock: TestClock = TestClock()) throws {
        self.url = url; self.clock = clock; self.tools = tools; self.responder = responder
        db = try HarnessDatabase(url: url)
        try build()
    }

    func build() throws {
        let tools = self.tools, gate = self.gate, trust = self.trust, summarizer = self.summarizer
        let signals = SignalStore(database: db, clock: { [clock] in clock.now })
        provider = FauxProvider(responder: responder)
        let p = provider!
        let services = KernelServices(tools: { _ in tools }, gate: { ctx in gate?(ctx, signals) }, stream: { _ in p.streamFn },
                                      summarizer: { _ in summarizer }, effectiveTrust: { ctx in min(trust, TrustLevel(clamping: ctx.trustCap)) })
        var cfg = HarnessKernelConfig(model: ModelInfo(id: "faux-1", provider: "faux"))
        cfg.autoStart = false; cfg.maxTurns = maxTurns; cfg.compaction = compaction; cfg.promptEnvironment = promptEnvironment
        kernel = HarnessKernel(database: db, services: services, config: cfg, clock: { [clock] in clock.now }, crashHook: crash)
        collector?.cancel()
        let ev = events
        let stream = kernel.events
        collector = Task { for await e in stream { ev.with { $0.append(e) } } }
    }

    /// The process died: close the file without a goodbye and start over from what is on disk.
    func reopen(crash: CrashHook? = nil) throws {
        db.db.kill()
        self.crash = crash
        db = try HarnessDatabase(url: url)
        try build()
    }

    func submit(_ text: String = "go", id: String = "r1", trustCap: Int = 3, origin: HarnessOrigin = .user, tainted: Bool = false) async throws -> HarnessRunID {
        try await kernel.submit(HarnessInput(requestID: id, origin: origin, text: text, trustCap: trustCap, tainted: tainted))
    }

    func run(_ id: String = "r1") -> RunRecord { try! kernel.journal.run(requestID: id)! }
    func messages(_ id: String = "r1") -> [AgentMessage] { try! kernel.store.buildContext(SessionHandle(id: run(id).sessionID)).messages }
    func wire(_ id: String = "r1") -> [Message] { WireTranscript.convert(messages(id)) }
    /// A crash hook that dies once at `point`: the connection is closed without a goodbye, then the code stops.
    func dieOnce(at point: CrashPoint) -> (hook: CrashHook, fired: Box<Bool>) {
        let fired = Box(false)
        let hook: CrashHook = { [unowned self] p in
            if p == point, fired.with({ let f = $0; $0 = true; return !f }) { self.db.db.kill(); throw CrashSignal() }
        }
        return (hook, fired)
    }
    func settleEvents() async { try? await Task.sleep(for: .milliseconds(60)) }
    var eventList: [HarnessEvent] { events.value }

    /// Every toolCall of every assistant message has exactly one toolResult, and the wire transcript is a valid OpenAI sequence.
    func assertTranscriptSound(_ id: String = "r1") -> [String] {
        var problems = WireTranscript.validate(wire(id))
        let ms = messages(id)
        let calls = ms.compactMap(\.assistant).flatMap(\.toolCalls).map(\.id)
        let results = ms.compactMap { $0.toolResult?.toolCallId }
        for c in calls where results.filter({ $0 == c }).count != 1 { problems.append("call \(c) has \(results.filter { $0 == c }.count) results") }
        for r in results where !calls.contains(r) { problems.append("result \(r) without call") }
        return problems
    }
}

/// Answers from the transcript alone (so a restarted process gets the same behaviour): call `tool` after the user message, then finish.
func standardResponder(tool: String, args: JSONObject = ["text": "x"]) -> @Sendable (TranscriptContext) -> FauxStep {
    { ctx in
        guard let last = ctx.messages.last(where: { if case .system = $0 { false } else { true } }) else { return .text("empty") }
        if case .toolResult = last { return .text("done") }
        return .toolCall(tool, args)
    }
}

func resultText(_ ms: [AgentMessage], tool: String) -> (text: String, isError: Bool)? {
    ms.compactMap(\.toolResult).first { $0.toolName == tool }.map { ($0.content.joinedText, $0.isError) }
}

final class Box<T>: @unchecked Sendable {
    private let lock = NSLock(); private var v: T
    init(_ v: T) { self.v = v }
    func with<R>(_ f: (inout T) -> R) -> R { lock.lock(); defer { lock.unlock() }; return f(&v) }
    var value: T { get { lock.withLock { v } } set { lock.withLock { v = newValue } } }
}
