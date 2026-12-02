import Foundation
import Observation

/// WP2 拥有。输入区视图状态。`NoteSession.composer` 持有它。
@MainActor @Observable
final class ComposerState {
    /// 一次「发送起飞」（§5.5 / M2）：你的字从输入行升到 `you` 位置。真正的话轮由线程（WP1）渲染；
    /// 这里只是 380 ms 的交接动画（上升 ~56 pt、渐隐），不是第二份内容。
    struct Lift: Equatable, Identifiable {
        let id = UUID()
        var text: String
    }
    var lift: Lift?

    /// 聆听模式（20%）与 `+` 菜单（30%）里，输入区自己把页面压暗（`ListeningScrim`）。线程（WP1）如果已经自己压暗到 20%，把它设成 false，避免叠加。
    var drawsScrims = true

    /// 今天的轮换提示（§5.1）：第 3 天起，每次冷启动一条。`nil` = 用默认占位符。
    let hintKey: String?

    init() {
        let d = UserDefaults.standard
        let firstKey = "ui.firstOpenAt", countKey = "ui.coldOpens"
        let first = d.object(forKey: firstKey) as? Date ?? Date()
        if d.object(forKey: firstKey) == nil { d.set(first, forKey: firstKey) }
        let opens = d.integer(forKey: countKey)
        d.set(opens + 1, forKey: countKey)
        let days = Calendar.current.dateComponents([.day], from: first, to: Date()).day ?? 0
        hintKey = days >= 3 ? ["composer.hint1", "composer.hint2", "composer.hint3"][opens % 3] : nil
    }
}
