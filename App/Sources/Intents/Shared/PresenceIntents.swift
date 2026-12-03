import AppIntents
import Foundation

// Live Activity buttons of the agent-presence card (docs/design/harness/17-agent-presence.md).
// They call the `AgentPresenceControlling` the app registers in `HiRuntime.shared.presence` (`PresenceWiring.installController`, `PresenceController`).
// `LiveActivityIntent` runs in the app process (the app is launched in the background if needed), so the extension never touches run state.
// Authentication: Pause and Stop are fail-safe (they only make the agent do less; the run is checkpointed), so they work from the Lock Screen.
// Resume makes the agent act again, so it keeps the default and asks to unlock first, and it opens the app: a continued-processing task can only be
// submitted by a foreground app (BGTaskRequest.h), so a Resume from the Lock Screen has to bring the app up (doc 17 s7.4; device spike S5).

struct PausePresenceIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause agent"
    static var supportedModes: IntentModes { .background }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    @Parameter(title: "Run") var runID: String

    init() {}
    init(runID: String) { self.runID = runID }

    @MainActor
    func perform() async throws -> some IntentResult {
        _ = await HiRuntime.shared.presence?.pause(runID: runID)
        return .result()
    }
}

struct ResumePresenceIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Resume agent"
    static var supportedModes: IntentModes { .foreground }

    @Parameter(title: "Run") var runID: String

    init() {}
    init(runID: String) { self.runID = runID }

    @MainActor
    func perform() async throws -> some IntentResult {
        _ = await HiRuntime.shared.presence?.resume(runID: runID)
        return .result()
    }
}

struct StopPresenceIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop agent"
    static var supportedModes: IntentModes { .background }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    @Parameter(title: "Run") var runID: String

    init() {}
    init(runID: String) { self.runID = runID }

    @MainActor
    func perform() async throws -> some IntentResult {
        _ = await HiRuntime.shared.presence?.stop(runID: runID)
        return .result()
    }
}
