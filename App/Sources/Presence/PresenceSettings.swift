import Foundation
import HiCore

/// Settings > Agents (doc 17 s12.1). Plain UserDefaults: nothing here is secret, and the Live Activity intents read it in the app process.
nonisolated struct PresenceSettings: @unchecked Sendable {
    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    static let shared = PresenceSettings()

    enum Key {
        static let allowOnce = "presence.allowOnceFromLockScreen"
        static let showTask = "presence.showTaskOnLockScreen"
        static let delegation = "agent.delegation"
    }

    /// "Allow once from the Lock Screen" (default on). Off: a needs-attention card offers Open and Stop only. Risk 2 and above never offers it, whatever this says.
    var allowOnceFromLockScreen: Bool {
        get { defaults.object(forKey: Key.allowOnce) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Key.allowOnce) }
    }

    /// D1: the Lock Screen is visible to others, so the card says "Working on your task" unless the owner opts in to the task line.
    var showTaskOnLockScreen: Bool {
        get { defaults.object(forKey: Key.showTask) as? Bool ?? false }
        nonmutating set { defaults.set(newValue, forKey: Key.showTask) }
    }

    /// D4: when the phone is about to lose its place, hand the rest of the task to a paired computer? `never` (default) or `ask`. `always` does not exist.
    var delegation: DelegationInput.OwnerPolicy {
        get {
            switch defaults.string(forKey: Key.delegation) {
            case "ask": .ask
            default: .never
            }
        }
        nonmutating set { defaults.set(newValue == .ask ? "ask" : "never", forKey: Key.delegation) }
    }
}
