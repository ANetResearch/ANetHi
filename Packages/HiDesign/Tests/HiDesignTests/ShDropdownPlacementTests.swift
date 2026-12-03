import SwiftUI
import Testing
@testable import HiDesign

@Suite struct ShDropdownPlacementTests {
    let win = CGSize(width: 428, height: 926)
    let insets = EdgeInsets(top: 47, leading: 0, bottom: 34, trailing: 0)
    let size = CGSize(width: 180, height: 132)

    private func inside(_ f: CGRect) -> Bool {
        f.minX >= ShDropdownPlacement.gutter - 0.001 && f.maxX <= win.width - ShDropdownPlacement.gutter + 0.001
            && f.minY >= 47 + ShDropdownPlacement.gutter - 0.001 && f.maxY <= win.height - 34 - ShDropdownPlacement.gutter + 0.001
    }

    @Test func triggerMenuOpensBelowWhenThereIsRoom() {
        let t = CGRect(x: 40, y: 200, width: 80, height: 32)
        let r = ShDropdownPlacement.frame(anchor: .trigger, triggerFrame: t, size: size, container: win, insets: insets)
        #expect(r.below && r.frame.minY == t.maxY + ShDropdownPlacement.gap && r.frame.minX == 40)
        #expect(r.origin.y == 0)
    }
    @Test func triggerMenuFlipsAboveNearTheBottom() {
        let t = CGRect(x: 40, y: 820, width: 80, height: 40)
        let r = ShDropdownPlacement.frame(anchor: .trigger, triggerFrame: t, size: size, container: win, insets: insets)
        #expect(!r.below && r.frame.maxY <= t.minY - ShDropdownPlacement.gap + 0.001)
        #expect(r.origin.y == 1 && inside(r.frame))
    }
    @Test func clampsHorizontallyAtTheRightEdge() {
        let t = CGRect(x: 380, y: 300, width: 40, height: 40)
        let r = ShDropdownPlacement.frame(anchor: .trigger, triggerFrame: t, size: size, container: win, insets: insets)
        #expect(r.frame.maxX == win.width - ShDropdownPlacement.gutter && inside(r.frame))
    }
    @Test func alignStartWithOffsetAndAlignEnd() {
        // 输入组宽 396、底部贴着键盘：菜单在整个输入组之上，水平跟着按钮那一侧。
        let group = CGRect(x: 16, y: 520, width: 396, height: 100)
        let start = ShDropdownPlacement.frame(anchor: .trigger, triggerFrame: group, size: size, container: win, insets: insets, keyboard: 300, align: .start, alignOffset: 44)
        #expect(start.frame.minX == 60 && start.frame.maxY <= group.minY - ShDropdownPlacement.gap + 0.001)
        let end = ShDropdownPlacement.frame(anchor: .trigger, triggerFrame: group, size: size, container: win, insets: insets, keyboard: 300, align: .end)
        #expect(end.frame.maxX == group.maxX && end.frame.maxY <= group.minY - ShDropdownPlacement.gap + 0.001)
        #expect(inside(start.frame) && inside(end.frame))
    }
    @Test func pointAnchorOpensAtTheTouch() {
        let r = ShDropdownPlacement.frame(anchor: .point(CGPoint(x: 100, y: 300)), triggerFrame: .zero, size: size, container: win, insets: insets)
        #expect(r.frame.origin == CGPoint(x: 100, y: 300) && r.origin == UnitPoint(x: 0, y: 0))
    }
    @Test func pointAnchorFlipsLeftAndUpAtTheCorner() {
        let r = ShDropdownPlacement.frame(anchor: .point(CGPoint(x: 400, y: 880)), triggerFrame: .zero, size: size, container: win, insets: insets)
        #expect(r.frame.maxX == 400 && r.frame.maxY == 880)
        #expect(r.origin == UnitPoint(x: 1, y: 1) && inside(r.frame))
    }
    @Test func neverLeavesTheSafeArea() {
        for x in stride(from: 0.0, through: 428, by: 53) {
            for y in stride(from: 0.0, through: 926, by: 61) {
                let r = ShDropdownPlacement.frame(anchor: .point(CGPoint(x: x, y: y)), triggerFrame: .zero, size: size, container: win, insets: insets)
                #expect(inside(r.frame), "point \(x),\(y)")
                let t = ShDropdownPlacement.frame(anchor: .trigger, triggerFrame: CGRect(x: x, y: y, width: 44, height: 44), size: size, container: win, insets: insets)
                #expect(inside(t.frame), "trigger \(x),\(y)")
            }
        }
    }
    // MARK: 键盘（菜单永远不压在键盘下面）

    /// 13 Pro Max：键盘 + 候选条约 336 pt 盖住窗口底部。
    private let kb: CGFloat = 336
    private func clearOfKeyboard(_ f: CGRect) -> Bool { f.maxY <= win.height - kb - ShDropdownPlacement.gutter + 0.001 }

    @Test func triggerAboveTheKeyboardOpensUpward() {
        // 输入区贴在键盘上沿：窗口里「下方」放得下（有 34 pt 安全区之外的空间），但那是键盘。
        let t = CGRect(x: 16, y: win.height - kb - 60, width: 44, height: 44)
        let noKb = ShDropdownPlacement.frame(anchor: .trigger, triggerFrame: t, size: size, container: win, insets: insets)
        #expect(noKb.below)    // 没有键盘感知时就是 bug：菜单落到键盘下面
        let r = ShDropdownPlacement.frame(anchor: .trigger, triggerFrame: t, size: size, container: win, insets: insets, keyboard: kb)
        #expect(!r.below && r.origin.y == 1)
        #expect(r.frame.maxY <= t.minY - ShDropdownPlacement.gap + 0.001 && clearOfKeyboard(r.frame))
    }
    @Test func keyboardPointAnchorFlipsUp() {
        let r = ShDropdownPlacement.frame(anchor: .point(CGPoint(x: 200, y: win.height - kb - 20)), triggerFrame: .zero, size: size, container: win, insets: insets, keyboard: kb)
        #expect(clearOfKeyboard(r.frame) && !r.below)
    }
    @Test func neverUnderTheKeyboardAnywhere() {
        for x in stride(from: 0.0, through: 428, by: 53) {
            for y in stride(from: 100.0, through: 926, by: 61) {
                let t = ShDropdownPlacement.frame(anchor: .trigger, triggerFrame: CGRect(x: x, y: y, width: 44, height: 44), size: size, container: win, insets: insets, keyboard: kb)
                #expect(clearOfKeyboard(t.frame), "trigger \(x),\(y)")
                let p = ShDropdownPlacement.frame(anchor: .point(CGPoint(x: x, y: y)), triggerFrame: .zero, size: size, container: win, insets: insets, keyboard: kb)
                #expect(clearOfKeyboard(p.frame), "point \(x),\(y)")
            }
        }
    }
    @Test func keyboardShorterThanTheSafeAreaChangesNothing() {
        let t = CGRect(x: 40, y: 820, width: 80, height: 40)
        let a = ShDropdownPlacement.frame(anchor: .trigger, triggerFrame: t, size: size, container: win, insets: insets)
        let b = ShDropdownPlacement.frame(anchor: .trigger, triggerFrame: t, size: size, container: win, insets: insets, keyboard: 20)
        #expect(a == b)
    }
    @Test func keyboardOverlapMath() {
        let w = CGRect(x: 0, y: 0, width: 428, height: 926)
        #expect(ShKeyboard.overlap(screenFrame: CGRect(x: 0, y: 590, width: 428, height: 336), window: w, windowOrigin: .zero) == 336)
        #expect(ShKeyboard.overlap(screenFrame: CGRect(x: 0, y: 926, width: 428, height: 336), window: w, windowOrigin: .zero) == 0)   // 收起 = 终点在屏外
        #expect(ShKeyboard.overlap(screenFrame: nil, window: w, windowOrigin: .zero) == 0)
        #expect(ShKeyboard.overlap(screenFrame: .zero, window: w, windowOrigin: .zero) == 0)
    }
    @Test func minWidthMatchesRegistry() { #expect(ShDropdownPlacement.minWidth == 128) }
}
