import SwiftUI
import Testing
@testable import HiDesign

// Lane ia-h1 (ia-spec 3.1): the pure rules of the tab bar and the push stack.
@Suite struct ShNavigationTests {
    @Test func tabBadgeText() {
        #expect(ShTabBadge.text(0) == nil)
        #expect(ShTabBadge.text(-1) == nil)
        #expect(ShTabBadge.text(1) == "1")
        #expect(ShTabBadge.text(99) == "99")
        #expect(ShTabBadge.text(100) == "99+")
    }

    @Test func tabItemDefaults() {
        let item = ShTabBarItem(id: 1, title: "Home", icon: .home)
        #expect(item.badge == 0)
        #expect(!item.dot)
        #expect(item.badgeLabel.isEmpty && item.dotLabel.isEmpty && item.identifier.isEmpty)
        let marked = ShTabBarItem(id: 2, title: "ANet", icon: .network, dot: true, dotLabel: "No computer connected", identifier: "tab.anet")
        #expect(marked.dot && marked.identifier == "tab.anet")
    }

    @Test func edgeSwipeOnlyAboveTheRoot() {
        #expect(!ShStackSwipe.shouldBegin(depth: 0))
        #expect(!ShStackSwipe.shouldBegin(depth: 1))
        #expect(ShStackSwipe.shouldBegin(depth: 2))
        #expect(ShStackSwipe.shouldBegin(depth: 5))
    }

    @Test func tabBarHeightKeepsTheHitTarget() {
        #expect(ShTabBar<Int>.height >= 44)
    }
}
