#if DEBUG
import Foundation
import HiCore
import HiDesign
import SwiftUI

/// WP3 拥有。页面场景（规格 12.4）。每个场景只做两件事：切到那一页 / 打开那个抽屉，然后让 `ready` 标记决定截图时机。
///
/// | 场景 | 夹具与参数 |
/// |---|---|
/// | `page-memory` | `-HiFixture typical-day`（`six-months` 见下） |
/// | `page-memory-six-months` | `-HiFixture six-months`（600 条 / 90 天：最近 14 天按天，更早按月） |
/// | `memory-row-menu` | `-HiFixture typical-day`（第一行的长按菜单已展开） |
/// | `calendar-drawer` | `-HiFixture six-months` |
/// | `search-drawer` | `-HiFixture six-months`（查询 `quote`） |
/// | `search-ask-instead` | `-HiFixture six-months`（查询 `what did Mia decide`，Ask 行在底部） |
/// | `search-empty` | `-HiFixture six-months`（查询 `zzqx`） |
/// | `page-insights` | `-HiFixture insights-full` |
/// | `page-moments` | `-HiFixture typical-day -HiCards fixture`（无 `-HiCards`：空状态） |
/// | `page-tasks` / `task-drawer` | `-HiFixture tasks-mixed`（场景自带 paired） |
/// | `page-tasks-unpaired` | `-HiFixture tasks-unpaired` |
/// | `page-approvals` | `-HiFixture approvals-history -HiPaired 1` |
/// | `page-approvals-empty` | `-HiFixture empty` |
/// | `page-decisions` | `-HiFixture approvals-history -HiPaired 1` (Decision history pushed on All requests) |
/// | `page-agents` / `agent-drawer-trust` / `trust-confirm-t2` / `trust-t3-scope` | `-HiFixture agents-3`（Aria T1、Research T2、Ops T3）: the ANet tab and the computer screen of a hub agent |
/// | `page-settings` / `settings-about-licences` | `-HiFixture storage-1_2gb` |
/// | `pair-drawer` / `pair-error-shake` | `-HiFixture tasks-unpaired` |
enum V4PageScenes {
    @MainActor static func register() {
        func page(_ name: String, _ dest: MenuDestination, paired: Bool? = nil, _ extra: (@MainActor (NoteSession) async -> Void)? = nil) {
            DebugScenes.register(name: name) { session in
                if let paired { session.debugPaired = paired }
                session.menu.destination = dest
                await extra?(session)
            }
        }

        /// The computer screen of the hub agent with this name (ia-spec 3.6).
        func computer(_ s: NoteSession, _ name: String) async {
            await ANetDirectory.shared.reload(s, force: true)
            s.menu.openComputer(ANetDirectory.shared.computers.first { $0.hubName == name }?.id ?? name)
        }

        page("page-memory", .memory)
        page("page-memory-six-months", .memory)
        page("memory-row-menu", .memory)
        page("calendar-drawer", .memory) { $0.menu.drawer = .calendar }
        page("search-drawer", .memory) { $0.menu.openSearch("quote", inPlace: true) }
        page("search-ask-instead", .memory) { $0.menu.openSearch("what did Mia decide", inPlace: true) }
        page("search-empty", .memory) { $0.menu.openSearch("zzqx", inPlace: true) }

        page("page-insights", .insights)
        page("page-moments", .moments)          // -HiCards fixture (or none: the "No cards yet" empty state)

        page("page-tasks", .tasks, paired: true)
        page("page-tasks-unpaired", .tasks, paired: false)
        page("task-drawer", .tasks, paired: true) { $0.menu.openTask("fx_task_run1", inPlace: true) }

        page("page-approvals", .approvals, paired: true)
        page("page-approvals-empty", .approvals, paired: true)
        // Decision history pushed from All requests (ia-spec 3.4): `-HiFixture approvals-history`.
        page("page-decisions", .approvals, paired: true) { $0.menu.push(.settingsPage(DecisionHistoryPage.routeID)) }

        page("page-agents", .agents, paired: true)
        page("agent-drawer-trust", .agents, paired: true) { await computer($0, "Research") }
        page("trust-confirm-t2", .agents, paired: true) { await computer($0, "Aria") }      // the levels ask for the confirmation themselves (`AgentApprovals.normalize`)
        page("trust-t3-scope", .agents, paired: true) { await computer($0, "Aria") }        // the levels enter the level 3 scope step themselves

        page("page-settings", .settings, paired: false)
        page("settings-about-licences", .settings, paired: false) { $0.menu.openLicences(inPlace: true) }

        page("pair-drawer", .tasks, paired: false) { $0.menu.drawer = .pair }
        page("pair-error-shake", .tasks, paired: false) { $0.menu.drawer = .pair }
    }
}

#endif
