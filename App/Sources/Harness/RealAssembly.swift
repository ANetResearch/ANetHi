import ANetHiBridge
import ANetNode
import Foundation
import HiAgent
import HiAgentCore
import HiCore
import HiLLM

/// C3 (spec 8.4): the real node (`ANetHiBridge.makeNode`) and the real kernel (`HarnessKernel`) behind `HarnessHost.assembly`.
nonisolated enum RealAssembly {
    /// Runs `makeNode` to completion from a synchronous caller (`HarnessHost.runtime()` is synchronous because BGTask handlers and
    /// App Intents call it). Opening the node touches SQLite and the Keychain only: it never needs the main actor.
    static func make() -> HarnessParts? {
        let box = ResultBox()
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            do { box.value = try await build() } catch { box.error = String(describing: error) }
            sem.signal()
        }
        guard sem.wait(timeout: .now() + 10) == .success, let parts = box.value else {
            #if DEBUG
            print("HARNESS assembly failed: \(box.error ?? "timeout")")
            #endif
            return nil
        }
        return parts
    }

    private final class ResultBox: @unchecked Sendable { var value: HarnessParts?; var error: String? }

    static func build() async throws -> HarnessParts {
        let vault = try HarnessHost.shared.vault()
        let texts = EventMapper.Texts(working: V4.pages("task.running"), waiting: V4.pages("task.waiting"),
                                      unverified: V4.node("task.unverified"), resultTitle: V4.pages("task.result"))
        let (client, control) = try await ANetHiBridge.makeNode(vault: vault, texts: texts, deviceName: deviceName)
        return HarnessParts(node: control, engine: LazyKernelEngine(), outbound: client)
    }

    static var deviceName: String { "iPhone" }
}

/// The kernel needs the `CommandHub` as its host (pseudo tasks, approvals), and the hub needs the client, which needs the node.
/// So the kernel is built on first use, after the hub exists (or, in a background launch with no UI, from a headless hub).
nonisolated final class LazyKernelEngine: HarnessEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var kernel: HarnessKernel?
    private var building: Task<HarnessKernel?, Never>?
    private let continuation: AsyncStream<HarnessEvent>.Continuation
    let events: AsyncStream<HarnessEvent>
    private var pump: Task<Void, Never>?

    init() { (events, continuation) = AsyncStream<HarnessEvent>.makeStream(bufferingPolicy: .unbounded) }

    func ensure() async -> HarnessKernel? {
        let t: Task<HarnessKernel?, Never> = lock.withLock {
            if let kernel { return Task { kernel } }
            if let building { return building }
            let t = Task { [self] () -> HarnessKernel? in
                let made: HarnessKernel? = await MainActor.run {
                    let hub = HarnessHost.shared.kernelHub()
                    return try? HiKernelFactory.make(directory: HiPaths.harnessDirectory(), vault: hub.vault, host: CommandHubHost(hub: hub),
                                                     auth: HarnessHost.gatewayAuth, transport: HarnessHost.modelTransport,
                                                     configuration: HarnessHost.kernelConfiguration, privacy: HarnessHost.privacyProvider)
                }
                guard let k = made else { return nil }
                lock.withLock {
                    kernel = k
                    let src = k.events, c = continuation
                    pump = Task { for await e in src { c.yield(e) } }
                }
                return k
            }
            building = t
            return t
        }
        return await t.value
    }

    func recover() async { await ensure()?.recover() }
    func submit(_ input: HarnessInput) async throws -> HarnessRunID {
        guard let k = await ensure() else { throw ANetError.unavailable }
        return try await k.submit(input)
    }
    func wake(_ reason: WakeReason, deadline: Deadline) async -> WakeReport {
        guard let k = await ensure() else { return WakeReport() }
        return await k.wake(reason, deadline: deadline)
    }
    func quiesce() async { if let k = lock.withLock({ kernel }) { await k.quiesce() } }
    func deliverApproval(approvalID: String, allow: Bool, scope: ApprovalRecord.Scope) async {
        await ensure()?.deliverApproval(approvalID: approvalID, allow: allow, scope: scope)
    }
    func abort(_ run: HarnessRunID) async { await ensure()?.abort(run) }
    func outcome(for requestID: String) async -> HarnessOutcome? { await ensure()?.outcome(for: requestID) }
    var nextWake: Date? { get async { await ensure()?.nextWake } }
}
