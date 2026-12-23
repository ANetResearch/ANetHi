import Foundation
import Testing
@testable import HiCore

/// The old menu's destinations, kept as aliases of the tab navigation (ia-spec 3.1, `DestinationAlias`).
@Suite struct MenuDestinationTests {
    @Test func orderAndIndex() {
        #expect(MenuDestination.allCases == [.home, .tasks, .approvals, .memory, .moments, .insights, .agents, .settings, .anet])
        for (i, d) in MenuDestination.allCases.enumerated() { #expect(d.index == i) }
    }

    @Test func onlyHomeIsNotAPage() {
        #expect(!MenuDestination.home.isPage)
        #expect(MenuDestination.allCases.dropFirst().allSatisfy { $0.isPage })
    }

    @Test func titleKeysMatchMenuTable() {
        #expect(MenuDestination.allCases.map(\.titleKey) == ["home", "tasks", "approvals", "memory", "moments", "insights", "agents", "settings", "anet"])
    }
}
