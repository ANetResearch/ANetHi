import Foundation
import HiCore

/// The `InboundTaskSink` the node hands tasks to (spec 1.4, 2.6 item 1c). `accept` returns only after the kernel has the
/// run durably (`engine.submit`, idempotent by requestID "ix:"+ix); it throws when the kernel could not take it, and the node
/// then does not ack. Trust follows spec 3.5: nothing here raises it.
nonisolated final class InboundTaskRouter: InboundTaskSink, @unchecked Sendable {
    static func requestID(for ix: String) -> String { "ix:" + ix }
    static func ix(fromRequestID r: String) -> String? { r.hasPrefix("ix:") ? String(r.dropFirst(3)) : nil }

    private let engine: any HarnessEngine
    private let mirror: any InboundMirroring
    private let ownerTrustCap: Int
    private let lock = NSLock()
    private var seen: Set<String> = []
    private var known: [String: InboundTask] = [:]
    /// Emits `ANetEvent.inbound` the first time a task is accepted (redelivery is silent).
    var onFirstAccept: (@Sendable (InboundTask) -> Void)?

    init(engine: any HarnessEngine, mirror: any InboundMirroring, ownerTrustCap: Int = 1) {
        self.engine = engine; self.mirror = mirror; self.ownerTrustCap = min(max(ownerTrustCap, 0), 3)
    }

    /// Mapping of spec 3.5 (non-owner peers: cap 0 = ask every step, per WP-B R-B3; read tools stay available). `trustCap` is a ceiling on what the kernel may do, `tainted` marks peer text as untrusted.
    static func input(for t: InboundTask, ownerTrustCap: Int) -> HarnessInput {
        let owner = t.role == .owner
        return HarnessInput(requestID: requestID(for: t.id), origin: .peer(aid: t.fromAID, role: t.role), text: t.text,
                            trustCap: owner ? min(1, ownerTrustCap) : 0, tainted: !owner)
    }

    func accept(_ task: InboundTask) async throws {
        guard task.role != .deny else { return }          // the node refuses these before the handoff; defensive
        _ = try await engine.submit(Self.input(for: task, ownerTrustCap: ownerTrustCap))
        let first: Bool = {
            lock.lock(); defer { lock.unlock() }
            known[task.id] = task
            return seen.insert(task.id).inserted
        }()
        await mirror.inboundAccepted(task)
        if first { onFirstAccept?(task) }
    }

    func task(ix: String) -> InboundTask? { lock.lock(); defer { lock.unlock() }; return known[ix] }
}
