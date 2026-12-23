import Foundation
import Testing
@testable import HiCore

// The alias table of ia-spec 3.1: every old menu destination lands on a tab, a Memory segment and a pushed screen.

@Suite struct DestinationAliasTests {
    @Test func everyDestinationHasATarget() {
        typealias T = DestinationAlias.Target
        let table: [(MenuDestination, T)] = [
            (.home, T(tab: .home)),
            (.tasks, T(tab: .home, push: .allTasks)),
            (.approvals, T(tab: .home, push: .requests)),
            (.memory, T(tab: .memory, segment: .notes)),
            (.moments, T(tab: .memory, segment: .moments)),
            (.insights, T(tab: .memory, segment: .insights)),
            (.agents, T(tab: .anet)),
            (.settings, T(tab: nil, push: .settings)),
            (.anet, T(tab: .anet)),
        ]
        #expect(table.map { $0.0 } == MenuDestination.allCases)
        for (d, t) in table { #expect(DestinationAlias.target(for: d) == t, "\(d)") }
    }

    @Test func settingsStaysOnTheCurrentTab() {
        #expect(DestinationAlias.target(for: .settings).tab == nil)
        #expect(MenuDestination.allCases.filter { DestinationAlias.target(for: $0).tab == nil } == [.settings])
    }

    @Test func segmentsOnlyOnMemory() {
        for d in MenuDestination.allCases {
            let t = DestinationAlias.target(for: d)
            #expect((t.segment != nil) == (t.tab == .memory), "\(d)")
        }
    }

    @Test func anetIsAppendedLast() {
        #expect(MenuDestination.anet.index == MenuDestination.allCases.count - 1)
        #expect(MenuDestination(rawValue: "anet") == .anet)
        #expect(MenuDestination.anet.isPage)
    }
}
