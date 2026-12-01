import Foundation

/// E4 里可直达的区段（`/权限`、`/备份`、引导的「打开档案」都用它）。
enum ArchiveSection: String, CaseIterable {
    case top, thisPhone, cloud, advanced, privacy, permissions, faster, agents, display, deleted, about
}

/// 页内开 E4 的路由。WP3 的页眉监听 `.hiOpenArchive`：展示 `IndexView()` 的 sheet，并把 `HiRoutes.pendingSection` 交给它（IndexView 出现时自行消费并滚动）。
enum HiRoutes {
    static let openArchiveNotification = Notification.Name("chat.anet.hi.openArchive")
    /// 待消费的目标区段（IndexView 出现时读取并清空）。
    @MainActor static var pendingSection: ArchiveSection?

    @MainActor static func openArchive(section: ArchiveSection = .top) {
        pendingSection = section
        NotificationCenter.default.post(name: openArchiveNotification, object: nil, userInfo: ["section": section.rawValue])
    }
}

/// `/` 命令（design ux-v2 §5.4、§5.17）：输入行首输入 `/` 展开的**确定性**动词列表，不是自然语言猜测。
/// WP3 的输入行：`OnboardingCommands.matching(typed)` 取候选，`OnboardingCommands.run(cmd)` 执行；
/// 无需自己解析——选中后在页内生成 SETTING 条，或打开 E4 对应区段。
struct SlashCommand: Identifiable, Hashable {
    enum Action: Hashable {
        /// 切换一个设置（在 `values` 里循环到下一个值）并留 SETTING 条。
        case toggle(SettingKey)
        case archive(ArchiveSection)
    }
    let id: String
    /// 当前语言下显示在列表里的完整命令，如 `/设置 云端提问`。
    let title: String
    /// 可被输入匹配的触发词（中英都收，小写；不含前导 `/`）。
    let triggers: [String]
    /// 一行说明（mono 批注）。
    let hint: String
    let action: Action
}

enum OnboardingCommands {
    /// 全部命令（顺序即列表顺序）。
    @MainActor static var slashCommands: [SlashCommand] {
        [
            SlashCommand(id: "cloud", title: L("/settings cloud"), triggers: ["settings cloud", "设置 云端提问", "设置云端提问"],
                         hint: L("Turn cloud answers on or off"), action: .toggle(.cloudAsk)),
            SlashCommand(id: "model", title: L("/settings model"), triggers: ["settings model", "设置 模型", "设置模型"],
                         hint: L("Model source and your own key"), action: .archive(.advanced)),
            SlashCommand(id: "permissions", title: L("/permissions"), triggers: ["permissions", "权限"],
                         hint: L("What Hi may use"), action: .archive(.permissions)),
            SlashCommand(id: "backup", title: L("/backup"), triggers: ["backup", "备份"],
                         hint: L("Where your memories live"), action: .archive(.thisPhone)),
            SlashCommand(id: "deleted", title: L("/deleted"), triggers: ["deleted", "recently deleted", "最近删除"],
                         hint: L("Restore within 7 days"), action: .archive(.deleted)),
            SlashCommand(id: "archive", title: L("/archive"), triggers: ["archive", "档案"],
                         hint: L("The back of the note"), action: .archive(.top)),
        ]
    }

    /// 输入 `/` 之后的文字（可含或不含前导 `/`）→ 候选。空串 = 全部。前缀匹配（zh 输入 `/设` 命中 `/设置 …`）。
    @MainActor static func matching(_ typed: String) -> [SlashCommand] {
        var q = typed.trimmingCharacters(in: .whitespaces).lowercased()
        if q.hasPrefix("/") { q.removeFirst() }
        guard !q.isEmpty else { return slashCommands }
        return slashCommands.filter { c in c.triggers.contains { $0.hasPrefix(q) } }
    }

    /// 执行：设置类 → 改值并留 SETTING 条（返回事件 id）；其余 → 打开 E4 对应区段。
    @MainActor @discardableResult
    static func run(_ cmd: SlashCommand) -> String? {
        switch cmd.action {
        case .toggle(let key):
            let ledger = SettingsLedger.shared
            let values = key.values
            let cur = ledger.current(key)
            // 云端提问只在 开/关 间切换（自带 Key 的配置在档案里）；其余在值列表里循环。
            let cycle = key == .cloudAsk ? ["on", "off"] : values
            let next = cycle[((cycle.firstIndex(of: cur) ?? -1) + 1) % cycle.count]
            return ledger.change(key, to: next)
        case .archive(let section):
            HiRoutes.openArchive(section: section)
            return nil
        }
    }
}
