#if DEBUG
import Foundation
import HiCore
import HiDesign
import SwiftUI

/// Agent presence wired for real (phase 2, docs/design/harness/17-agent-presence.md s9). The Live Activity is the real one, requested by the real
/// `PresenceBridge`; only the kernel is scripted (`FakeControlEngine`).
///
///   `-HiScene presence-wire`          the bridge follows a scripted status stream: thinking, working, a second run appears ("and 1 more"),
///                                     needs attention (low risk: Deny / Allow once), paused, working, completed. 5 s per step. Prints `PRESENCEWIRE ...`.
///     `-HiPresenceState working|needsAttention|needsAttentionHigh|paused|waiting|suspended|offline|completed|failed|others`
///                                     jump straight to one state and stay there (screenshots)
///   `-HiScene presence-deeplink`      two local runs on the Stage; prints their kernel run ids so `xcrun simctl openurl <sim> hi://run/<id>` can be tried
///   `-HiScene settings-agents`        Settings page scrolled to the Agents group (V4NodeScenes)
///   add `-HiPresenceMirror` to see what the bridge sends to the Live Activity in a simulator screenshot
enum PresenceScenes {
    @MainActor static func register() {
        DebugScenes.register(name: "presence-wire") { _ in await runWire() }
        DebugScenes.register(name: "presence-deeplink") { s in
            let e = AgentScenes.useFake(); _ = e
            try? await Task.sleep(for: .milliseconds(300))
            guard let a = await AgentScenes.start(s, "Turn this week's notes into a short weekly report"),
                  let b = await AgentScenes.start(s, "Draft a reply to Anna about the contract") else { return }
            s.localAgent.handle(.toolStarted(a.run, name: "memory_search"))
            s.localAgent.handle(.toolStarted(b.run, name: "memory_search"))
            print("PRESENCEWIRE deeplink first=\(a.run.raw) second=\(b.run.raw) stage=\(s.localAgent.stageRun?.id ?? "-")")
        }
    }

    private static func status(_ run: String, _ p: HiCore.PresenceState, step: RunStep, done: Int, planned: Int, goal: String = "Turn this week's notes into a short weekly report",
                               since: Date = Date()) -> RunStatus {
        RunStatus(run: HarnessRunID(raw: run), requestID: "loc_" + run, origin: .user, presence: p, step: step,
                  progress: RunProgress(done: done, planned: planned), goal: goal, since: since)
    }

    @MainActor private static func runWire() async {
        let bridge = PresenceBridge.shared
        let control = FakeControlEngine()
        bridge.approvalRisk = { id in id == "appr_high" ? 2 : 0 }
        bridge.computerName = { "Studio Mac" }
        // The app may already follow the real kernel (a journal from an earlier run): the scene replaces it with its script.
        bridge.stop()
        await bridge.start(control: control)
        func set(_ s: RunStatus) { control.set(s); print("PRESENCEWIRE \(s.run.raw) \(s.presence.rawValue) step=\(s.step) shown=\(bridge.shownRunID ?? "-") sent=\(bridge.sentCount)") }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }

        if let state = DebugScenes.arg("-HiPresenceState") {
            switch state {
            case "working": set(status("r1", .working, step: .tool(name: "memory_search"), done: 2, planned: 5))
            case "needsAttention": set(status("r1", .needsAttention, step: .approval(id: "appr_low"), done: 2, planned: 5))
            case "needsAttentionHigh": set(status("r1", .needsAttention, step: .approval(id: "appr_high"), done: 2, planned: 5))
            case "paused": set(status("r1", .paused, step: .paused, done: 2, planned: 5))
            case "waiting": set(status("r1", .waiting, step: .sleeping(until: Date().addingTimeInterval(60)), done: 2, planned: 5))
            case "suspended": set(status("r1", .working, step: .tool(name: "memory_search"), done: 2, planned: 5)); await wait(1); bridge.placeChanged(.suspendedCheckpointed)
            case "offline": set(status("r1", .waiting, step: .queued, done: 2, planned: 5)); bridge.networkChanged(lost: true)
            case "completed": set(status("r1", .working, step: .model, done: 3, planned: 4)); await wait(1); set(status("r1", .completed, step: .finished(.done), done: 4, planned: 4))
            case "failed": set(status("r1", .working, step: .model, done: 1, planned: 4)); await wait(1); set(status("r1", .failed, step: .finished(.failed(reason: "offline")), done: 1, planned: 1))
            case "others":
                set(status("r1", .working, step: .tool(name: "memory_search"), done: 2, planned: 5))
                set(status("r2", .waiting, step: .queued, done: 0, planned: 1, goal: "Draft a reply to Anna"))
                set(status("r3", .paused, step: .paused, done: 1, planned: 3, goal: "Plan the trip"))
                await wait(6)           // "and 2 more" is a coalesced change (at most one per 5 s)
            default: break
            }
            return
        }
        let s = 5.0
        set(status("r1", .thinking, step: .model, done: 0, planned: 1)); await wait(s)
        set(status("r1", .working, step: .tool(name: "memory_search"), done: 1, planned: 4)); await wait(s)
        set(status("r2", .waiting, step: .queued, done: 0, planned: 1, goal: "Draft a reply to Anna")); await wait(s)
        set(status("r1", .needsAttention, step: .approval(id: "appr_low"), done: 2, planned: 4)); await wait(s)
        set(status("r1", .paused, step: .paused, done: 2, planned: 4)); await wait(s)
        set(status("r1", .working, step: .tool(name: "capture_note"), done: 3, planned: 4)); await wait(s)
        bridge.placeChanged(.suspendedCheckpointed); await wait(s)
        bridge.placeChanged(.localForeground)
        set(status("r1", .completed, step: .finished(.done), done: 4, planned: 4)); await wait(s)
        set(status("r2", .completed, step: .finished(.done), done: 1, planned: 1))
        print("PRESENCEWIRE script done")
    }
}
#endif
