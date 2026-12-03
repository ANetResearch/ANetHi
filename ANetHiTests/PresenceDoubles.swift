import ActivityKit
import Foundation
import HiAgent
import HiCore
@testable import ANetHi

func makeStatus(_ run: String, _ presence: HiCore.PresenceState, step: RunStep? = nil, goal: String = "Draft a reply to Anna",
                origin: HarnessOrigin = .user, done: Int = 0, planned: Int = 1, since: Date = Date(timeIntervalSince1970: 1_800_000_000),
                stopping: Bool = false) -> RunStatus {
    let st: RunStep = step ?? {
        switch presence {
        case .thinking: .model
        case .working: .tool(name: "memory_search")
        case .delegating: .delegate(name: "send_task")
        case .waiting: .queued
        case .needsAttention: .approval(id: "appr_1")
        case .paused: .paused
        case .completed: .finished(.done)
        case .failed: .finished(.failed(reason: "offline"))
        }
    }()
    return RunStatus(run: HarnessRunID(raw: run), requestID: "loc_" + run, origin: origin, presence: presence, step: st,
                     progress: RunProgress(done: done, planned: planned), goal: goal, stopping: stopping, since: since)
}

// MARK: ActivityKit stand-ins

@MainActor final class FakeActivity: PresenceActivity {
    let identifier: String
    var state: AgentPresenceAttributes.ContentState
    var isEnded = false
    /// What the request carried (staleDate, relevance).
    var requestContent: ActivityContent<AgentPresenceAttributes.ContentState>?
    private(set) var updates: [(content: ActivityContent<AgentPresenceAttributes.ContentState>, alert: Bool)] = []
    private(set) var ends: [(content: ActivityContent<AgentPresenceAttributes.ContentState>?, dismissal: PresenceDismissal)] = []
    init(id: String, state: AgentPresenceAttributes.ContentState) { identifier = id; self.state = state }
    func update(_ content: ActivityContent<AgentPresenceAttributes.ContentState>, alert: AlertConfiguration?) async {
        state = content.state; updates.append((content, alert != nil))
    }
    func end(_ content: ActivityContent<AgentPresenceAttributes.ContentState>?, dismissal: PresenceDismissal) async {
        isEnded = true; ends.append((content, dismissal)); if let content { state = content.state }
    }
}

@MainActor final class FakeHost: PresenceActivityHosting {
    var enabled = true
    var leftovers: [FakeActivity] = []
    private(set) var requested: [FakeActivity] = []
    var refuse = false
    func existing() -> [any PresenceActivity] { leftovers.filter { !$0.isEnded } }
    func request(attributes: AgentPresenceAttributes, content: ActivityContent<AgentPresenceAttributes.ContentState>) throws -> any PresenceActivity {
        if refuse { throw ActivityAuthorizationError.visibility }
        let a = FakeActivity(id: "act\(requested.count + 1)", state: content.state)
        requested.append(a); a.state = content.state
        a.requestContent = content
        return a
    }
}

/// Lets `Task { await act.update(...) }` started by the bridge run.
@MainActor func pump() async { for _ in 0..<8 { await Task.yield() }; try? await Task.sleep(for: .milliseconds(15)) }

func freshDefaults() -> UserDefaults { UserDefaults(suiteName: "presence.test.\(UUID().uuidString)")! }
