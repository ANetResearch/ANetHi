import Foundation
import Testing
@testable import HiCore

// Lane ia-h2 (ia-spec 3.5): a draft made while Home's Send to chip names a computer goes to that computer, not to the first agent.

/// A paired client with two agents.
private final class TwoAgentClient: ANetClient, @unchecked Sendable {
    let events: AsyncStream<ANetEvent>
    init() { events = AsyncStream<ANetEvent>.makeStream(bufferingPolicy: .unbounded).stream }
    var isPaired: Bool { true }
    func agents() async throws -> [AgentInfo] { [AgentInfo(id: "a", name: "Laptop"), AgentInfo(id: "b", name: "Studio Mac")] }
    func submit(_ task: TaskSubmission) async throws -> RemoteTaskID { task.taskID }
    func cancel(_ id: RemoteTaskID) async throws {}
    func decide(_ approval: ApprovalID, _ decision: ApprovalDecision) async throws {}
}

@Suite @MainActor struct PreferredAgentTests {
    @Test func draftsGoToThePreferredAgent() async throws {
        let (hub, _) = try mkHub(TwoAgentClient())
        await hub.refreshAgents()
        #expect(hub.draftTask(from: nil, text: "a").agent == "Laptop")
        hub.preferredAgent = "Studio Mac"
        #expect(hub.draftTask(from: nil, text: "b").agent == "Studio Mac")
    }

    @Test func anUnknownPreferredAgentFallsBackToTheFirst() async throws {
        let (hub, _) = try mkHub(TwoAgentClient())
        await hub.refreshAgents()
        hub.preferredAgent = "Gone"
        #expect(hub.draftTask(from: nil, text: "c").agent == "Laptop")
    }
}
