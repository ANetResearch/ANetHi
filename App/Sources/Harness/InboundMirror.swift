import Foundation
import HiCore

/// Where the Tasks row of a peer's task is kept (`CommandHub.registerInbound` / `completeInbound`). The runtime can wake
/// before the UI exists (BG launch, intent), so a mirror without a hub buffers and replays in order on attach (spec 4.1a item 7).
nonisolated protocol InboundMirroring: Sendable {
    func inboundAccepted(_ t: InboundTask) async
    func inboundResolved(ix: String, _ r: InboundResult) async
}

nonisolated struct NullInboundMirror: InboundMirroring {
    func inboundAccepted(_ t: InboundTask) async {}
    func inboundResolved(ix: String, _ r: InboundResult) async {}
}

nonisolated final class HubInboundMirror: InboundMirroring, @unchecked Sendable {
    private enum Pending { case accepted(InboundTask), resolved(String, InboundResult) }
    private let lock = NSLock()
    private var buffer: [Pending] = []
    private var hub: CommandHub?

    func inboundAccepted(_ t: InboundTask) async {
        if let h = await attachedHub() { await Self.apply(.accepted(t), to: h) } else { append(.accepted(t)) }
    }

    func inboundResolved(ix: String, _ r: InboundResult) async {
        if let h = await attachedHub() { await Self.apply(.resolved(ix, r), to: h) } else { append(.resolved(ix, r)) }
    }

    /// Called once the hub exists. Replays what happened before, in order.
    @MainActor func attach(_ h: CommandHub) async {
        let queued: [Pending] = {
            lock.lock(); defer { lock.unlock() }
            hub = h; let b = buffer; buffer = []; return b
        }()
        for p in queued { await Self.apply(p, to: h) }
    }

    private func attachedHub() async -> CommandHub? { lock.withLock { hub } }
    private func append(_ p: Pending) {
        lock.lock(); buffer.append(p); lock.unlock()
    }

    @MainActor private static func apply(_ p: Pending, to h: CommandHub) async {
        switch p {
        case .accepted(let t): await h.registerInbound(t, agentName: t.fromName)
        case .resolved(let ix, let r): h.completeInbound(ix: ix, r)
        }
    }
}
