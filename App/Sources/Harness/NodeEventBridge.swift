import Foundation
import HiCore

/// Broadcast of what the kernel reported, for listeners that are not the bridge (the continued-run controller). The engine's
/// own `events` stream has one consumer: the bridge. Everything else listens here.
nonisolated enum RunSignal: Sendable {
    case progress(HarnessRunID, done: Int, planned: Int)
    case ended(HarnessRunID, requestID: String, HarnessOutcome)
    case parked(HarnessRunID, approvalID: String)
}

nonisolated final class RunObservers: @unchecked Sendable {
    private let lock = NSLock()
    private var next = 0
    private var listeners: [Int: @Sendable (RunSignal) -> Void] = [:]
    func add(_ f: @escaping @Sendable (RunSignal) -> Void) -> Int {
        lock.lock(); defer { lock.unlock() }
        next += 1; listeners[next] = f; return next
    }
    func remove(_ token: Int) { lock.lock(); listeners[token] = nil; lock.unlock() }
    func send(_ s: RunSignal) {
        lock.lock(); let all = Array(listeners.values); lock.unlock()
        for f in all { f(s) }
    }
}

/// Joins the two halves (spec 4.1): `HarnessEvent.runEnded` becomes `node.respond`, and kernel and node events become the
/// `ANetEvent`s `CommandHub` already understands. Nothing is lost if this task is slow or the process dies in between:
/// `reconcile()` (run at the end of every wake, after `recover()`) answers whatever `node.unrespondedInbound()` still lists.
actor NodeEventBridge {
    private let node: any ANetNodeControl
    private let engine: any HarnessEngine
    private let mirror: any InboundMirroring
    private var pump: Task<Void, Never>?
    private let continuation: AsyncStream<ANetEvent>.Continuation
    nonisolated let events: AsyncStream<ANetEvent>
    private var requestOfRun: [HarnessRunID: String] = [:]
    private var resolved: Set<String> = []
    /// Called for `parked` runs: the runtime posts the generic approval notification.
    private var onParked: (@Sendable () async -> Void)?
    nonisolated let observers = RunObservers()

    init(node: any ANetNodeControl, engine: any HarnessEngine, mirror: any InboundMirroring) {
        self.node = node; self.engine = engine; self.mirror = mirror
        (events, continuation) = AsyncStream<ANetEvent>.makeStream(bufferingPolicy: .unbounded)
    }

    func setOnParked(_ f: (@Sendable () async -> Void)?) { onParked = f }

    func start() {
        guard pump == nil else { return }
        let stream = engine.events
        pump = Task { [weak self] in
            for await e in stream { await self?.handle(e) }
        }
    }

    func stop() { pump?.cancel(); pump = nil }

    /// Emits `.inbound` for a freshly accepted task.
    nonisolated func emitInbound(_ t: InboundTask) { continuation.yield(.inbound(t)) }

    func handle(_ e: HarnessEvent) async {
        switch e {
        case .runStarted(let run, let rid):
            requestOfRun[run] = rid
        case .progress(let run, let done, let planned):
            observers.send(.progress(run, done: done, planned: planned))
            if let ix = ix(of: run) {
                continuation.yield(.step(taskID: "in_" + ix, title: "\(done)/\(planned)", state: done >= planned ? .done : .running))
            }
        case .toolStarted:
            break
        case .parked(let run, let approval):
            observers.send(.parked(run, approvalID: approval))
            await onParked?()
        case .runEnded(let run, let rid, let outcome):
            requestOfRun[run] = nil
            observers.send(.ended(run, requestID: rid, outcome))
            guard let ix = InboundTaskRouter.ix(fromRequestID: rid) else { return }
            await finishInbound(ix: ix, outcome)
        }
    }

    private func ix(of run: HarnessRunID) -> String? { requestOfRun[run].flatMap(InboundTaskRouter.ix(fromRequestID:)) }

    static func result(for o: HarnessOutcome) -> InboundResult? {
        switch o {
        case .done(let t): .done(text: t)
        case .failed(let r): .failed(reason: r)
        case .needsInput(let q): .needsInput(question: q)
        case .parked: nil
        }
    }

    private func finishInbound(ix: String, _ o: HarnessOutcome) async {
        guard let r = Self.result(for: o) else { return }
        do { try await node.respond(to: ix, r) } catch { return }       // stays in unrespondedInbound(); the next reconcile retries
        guard resolved.insert(ix).inserted else { return }       // stream path and reconcile can both get here
        await mirror.inboundResolved(ix: ix, r)
        switch r {
        case .done: continuation.yield(.finished(taskID: "in_" + ix, resultMemoryID: nil))
        case .failed(let why), .rejected(let why): continuation.yield(.failed(taskID: "in_" + ix, reason: why))
        case .needsInput: break
        }
    }

    /// Spec 2.6 item 1f: answer every handed-but-unanswered interaction the kernel already has an outcome for.
    @discardableResult func reconcile() async -> Int {
        var answered = 0
        for ix in await node.unrespondedInbound() {
            guard let o = await engine.outcome(for: InboundTaskRouter.requestID(for: ix)), Self.result(for: o) != nil else { continue }
            await finishInbound(ix: ix, o)
            answered += 1
        }
        return answered
    }
}
