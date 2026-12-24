import Foundation
import Testing
import HiCore
@testable import ANetHi

// Lanes ia-h0 and ia-h1 (ia-spec 3.1): the tab state of `MenuState` (tab, one path per tab, push, back, root, aliases) and the open
// functions, which push their screens. No SwiftUI: the state is read directly.

@MainActor @Suite struct MenuRouteTests {
    /// A request whose task is on top (its task screen or Full conversation) is in view: no notice repeats it (ia-spec 3.3).
    @Test func requestInViewOnlyOnItsTask() {
        let own: Route = .task("inbs_k_s"), other: Route = .task("task_other"), conversation: Route = .fullConversation("inbs_k_s")
        let cases: [(task: String?, top: Route?, inView: Bool)] = [
            ("inbs_k_s", own, true), ("inbs_k_s", conversation, true), ("inbs_k_s", other, false),
            ("inbs_k_s", .computer("aid"), false), ("inbs_k_s", nil, false), (nil, own, false), ("", own, false),
        ]
        for c in cases {
            let got = MenuState.requestInView(task: c.task, top: c.top)
            #expect(got == c.inView, "task \(c.task ?? "nil") on \(String(describing: c.top))")
        }
    }

    /// *Review* of a notice opens the request's task when the caller knows it (a vault approval), on Home.
    @Test func openRequestWithAKnownTaskPushesIt() {
        let m = MenuState()
        m.tab = .anet
        m.openRequest("appr_1", isQuestion: false, task: "task_9")
        #expect(m.tab == .home)
        #expect(m.homePath.last == .task("task_9"))
        let n = MenuState()
        n.openRequest("appr_2", isQuestion: false)
        #expect(n.homePath.last == .requests)
    }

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

    @Test func openFunctionsPushTheirScreens() {
        let m = MenuState()
        m.drawer = MenuDrawer.calendar
        m.openTask("inbs_k_s1")
        #expect(m.drawer == nil)                              // a pushed screen closes the drawer that shows
        #expect(m.path == [Route.task("inbs_k_s1")])
        m.openFullConversation("inbs_k_s1", inPlace: true)
        #expect(m.path == [Route.task("inbs_k_s1"), Route.fullConversation("inbs_k_s1")])
        m.back()
        #expect(m.path == [Route.task("inbs_k_s1")])
        m.popToRoot()
        m.openThisPhone()
        #expect(m.path == [Route.thisPhone])
        #expect(m.thisPhoneAnchor == nil)
        m.popToRoot()
        m.openThisPhone(.hub)
        #expect(m.path == [Route.thisPhone])
        #expect(m.thisPhoneAnchor == ThisPhonePart.hub)
        m.openThisPhone(.background, inPlace: true)           // already on top: not pushed twice, the anchor moves
        #expect(m.path == [Route.thisPhone])
        #expect(m.thisPhoneAnchor == ThisPhonePart.background)
        m.popToRoot()
        m.openComputer("aid1")
        m.openSearch("quote")
        m.openLicences()
        #expect(m.path == [Route.computer("aid1"), Route.search("quote"), Route.licences])
        m.popToRoot()
        m.openRequest("inbq_k_1")
        #expect(m.drawer == MenuDrawer.question("inbq_k_1"))
        m.openRequest("x", isQuestion: true)
        #expect(m.drawer == MenuDrawer.question("x"))
        m.selectTab(HiTab.anet)
        m.openRequest("inba_k_2")                             // an approval: All requests on Home
        #expect(m.drawer == nil)
        #expect(m.tab == HiTab.home)
        #expect(m.path == [Route.requests])
        #expect(m.destination == MenuDestination.approvals)
        m.selectTab(HiTab.memory)
        m.openRequest("loc_r1")                               // a question of a run of Hi: its task on Home
        #expect(m.drawer == nil)
        #expect(m.tab == HiTab.home)
        #expect(m.path == [Route.task("loc_r1")])
    }

    @Test func openAndOpenNowFollowTheAliases() {
        let m = MenuState()
        m.openNow(.approvals)
        #expect(m.tab == HiTab.home && m.path == [Route.requests])
        m.open(.anet)
        #expect(m.tab == HiTab.anet && m.path.isEmpty)
        m.open(.agents, reduceMotion: true)
        #expect(m.tab == HiTab.anet)
        m.openNow(.insights)
        #expect(m.tab == HiTab.memory && m.memorySegment == DestinationAlias.MemorySegment.insights)
        m.open(route: Route.allTasks)
        #expect(m.tab == HiTab.home && m.path == [Route.allTasks])
        m.open(route: Route.newTask(computer: "aid1"))
        #expect(m.path == [Route.allTasks, Route.newTask(computer: "aid1")])
    }

    @Test func searchHandsOverWhenATabIsChosen() {
        let m = MenuState()
        m.openSearch("quote")
        #expect(m.homePath == [Route.search("quote")])
        m.openNow(.memory)                                    // a search result opens Memory: the Search screen closes
        #expect(m.homePath.isEmpty)
        #expect(m.tab == HiTab.memory)
    }

    @Test func destinationReadsAndWritesTheTabState() {
        let m = MenuState()
        #expect(m.destination == MenuDestination.home)
        m.destination = .moments
        #expect(m.tab == HiTab.memory && m.memorySegment == DestinationAlias.MemorySegment.moments)
        #expect(m.destination == MenuDestination.moments)
        m.destination = .agents
        #expect(m.tab == HiTab.anet && m.destination == MenuDestination.anet)
        m.destination = .settings
        #expect(m.tab == HiTab.anet && m.path == [Route.settings] && m.destination == MenuDestination.settings)
    }

    @Test func pageOfEachTabState() {
        let notes = DestinationAlias.MemorySegment.notes
        #expect(MenuState.page(tab: .home, top: nil, segment: notes) == .home)
        #expect(MenuState.page(tab: .anet, top: nil, segment: notes) == .anet)
        #expect(MenuState.page(tab: .memory, top: nil, segment: notes) == .memory)
        #expect(MenuState.page(tab: .memory, top: nil, segment: .moments) == .moments)
        #expect(MenuState.page(tab: .memory, top: nil, segment: .insights) == .insights)
        #expect(MenuState.page(tab: .home, top: .requests, segment: notes) == .approvals)
        #expect(MenuState.page(tab: .home, top: .allTasks, segment: notes) == .tasks)
        #expect(MenuState.page(tab: .home, top: .task("t"), segment: notes) == .tasks)
        #expect(MenuState.page(tab: .memory, top: .settingsPage("privacy"), segment: notes) == .settings)
        #expect(MenuState.page(tab: .home, top: .licences, segment: notes) == .settings)
        #expect(MenuState.page(tab: .home, top: .computer("aid1"), segment: notes) == .anet)
        #expect(MenuState.page(tab: .home, top: .search(""), segment: notes) == .memory)
    }

    @Test func closeRemovesTheScreenFromTheTabThatHoldsIt() {
        let m = MenuState()
        m.selectTab(HiTab.anet)
        m.push(Route.computer("aid1"))
        m.push(Route.settings)
        m.selectTab(HiTab.home)                               // the owner switched tabs while the removal ran
        m.push(Route.allTasks)
        m.close(Route.computer("aid1"))
        #expect(m.anetPath.isEmpty)                           // the screen and the one above it leave the ANet tab
        #expect(m.homePath == [Route.allTasks])               // the selected tab is untouched
        #expect(m.tab == HiTab.home)
        m.close(Route.task("absent"))                         // a screen no path holds: nothing changes
        #expect(m.homePath == [Route.allTasks])
        m.push(Route.task("t1"))
        m.close(Route.task("t1"))
        #expect(m.homePath == [Route.allTasks])
    }

    @Test func presentWaitsForAnOpenDrawer() {
        let m = MenuState()
        m.present(.calendar)
        #expect(m.drawer == MenuDrawer.calendar)
        m.present(.pair)                                      // the open drawer closes first
        #expect(m.drawer == nil)
    }
}
