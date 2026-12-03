import Foundation
import HiCore
import UIKit

/// What the Live Activity buttons do (doc 17 s4, s7.4, s10; owner decisions D2 and "Allow once"). They run in the app process as `LiveActivityIntent`s.
///
/// A control call that arrives while the app is not on screen gets a bounded wake and then `quiesce`: the process may be suspended the moment the
/// intent returns, and a request cut off by that would be counted as an unclean restart. In the foreground the kernel drives freely.
///
/// - Pause: durable, takes effect at the next safe point; the call waits (bounded) for the tool call in flight to settle, then quiesces.
/// - Resume: the intent opens the app (a continued task can only start from a foreground app); `onResume` asks for one.
/// - Stop: two taps on the card (doc 17 s7.4). The first (`armStop`) only arms the button for `PresenceStopArm.window` seconds; the second is
///   `stop` = `abort`; finished steps stay. The arm call itself lasts the window, so the card is disarmed again even in the background.
/// - Allow once: only when Settings > Agents allows it AND the approval's risk is 0 or 1, whatever the card showed. Deny is always allowed.
@MainActor
final class PresenceController: AgentPresenceControlling {
    struct Environment {
        var control: () -> (any HarnessControl)?
        var engine: () -> (any HarnessEngine)?
        var isForeground: () -> Bool
        var settings: PresenceSettings = .shared
        /// Risk of a waiting approval (0/1/2); nil = unknown (then Allow once is refused).
        var approvalRisk: (String) -> Int?
        /// Decides the approval as the owner, from a remote surface (high risk is refused by the hub as well).
        var decide: (_ approvalID: String, _ allow: Bool) async -> Bool
        /// The owner pressed Resume (the app is coming to the foreground): the place to start a continued task again.
        var onResume: (String) -> Void = { _ in }
        /// The card's armed Stop (the bridge): returns a token, nil when the run cannot be stopped from the card.
        var arm: (_ status: RunStatus) -> Int? = { _ in nil }
        var disarm: (_ token: Int) -> Void = { _ in }
        var armWindow: TimeInterval = PresenceStopArm.window
        /// How long a background control call may keep the kernel going.
        var budget: TimeInterval = 20
        var pollEvery: TimeInterval = 0.25
        var sleep: (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    }

    var env: Environment
    init(env: Environment) { self.env = env }

    func pause(runID: String) async -> Bool {
        guard let c = env.control() else { return false }
        let r = await c.pause(HarnessRunID(raw: runID))
        let ok = r == .applied || r == .duplicate
        if ok { await settle() }
        return ok
    }

    func resume(runID: String) async -> Bool {
        guard let c = env.control() else { return false }
        let r = await c.resume(HarnessRunID(raw: runID))
        let ok = r == .applied || r == .duplicate
        if ok {
            env.onResume(runID)
            await settle()
        }
        return ok
    }

    func armStop(runID: String) async -> Bool {
        guard let c = env.control(), let s = await c.status(of: HarnessRunID(raw: runID)), !s.isFinished else { return false }
        guard let token = env.arm(s) else { return false }
        await env.sleep(env.armWindow)
        env.disarm(token)
        return true
    }

    func stop(runID: String) async -> Bool {
        guard let e = env.engine() else { return false }
        if let c = env.control(), await c.status(of: HarnessRunID(raw: runID)) == nil { return false }
        await e.abort(HarnessRunID(raw: runID))
        await settle()
        return true
    }

    func allowOnce(approvalID: String) async -> Bool {
        guard env.settings.allowOnceFromLockScreen else { return false }
        guard let risk = env.approvalRisk(approvalID), risk < 2 else { return false }
        let ok = await env.decide(approvalID, true)
        if ok { await settle() }
        return ok
    }

    func deny(approvalID: String) async -> Bool {
        let ok = await env.decide(approvalID, false)
        if ok { await settle() }
        return ok
    }

    /// Background only: let the run go on for as long as it is actually working (at most `budget`), then quiesce. Never starts a new wake by itself:
    /// the kernel already drives after `resume` / an approval (`autoStart`); this only bounds it.
    func settle() async {
        guard !env.isForeground() else { return }
        let end = Date().addingTimeInterval(env.budget)
        if let c = env.control() {
            while Date() < end {
                let open = await c.activeStatuses()
                if !open.contains(where: { [.thinking, .working, .delegating].contains($0.presence) || $0.stopping }) { break }
                await env.sleep(env.pollEvery)
            }
        }
        await env.engine()?.quiesce()
    }
}

extension PresenceController {
    static func production() -> PresenceController {
        let host = HarnessHost.shared
        return PresenceController(env: Environment(
            control: { host.kernelEngine },
            engine: { host.kernelEngine },
            isForeground: { UIApplication.shared.applicationState == .active },
            approvalRisk: { id in host.kernelHub().approval(id)?.risk },
            decide: { id, allow in
                let o = await host.kernelHub().resolve(id, allow ? .allow : .deny, scope: .once, channel: .remoteSurface)
                return o.isApplied
            },
            onResume: { run in HarnessLifecycle.shared.runResumed(run) },
            arm: { s in PresenceBridge.shared.armStop(s) },
            disarm: { token in PresenceBridge.shared.disarmStop(token: token) }))
    }
}
