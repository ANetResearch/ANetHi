import Observation

/// WP3 拥有。外壳状态（抽屉位置、当前标签页、返回栈）。`NoteSession.shell` 持有它。
/// WP1 / WP2 不直接读它：需要导航时发 `session.navigate(_:)`（`ShellRoute`），由 `HiRootView` 消费。
/// WP0 只留空壳：往里加存储属性即可。
@MainActor @Observable
final class ShellState {
    init() {}
}
