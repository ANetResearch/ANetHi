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
        public init() {}
    }

    /// `auth` reads the user's LLM settings on each request (never cached, never logged).
    public static func make(directory: URL, vault: Vault, host: any HiHost, auth: @escaping GatewayAuth, transport: @escaping HTTPTransport = DeepSeekProvider.urlSessionTransport(),
                            configuration: Configuration = .init(), clock: @escaping @Sendable () -> Date = { Date() }) throws -> HarnessKernel {
        let database = try HarnessDatabase(url: directory.appendingPathComponent("harness.sqlite"))
        let signals = SignalStore(database: database, clock: clock)
        let wakes = WakeScheduler(database: database, clock: clock)
        let provider = DeepSeekProvider(auth: auth, transport: transport)
        let cfg = configuration
        @Sendable func env(_ ctx: RunContext) -> HiToolEnv { HiToolEnv(vault: vault, host: host, signals: signals, wakes: wakes, clock: clock, run: ctx, sendTaskReplaySafe: cfg.sendTaskReplaySafe) }
        let services = KernelServices(
            tools: { ctx in HiToolSet.make(env(ctx)) },
            gate: { ctx in
                PolicyEngine.gate(ctx: ctx, tools: HiToolSet.make(env(ctx)), host: host, signals: signals, clock: clock,
                                  effectiveTrust: { await effective(ctx, host: host) })
            },
            stream: { ctx in
                // One redaction table per harness session; the guard is the only road to the provider.
                let guardBox = GuardBox(database: database, sessionID: ctx.sessionID)
                return { model, context, options in
                    guard let g = guardBox.guardValue else {
                        return AsyncStream { c in c.yield(.error(.error, AssistantMessage(provider: model.provider, model: model.id, stopReason: .error, errorMessage: "outbound_blocked"))); c.finish() }
                    }
                    return await g.streamFn { m, t, o in await provider.stream(model: m, transcript: t, options: o) }(model, context, options)
                }
            },
            effectiveTrust: { ctx in await effective(ctx, host: host) },
            runEnded: { ctx, _ in await host.retireRunTask(runID: ctx.runID, now: clock()) })
        var kc = HarnessKernelConfig(model: cfg.model)
        kc.thinking = cfg.thinking
        return HarnessKernel(database: database, services: services, config: kc, clock: clock)
    }

    static func effective(_ ctx: RunContext, host: any HiHost) async -> TrustLevel {
        if host.isLocked { return .lookOnly }
        let cap = TrustLevel(clamping: ctx.trustCap)
        let pseudo = await host.runTaskTrust(runID: ctx.runID) ?? .askEveryStep
        return min(cap, pseudo)
    }

    final class GuardBox: @unchecked Sendable {
        let guardValue: RedactingRequestGuard?
        init(database: HarnessDatabase, sessionID: String) { guardValue = try? RedactingRequestGuard(database: database, sessionID: sessionID) }
    }
}
