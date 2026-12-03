import Observation
import SwiftUI
import UIKit

/// 键盘盖住窗口底部的高度（窗口坐标）。叠层（下拉菜单等）用它避开键盘；纯 UIKit 通知，不依赖 SwiftUI 的安全区。
/// 第一次访问 `shared` 时安装观察者；`ShDropdownMenu` 在创建时就持有它，所以早于任何一次聚焦。
@MainActor @Observable
public final class ShKeyboard {
    public static let shared = ShKeyboard()

    /// 键盘（含输入法候选条）遮住窗口底部的高度；收起 = 0。
    public private(set) var overlap: CGFloat = 0

    /// 键盘是否还在屏上：`willHide` 时 `overlap` 立刻归零，但键盘要到 `didHide` 才真正落下；等布局稳定用这个。
    public private(set) var isVisible = false

    @ObservationIgnored private var tokens: [NSObjectProtocol] = []

    private init() {
        let nc = NotificationCenter.default
        tokens.append(nc.addObserver(forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.isVisible = false }
        })
        for name in [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardWillHideNotification] {
            tokens.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                let end = (n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
                let hiding = n.name == UIResponder.keyboardWillHideNotification
                MainActor.assumeIsolated { self?.update(screenFrame: hiding ? nil : end) }
            })
        }
    }

    private func update(screenFrame: CGRect?) {
        let v = Self.overlap(screenFrame: screenFrame, window: ShWindow.bounds, windowOrigin: ShWindow.screenOrigin)
        if v != overlap { overlap = v }
        if v > 0 { isVisible = true }
    }

    /// 纯函数（可测）：屏幕坐标里的键盘终点 frame -> 对窗口底部的遮挡高度。
    nonisolated static func overlap(screenFrame: CGRect?, window: CGRect, windowOrigin: CGPoint) -> CGFloat {
        guard let f = screenFrame, !f.isEmpty else { return 0 }
        let inWindow = f.offsetBy(dx: -windowOrigin.x, dy: -windowOrigin.y)
        return max(0, min(window.height, window.height - inWindow.minY))
    }

    /// 等键盘真正落下（`didHide`），最多 `timeout`；返回是否已收起。键盘本来就没起来（外接键盘）= 立刻返回。
    public func waitUntilHidden(timeout: Duration = .milliseconds(600)) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while isVisible, clock.now < deadline { try? await Task.sleep(for: .milliseconds(30)) }
        return !isVisible
    }
}
