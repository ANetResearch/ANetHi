#if DEBUG
import Foundation
import HiCore

/// Lane ia-h2 scenes (ia-spec 3.2): Home over the Inbox sessions of `InboxScenes.seedSessions` (one waiting for an approval, one
/// working, one ended yesterday), so Needs you, Working and Recent show what a sync produces. Run with `-HiInboxFake`.
///
/// | Scene | Shows |
/// |---|---|
/// | `home-tasks` | Home: the approval card in Needs you, the sessions in Working and Recent |
@MainActor
enum HomeTaskScenes {
    static func register() {
        DebugScenes.register(name: "home-tasks") { s in
            s.menu.destination = .home
            s.debugPaired = true                                          // the Inbox counts as paired, as the runtime counts it
            guard let hub = s.hub else { return }
            let seeded = await InboxScenes.seedSessions(vault: s.store.vault, hub: hub, transcripts: true)
            if seeded == nil { return }
            s.refreshToday()
        }
    }
}
#endif
