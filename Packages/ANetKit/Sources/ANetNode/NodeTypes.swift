import Foundation

// The node's own value types. ANetNode may not import HiCore (spec 1.1 rule 2); ANetHiBridge maps these to the frozen contracts.

public enum NodePeerRole: String, Codable, Sendable { case owner, trust, allow, deny }
public enum NodePairing: String, Codable, Sendable { case invited, awaitingTrust, active, refused }
public enum NodePolicy: String, Codable, Sendable { case closed, approve }
public enum NodeJoinStep: String, Sendable { case pinHub, probe, solvePow, register, publishKeys }

public enum NodeState: Sendable, Equatable {
    case notSetUp
    case joining(NodeJoinStep)
    case awaitingAdmission
    case ready
    case offline(since: Date)
    case clockSkew(seconds: Int)
    case failed(code: String)
}

public struct NodeSnapshot: Sendable, Equatable {
    public var aid: String?
    public var hubURL: URL?
    public var hubAID: String?
    public var state: NodeState = .notSetUp
    public var lastPollAt: Date?
    public var lastNoticeAt: Date?
    public var keysValidThrough: Date?
    public var outboxPending = 0
    public var inboundHeld = 0
    public var policy: NodePolicy = .closed
    public var clockOffsetMs: Int?
    public init() {}
}

public struct NodePeer: Sendable, Equatable, Hashable {
    public var aid: String
    public var name: String
    public var role: NodePeerRole
    public var pairing: NodePairing
    public var addedAt: Date
    public var lastSeenAt: Date?
}

public struct NodeCard: Sendable, Equatable {
    public var aid: String
    public var hubURL: URL
    public var hubAID: String
    public var name: String
}

public struct InboundItem: Sendable, Equatable, Hashable {
    public var ix: String
    public var fromAID: String
    public var fromName: String
    public var role: NodePeerRole
    public var text: String
    public var receivedAt: Date
}

public enum InboundOutcome: Sendable, Equatable {
    case done(text: String), failed(reason: String), needsInput(question: String), rejected(reason: String)
}

public enum NodeDelivery: Sendable, Equatable { case handedToHub, delivered, refused(reason: String) }

public struct DrainSummary: Sendable, Equatable {
    public var fetched = 0, opened = 0, acked = 0, refused = 0, held = 0, tasksReceived = 0
    /// ANet Inbox wakes among the fetched messages (`InboxWake`): no mail, no task, nothing to tell the owner.
    public var inboxWakes = 0
    public var errors: [String] = []
    public var finishedCleanly = true
    public init() {}
}

public enum NodeDrainReason: String, Sendable { case launch, foreground, grace, refresh, processing, continued, intent, manual
    /// Join (proof of work, registration) runs only in the foreground (spec 4.1a item 2).
    var mayJoin: Bool { self == .launch || self == .foreground || self == .manual }
}

public protocol InboundSink: Sendable {
    /// Returns only after the task is durably committed on the kernel side; idempotent by interaction id.
    func accept(_ item: InboundItem) async throws
}

public enum NodeEvent: Sendable {
    case inbound(InboundItem)
    /// A stranger's task is held for a decision (`approve` policy).
    case held(ix: String, fromAID: String, text: String)
    case taskStep(taskID: String, title: String, waiting: Bool)
    case taskFinished(taskID: String, text: String, verified: Bool, detail: String)
    case taskFailed(taskID: String, reason: String)
    case delivery(taskID: String, NodeDelivery)
    case pairing(aid: String, NodePairing)
    case inboundCanceled(ix: String)
    case identityRenewed
}

/// For ANetHiBridge, where HiCore declares a `NodeState` too and the module name is shadowed by the actor.
public typealias NodeCoreState = NodeState
