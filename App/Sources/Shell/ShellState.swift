import CoreGraphics
import Foundation
import HiCore
import Observation

/// WP3 拥有。外壳状态（抽屉位置、当前标签页、页内二级、各标签的会话内状态）。`NoteSession.shell` 持有它。
/// WP1 / WP2 不直接读它：需要导航时发 `session.navigate(_:)`（`ShellRoute`），由 `HiRootView` 消费。
@MainActor @Observable
final class ShellState {
    init() {}

    /// 抽屉是否打开（`StripPager` 绑定它）。
    var stripOpen = false
    /// 调试：把抽屉冻结在某个偏移（0…160），用来截「半开」画面（`strip-peel-50`）。
    var peelOffset: CGFloat?
    /// 当前标签页；`nil` = 在便笺上。
    var destination: StripDestination?
    /// 最近访问的标签（抽屉里墨色 1.0）。
    var lastTab: StripDestination = .memory

    // 页内二级（标签页里唯一的「两层」：Memory > 某月，Agents > 某代理，Settings > 子页）
    var memoryMonth: Date?
    var agentName: String?
    var settingsSub: SettingsSub?

    // Memory 页会话内状态
    var memoryQuery = ""
    var showDatePicker = false
    /// 某次跳转要求 Memory 在打开时直接显示某月 / 某天。
    var memoryFocusDay: Date?

    /// `Pair now`：配对说明页（真实配对流程尚未存在，见 PairingSheet）。
    var showPairing = false

    /// 语言切换后留在 Settings 页的提示（`lang.sys.note`）。
    var showsSystemLanguageNote = false

    enum SettingsSub: String, Hashable, Sendable { case model, privacy, permissions, faster, deleted, about }

    /// 回到便笺（关闭标签页与抽屉）。
    func backToNote() {
        destination = nil
        stripOpen = false
        memoryMonth = nil; agentName = nil; settingsSub = nil
    }

    /// 打开某个标签页（重置二级）。
    func open(_ d: StripDestination) {
        memoryMonth = nil; agentName = nil; settingsSub = nil
        if d != .settings { lastTab = d }
        destination = d
    }

    /// 标签页内当前是否处在二级页（右滑只退一级）。
    var hasSubPage: Bool {
        switch destination {
        case .memory: memoryMonth != nil
        case .agents: agentName != nil
        case .settings: settingsSub != nil
        default: false
        }
    }

    /// 右滑 / 左上角返回：先退二级，再回便笺。
    func back() {
        if hasSubPage {
            switch destination {
            case .memory: memoryMonth = nil
            case .agents: agentName = nil
            case .settings: settingsSub = nil
            default: break
            }
        } else {
            backToNote()
        }
    }
}
