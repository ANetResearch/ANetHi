import Observation

/// WP2 拥有。输入区视图状态（聆听视图、附件菜单动画、意图行…）。`NoteSession.composer` 持有它。
/// WP0 只留空壳：往里加存储属性即可。
@MainActor @Observable
final class ComposerState {
    init() {}
}
