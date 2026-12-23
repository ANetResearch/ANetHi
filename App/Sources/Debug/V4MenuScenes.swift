#if DEBUG
import Foundation
import HiCore
import HiDesign
import SwiftUI

/// Scenes of the tab navigation (ia-spec 3.1, lane ia-h1). Run after `session.start()` in the root's `.task`; `scripts/shots.sh` waits
/// for the `ready` mark before the screenshot. The names of the retired menu scenes are kept and show the tab that replaced the menu.
///
/// | Scene | Fixture and arguments |
/// |---|---|
/// | `tab-home` | `-HiFixture typical-day` (Home with the tab bar) |
/// | `tab-memory` / `tab-moments` / `tab-insights` | `-HiFixture typical-day` (the Memory tab at a segment) |
/// | `tab-anet` | `-HiFixture agents-3 -HiPaired 1` (computers and devices) |
/// | `tab-anet-unpaired` | `-HiFixture tasks-unpaired` (no computer: the tab's neutral dot) |
/// | `tab-pushed` | `-HiFixture tasks-mixed` (All tasks pushed on Home: the visible Back) |
/// | `menu-open` / `menu-peek-35` / `menu-approvals-badge` / `menu-unpaired` | the ANet tab (paired, paired, approvals badge, unpaired) |
/// | `language-switch` | `-HiFixture typical-day -HiLangSwitch en,zh` (English first, then Chinese live; the last shot counts) |
/// | `toast-approval-review` | `-HiFixture approvals-history -HiPaired 1` (All tasks shows `Approval waiting · Review`) |
enum V4MenuScenes {
    @MainActor static func register() {
        DebugScenes.register(name: "tab-home") { session in session.menu.selectTab(.home) }
        DebugScenes.register(name: "tab-memory") { session in session.menu.destination = .memory }
        DebugScenes.register(name: "tab-moments") { session in session.menu.destination = .moments }
        DebugScenes.register(name: "tab-insights") { session in session.menu.destination = .insights }
        DebugScenes.register(name: "tab-anet") { session in
            session.debugPaired = true
            await session.hub?.refreshAgents()
            await ANetDirectory.shared.reload(session, devices: true, force: true)
            session.menu.destination = .anet
        }
        DebugScenes.register(name: "tab-anet-unpaired") { session in
            session.debugPaired = false
            await ANetDirectory.shared.reload(session, force: true)
            session.menu.destination = .anet
        }
        DebugScenes.register(name: "tab-pushed") { session in
            session.debugPaired = true
            session.menu.destination = .tasks
        }
        for name in ["menu-open", "menu-peek-35"] {
            DebugScenes.register(name: name) { session in session.menu.destination = .anet }
        }
        DebugScenes.register(name: "menu-approvals-badge") { session in
            session.debugPaired = true
            await session.hub?.refreshAgents()
            session.menu.destination = .anet
        }
        DebugScenes.register(name: "menu-unpaired") { session in
            session.debugPaired = false
            session.menu.destination = .anet
        }
        DebugScenes.register(name: "language-switch") { session in
            let langs = DebugScenes.launch.langSwitch.isEmpty ? [AppLanguage.en, .zhHans] : DebugScenes.launch.langSwitch
            for (i, l) in langs.enumerated() {
                if i > 0 { try? await Task.sleep(for: .milliseconds(700)) }
                session.setLanguage(l)
            }
        }
        DebugScenes.register(name: "toast-approval-review") { session in
            session.debugPaired = true
            session.menu.destination = .tasks
        }
    }
}
#endif
