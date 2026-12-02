import Foundation
import HiCore
import WidgetKit

/// 界面语言切换后让 App 之外的表面跟上（§10.4）：小组件时间线、控制中心控件、实时活动（下一次更新）。
/// 扩展读同一个 App Group 的 `ui.language`；这里只负责「叫它们重载」。
@MainActor
enum LanguageSurfaces {
    private static var started = false
    static let controlKinds = ["chat.anet.hi.control.tell", "chat.anet.hi.control.note"]

    static func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: .appLanguageChanged, object: nil, queue: .main) { _ in
            Task { @MainActor in reload() }
        }
    }

    static func reload() {
        WidgetCenter.shared.reloadAllTimelines()
        for k in controlKinds { ControlCenter.shared.reloadControls(ofKind: k) }
        ControlCenter.shared.reloadAllControls()
        LiveActivityBridge.shared.reconcile()
    }
}
