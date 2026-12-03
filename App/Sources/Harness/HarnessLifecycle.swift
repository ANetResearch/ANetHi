import Foundation
import HiCore
import SwiftUI

/// The UI-side half of the host: scene phase in, `WakeHost` and `ContinuedRunController` out. `ANetHiApp` talks only to this.
/// Everything is a no-op while `harness.enabled` is false.
@MainActor
final class HarnessLifecycle {
    static let shared = HarnessLifecycle()

    let continued = ContinuedRunController(runtime: { HarnessHost.shared.runtime() })
    private var host: WakeHost?
    private var launched = false

    init() { continued.onOwnership = { LiveActivityBridge.shared.setAgentSuppressed($0) } }

    private func ensureHost() -> WakeHost? {
        if let host { return host }
        guard let rt = HarnessHost.shared.runtime() else { return nil }
        let loop = PollLoop(runtime: rt, isActive: { await HarnessLifecycle.pollIsActive() })
        let h = WakeHost(runtime: rt, poll: loop, time: UIKitBackgroundTime())
        host = h
        return h
    }

    /// First scene: `onChange` does not fire for the initial phase, so `.task` reports the launch.
    func appLaunched() {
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
    nonisolated static func pollIsActive() async -> Bool { false }

    #if DEBUG
    func debugRuns() async {
        if HarnessSelfTest.requested { await HarnessSelfTest.run() }
        await HarnessSimulation.runIfRequested(controller: continued)
        if HarnessE2E.requested { await HarnessE2E.run() }
    }
    #endif
}
