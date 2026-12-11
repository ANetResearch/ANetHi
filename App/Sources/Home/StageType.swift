import CoreText
import HiCore
import HiDesign
import Synchronization
import SwiftUI
import UIKit

/// Stage text (doc 35 section 2.4): `HiText` in one of the three Stage roles (`display` 28, `title` 22, `body` 17), weight 400, no
/// container, no underline, no colour but the two inks (A6). Leading, wraps, holds at AX1 (the Stage scrolls past that).
extension View {
    func stageBlock() -> some View {
        multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// The Stage's line budget, measured (doc 35 section 2.4): how many lines a text takes at a role on the Stage's width, with the role's
/// real font (Geist + the PingFang cascade) through CoreText. Width and text size come from the Home view (`HomeStage`).
nonisolated enum StageMeasure {
    private struct Geometry { var width: CGFloat; var size: DynamicTypeSize }
    private static let geometry = Mutex(Geometry(width: 428 - 2 * HomeMetrics.contentInset, size: .large))

    static func set(width: CGFloat, size: DynamicTypeSize) {
        guard width > 0 else { return }
        geometry.withLock { $0 = Geometry(width: width, size: min(size, .accessibility1)) }
    }

    static func lines(_ text: String, _ role: StageRole) -> Int {
        let g = geometry.withLock { $0 }
        return lines(text, HiType(role), width: g.width, size: g.size)
    }

    static func lines(_ text: String, _ role: HiType, width: CGFloat, size: DynamicTypeSize = .large) -> Int {
        guard !text.isEmpty else { return 0 }
        let script = HiScript.of(text)
        let attr = NSAttributedString(string: text, attributes: [.font: HiFont.ui(role, size: size, script: script),
                                                                 .kern: HiFont.tracking(role, script: script, size: size)])
        let setter = CTFramesetterCreateWithAttributedString(attr)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 100_000), transform: nil), nil)
        return CFArrayGetCount(CTFrameGetLines(frame))
    }

    static var measure: StageScale.Measure { { text, role in lines(text, role) } }

    /// Peek (doc 35 section 2.4.6): the same rule starting at `title` (a drawer is quieter than Home), measured on the drawer's width.
    @MainActor static func peekRole(_ text: String, size: DynamicTypeSize) -> HiType { HiType(peekStageRole(text, size: size)) }

    @MainActor static func peekStageRole(_ text: String, size: DynamicTypeSize) -> StageRole {
        let width = ShWindow.bounds.width - 32
        let s = min(size, .accessibility1)
        return StageScale.next(current: .title, text: text, measure: { t, r in lines(t, HiType(r), width: width, size: s) })
    }
}
