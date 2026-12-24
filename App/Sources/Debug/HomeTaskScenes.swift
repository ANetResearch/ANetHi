#if DEBUG
import Foundation
import HiCore

/// Lane ia-h2 scenes (ia-spec 3.2): Home over the Inbox sessions of `InboxScenes.seedSessions` (one waiting for an approval, one
/// working, one ended yesterday), so Needs you, Working and Recent show what a sync produces. Run with `-HiInboxFake`.
///
/// | Scene | Shows |
/// |---|---|
/// | `home-tasks` | Home: the approval card in Needs you, the sessions in Working and Recent |
/// | `anet-inbox` | the ANet tab with the paired Inbox of those sessions: its computer row and its devices |
/// | `computer-inbox` | the computer screen of that Inbox: its tasks and *Remove* |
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
        // The ANet tab and the computer screen over a paired Inbox (ia-spec 3.6): the page fixtures pair no hub, so their tab lists
        // no computer.
        func anet(_ name: String, openFirst: Bool) {
            DebugScenes.register(name: name) { s in
                s.debugPaired = true
                guard let hub = s.hub, await InboxScenes.seedSessions(vault: s.store.vault, hub: hub, transcripts: false) != nil else { return }
                s.refreshToday()
                await ANetDirectory.shared.reload(s, devices: true, force: true)
                s.menu.destination = .anet
                if openFirst, let c = ANetDirectory.shared.computers.first { s.menu.openComputer(c.id) }
            }
        }
        anet("anet-inbox", openFirst: false)
        anet("computer-inbox", openFirst: true)
    }
}
#endif
