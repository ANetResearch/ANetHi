import HiCore
import HiDesign
import SwiftUI

/// The screen of each pushed route (ia-spec 3.1). Lane ia-h2 replaces the bodies of `.task`, `.fullConversation`, `.requests`,
/// `.allTasks` and `.newTask` with its screens; until then they are today's drawer bodies and pages inside a pushed container.
struct RouteHost: View {
    let session: NoteSession
    let route: Route
    /// The tab whose path holds the route (the Back title is read from it).
    let tab: HiTab

    /// Whether `.newTask(computer:)` renders a screen with that computer fixed. False while it hands over to the Home composer
    /// (`NewTaskHandover`, which cannot fix a computer), so the computer screen does not offer *New task on {name}* (ia-spec 0.2).
    /// Integration: map `.newTask` to lane ia-h2's `TaskRouteScreen` (`NewTaskScreen`) and set this to true.
    static let newTaskFixesComputer = false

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
        case .task(let id): PushedScreen(session: session) { TaskBody(session: session, id: id) }
        case .fullConversation(let ref): PushedScreen(session: session) { InboxTranscriptDrawer(session: session, ref: ref) }
        case .requests: ApprovalsPage(session: session)
        case .allTasks: TasksPage(session: session)
        case .computer(let id): ComputerScreen(session: session, id: id)
        case .thisPhone: ThisPhoneScreen(session: session)
        case .newTask(let computer): NewTaskHandover(session: session, computer: computer)
        case .settings, .settingsPage: AppSettingsPage(session: session)
        case .search(let q): PushedScreen(session: session) { SearchDrawer(session: session, initialQuery: q) }
        case .licences: PushedScreen(session: session) { LicencesDrawer() }
        }
    }

    /// The title of the screen below this one: the tab's title at the first level.
    private var backTitle: String {
        let p = session.menu.path(for: tab)
        guard let i = p.lastIndex(of: route) else { return V4.shell("nav.back") }
        if i == 0 { return V4.shell(tab.titleKey) }
        return RouteTitle.title(p[i - 1]) ?? V4.shell("nav.back")
    }
}

/// Titles of pushed screens for the Back of the screen above them.
enum RouteTitle {
    /// Nil for a screen whose title is its content (a task, a conversation): its Back says "Back".
    static func title(_ r: Route) -> String? {
        switch r {
        case .requests: catalogTitle("requests.title", else: V4.menu("approvals"))
        case .allTasks: catalogTitle("tasks.title", else: V4.menu("tasks"))
        case .settings, .settingsPage: V4.menu("settings")
        case .computer(let id): ANetDirectory.shared.computer(id)?.name
        case .thisPhone: V4.shell("anet.thisPhone")
        case .search: V4.shell("nav.search")
        case .licences: V4.pages("about.licences")
        case .task, .fullConversation, .newTask: nil
        }
    }

    /// The title lane ia-h2's All requests and All tasks screens show (`Tasks.xcstrings`), so that the Back above them reads the same;
    /// today's page title while that key is not in the catalog (`V4.text` returns the key itself).
    private static func catalogTitle(_ key: String, else fallback: String) -> String {
        let t = V4.tasks(key)
        return t == key ? fallback : t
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

/// Today's drawer body of each kind of task, pushed (lane ia-h2 replaces it with `TaskScreen`).
private struct TaskBody: View {
    let session: NoteSession
    let id: String

    var body: some View {
        if id.hasPrefix("loc_") { LocalRunDrawer(session: session, runID: id) }
        else if InboxRefs.isInbox(session: id) { InboxSessionDrawer(session: session, ref: id) }
        else if InboxRefs.isInbox(task: id) { InboxTaskDrawer(session: session, taskID: id) }
        else { TaskDrawer(session: session, taskID: id) }
    }
}

/// A new task until lane ia-h2's screen exists (`NewTaskScreen`): the push hands over to the Home composer at once, with the keyboard
/// up. It cannot fix a computer, so nothing pushes `.newTask` with one (`RouteHost.newTaskFixesComputer`); `computer` is not read.
private struct NewTaskHandover: View {
    let session: NoteSession
    let computer: String?

    var body: some View {
        Color.sh.background
            .task {
                let menu = session.menu
                menu.back()
                menu.openNow(.home)
                try? await Task.sleep(for: .milliseconds(450))
                session.requestFocus()
            }
    }
}
