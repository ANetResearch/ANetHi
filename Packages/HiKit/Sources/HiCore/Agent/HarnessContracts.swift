import Foundation

// WP0 frozen contract (spec 1.4): the boundary between the kernel (WP-B) and the runtime (WP-C).

public enum HarnessOrigin: Sendable, Equatable, Codable { case user, peer(aid: String, role: PeerRole), wake, share, intent }

public struct HarnessInput: Sendable {
    public var requestID: String       // idempotency key; peer tasks use "ix:" + ix
    public var origin: HarnessOrigin; public var text: String; public var trustCap: Int   // 0...3
    public var tainted: Bool           // true when origin is a peer whose role != owner
    public init(requestID: String, origin: HarnessOrigin, text: String, trustCap: Int, tainted: Bool) {
        self.requestID = requestID; self.origin = origin; self.text = text; self.trustCap = trustCap; self.tainted = tainted
    }
}

public struct HarnessRunID: Hashable, Sendable, Codable {
    public var raw: String
    public init(raw: String) { self.raw = raw }
}

public enum HarnessOutcome: Sendable, Equatable { case done(text: String), failed(reason: String), needsInput(question: String), parked(approvalID: String) }

public enum HarnessEvent: Sendable {
    case runStarted(HarnessRunID, requestID: String), progress(HarnessRunID, done: Int, planned: Int), toolStarted(HarnessRunID, name: String)
    case parked(HarnessRunID, approvalID: String), runEnded(HarnessRunID, requestID: String, HarnessOutcome)
}

public struct WakeReport: Sendable, Equatable {
    public var ranTurns = 0, finishedRuns = 0, stillParked = 0; public var nextWake: Date?; public var stoppedByDeadline = false
    public init() {}
}

public protocol HarnessEngine: Sendable {
    func recover() async                                                   // before UI binds and before every wake (Doc12 s6.3)
    func submit(_ input: HarnessInput) async throws -> HarnessRunID        // idempotent by requestID
    func wake(_ reason: WakeReason, deadline: Deadline) async -> WakeReport
    func quiesce() async                                                   // Doc12 s6.6: cancel in-flight request, set quiesced=1
    func deliverApproval(approvalID: String, allow: Bool, scope: ApprovalRecord.Scope) async
    func abort(_ run: HarnessRunID) async
    func outcome(for requestID: String) async -> HarnessOutcome?           // nil while unfinished or unknown; lets the runtime answer a peer after a kill between runEnded and respond (2.6)
    var events: AsyncStream<HarnessEvent> { get }
    var nextWake: Date? { get async }
}
