import Foundation
import HiCore
import ANetNode

/// Maps `NodeEvent` to the app's `ANetEvent` (spec 1.5, 2.3). Consumes the node's single event stream.
public final class EventMapper: @unchecked Sendable {
    /// Texts for the steps the node reports; the app injects localised strings.
    public struct Texts: Sendable {
        public var working: String, waiting: String, unverified: String, resultTitle: String
        public init(working: String = "working", waiting: String = "waiting", unverified: String = "unverified", resultTitle: String = "Agent result") {
            self.working = working; self.waiting = waiting; self.unverified = unverified; self.resultTitle = resultTitle
        }
    }
    public static let helloText = "ANet Hi pairing check, no action needed"

    public let events: AsyncStream<ANetEvent>
    private let cont: AsyncStream<ANetEvent>.Continuation
    private let vault: Vault?
    private let texts: Texts
    private var task: Task<Void, Never>?

    public init(source: AsyncStream<NodeEvent>, vault: Vault?, texts: Texts = Texts()) {
        (events, cont) = AsyncStream<ANetEvent>.makeStream(bufferingPolicy: .unbounded)
        self.vault = vault; self.texts = texts
        task = Task { [weak self] in
            for await e in source { guard let self else { return }; self.handle(e) }
        }
    }
    deinit { task?.cancel(); cont.finish() }

    func handle(_ e: NodeEvent) {
        for m in map(e) { cont.yield(m) }
    }

    /// Pure apart from the optional vault write for a finished task.
    func map(_ e: NodeEvent) -> [ANetEvent] {
        switch e {
        case .inbound(let i):
            if i.text == Self.helloText { return [] }                          // pairing probe: nothing to show
            return [.inbound(InboundTask(id: i.ix, fromAID: i.fromAID, fromName: i.fromName, role: Self.role(i.role), text: i.text, receivedAt: i.receivedAt))]
        case .held: return []                                                    // surfaced through NodeStatus.inboundHeld
        case .taskStep(let t, _, let waiting):
            return [.step(taskID: t, title: waiting ? texts.waiting : texts.working, state: waiting ? .waiting : .running)]
        case .taskFinished(let t, let text, let verified, _):
            var out: [ANetEvent] = []
            var memID: String?
            if let vault {
                let item = MemoryItem(kind: .agentResult, entry: .agent, title: texts.resultTitle, contentText: text, sourceApp: "anet", status: .ready)
                if (try? vault.upsert(item)) != nil { memID = item.id }
            }
            if !verified { out.append(.step(taskID: t, title: texts.unverified, state: .done)) }
            out.append(.finished(taskID: t, resultMemoryID: memID))
            return out
        case .taskFailed(let t, let r): return [.failed(taskID: t, reason: r)]
        case .delivery(let t, let d): return [.delivery(taskID: t, Self.delivery(d))]
        case .pairing, .inboundCanceled, .identityRenewed: return []
        }
    }

    static func role(_ r: NodePeerRole) -> PeerRole { PeerRole(rawValue: r.rawValue) ?? .allow }
    static func delivery(_ d: NodeDelivery) -> DeliveryState {
        switch d { case .handedToHub: .handedToHub; case .delivered: .delivered; case .refused(let r): .refused(reason: r) }
    }
}
