import Foundation
import HiAgentCore
import HiCore
import HiLLM

/// Production wiring: the kernel over the real vault, `CommandHub`, DeepSeek provider and privacy guard.
public enum HiKernelFactory {
    public struct Configuration: Sendable {
        public var model = ModelInfo(id: "deepseek-flash", provider: "deepseek", reasoning: true, contextWindow: 64_000, maxTokens: 4096)
        public var sendTaskReplaySafe = false
        public var thinking: ThinkingLevel = .off
        /// The owner's time zone and app language, read at each `submit`; goes into the system message with the date.
        public var promptEnvironment: (@Sendable () -> PromptEnvironment)?
        public init() {}
    }

    /// What the privacy guard is built from, read once per run (like `auth`): the owner's Settings toggle and the on-device detectors.
    public struct PrivacyInputs: Sendable {
        public var policy: SensitivePolicy
        public var detectors: [any PrivacyDetector]
        public init(policy: SensitivePolicy = .init(), detectors: [any PrivacyDetector] = [RegexDetector()]) { self.policy = policy; self.detectors = detectors }
    }

    /// `auth` reads the user's LLM settings on each request (never cached, never logged).
    public static func make(directory: URL, vault: Vault, host: any HiHost, auth: @escaping GatewayAuth, transport: @escaping HTTPTransport = DeepSeekProvider.urlSessionTransport(),
                            configuration: Configuration = .init(), privacy: @escaping @Sendable () -> PrivacyInputs = { PrivacyInputs() }, clock: @escaping @Sendable () -> Date = { Date() },
                            cards: (any CardPainting)? = nil, web: WebToolsConfig? = nil) throws -> HarnessKernel {
        let database = try HarnessDatabase(url: directory.appendingPathComponent("harness.sqlite"))
        let signals = SignalStore(database: database, clock: clock)
        let wakes = WakeScheduler(database: database, clock: clock)
        let provider = DeepSeekProvider(auth: auth, transport: transport)
        let cfg = configuration
        let guards = GuardCache()
        let sessions = SessionStore(database: database, clock: clock)
        @Sendable func env(_ ctx: RunContext) -> HiToolEnv {
            var e = HiToolEnv(vault: vault, host: host, signals: signals, wakes: wakes, clock: clock, run: ctx, sendTaskReplaySafe: cfg.sendTaskReplaySafe)
            // Cards (doc 31 2.5): the painter, the run's redaction originals (read at call time from its guard) and the app language.
            e.cards = (cards?.isEnabled ?? false) ? cards : nil
            e.redactionOriginals = { guards.existing(ctx)?.guardValue?.session.snapshot.map(\.original) ?? [] }
            e.cardLanguage = { (cfg.promptEnvironment?().languageTag ?? "en").hasPrefix("zh") ? "zh-Hans" : "en" }
            // Web tools (round 5): what `web_fetch` may read comes from the run's own transcript (survives a kill); the redaction findings
            // keep credentials, identity numbers and the owner's contact details out of queries and URLs.
            if var w = web {
                w.language = { cfg.promptEnvironment?().languageTag ?? "en" }
                e.web = w
                let goal = ctx.goal, session = ctx.sessionID
                e.webEvidence = { webEvidence(sessions, goal: goal, sessionID: session) }
                e.redactionFindings = { guards.existing(ctx)?.guardValue?.session.snapshot ?? [] }
            }
            return e
        }
        let services = KernelServices(
            tools: { ctx in HiToolSet.make(env(ctx)) },
            gate: { ctx in
                PolicyEngine.gate(ctx: ctx, tools: HiToolSet.make(env(ctx)), host: host, signals: signals, clock: clock,
                                  effectiveTrust: { await effective(ctx, host: host) })
            },
            stream: { ctx in
                // One redaction table per harness session; the guard is the only road to the provider.
                let guardBox = guards.box(for: ctx, database: database, privacy: privacy, refresh: true)
                return guardedStream(guardBox, provider: provider)
            },
            summarizer: { ctx in
                // Compaction summaries go through the same guard (same redaction table) as every other request (spec 8.5).
                makeSummarizer(guardBox: guards.box(for: ctx, database: database, privacy: privacy), provider: provider, model: cfg.model)
            },
            effectiveTrust: { ctx in await effective(ctx, host: host) },
            runEnded: { ctx, _ in guards.release(ctx); await host.retireRunTask(runID: ctx.runID, now: clock()) })
        var kc = HarnessKernelConfig(model: cfg.model)
        kc.thinking = cfg.thinking
        kc.promptEnvironment = cfg.promptEnvironment
        return HarnessKernel(database: database, services: services, config: kc, clock: clock)
    }

    /// Every `web_search` result the run ever got, from ALL its session entries: compaction summarises old results away from the model's
    /// context, but a URL they returned stays fetchable (and a replay after a kill is not refused with "Search first").
    static func webEvidence(_ sessions: SessionStore, goal: String, sessionID: String) -> String {
        let entries = (try? sessions.entries(of: SessionHandle(id: sessionID))) ?? []
        return HiToolSet.webEvidence(goal: goal, messages: entries.compactMap { if case .message(let m) = $0.kind { m } else { nil } })
    }

    /// The light consider run's stream (doc 31 2.2): the same DeepSeek provider, behind an **ephemeral** guard (memory only; nothing is
    /// written to `h_redaction`). The caller passes `guard.session.snapshot` originals to `paint_card`'s validation (2.4 rule 7).
    public static func lightStream(auth: @escaping GatewayAuth, transport: @escaping HTTPTransport, privacy: @Sendable () -> PrivacyInputs) -> (stream: StreamFn, guard: RedactingRequestGuard) {
        let p = privacy()
        let g = RedactingRequestGuard(ephemeral: p.policy, detectors: p.detectors)
        let provider = DeepSeekProvider(auth: auth, transport: transport)
        return (g.streamFn { m, t, o in await provider.stream(model: m, transcript: t, options: o) }, g)
    }

    static func effective(_ ctx: RunContext, host: any HiHost) async -> TrustLevel {
        if host.isLocked { return .lookOnly }
        let cap = TrustLevel(clamping: ctx.trustCap)
        let pseudo = await host.runTaskTrust(runID: ctx.runID) ?? .askEveryStep
        return min(cap, pseudo)
    }

    final class GuardBox: @unchecked Sendable {
        let guardValue: RedactingRequestGuard?
        init(database: HarnessDatabase, sessionID: String, privacy: PrivacyInputs = PrivacyInputs()) {
            guardValue = try? RedactingRequestGuard(database: database, sessionID: sessionID, policy: privacy.policy, detectors: privacy.detectors)
        }
    }

    /// One guard per run, shared by the loop's requests and the compaction summarizer, so both use one redaction table and the settings read at run start.
    final class GuardCache: @unchecked Sendable {
        private let lock = NSLock()
        private var boxes: [String: GuardBox] = [:]
        /// `refresh` (a new drive of the run) rebuilds the guard so the settings are read again; the redaction table is restored from `h_redaction`.
        func box(for ctx: RunContext, database: HarnessDatabase, privacy: @Sendable () -> PrivacyInputs, refresh: Bool = false) -> GuardBox {
            lock.withLock {
                if !refresh, let b = boxes[ctx.runID] { return b }
                let b = GuardBox(database: database, sessionID: ctx.sessionID, privacy: privacy())
                boxes[ctx.runID] = b
                return b
            }
        }
        func release(_ ctx: RunContext) { lock.withLock { boxes[ctx.runID] = nil } }
        /// The run's current guard, without building one.
        func existing(_ ctx: RunContext) -> GuardBox? { lock.withLock { boxes[ctx.runID] } }
    }

    static func guardedStream(_ guardBox: GuardBox, provider: DeepSeekProvider) -> StreamFn {
        { model, context, options in
            guard let g = guardBox.guardValue else {
                return AsyncStream { c in c.yield(.error(.error, AssistantMessage(provider: model.provider, model: model.id, stopReason: .error, errorMessage: "outbound_blocked"))); c.finish() }
            }
            return await g.streamFn { m, t, o in await provider.stream(model: m, transcript: t, options: o) }(model, context, options)
        }
    }

    /// The Compactor's request carries the whole serialized conversation in `prompt`; it goes out as one user message through the guard.
    static func makeSummarizer(guardBox: GuardBox, provider: DeepSeekProvider, model: ModelInfo) -> Summarizer {
        makeSummarizer(stream: guardedStream(guardBox, provider: provider), model: model)
    }

    static func makeSummarizer(stream: @escaping StreamFn, model: ModelInfo) -> Summarizer {
        { _, prompt in
            let context = TranscriptContext(messages: [.system(SystemMessage(content: "You summarize conversations so work can continue. Follow the requested format exactly.")),
                                                       .user(UserMessage(text: prompt))], tools: [])
            var opts = StreamOptions(); opts.maxTokens = 2048
            for await e in await stream(model, context, opts) {
                switch e {
                case .done(_, let m): return (m.text, m.usage)
                case .error(_, let m): throw SummarizerError.failed(m.errorMessage ?? "summary_failed")
                default: continue
                }
            }
            throw SummarizerError.failed("summary_incomplete")
        }
    }
    enum SummarizerError: Error { case failed(String) }
}
