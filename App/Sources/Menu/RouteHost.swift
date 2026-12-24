import HiCore
import HiDesign
import SwiftUI

/// The screen of each pushed route (ia-spec 3.1). The task routes (`.task`, `.fullConversation`, `.requests`, `.allTasks`,
/// `.newTask`) are the screens of `TaskRouteScreen`, which draw their own header (`PushedHeader`); the others draw the Back bar
/// (`PushedScreen`, `PageScaffold`). Every pushed screen reads the title below it from `hiBackTitle`.
struct RouteHost: View {
    let session: NoteSession
    let route: Route
    /// The tab whose path holds the route (the Back title is read from it).
    let tab: HiTab

    var body: some View {
        let _ = LanguageModel.shared.current
        screen
            .environment(\.hiPageChrome, .pushed)
            .environment(\.hiBackTitle, backTitle)
            .background(Color.sh.background)
            #if DEBUG
            // UI tests read which screen is on top (TabNavigationUITests).
            .overlay(alignment: .topLeading) {
                Color.clear.frame(width: 1, height: 1)
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("route.screen")
                    .accessibilityValue(RouteTitle.name(route))
                    .allowsHitTesting(false)
            }
            #endif
    }

    @ViewBuilder private var screen: some View {
        switch route {
        case .task, .fullConversation, .requests, .allTasks, .newTask: TaskRouteScreen(session: session, route: route)
        case .computer(let id): ComputerScreen(session: session, id: id)
        case .thisPhone: ThisPhoneScreen(session: session)
        case .settings: AppSettingsPage(session: session, pushes: true)
        case .settingsPage(DecisionHistoryPage.routeID): DecisionHistoryPage(session: session)
        case .settingsPage(let id): AppSettingsPage(session: session, page: SettingsSection(page: id), pushes: true)
        case .search(let q): PushedScreen(session: session) { SearchDrawer(session: session, initialQuery: q) }
        case .licences: PushedScreen(session: session) { LicencesDrawer() }
        }
    }

    /// The title of the screen below this one: the tab's title at the first level.
    private var backTitle: String {
        let p = session.menu.path(for: tab)
        guard let i = p.lastIndex(of: route) else { return V4.shell("nav.back") }
        if i == 0 { return V4.shell(tab.titleKey) }
        let below = p[i - 1]
        if case .task(let id) = below { return TaskTitle.of(id, session: session) ?? V4.shell("nav.back") }
        return RouteTitle.title(below) ?? V4.shell("nav.back")
    }
}

/// Titles of pushed screens for the Back of the screen above them.
enum RouteTitle {
    /// Nil for a screen whose title is its content (a conversation, a new task): its Back says "Back". A task's title is read by
    /// `RouteHost` (`TaskTitle`), which knows the session.
    static func title(_ r: Route) -> String? {
        switch r {
        case .requests: V4.tasks("requests.title")
        case .allTasks: V4.tasks("tasks.title")
        case .settings: V4.menu("settings")
        case .settingsPage(DecisionHistoryPage.routeID): V4.tasks("requests.history")
        case .settingsPage(let id): SettingsSection(page: id).map { V4.pages($0.titleKey) } ?? V4.menu("settings")
        case .computer(let id): ANetDirectory.shared.computer(id)?.name
        case .thisPhone: V4.shell("anet.thisPhone")
        case .search: V4.shell("nav.search")
        case .licences: V4.pages("about.licences")
        case .task, .fullConversation, .newTask: nil
        }
    }

    /// A stable name of the route for UI tests.
    static func name(_ r: Route) -> String {
        switch r {
        case .task: "task"
        case .fullConversation: "fullConversation"
        case .requests: "requests"
        case .allTasks: "allTasks"
        case .computer: "computer"
        case .thisPhone: "thisPhone"
        case .newTask: "newTask"
        case .settings: "settings"
        case .settingsPage: "settingsPage"
        case .search: "search"
        case .licences: "licences"
        }
    }
}
