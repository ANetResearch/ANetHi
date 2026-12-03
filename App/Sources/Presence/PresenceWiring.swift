import Foundation
import HiAgent
import HiCore
import UIKit

/// Connects the presence pieces to the app (doc 17 s10). Everything that is logic lives in the pieces; this file only passes facts between them:
///
///     kernel status stream --> PresenceBridge --> the ONE Live Activity
///     PlaceTracker  <-- scene phase, continued task, wake windows, LocalAgent background time
///     PlaceTracker  --> PresenceBridge (place), DelegationCoordinator (place exits)
///     PresenceBridge --> ContinuedRunController.mirror (same words and numbers on the system card)
///     NWPathMonitor --> NetworkResume --> park / resume + "Waiting" on the card
///     Live Activity buttons --> HiRuntime.shared.presence (PresenceController) --> HarnessControl
@MainActor
enum PresenceWiring {
    private static var network: NetworkResume?
    private static var started = false

    /// `ANetHiApp.init`: the buttons of a Live Activity can launch the process without any UI, so the controller exists from the first line.
    static func installController() {
        HiRuntime.shared.presence = PresenceController.production()
    }

    /// `CommandBootstrap.start`: the app model and the hub exist now.
    static func start() {
        guard !started else { return }
        started = true
        let host = HarnessHost.shared
        let bridge = PresenceBridge.shared
        let places = PlaceTracker.shared
        let delegation = DelegationCoordinator.shared

        bridge.approvalRisk = { id in host.kernelHub().approval(id)?.risk }
        bridge.computerName = { NodeModel.shared.computers.first?.name }
        bridge.onActivityChanged = { LiveActivityBridge.shared.reconcile() }
        bridge.onStatus = { s, title, step in
            HarnessLifecycle.shared.continued.mirror(s, title: title, step: step)
            LocalAgent.shared.noteStatus(s)
            DelegationCoordinator.shared.statusChanged(s)
        }
        bridge.placeChanged(places.place)
        #if DEBUG
        bridge.trace = { PresenceTrace.note($0) }
        #endif

        delegation.env.say = { PresenceWiring.toast($0) }
        delegation.env.computerReachable = { NodeModel.shared.enabled && NodeModel.shared.isReady && HarnessSettings.shared.activeCache && !NodeModel.shared.computers.isEmpty }
        delegation.env.computerName = { NodeModel.shared.computers.first?.name }
        delegation.env.toolsUsed = { run in
            guard let k = host.kernelEngine.builtKernel, let rows = try? k.journal.toolCalls(run: run) else { return [] }
            return rows.map(\.name)
        }

        places.onChange = { from, to, _ in
            bridge.placeChanged(to)
            Task {
                let open = await host.kernelEngine.builtKernel?.activeStatuses() ?? []
                DelegationCoordinator.shared.placeChanged(from: from, to: to, statuses: open)
            }
        }

        // A run the owner started: stream it, and ask iOS to keep it going when the app leaves the screen.
        LocalAgent.shared.onRunSubmitted = { rid, text in
            Task { await bridge.start(control: host.kernelEngine) }
            HarnessLifecycle.shared.startContinued(runID: rid.raw, text: text)
        }
        // After a relaunch: runs that were unfinished are on the card again, and a leftover card is cleaned up.
        if journalExists { Task { await bridge.start(control: host.kernelEngine) } }
        else { Task { for a in SystemPresenceHost().existing() { await a.end(nil, dismissal: .immediate) } } }   // no journal, no run: no card

        let net = NetworkResume(NetworkResume.Environment(
            engine: { host.kernelEngine }, control: { host.kernelEngine }, connectivity: { host.kernelEngine },
            place: { PlaceTracker.shared.place }, presenceChanged: { bridge.networkChanged(lost: $0) }))
        #if DEBUG
        net.start(DebugNetFault.Connectivity(base: SystemConnectivity()))
        #else
        net.start(SystemConnectivity())
        #endif
        network = net

        // Launched into the background (a Live Activity button, a wake): the place is a background one. A cold launch that is about to come
        // on screen also starts in .background for a moment, so look again after a beat instead of flashing "background" on the card.
        if UIApplication.shared.applicationState == .background {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(800))
                if UIApplication.shared.applicationState == .background { places.raise(.sceneBackground(continuedTaskActive: false)) }
            }
        }
    }

    /// The app model's toaster, set by `AppModel` once it exists.
    static var toaster: (@MainActor (String) -> Void)?
    static func toast(_ s: String) { toaster?(s) }

    static var journalExists: Bool {
        guard let dir = try? HiPaths.harnessDirectory() else { return false }
        return FileManager.default.fileExists(atPath: dir.appendingPathComponent("harness.sqlite").path)
    }
}
