// transitions.dev 的网页令牌名（规格 9）。只移植时长/缓动/距离参数（自写 Swift），不复制其源码。
// v3 名保留为别名：`Motion.fast` = 网页 quick 150、`Motion.base` = 网页 fast 250。
import SwiftUI

public extension Motion {
    /// `Motion.td.quick`、`Motion.td.smoothOut(Motion.td.fast)` …
    enum td {
        // 时长（秒）
        public static let micro = 0.08, quick = 0.15, fast = 0.25, medium = 0.35, slow = 0.4, verySlow = 0.5
        public static let stagger = 0.04
        // 位移（pt）
        public static let d4: CGFloat = 4, d6: CGFloat = 6, d8: CGFloat = 8, d12: CGFloat = 12, d30: CGFloat = 30
        // 缩放
        public static let scale96: CGFloat = 0.96, scale97: CGFloat = 0.97, scale98: CGFloat = 0.98, scale99: CGFloat = 0.99
        // 模糊半径
        public static let blur2: CGFloat = 2, blur3: CGFloat = 3, blur8: CGFloat = 8

        /// cubic-bezier(0.22, 1, 0.36, 1)
        public static func smoothOut(_ d: Double = fast) -> Animation { .timingCurve(0.22, 1, 0.36, 1, duration: d) }
        /// cubic-bezier(0.34, 1.36, 0.64, 1)
        public static func bounce(_ d: Double = medium) -> Animation { .timingCurve(0.34, 1.36, 0.64, 1, duration: d) }
        /// cubic-bezier(0.34, 3.85, 0.64, 1)
        public static func bounceStrong(_ d: Double = medium) -> Animation { .timingCurve(0.34, 3.85, 0.64, 1, duration: d) }
        /// cubic-bezier(0.42, 0, 0.58, 1)（CSS ease-in-out）
        public static func easeInOut(_ d: Double = fast) -> Animation { .timingCurve(0.42, 0, 0.58, 1, duration: d) }
        /// Native SwiftUI spring for layout that moves on its own (not with the keyboard): the composer growing to two rows when the
        /// first character or a recording arrives (doc 32, motion). Critically damped, no bounce,
        /// 350 ms perceived duration: the system `.smooth` spring, so an interrupted move keeps its velocity instead of restarting.
        public static let layout: Animation = .smooth(duration: 0.35)
        /// Plus-menu morph 20 / Switch 27 用的轻回弹。
        public static func morphOpen(_ d: Double = medium) -> Animation { .timingCurve(0.34, 1.25, 0.64, 1, duration: d) }
    }
}
