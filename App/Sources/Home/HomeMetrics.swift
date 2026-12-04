import HiCore
import HiDesign
import SwiftUI

/// UX v4 Home 的版面常数（规格 2.2 / 3.1）。所有数值都是 428 x 926（iPhone 13 Pro Max）下的值；
/// 版面用安全区相对规则，所以其它机型按同一规则跟随。
nonisolated enum HomeMetrics {
    /// 正文水平边距（Stage / Trace 文字 x 24..404；页面内容与抽屉同）。
    static let contentInset: CGFloat = 24
    /// 输入区的边距（chrome 16）。
    static let chromeInset: CGFloat = 16
    /// 菜单触发器：44 pt 命中区里 20 pt 图标缩进 12 + 路径内边距 2，使图标视觉左缘 = `contentInset`（Home 与每个页面同一个值）。
    static let triggerLeading: CGFloat = contentInset - 14
    static let topBarHeight: CGFloat = 44
    static let traceHeight: CGFloat = 44
    static let composerRest: CGFloat = 56
    static let composerMaxLines = 5
    /// Stage 底边到输入区顶的间距。
    static let stageToComposer: CGFloat = 32
    /// Gap between the composer and the keyboard (the resting gap above the home indicator is `chromeInset`).
    static let composerKeyboardGap: CGFloat = 8
    /// The software keyboard (or its candidate bar) covers more than this much of the window bottom: the home indicator inset is 0-34 pt,
    /// a hardware keyboard's shortcut bar about 55 pt, the smallest iPhone keyboard about 216 pt.
    static let keyboardThreshold: CGFloat = 100
    /// Whether the software keyboard is up: `overlap` is how much of the window bottom lies below Home's reader, which SwiftUI's
    /// keyboard avoidance ends at the keyboard top (the home indicator alone is 0-34 pt). Pure, unit-tested.
    static func keyboardUp(overlap: CGFloat) -> Bool { overlap > keyboardThreshold }
    /// A Stage element that fades IN when the keyboard goes down (the greeting, Hi's mark) waits this long, until the keyboard's
    /// move has settled: the Stage's scroll view is still growing in the render server then, and its clip cut the top off the fading
    /// text (seen at 375 pt). Fading out on focus starts at once.
    static let keyboardSettle: Double = 0.3
    /// 主圆按钮 40，命中 44；`plus` 同。
    static let primarySize: CGFloat = 40
    /// 输入组左缘到模式词左缘：组内边距 4 + `plus` 命中 44。模式词菜单从这里开始（与模式词左对齐）。
    static let plusWidth: CGFloat = 48
    /// 引用标记：布局 16，命中 44。
    static let markerSize: CGFloat = 16
    static let markerHit: CGFloat = 44
    /// 顶部渐隐（Stage 内容比区域高时）。
    static let topFade: CGFloat = 24
    /// 松手后交接给 Trace 之前的停留（规格 5.3 / 3.3 S7）。
    static let handoffDelay: Double = 1.2
    /// 高风险按住批准的时长（规格 S12）。
    static let holdSeconds: Double = 1.2
    /// 审批通过后的 Stage 停留（对勾可见）。
    static let approvedLinger: Double = 0.6

    // MARK: Card shelf (doc 31, 1.2)

    /// Below the Stage zone top.
    static let cardsTop: CGFloat = 12
    static let cardGap: CGFloat = 12
    static let cardMax: CGFloat = 112
    static let cardTitleGap: CGFloat = 6
    /// Geist 13/18 at the default size; scaled with `@ScaledMetric(relativeTo: .footnote)` where used.
    static let cardTitleHeight: CGFloat = 18
    /// Minimum paper between the shelf and the Stage content.
    static let cardsToContent: CGFloat = 24
    /// Slack the content must leave before a hidden shelf comes back for the same occupant (fit-rule hysteresis, 1.1).
    static let cardsHysteresis: CGFloat = 24
    /// Privacy line: 8 pt under the shelf (1.6.1).
    static let cardsNoteGap: CGFloat = 8
    static func cardSide(width: CGFloat) -> CGFloat { min(cardMax, floor((width - 2 * contentInset - 2 * cardGap) / 3)) }
}

extension StageSize {
    /// 字重：Stage / M = 500，L / XL = 400（规格 2.3）。
    var weightFace: String { self <= .m ? "Geist-Medium" : "Geist-Regular" }
    /// 字距（em）。
    var trackingEm: CGFloat { [-0.02, -0.015, -0.01, 0][rawValue] }
    /// Dynamic Type 的相对样式（上限 AX1：见 `HiStageText`）。
    var textStyle: Font.TextStyle { [.largeTitle, .title, .title2, .title3][rawValue] }
}
