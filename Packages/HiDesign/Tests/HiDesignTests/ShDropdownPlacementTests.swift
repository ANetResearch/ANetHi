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
    @Test func minWidthMatchesRegistry() { #expect(ShDropdownPlacement.minWidth == 128) }
}
