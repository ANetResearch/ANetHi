import Foundation
import Testing
import HiCore
@testable import ANetHi

// Lane ia-h0 (ia-spec 3.1): the tab state of `MenuState` (tab, one path per tab, push, back, root, aliases) and the open functions,
// which still present today's drawers and pages. No SwiftUI: the state is read directly.

@MainActor @Suite struct MenuRouteTests {
    @Test func pushBackAndRoot() {
        let m = MenuState()
        #expect(m.tab == HiTab.home)
        #expect(m.path.isEmpty)
        m.push(Route.allTasks)
        m.push(Route.task("t1"))
        m.push(Route.task("t1"))                              // the screen on top is not pushed twice
        #expect(m.homePath == [Route.allTasks, Route.task("t1")])
        m.back()
        #expect(m.path == [Route.allTasks])
        m.selectTab(HiTab.anet)
        #expect(m.path.isEmpty)
        #expect(m.homePath == [Route.allTasks])               // each tab keeps its own path
        m.push(Route.computer("aid1"))
        #expect(m.anetPath == [Route.computer("aid1")])
        m.selectTab(HiTab.anet)                               // the selected tab again: back to its root
        #expect(m.anetPath.isEmpty)
        m.selectTab(HiTab.home)
        m.popToRoot()
        #expect(m.homePath.isEmpty)
        m.back()                                              // at the root: nothing happens
        #expect(m.homePath.isEmpty)
    }

    @Test func pathForEveryTab() {
        let m = MenuState()
        for t in HiTab.allCases {
            m.setPath([Route.settings], for: t)
            #expect(m.path(for: t) == [Route.settings])
        }
        #expect(HiTab.allCases.map(\.titleKey) == ["tab.home", "tab.memory", "tab.anet"])
    }

    @Test func aliasesLandOnTheirTab() {
        let m = MenuState()
        m.apply(DestinationAlias.target(for: .approvals))
        #expect(m.tab == HiTab.home)
        #expect(m.path == [Route.requests])
        m.apply(DestinationAlias.target(for: .tasks))
        #expect(m.path == [Route.allTasks])
        m.apply(DestinationAlias.target(for: .moments))
        #expect(m.tab == HiTab.memory)
        #expect(m.memorySegment == DestinationAlias.MemorySegment.moments)
        #expect(m.path.isEmpty)
        m.apply(DestinationAlias.target(for: .settings))       // Settings is pushed on the current tab
        #expect(m.tab == HiTab.memory)
        #expect(m.path == [Route.settings])
        m.apply(DestinationAlias.target(for: .settings))
        #expect(m.path == [Route.settings])
        m.push(Route.settingsPage("privacy"))
        m.apply(DestinationAlias.target(for: .settings))       // Settings lower in the path: returned to, not pushed again
        #expect(m.path == [Route.settings])
        m.setPath([Route.allTasks, Route.settings, Route.settingsPage("privacy")], for: HiTab.memory)
        m.apply(DestinationAlias.target(for: .settings))
        #expect(m.path == [Route.allTasks, Route.settings])
        m.apply(DestinationAlias.target(for: .agents))
        #expect(m.tab == HiTab.anet)
        #expect(m.path.isEmpty)
        m.apply(DestinationAlias.target(for: .home))
        #expect(m.tab == HiTab.home)
        #expect(m.homePath.isEmpty)
    }

    @Test func openFunctionsPresentTodaysDrawers() {
        let m = MenuState()
        m.openTask("inbs_k_s1")
        #expect(m.drawer == MenuDrawer.session("inbs_k_s1"))
        m.drawer = nil
        m.openTask("task_1")
        #expect(m.drawer == MenuDrawer.task("task_1"))
        m.openFullConversation("inbs_k_s1", inPlace: true)
        #expect(m.drawer == MenuDrawer.transcript("inbs_k_s1"))
        m.openTask("inbs_k_s1", inPlace: true)
        #expect(m.drawer == MenuDrawer.session("inbs_k_s1"))
        m.drawer = nil
        m.openThisPhone()
        #expect(m.drawer == MenuDrawer.node)
        m.openThisPhone(.hub, inPlace: true)
        #expect(m.drawer == MenuDrawer.hub)
        m.openThisPhone(.background, inPlace: true)
        #expect(m.drawer == MenuDrawer.bg)
        m.openComputer("Research", inPlace: true)
        #expect(m.drawer == MenuDrawer.agent("Research"))
        m.openSearch("quote", inPlace: true)
        #expect(m.drawer == MenuDrawer.search("quote"))
        m.openLicences(inPlace: true)
        #expect(m.drawer == MenuDrawer.licences)
        m.openRequest("inbq_k_1")
        #expect(m.drawer == MenuDrawer.question("inbq_k_1"))
        m.openRequest("x", isQuestion: true)
        #expect(m.drawer == MenuDrawer.question("x"))
        m.openRequest("inba_k_2")
        #expect(m.drawer == nil)
        #expect(m.destination == MenuDestination.approvals)
        // The tab state is not touched until the tab navigation ships.
        #expect(m.tab == HiTab.home)
        #expect(m.homePath.isEmpty)
    }

    @Test func openNowShowsThePageAtOnce() {
        let m = MenuState()
        m.openNow(.approvals)
        #expect(m.destination == MenuDestination.approvals)
        m.openNow(.anet)                                      // the ANet alias shows the Agents page until the tab ships
        #expect(m.destination == MenuDestination.agents)
        #expect(MenuState.shownPage(.anet) == MenuDestination.agents)
        for d in MenuDestination.allCases where d != .anet { #expect(MenuState.shownPage(d) == d) }
    }

    @Test func presentWaitsForAnOpenDrawer() {
        let m = MenuState()
        m.openSearch()
        #expect(m.drawer == MenuDrawer.search(""))
        m.openLicences()                                      // not in place: the open drawer closes first
        #expect(m.drawer == nil)
    }
}
