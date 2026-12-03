import Foundation
import HiCore
import Network

/// `NWPathMonitor` as a stream of "the network is usable" (true) / "is not" (false). Behind a protocol so the park/resume rules are a unit test.
nonisolated protocol ConnectivityProviding: Sendable {
    func updates() -> AsyncStream<Bool>
}

nonisolated struct SystemConnectivity: ConnectivityProviding {
    func updates() -> AsyncStream<Bool> {
        AsyncStream(bufferingPolicy: .bufferingNewest(8)) { c in
            let m = NWPathMonitor()
            m.pathUpdateHandler = { c.yield($0.status == .satisfied) }
            c.onTermination = { _ in m.cancel() }
            m.start(queue: DispatchQueue(label: "chat.anet.hi.netpath"))
        }
    }
}

/// Network loss: park at the checkpoint, show Waiting, and go on as soon as the network is back (doc 17 s5, doc 18 s3.1 E).
///
/// - Lost for `lostAfter` (a Wi-Fi to cellular hand-over is not a loss): the card says "Waiting for the network". If a model request is in flight
///   and no tool call is, the kernel is quiesced, so the run sits on its last checkpoint instead of failing the request and backing off.
///   Tool calls are never interrupted for the network. A request that fails by itself parks the run on the kernel's own backoff (60 s doubling).
/// - Back: parked retries are made due now (`HarnessConnectivity`), then one wake continues everything runnable. In a background place the wake is
///   bounded and followed by quiesce; with nothing executing here (suspended) nothing is started: the next wake will.
@MainActor
final class NetworkResume {
    struct Environment {
        var engine: () -> (any HarnessEngine)?
        var control: () -> (any HarnessControl)?
        var connectivity: () -> (any HarnessConnectivity)?
        var place: () -> ExecutionPlace
        var presenceChanged: (_ lost: Bool) -> Void
        var lostAfter: TimeInterval = 2
        var backgroundBudget: TimeInterval = 20
        var sleep: (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    }

    private let env: Environment
    private(set) var lost = false
    private var pendingLoss: Task<Void, Never>?
    private var watcher: Task<Void, Never>?
    /// What the last `online` did, for tests.
    private(set) var parkedCount = 0
    private(set) var resumedCount = 0

    init(_ env: Environment) { self.env = env }

    func start(_ provider: any ConnectivityProviding) {
        watcher?.cancel()
        let stream = provider.updates()
        watcher = Task { [weak self] in for await ok in stream { await self?.handle(online: ok) } }
    }

    func stop() { watcher?.cancel(); watcher = nil; pendingLoss?.cancel() }

    func handle(online: Bool) async {
        if !online {
            guard !lost, pendingLoss == nil else { return }
            pendingLoss = Task { [weak self] in
                guard let self else { return }
                await self.env.sleep(self.env.lostAfter)
                guard !Task.isCancelled else { return }
                await self.markLost()
            }
            return
        }
        pendingLoss?.cancel(); pendingLoss = nil
        guard lost else { return }
        lost = false
        env.presenceChanged(false)
        // A wake runs until the work is done: never hold the path stream for it.
        resuming = Task { [weak self] in await self?.resume() }
    }

    /// The wake started by the last "back online" (tests await it).
    private(set) var resuming: Task<Void, Never>?

    private func markLost() async {
        pendingLoss = nil
        guard !lost else { return }
        lost = true
        env.presenceChanged(true)
        // Park only when no tool call is executing: the checkpoint is then exactly "before the next request".
        let open = await env.control()?.activeStatuses() ?? []
        let requestOnly = open.contains { $0.presence == .thinking } && !open.contains { $0.presence == .working || $0.presence == .delegating }
        if requestOnly, let e = env.engine() { await e.quiesce(); parkedCount += 1 }
    }

    private func resume() async {
        let place = env.place()
        guard place.canRunLocally else { return }
        _ = await env.connectivity()?.connectivityRestored()
        guard let e = env.engine() else { return }
        resumedCount += 1
        if place == .localForeground {
            _ = await e.wake(.foreground, deadline: .none)
        } else {
            _ = await e.wake(.intent, deadline: .after(env.backgroundBudget))
            await e.quiesce()
        }
    }
}
