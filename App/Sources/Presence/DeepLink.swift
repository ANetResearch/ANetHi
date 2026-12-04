import Foundation

/// Links the app is opened with (`project.yml` registers `hi://` and `anethi://`).
/// `hi://run/<runID>` is what the Live Activity opens (`AgentPresenceAttributes.ContentState.deepLink`); `anethi://note` is Control Center's quick note.
nonisolated enum AppDeepLink: Equatable {
    /// Home, with this run's card on the Stage.
    case run(String)
    /// Focus the input field.
    case note
    /// "Ask Hi": start listening, or end it (`anethi://listen`, debug builds only: the UI tests' stand-in for the intent).
    case listen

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
            let id = url.pathComponents.dropFirst().first(where: { $0 != "/" }) ?? ""
            let t = id.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty || t.count > 128 ? nil : .run(t)
        default: return nil
        }
    }
}

extension AppModel {
    /// Home with the run's card on the Stage. A run this phone does not know (another device's, or old) still lands on Home.
    func openRun(_ raw: String) {
        showMemory = false; showActivity = false
        LocalAgent.shared.focus(runID: raw)
        pendingShellRoute = .go(.home)
    }

    func open(_ link: AppDeepLink) {
        switch link {
        case .note: focusInputToken += 1
        case .listen: Task { await listen.press(from: .link) }
        case .run(let id): openRun(id)
        }
    }
}
