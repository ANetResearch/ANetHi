import Foundation
import HiCore
import ANetNode

/// `InboxTransport` over this phone's node (phase 4 item 4.1): one capability call per Inbox operation (`message.send/1`,
/// `inbox.pair/1`, `inbox.query/1`), answered within the deadline by draining the node's mailbox. The call is forgotten once its answer
/// is read, so the node's tables keep no Inbox content; the Vault keeps what the client applied.
public final class NodeInboxTransport: InboxTransport, @unchecked Sendable {
    let node: ANetNode
    /// Pause between two drains while a call waits (the Inbox's node fetches its mail about once a second).
    let pause: Duration

    public init(node: ANetNode, pause: Duration = .milliseconds(700)) { self.node = node; self.pause = pause }

    /// The longest a join may take ahead of a call (proof of work, registration, key set).
    static let joinBudget: TimeInterval = 30

    /// This phone's AID once its node is on the hub. An Inbox answers only a registered node, and nothing wakes the node of a phone
    /// that has nothing paired yet, so a phone that has not joined joins here, before its first call.
    public func ownAID() async throws -> String {
        let aid: String
        do { aid = try await node.ownCard().aid } catch { throw InboxCallError.unavailable("not_joined") }
        guard await node.joinIfNeeded(deadline: Date().addingTimeInterval(Self.joinBudget)) else { throw InboxCallError.unavailable("not_joined") }
        return aid
    }

    public func ensurePeer(aid: String, name: String) async throws {
        do { try await node.ensureCallPeer(aid: aid, name: name) } catch { throw InboxCallError.unavailable("peer") }
    }

    public func call(_ inbox: String, capability: String, args: Data, deadline: Date, background: Bool) async throws -> Data {
        let id = "inbox-" + UUID().uuidString.lowercased()
        do { try await node.call(callID: id, to: inbox, capability: capability, args: Array(args)) }
        catch { throw InboxCallError.unavailable("call") }
        let reason: NodeDrainReason = background ? .refresh : .foreground
        while true {
            switch await node.callOutcome(id) {
            case .done(let observed, _):
                await node.forgetCall(id)
                return Data(observed)
            case .failed(let why):
                await node.forgetCall(id)
                throw InboxCallError.refused(why)
            case .unknown:
                throw InboxCallError.unavailable("lost")
            case .pending:
                break
            }
            // A mailbox pass needs a few seconds ahead of it; with less left the answer cannot come in time.
            guard deadline.timeIntervalSinceNow > 5, !Task.isCancelled else {
                await node.forgetCall(id)
                throw InboxCallError.timedOut
            }
            _ = await node.drain(reason: reason, deadline: min(deadline, Date().addingTimeInterval(15)))
            if case .pending = await node.callOutcome(id) { try? await Task.sleep(for: pause) }
        }
    }
}

public extension NodeController {
    /// The transport of the ANet Inbox client over this node.
    func inboxTransport() -> NodeInboxTransport { NodeInboxTransport(node: node) }
}
