import Observation

/// WP1 拥有。页面级视图状态（展开的话轮、tap-reveal、历史窗口、WordReveal 进度…）。
/// `NoteSession.thread` 持有它，所以 WP1 不需要改 `NoteSession`；WP2/WP3 只读（想读什么就让 WP1 在此公开）。
/// WP0 只留空壳：往里加存储属性即可。
@MainActor @Observable
final class ThreadState {
    init() {}
}
