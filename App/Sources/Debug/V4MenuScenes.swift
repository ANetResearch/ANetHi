#if DEBUG
import Foundation
import HiCore
import HiDesign
import SwiftUI

/// WP3 拥有。菜单场景（规格 12.4）：`menu-open` `menu-peek-35` `menu-approvals-badge` `menu-unpaired` `language-switch` `toast-approval-review`。
/// 场景在根视图 `.task` 里、`session.start()` 之后执行；`scripts/shots.sh` 等 `ready` 标记再截图。
///
/// | 场景 | 夹具与参数 |
/// |---|---|
/// | `menu-open` | `-HiFixture typical-day`（可加 `-HiPaired 1`） |
/// | `menu-peek-35` | `-HiFixture typical-day -HiPause menu-open:0.35` |
/// | `menu-approvals-badge` | `-HiFixture approvals-history -HiPaired 1` |
/// | `menu-unpaired` | `-HiFixture tasks-unpaired` |
/// | `language-switch` | `-HiFixture typical-day -HiLangSwitch en,zh`（先英文，再实时切到中文；截最后一张） |
/// | `toast-approval-review` | `-HiFixture approvals-history -HiPaired 1`（在 Tasks 页弹出 `Approval waiting · Review`） |
enum V4MenuScenes {
    @MainActor static func register() {
        DebugScenes.register(name: "menu-open") { session in
            session.menu.isOpen = true
        }
        DebugScenes.register(name: "menu-peek-35") { _ in }          // `-HiPause menu-open:0.35` 由 V4Root 消费
        DebugScenes.register(name: "menu-approvals-badge") { session in
            session.debugPaired = true
            await session.hub?.refreshAgents()
            session.menu.isOpen = true
        }
        DebugScenes.register(name: "menu-unpaired") { session in
            session.debugPaired = false
            session.menu.isOpen = true
        }
        DebugScenes.register(name: "language-switch") { session in
            session.menu.isOpen = true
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
        // 菜单手势的功能检查入口（`MenuPanHarness`）：见 `V4PageScenes`。
    }
}
#endif
