import SwiftUI
import Testing
@testable import HiDesign

@Suite struct ShHoverCardPlacementTests {
    let container = CGSize(width: 428, height: 926)
    @Test func widthIsTwoEightyEight() { #expect(ShHoverCardPlacement.width == 288) }

    @Test func clampsToTheLeftGutter() {
        let a = CGRect(x: 30, y: 600, width: 16, height: 16)
        let r = ShHoverCardPlacement.frame(anchor: a, cardHeight: 140, container: container, topInset: 47)
        #expect(r.frame.minX == 24)
    }
    @Test func clampsToTheRightGutter() {
        let a = CGRect(x: 396, y: 600, width: 16, height: 16)
        let r = ShHoverCardPlacement.frame(anchor: a, cardHeight: 140, container: container, topInset: 47)
        #expect(r.frame.maxX == 404)                        // 428 - 24
    }
    @Test func centresOnTheAnchorWhenThereIsRoom() {
        let a = CGRect(x: 206, y: 600, width: 16, height: 16)
        let r = ShHoverCardPlacement.frame(anchor: a, cardHeight: 140, container: container, topInset: 47)
        #expect(abs(r.frame.midX - a.midX) < 0.001)
    }
    @Test func opensAboveWhenThereIsRoom() {
        let a = CGRect(x: 100, y: 600, width: 16, height: 16)
        let r = ShHoverCardPlacement.frame(anchor: a, cardHeight: 140, container: container, topInset: 47)
        #expect(r.above && r.frame.maxY == a.minY - ShHoverCardPlacement.gap)
    }
    @Test func flipsBelowNearTheTop() {
        let a = CGRect(x: 100, y: 120, width: 16, height: 16)
        let r = ShHoverCardPlacement.frame(anchor: a, cardHeight: 140, container: container, topInset: 47)
        #expect(!r.above && r.frame.minY == a.maxY + ShHoverCardPlacement.gap)
    }
    @Test func neverClipsInsideTheGutters() {
        for x in stride(from: 0.0, through: 412, by: 17) {
            let r = ShHoverCardPlacement.frame(anchor: CGRect(x: x, y: 400, width: 16, height: 16), cardHeight: 120, container: container)
            #expect(r.frame.minX >= 24 && r.frame.maxX <= 404)
        }
    }
}
