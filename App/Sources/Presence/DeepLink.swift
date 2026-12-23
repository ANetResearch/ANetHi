import Foundation

/// Links the app is opened with (`project.yml` registers `hi://` and `anethi://`; ia-spec 3.9).
///
/// | Link | Opens |
/// | --- | --- |
/// | `anethi://task/<ref>` | The task with this local id |
/// | `anethi://request/<id>` | The request: its task with the request in view, or All requests (an empty id: All requests) |
/// | `anethi://approval/<id>` | The same as `request` (the Live Activity's link before ia-spec 3.9) |
/// | `anethi://anet` | The ANet tab |
/// | `anethi://home` | Home (the widget) |
/// | `anethi://pair?code=…` | Pairing with the code filled in; nothing pairs until the owner confirms (a hub invite `anethi://pair?v=1&aid=…` fills in itself) |
/// | `anethi://note` | Focus the input field (Control Center's quick note) |
/// | `hi://run/<id>` | Home with this run of Hi (`AgentPresenceAttributes.ContentState.deepLink`) |
nonisolated enum AppDeepLink: Equatable {
    /// Home, with this run's card on the Stage.
    case run(String)
    /// Focus the input field.
    case note
    /// "Ask Hi": start listening, or end it (`anethi://listen`, debug builds only: the UI tests' stand-in for the intent).
    case listen
    /// A task by its local id (vault task, Inbox task `inbt_…`, Inbox session `inbs_…`, run of Hi `loc_…`).
    case task(String)
    /// A request by its id; nil opens All requests.
    case request(String?)
    /// The ANet tab.
    case anet
    /// Home.
    case home
    /// Pairing, with the code of the link filled in (nil: no code in the link). Prefill only: the owner confirms.
    case pair(code: String?)

    /// The longest id a link may carry (the ids the phone keeps are far shorter).
    static let maxID = 128
    /// The longest pairing code a link may carry (an ANet Local `anet-local://pair?…` URI is the longest of the three formats).
    static let maxCode = 4096

    static func parse(_ url: URL) -> AppDeepLink? {
        guard let scheme = url.scheme?.lowercased(), scheme == "hi" || scheme == "anethi" else { return nil }
        switch url.host?.lowercased() {
        case "note": return .note
        #if DEBUG
        // Debug builds only (round 5 review): in a release build any app or web page could open the link and start the microphone
        // with no gesture in Hi. The Action Button, the Control, Siri and Back Tap all go through `ListenIntent`.
        case "listen": return .listen
        #endif
        case "run":
            // `hi://run/<id>`; the id is whatever the kernel calls the run, percent-decoded by `pathComponents`.
            return id(url).map { .run($0) }
        case "task": return id(url).map { .task($0) }
        case "request", "approval":
            // An empty id (the Live Activity of an approval without an id) opens All requests; an id that is too long is refused.
            let raw = rawID(url)
            if raw.isEmpty { return .request(nil) }
            return raw.count > maxID ? nil : .request(raw)
        case "anet": return .anet
        case "home": return .home
        case "pair": return .pair(code: code(url))
        default: return nil
        }
    }

    /// The first path component, trimmed; nil when empty or longer than `maxID`.
    private static func id(_ url: URL) -> String? {
        let t = rawID(url)
        return t.isEmpty || t.count > maxID ? nil : t
    }

    private static func rawID(_ url: URL) -> String {
        let id = url.pathComponents.dropFirst().first(where: { $0 != "/" }) ?? ""
        return id.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The code to fill in: the `code` query item (an Inbox or ANet Local code), or the link itself when it is a hub invite
    /// (`anethi://pair?v=1&aid=…`, the format the pairing drawer reads). Trimmed; nil when absent, empty or longer than `maxCode`.
    private static func code(_ url: URL) -> String? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let raw: String
        if let v = items.first(where: { $0.name == "code" })?.value { raw = v }
        else if items.contains(where: { $0.name == "aid" }) { raw = url.absoluteString }
        else { return nil }
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty || t.count > maxCode ? nil : t
    }

    /// Where the link goes in the app's navigation (pure; `AppModel.open(_:)` applies it). `run`, `note` and `listen` are handled
    /// by the app model itself and have no route. `ShellRoute` belongs to the main actor, as the rest of the app.
    @MainActor var shellRoute: ShellRoute? {
        switch self {
        case .task(let id): .open(.task(id))
        case .request(let id): .request(id ?? "")
        case .anet: .go(.anet)
        case .home: .go(.home)
        case .pair: .pairing
        case .run, .note, .listen: nil
        }
    }
}

/// A pairing code that arrived with `anethi://pair?code=…`. The pairing drawer reads it into its text field when it is built and clears
/// it when it appears, so a drawer rebuilt before it shows still gets the code; nothing pairs until the owner confirms there (ia-spec 3.9).
@MainActor
enum PairPrefill {
    private static var code: String?

    static func set(_ c: String?) { code = c }

    /// The code, left in place.
    static func peek() -> String? { code }

    static func clear() { code = nil }

    /// The code, once.
    static func take() -> String? {
        defer { code = nil }
        return code
    }
}

/// The string routes `HiRuntime.shared.pendingRoute` carries when an intent, the Live Activity or a notification tap ran before the app
/// model existed (pure; `AppModel.onActive` applies them). `note`, `tell` and `listen` are handled by the app model itself.
enum PendingRoute {
    static func shellRoute(_ route: String) -> ShellRoute? {
        if route.hasPrefix("ask:") { return .ask(String(route.dropFirst(4))) }
        if route.hasPrefix("approval:") { return .request(String(route.dropFirst(9))) }
        if route.hasPrefix("inbox.request:") { return .request(String(route.dropFirst(14))) }
        if route.hasPrefix("inbox.task:") {
            let ref = String(route.dropFirst(11))
            return ref.isEmpty ? .go(.tasks) : .open(.task(ref))
        }
        switch route {
        case "inbox.approvals": return .request("")
        case "inbox.tasks": return .go(.tasks)
        case "home": return .go(.home)
        default: return nil
        }
    }
}

extension AppModel {
    /// The run's task screen on Home (ia-spec 3.9: a request of a run of Hi opens its task). A run this phone does not know (another
    /// device's, old, or not yet read back from the log at a cold start) lands on Home; the focus is kept for when the log is read.
    func openRun(_ raw: String) {
        showMemory = false; showActivity = false
        if let id = LocalAgent.shared.taskID(ofRun: raw) {
            pendingShellRoute = .open(.task(id))
        } else {
            LocalAgent.shared.focus(runID: raw)
            pendingShellRoute = .go(.home)
        }
    }

    func open(_ link: AppDeepLink) {
        switch link {
        case .note: focusInputToken += 1
        case .listen: Task { await listen.press(from: .link) }
        case .run(let id): openRun(id)
        case .pair(let code):
            PairPrefill.set(code)
            showMemory = false; showActivity = false
            pendingShellRoute = link.shellRoute
        case .task, .request, .anet, .home:
            showMemory = false; showActivity = false
            pendingShellRoute = link.shellRoute
        }
    }
}
