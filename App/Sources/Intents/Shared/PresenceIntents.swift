import AppIntents
import Foundation

// Live Activity buttons of the agent-presence card (docs/design/harness/17-agent-presence.md).
// Stubs: they call the `AgentPresenceControlling` the app registers in `HiRuntime.shared.presence` in the wiring phase.
// `LiveActivityIntent` runs in the app process (the app is launched in the background if needed), so the extension never touches run state.
// Authentication: Pause and Stop are fail-safe (they only make the agent do less; the run is checkpointed), so they work from the Lock Screen.
// Resume makes the agent act again, so it keeps the default and asks to unlock first.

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
    static var supportedModes: IntentModes { .background }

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
