import Foundation
import HiCore
import UIKit

/// What the runtime is built from: the node and the kernel. C1 fills it with fakes (DEBUG only); C3 replaces `assembly`
/// with `ANetHiBridge.makeNode` and `HarnessKernel`. Release builds with no real assembly have no runtime at all, so
/// `CommandBootstrap` keeps `UnpairedANetClient` and nothing is registered or scheduled.
nonisolated struct HarnessParts: @unchecked Sendable {
    var node: any ANetNodeControl
    var engine: any HarnessEngine
}

/// Owns the one runtime of the process and everything that must exist before the UI does (spec 4.1a item 7):
/// `ANetHiApp.init` -> `registerLaunchHandlers()`, a BG launch or an App Intent -> `runtime()`. Nothing here touches SwiftUI.
nonisolated final class HarnessHost: @unchecked Sendable {
    static let shared = HarnessHost()

    /// Replaced in C3. DEBUG: scripted fakes. Release: none.
    nonisolated(unsafe) static var assembly: @Sendable () -> HarnessParts? = {
        #if DEBUG
        return DebugHarnessParts.make()
        #else
        return nil
        #endif
    }

    let settings: HarnessSettings
    let mirror = HubInboundMirror()
    private let lock = NSLock()
    private var built: HarnessRuntime?
    private var builtParts: HarnessParts?
    private var attempted = false

    init(settings: HarnessSettings = .shared) {
        self.settings = settings
        let me = WeakHost()
        backgroundTasks = BackgroundTaskCoordinator(runtime: { me.host?.runtime() })
        me.host = self
    }

    private final class WeakHost: @unchecked Sendable { weak var host: HarnessHost? }

    let backgroundTasks: BackgroundTaskCoordinator

    /// Called from `ANetHiApp.init`, before launch finishes.
    func registerLaunchHandlers() { backgroundTasks.registerLaunchHandlers(settings: settings) }

    /// The runtime, built on first use. nil when the harness is off or no assembly exists.
    func runtime() -> HarnessRuntime? {
        guard settings.enabled else { return nil }
        lock.lock(); defer { lock.unlock() }
        if let built { return built }
        guard !attempted else { return nil }
        attempted = true
        guard let parts = Self.assembly() else { return nil }
        let rt = HarnessRuntime(node: parts.node, engine: parts.engine, mirror: mirror, scheduler: backgroundTasks,
                                notifier: LocalNotifier(texts: Self.notifierTexts), env: Self.systemEnvironment, settings: settings)
        built = rt; builtParts = parts
        return rt
    }

    var parts: HarnessParts? { lock.lock(); defer { lock.unlock() }; return builtParts }

    // MARK: Client factory (CommandBootstrap)

    /// Harness off, or no runtime: `UnpairedANetClient`, exactly as before. Otherwise a client over the node; it behaves as
    /// `UnpairedANetClient` until a peer is accepted (`isPaired` is the runtime's cached answer).
    func makeClient() -> any ANetClient {
        guard let rt = runtime(), let parts = self.parts else { return UnpairedANetClient() }
        Task { await rt.start() }
        return NodeBackedANetClient(node: parts.node, events: rt.bridge.events, settings: settings)
    }

    /// The hub exists now: replay what the mirror buffered while there was none, and observe approvals.
    @MainActor func attach(hub: CommandHub) {
        if let engine = parts?.engine { hub.setApprovalObserver(EngineApprovalObserver(engine: engine)) }
        Task { await mirror.attach(hub) }
    }

    // MARK: Intent

    enum IntentOutcome: Equatable { case off, unpaired, checked(found: Int) }

    /// `DrainMailboxIntent`: one bounded drain, ~30 s [unverified].
    func drainForIntent() async -> IntentOutcome {
        guard let rt = runtime() else { return .off }
        await rt.start()
        let s = await rt.wake(reason: .intent, deadline: .after(30))
        if s.skip == .unpaired { return .unpaired }
        if s.skip == .disabled { return .off }
        return .checked(found: s.drain?.fetched ?? 0)
    }

    // MARK: Real environment

    static var systemEnvironment: RuntimeEnvironment {
        RuntimeEnvironment(
            protectedDataAvailable: { await MainActor.run { UIApplication.shared.isProtectedDataAvailable } },
            isForeground: { await MainActor.run { UIApplication.shared.applicationState == .active } },
            backgroundRefreshAvailable: { await MainActor.run { UIApplication.shared.backgroundRefreshStatus == .available } },
            now: { Date() })
    }

    static var notifierTexts: LocalNotifier.Texts {
        LocalNotifier.Texts(waitingOne: { V4.node("bg.notify.one") }, waitingMany: { V4.node("bg.notify.many", $0) },
                            approval: { V4.node("bg.notify.approval") }, due: { V4.node("bg.notify.due") })
    }
}

/// Tells the kernel what the person decided. C3 may replace it with WP-B's `ApprovalBridge`; the kernel side is idempotent.
nonisolated struct EngineApprovalObserver: ApprovalDecisionObserver {
    let engine: any HarnessEngine
    func approvalDecided(id: String, allow: Bool, scope: ApprovalRecord.Scope) async {
        await engine.deliverApproval(approvalID: id, allow: allow, scope: scope)
    }
}
