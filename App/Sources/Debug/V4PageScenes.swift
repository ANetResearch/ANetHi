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
/// | `page-agents` / `agent-drawer-trust` / `trust-confirm-t2` / `trust-t3-scope` | `-HiFixture agents-3`（Aria T1、Research T2、Ops T3） |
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

        page("page-agents", .agents, paired: true)
        page("agent-drawer-trust", .agents, paired: true) { $0.menu.openComputer("Research", inPlace: true) }
        page("trust-confirm-t2", .agents, paired: true) { $0.menu.openComputer("Aria", inPlace: true) }      // 抽屉自己弹确认（`AgentDrawer.normalize`）
        page("trust-t3-scope", .agents, paired: true) { $0.menu.openComputer("Aria", inPlace: true) }        // 抽屉自己进入 T3 范围步骤

        page("page-settings", .settings, paired: false)
        page("settings-about-licences", .settings, paired: false) { $0.menu.openLicences(inPlace: true) }

        page("pair-drawer", .tasks, paired: false) { $0.menu.drawer = .pair }
        page("pair-error-shake", .tasks, paired: false) { $0.menu.drawer = .pair }
    }
}

/// 菜单手势的功能检查（规格 12.4「`MenuPanHarness`」）：把一串合成触点喂给 `MenuPanTargets` 与同一套禁用矩阵，
/// 返回「会不会开始」的结果表。纯函数，所以单元测试（`MenuPanTargetsTests`）与场景共用同一份数字；窗口级识别器只是它的 UIKit 外壳。
enum MenuPanHarness {
    struct Case { var name: String; var startX: CGFloat; var dx: CGFloat; var dy: CGFloat = 0; var isOpen = false; var onHome = true
                  var inStage = true; var inExclusion = false; var conditions = MenuPanTargets.Conditions.none }

    static func begins(_ c: Case) -> Bool {
        MenuPanTargets.shouldBegin(startX: c.startX, translation: CGSize(width: c.dx, height: c.dy), isOpen: c.isOpen, onHome: c.onHome,
                                   inStageZone: c.inStage, inExclusion: c.inExclusion, conditions: c.conditions)
    }

    static let cases: [(Case, Bool)] = [
        (Case(name: "edge swipe on a page", startX: 8, dx: 40, onHome: false, inStage: false), true),
        (Case(name: "stage-wide rightward drag on idle Home", startX: 200, dx: 40), true),
        (Case(name: "vertical-dominant drag on Home", startX: 200, dx: 20, dy: 30), false),
        (Case(name: "composer focused", startX: 8, dx: 40, conditions: .init(composerFocused: true)), false),
        (Case(name: "keyboard visible", startX: 200, dx: 40, conditions: .init(keyboardVisible: true)), false),
        (Case(name: "text selecting", startX: 200, dx: 40, conditions: .init(textSelecting: true)), false),
        (Case(name: "recording", startX: 8, dx: 40, conditions: .init(recording: true)), false),
        (Case(name: "hold-to-approve pressed", startX: 8, dx: 40, conditions: .init(holdingApprove: true)), false),
        (Case(name: "drawer / dialog presented", startX: 8, dx: 40, conditions: .init(overlayPresented: true)), false),
        (Case(name: "exclusion region away from the edge", startX: 200, dx: 40, inExclusion: true), false),
        (Case(name: "exclusion region at the edge", startX: 20, dx: 40, inExclusion: true), true),
        (Case(name: "page content (not the edge)", startX: 200, dx: 40, onHome: false, inStage: false), false),
        (Case(name: "close drag on the panel", startX: 150, dx: -30, isOpen: true), true),
    ]

    /// 失败的用例名（空 = 全部符合预期）。
    static func failures() -> [String] { cases.filter { begins($0.0) != $0.1 }.map { $0.0.name } }
}
#endif
