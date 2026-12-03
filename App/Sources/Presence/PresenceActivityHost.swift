import ActivityKit
import Foundation

/// How long an ended card stays on the Lock Screen. (`ActivityUIDismissalPolicy` is not Equatable; tests compare this.)
enum PresenceDismissal: Equatable {
    case immediate
    case after(Date)
}

/// The ActivityKit surface the bridge needs, as protocols: the bridge is a unit test with a recorder, and the real thing is one small class.
@MainActor protocol PresenceActivity: AnyObject {
    var identifier: String { get }
    /// What the activity shows now.
    var state: AgentPresenceAttributes.ContentState { get }
    var isEnded: Bool { get }
    func update(_ content: ActivityContent<AgentPresenceAttributes.ContentState>, alert: AlertConfiguration?) async
    func end(_ content: ActivityContent<AgentPresenceAttributes.ContentState>?, dismissal: PresenceDismissal) async
}

@MainActor protocol PresenceActivityHosting: AnyObject {
    /// `ActivityAuthorizationInfo().areActivitiesEnabled`.
    var enabled: Bool { get }
    /// Activities of this app that the system still knows (a previous launch's survive the process).
    func existing() -> [any PresenceActivity]
    func request(attributes: AgentPresenceAttributes, content: ActivityContent<AgentPresenceAttributes.ContentState>) throws -> any PresenceActivity
}

@MainActor final class SystemPresenceActivity: PresenceActivity {
    nonisolated(unsafe) private let activity: Activity<AgentPresenceAttributes>
    init(_ a: Activity<AgentPresenceAttributes>) { activity = a }
    var identifier: String { activity.id }
    var state: AgentPresenceAttributes.ContentState { activity.content.state }
    var isEnded: Bool { activity.activityState == .ended || activity.activityState == .dismissed }
    func update(_ content: ActivityContent<AgentPresenceAttributes.ContentState>, alert: AlertConfiguration?) async {
        if let alert { await activity.update(content, alertConfiguration: alert) } else { await activity.update(content) }
    }
    func end(_ content: ActivityContent<AgentPresenceAttributes.ContentState>?, dismissal: PresenceDismissal) async {
        switch dismissal {
        case .immediate: await activity.end(content, dismissalPolicy: .immediate)
        case .after(let d): await activity.end(content, dismissalPolicy: .after(d))
        }
    }
}

@MainActor final class SystemPresenceHost: PresenceActivityHosting {
    var enabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }
    func existing() -> [any PresenceActivity] {
        Activity<AgentPresenceAttributes>.activities.filter { $0.activityState != .ended && $0.activityState != .dismissed }.map { SystemPresenceActivity($0) }
    }
    func request(attributes: AgentPresenceAttributes, content: ActivityContent<AgentPresenceAttributes.ContentState>) throws -> any PresenceActivity {
        SystemPresenceActivity(try Activity.request(attributes: attributes, content: content, pushType: nil))
    }
}
