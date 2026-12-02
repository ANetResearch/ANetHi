#if DEBUG
import Foundation
import HiCore

/// WP3 的调试场景（§13.5）。场景只设置外壳状态；数据来自 `-HiFixture`（`typical-day` / `every-state` / `six-months` / `unpaired` / `paired-demo`）。
/// 截图：`scripts/shots.sh wp3 <scene> [en|zh-Hans] [light|dark] [-HiFixture six-months …]`。
enum V3StripScenes {
    @MainActor static func register() {
        func tab(_ name: String, _ d: StripDestination, _ extra: @escaping @MainActor (NoteSession) -> Void = { _ in }) {
            DebugScenes.register(name: name) { s in
                s.shell.open(d)
                extra(s)
            }
        }

        DebugScenes.register(name: "strip-open") { s in s.shell.stripOpen = true }
        DebugScenes.register(name: "strip-ax3") { s in s.shell.stripOpen = true }
        DebugScenes.register(name: "strip-peel-50") { s in s.shell.peelOffset = StripTargets.width / 2 }

        tab("tab-memory", .memory)
        tab("tab-memory-months", .memory)
        tab("tab-memory-month-detail", .memory) { s in
            s.shell.memoryMonth = s.calendar.dateInterval(of: .month, for: s.now)?.start
        }
        tab("tab-memory-results", .memory) { s in s.shell.memoryQuery = "KV Cache" }
        tab("tab-memory-range", .memory) { s in s.shell.memoryQuery = "last week" }
        tab("tab-memory-ask-instead", .memory) { s in s.shell.memoryQuery = "what did I say about the quote?" }
        tab("tab-memory-empty", .memory) { s in s.shell.memoryQuery = "zzqxv" }
        tab("tab-memory-datesheet", .memory) { s in s.shell.showDatePicker = true }

        tab("tab-tasks", .tasks)
        DebugScenes.register(name: "tab-tasks-unpaired") { s in
            s.debugPaired = false
            s.shell.open(.tasks)
        }
        tab("tab-agents", .agents)
        tab("tab-agent-trust", .agents) { s in s.shell.agentName = "Mail" }
        tab("tab-agent-trust-t3", .agents) { s in
            AgentTrust.set(2, for: "Mail")
            s.shell.agentName = "Mail"
        }

        tab("tab-settings", .settings)
        tab("tab-settings-model", .settings) { s in s.shell.settingsSub = .model }
        tab("tab-settings-privacy", .settings) { s in s.shell.settingsSub = .privacy }
        tab("tab-settings-permissions", .settings) { s in s.shell.settingsSub = .permissions }
        tab("tab-settings-faster", .settings) { s in s.shell.settingsSub = .faster }
        tab("tab-settings-deleted", .settings) { s in s.shell.settingsSub = .deleted }
        tab("tab-settings-about", .settings) { s in s.shell.settingsSub = .about }
        // 刚刚把语言切到 简体中文（live，不重启）：留在 Settings，Language 行下面有「已记在便笺上 · 撤销」
        DebugScenes.register(name: "tab-language") { s in
            s.shell.open(.settings)
            try? await Task.sleep(for: .milliseconds(500))
            SettingsLedger.shared.model = s.model
            _ = SettingsLedger.shared.change(.language, to: AppLanguage.zhHans.rawValue, in: s.store)
        }
        // 反向：从 zh 切回 en
        DebugScenes.register(name: "tab-language-back") { s in
            s.shell.open(.settings)
            try? await Task.sleep(for: .milliseconds(500))
            SettingsLedger.shared.model = s.model
            _ = SettingsLedger.shared.change(.language, to: AppLanguage.en.rawValue, in: s.store)
        }
        DebugScenes.register(name: "pairing") { s in s.shell.showPairing = true }
    }
}
#endif
