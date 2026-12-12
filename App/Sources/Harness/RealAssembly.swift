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
        return HarnessParts(node: control, engine: HarnessHost.shared.kernelEngine, outbound: client, push: NodePushAccess(control: control),
                            inbox: control.inboxTransport(), channel: control.foregroundChannel())
    }

    static var deviceName: String { "iPhone" }
}

/// The kernel needs the `CommandHub` as its host (pseudo tasks, approvals), and the hub needs the client, which needs the node.
/// So the kernel is built on first use, after the hub exists (or, in a background launch with no UI, from a headless hub).
nonisolated final class LazyKernelEngine: HarnessEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var kernel: HarnessKernel?
    private var building: Task<HarnessKernel?, Never>?
    private var subscribers: [UUID: AsyncStream<HarnessEvent>.Continuation] = [:]
    private var pump: Task<Void, Never>?

    init() {}

    /// Every access is a new subscription (the node bridge and the local agent both listen; a plain stream would split the events between them).
    /// Events from before the subscription are not replayed: the local agent rebuilds its state from the journal on launch.
    var events: AsyncStream<HarnessEvent> {
        AsyncStream(bufferingPolicy: .unbounded) { c in
            let id = UUID()
            lock.withLock { subscribers[id] = c }
            c.onTermination = { [weak self] _ in guard let self else { return }; self.lock.withLock { self.subscribers[id] = nil } }
        }
    }

    private func broadcast(_ e: HarnessEvent) {
        let all = lock.withLock { Array(subscribers.values) }
        for c in all { c.yield(e) }
    }

    func ensure() async -> HarnessKernel? {
        let t: Task<HarnessKernel?, Never> = lock.withLock {
            if let kernel { return Task { kernel } }
            if let building { return building }
            let t = Task { [self] () -> HarnessKernel? in
                let made: HarnessKernel? = await MainActor.run {
                    let hub = HarnessHost.shared.kernelHub()
                    return try? HiKernelFactory.make(directory: HiPaths.harnessDirectory(), vault: hub.vault, host: CommandHubHost(hub: hub),
                                                     auth: HarnessHost.gatewayAuth, transport: HarnessHost.modelTransport,
                                                     configuration: HarnessHost.kernelConfiguration, privacy: HarnessHost.privacyProvider,
                                                     cards: CardWiring.live,       // `paint_card` in the owner's task runs (doc 31 2.5)
                                                     web: HarnessHost.webTools)    // `web_search` / `web_fetch` (round 5)
                }
                guard let k = made else { return nil }
                lock.withLock {
                    kernel = k
                    let src = k.events
                    pump = Task { [weak self] in for await e in src { self?.broadcast(e) } }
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

    // MARK: Local agent (not part of `HarnessEngine`)

    /// The built kernel, without building it (nil until something used the harness).
    var builtKernel: HarnessKernel? { lock.withLock { kernel } }

    /// The last note `run` saved with `capture_note` that is still in the vault (not deleted): a research run's report (round 5).
    func savedNote(_ run: HarnessRunID) async -> String? {
        guard let k = await ensure() else { return nil }
        let ids = k.savedNotes(run: run)
        guard !ids.isEmpty, let vault = try? HarnessHost.shared.vault() else { return nil }
        return ids.reversed().first { id in ((try? vault.get(id: id)) ?? nil).map { $0.deletedAt == nil } ?? false }
    }

    /// The owner's own runs from the journal, newest first (the Tasks page after a relaunch). Builds the kernel.
    func userRuns(limit: Int) async -> [RunRecord] {
        guard let k = await ensure() else { return [] }
        let all = (try? k.journal.runs(states: [.running, .parked, .done, .failed])) ?? []
        return Array(all.filter { $0.origin == .user }.sorted { $0.startedAt > $1.startedAt }.prefix(limit))
    }

    /// Memories a run saved with `capture_note` (their ids derive from the call's idempotency key): the T4 duplicate rule (doc 31 2.1).
    func createdMemories(run: HarnessRunID) async -> [String] {
        guard let k = lock.withLock({ kernel }) else { return [] }
        let rows = (try? k.journal.toolCalls(run: run.raw)) ?? []
        return rows.filter { $0.name == "capture_note" }.map { "mem_" + HiToolSet.suffix($0.idemKey) }
    }

    /// Delivers the owner's answer to the run's open `ask` (the question the run card shows). False when the run is not waiting on one.
    func answer(run: HarnessRunID, text: String) async -> Bool {
        guard let k = await ensure() else { return false }
        let rows = (try? k.journal.toolCalls(run: run.raw)) ?? []
        guard let row = rows.last(where: { $0.name == "ask" && $0.phase == .parked }) else { return false }
        return await k.deliverAnswer(askKey: "ask:" + row.toolCallID, text: text) == .delivered
    }
}

/// The node's foreground channels are the loop's `ForegroundChannel` as they are.
extension NodeForegroundChannel: ForegroundChannel {}
