import Foundation
import HiCore
import SwiftUI

/// The UI-side half of the host: scene phase in, `WakeHost` and `ContinuedRunController` out. `ANetHiApp` talks only to this.
/// Everything is a no-op while `harness.enabled` is false.
@MainActor
final class HarnessLifecycle {
    static let shared = HarnessLifecycle()

    /// The owner's run keeps going after they leave the app: a `BGContinuedProcessingTask` for ONE run (doc 17 s9). It drives the shared kernel,
    /// so it needs neither the node nor `harness.enabled`.
    let continued = ContinuedRunController(driver: { KernelDriver(engine: HarnessHost.shared.kernelEngine) })
    private var host: WakeHost?
    private var launched = false

    /// The owner pressed Resume on the Live Activity (the app is coming to the foreground): a continued task can start again, from here.
    func runResumed(_ runID: String) {
        startContinued(runID: runID, text: nil)         // refused by iOS when the app is not on screen: then the run simply continues in the foreground only
    }

    /// A user-started run exists: ask iOS to keep it going when the app leaves the screen. Title and subtitle are the card's words.
    func startContinued(runID: String, text: String?) {
        let settings = PresenceSettings.shared
        let title = settings.showTaskOnLockScreen ? (text.map { PresenceCopy.clipTitle($0) } ?? V4.home("presence.title.work")) : V4.home("presence.title.work")
        let step = V4.home("run.step.think")
        Task { _ = await continued.start(runID: runID, title: title, subtitle: step) }
    }

    private func ensureHost() -> WakeHost? {
        if let host { return host }
        guard let rt = HarnessHost.shared.runtime() else { return nil }
        let loop = PollLoop(runtime: rt, isActive: { await HarnessLifecycle.pollIsActive() }, channel: HarnessHost.shared.parts?.channel,
                            inboxPaired: { HarnessHost.shared.inboxPaired })
        let h = WakeHost(runtime: rt, poll: loop, time: UIKitBackgroundTime())
        host = h
        return h
    }

    /// First scene: `onChange` does not fire for the initial phase, so `.task` reports the launch.
    func appLaunched() {
        // ANet Inbox contract 1.3: the first scene is on screen now, whatever the app's state said when the center was attached.
        InboxWiring.followAppState()
        guard !launched else { return }
        launched = true
        guard HarnessHost.shared.settings.enabled, let h = ensureHost() else { return }
        Task { await HarnessHost.shared.runtime()?.start() }
        h.scenePhaseChanged(.active)
    }

    /// The owner turned the node off: stop polling and forget the launch, so turning it on again starts the poll from scratch.
    func harnessDisabled() {
        launched = false
        host?.stopForDisable()
    }

    func scenePhaseChanged(_ p: ScenePhase) {
        // Place first (doc 17 s2): `.inactive` (Face ID, system alerts) is not leaving; only `.background` is.
        switch p {
        case .active: PlaceTracker.shared.raise(.sceneActive); PresenceBridge.shared.sceneBecameActive()
        case .background: PlaceTracker.shared.raise(.sceneBackground(continuedTaskActive: continued.isActive))
        default: break
        }
        // ANet Inbox contract 1.3: presence and the waiting reads of the task on screen follow the foreground.
        if p == .active { InboxWiring.center?.setForeground(true) } else if p == .background { InboxWiring.center?.setForeground(false) }
        LocalAgent.shared.scenePhaseChanged(active: p == .active)         // 本机 agent 不依赖 harness.enabled
        guard launched, let h = ensureHost() else { return }
        switch p {
        case .active: h.scenePhaseChanged(.active)
        case .inactive: h.scenePhaseChanged(.inactive)
        case .background: h.scenePhaseChanged(.background)
        @unknown default: break
        }
    }

    /// A task awaits a reply, or the Tasks page is open: poll every 2 s instead of 20 s (D3). C2 refines this with the page state.
    /// An ANet Inbox is paired: its requests wait for this phone, so the poll is active (the runtime spaces the Inbox syncs itself).
    nonisolated static func pollIsActive() async -> Bool { HarnessHost.shared.inboxPaired }

    #if DEBUG
    func debugRuns() async {
        if HarnessSelfTest.requested { await HarnessSelfTest.run() }
        await HarnessSimulation.runIfRequested(controller: continued)
        if HarnessE2E.requested { await HarnessE2E.run() }
    }
    #endif
}
