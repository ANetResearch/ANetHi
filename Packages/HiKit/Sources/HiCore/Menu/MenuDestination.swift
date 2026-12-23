import Foundation

/// 左侧菜单的目的地（规格 7.6，WP0 冻结）。`home` 以外都是「兄弟页」（`PageHost`），没有导航栈。
/// Calendar / Search / Pair 是 Drawer，不在此枚举里（路由见 `ShellRoute`）。
public enum MenuDestination: String, CaseIterable, Sendable, Hashable {
    /// `moments`: the watercolor cards page, right after Memory (docs/design/ux-v4/31-cards-spec.md 1.7). Always present.
    case home, tasks, approvals, memory, moments, insights, agents, settings
    /// `anet`: the ANet tab (ia-spec 3.1). Appended last, so the index of every older case stays. The tab navigation reads every case
    /// as an alias through `DestinationAlias.target(for:)`; until it ships, `anet` shows the Agents page.
    case anet

    /// 在 `allCases` 里的位置：页面切换方向（Page side-by-side 08：出向低 index、入自高 index）。
    public var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    /// `true` = 兄弟页（有页眉标题）；`home` 是 Stage。
    public var isPage: Bool { self != .home }
    /// V4Menu 表里的标题 key（`home` `tasks` …，与枚举名一致）。`anet` has a key there too ("ANet"), although no menu row shows it.
    public var titleKey: String { rawValue }
}
