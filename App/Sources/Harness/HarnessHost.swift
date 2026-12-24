import ANetNotify
import Foundation
import HiCore
import HiAgent
import HiLLM
import UIKit

/// What the runtime is built from: the node and the kernel (`RealAssembly`: `ANetHiBridge.makeNode` and `HarnessKernel`). DEBUG
/// `-HiHarnessFake` still selects the scripted fakes. With `harness.enabled` false nothing is built, registered or scheduled.
nonisolated struct HarnessParts: @unchecked Sendable {
    var node: any ANetNodeControl
    var engine: any HarnessEngine
    /// The client side of a real node (outbound tasks, their events). nil for the fakes.
    var outbound: (any ANetClient)? = nil
    /// Signing for the push relay (design 18); nil for the fakes.
    var push: (any PushNodeAccess)? = nil
    /// Capability calls to ANet Inboxes (phase 4.1); nil for the fakes.
    var inbox: (any InboxTransport)? = nil
    /// The hub's push and watch channels for the foreground (connectivity v2 phase K1); nil for the fakes.
    var channel: (any ForegroundChannel)? = nil
}

/// Owns the one runtime of the process and everything that must exist before the UI does (spec 4.1a item 7):
/// `ANetHiApp.init` -> `registerLaunchHandlers()`, a BG launch or an App Intent -> `runtime()`. Nothing here touches SwiftUI.
nonisolated final class HarnessHost: @unchecked Sendable {
    static let shared = HarnessHost()

    /// Replaced in C3. DEBUG: scripted fakes. Release: none.
    nonisolated(unsafe) static var assembly: @Sendable () -> HarnessParts? = {
        #if DEBUG
        if HarnessSettings.launchArgument("-HiHarnessFake") != nil { return DebugHarnessParts.make() }
        #endif
        return RealAssembly.make()
    }

    let settings: HarnessSettings
    let mirror = HubInboundMirror()
    /// The one kernel of the process (one writer on `harness.sqlite`). The node runtime (`RealAssembly`) and the local agent (`LocalAgent`) both
    /// drive it; it is built on first use and does not depend on `harness.enabled`, which only governs the ANet node.
    let kernelEngine = LazyKernelEngine()
    private let lock = NSLock()
    private var built: HarnessRuntime?
    private var builtParts: HarnessParts?
    private var builtInbox: InboxANetClient?
    private var attemptedAt: Date?
    /// A failed assembly is retried by a later wake after this long (a background launch with locked protected data may fail once and work later).
    nonisolated(unsafe) static var assemblyRetryInterval: TimeInterval = 60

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
        if let t = attemptedAt, Date().timeIntervalSince(t) < Self.assemblyRetryInterval { return nil }
        attemptedAt = Date()
        guard let parts = Self.assembly() else { return nil }
        let inbox = makeInboxClient(parts)
        let rt = HarnessRuntime(node: parts.node, engine: parts.engine, mirror: mirror, scheduler: backgroundTasks,
                                notifier: LocalNotifier(texts: Self.notifierTexts), env: Self.systemEnvironment, settings: settings, inbox: inbox,
                                afterWake: { s in
                                    let background = !HarnessRuntime.isForeground(s.mode)
                                    let synced = s.inbox?.synced ?? []
                                    Task { @MainActor in
                                        PushCenter.shared.wakeFinished(background: background)
                                        // Rings whose banner could not be opened (keychain locked, no keys yet) are opened again, after a
                                        // sync that answered (design 4.3.6).
                                        if !synced.isEmpty { await RingCenter.shared.reopenFailures(foreground: !background, synced: synced) }
                                    }
                                })
        built = rt; builtParts = parts; builtInbox = inbox
        return rt
    }

    var parts: HarnessParts? { lock.lock(); defer { lock.unlock() }; return builtParts }

    // MARK: ANet Inbox (phase 4.1)

    /// The client of the paired ANet Inboxes: one per process, over the node, built with the runtime. nil while the harness is off.
    var inboxClient: InboxANetClient? {
        _ = runtime()
        return lock.withLock { builtInbox }
    }

    /// Whether an Inbox is paired, without building anything (the poll cadence and the paired cache read it).
    var inboxPaired: Bool { lock.withLock { builtInbox }?.isPaired ?? false }

    private func makeInboxClient(_ parts: HarnessParts) -> InboxANetClient? {
        #if DEBUG
        if HarnessSettings.launchArgument("-HiInboxFake") != nil { return nil }       // the scenes run their own client over a fake Inbox
        #endif
        guard let transport = parts.inbox, let v = try? vault(), let store = try? InboxVault(vault: v) else { return nil }
        let settings = self.settings
        // Notifications follow the Background switch `bg.remind` (spec 4.1a item 5), only while the app is not on screen. The second value,
        // previews, is the switch the extension reads too (`notify.previews` in the App Group, on unless the owner turned it off; iOS's own
        // Show Previews guards the lock screen). Rings (ANet Inbox 0.4.1) come from `RingCenter`.
        return InboxANetClient(store: store, transport: transport, texts: InboxWiring.texts, deviceName: { RealAssembly.deviceName },
                               notifier: InboxNotifier(), notifyPolicy: {
                                   guard settings.enabled, settings.remind else { return (false, RingPrefs.previews()) }
                                   return (!(await Self.systemEnvironment.isForeground()), RingPrefs.previews())
                               }, ringSource: RingSource())
    }

    // MARK: Client factory (CommandBootstrap)

    /// Harness off, or no runtime: `UnpairedANetClient`, exactly as before. Otherwise a client over the node; it behaves as
    /// `UnpairedANetClient` until a peer is accepted (`isPaired` is the runtime's cached answer).
    func makeClient() -> any ANetClient {
        guard let rt = runtime(), let parts = self.parts else { return UnpairedANetClient() }
        Task { await rt.start() }
        return NodeBackedANetClient(node: parts.node, events: rt.bridge.events, outbound: parts.outbound, settings: settings)
    }

    // MARK: Shared pieces for the real kernel

    private let stateLock = NSLock()      // vault and hub; separate from `lock`, which `runtime()` holds while the assembly runs
    private var _vault: Vault?
    private var _hub: CommandHub?
    nonisolated(unsafe) static var llmConfigProvider: @Sendable () async -> LLMConfig? = { nil }

    /// The vault of the app (`CommandBootstrap` sets it); a background launch with no UI opens its own handle on the same directory.
    func configure(vault: Vault) { stateLock.withLock { _vault = vault } }
    func vault() throws -> Vault {
        try stateLock.withLock {
            if let _vault { return _vault }
            let v = try Vault(directory: try HiPaths.vaultDirectory()); _vault = v; return v
        }
    }

    /// The hub the kernel uses as its host. The UI's hub when it exists; otherwise a headless one that the UI adopts later.
    @MainActor func kernelHub() -> CommandHub {
        if let h = stateLock.withLock({ _hub }) { return h }
        let v = (try? vault()) ?? { fatalError("vault") }()
        let h = CommandHub(vault: v, client: makeClient(), texts: CommandStrings.texts)
        stateLock.withLock { _hub = h }
        return h
    }

    /// `CommandBootstrap`: the one hub of the process (reuses the headless one when a background launch made it).
    @MainActor func adoptHub(_ make: () -> CommandHub) -> CommandHub {
        if let h = stateLock.withLock({ _hub }) { return h }
        let h = make(); stateLock.withLock { _hub = h }; return h
    }

    static let gatewayAuth: GatewayAuth = {
        guard let c = await llmConfigProvider() else { throw ANetError.unavailable }
        return c
    }

    /// Read at the start of every run (like `gatewayAuth`): the owner's "send redacted sensitive text" toggle and the on-device detectors.
    /// Set by `CommandBootstrap`; until then the safe defaults (regex only, the product default for the toggle).
    nonisolated(unsafe) static var privacyProvider: @Sendable () -> HiKernelFactory.PrivacyInputs = { HiKernelFactory.PrivacyInputs() }

    /// The date, the time zone and the app's language go into every new run's system message (doc 17 s14.7): the model cannot know them.
    static var kernelConfiguration: HiKernelFactory.Configuration {
        var c = HiKernelFactory.Configuration()
        c.promptEnvironment = { PromptEnvironment(timeZone: .autoupdatingCurrent, languageTag: LanguageStore.current.rawValue) }
        return c
    }

    /// The local agent's web tools (round 5): Gravitex `web_search` over the shared key, `web_fetch` over `NoStoreSession`.
    /// DEBUG: `-HiHarnessScript research` answers both from fixtures (no network); the debug network switch cuts them like the model.
    static var webTools: WebToolsConfig {
        #if DEBUG
        if HarnessSettings.launchArgument("-HiHarnessScript") == "research" { return ScriptedWeb.config() }
        return GravitexKey.webTools(transport: DebugNetFault.wrapWeb(WebHTTP.urlSessionTransport()))
        #else
        return GravitexKey.webTools(transport: WebHTTP.urlSessionTransport())
        #endif
    }

    static var modelTransport: HTTPTransport {
        #if DEBUG
        if HarnessSettings.launchArgument("-HiHarnessFaux") != nil { return FauxModelTransport.make() }
        if let s = HarnessSettings.launchArgument("-HiHarnessScript") { return DebugNetFault.wrap(ScriptedModelTransport.make(s)) }
        return DebugNetFault.wrap(DeepSeekProvider.urlSessionTransport())
        #else
        return DeepSeekProvider.urlSessionTransport()
        #endif
    }

    // MARK: Switch (Settings > Network, Pair drawer)

    /// The owner turns the node on. The runtime and the client exist at once; BackgroundTasks handlers only register at launch,
    /// so background checks begin after the next launch (`node.enable.d` says so).
    @MainActor func enable(hub: CommandHub?) {
        settings.enabled = true
        NodeModel.shared.enabled = true
        guard let rt = runtime(), let parts else { return }
        Task { await rt.start() }
        joinDefaultHubIfNeeded(parts: parts)
        if let hub {
            hub.setClient(makeClient())
            attach(hub: hub)
        } else { attachModel(parts: parts, runtime: rt) }
        HarnessLifecycle.shared.appLaunched()
    }

    /// The default hub (HubDefaults) when none is set, in the background: on the first launch and whenever the node is switched on
    /// (owner decision 2026-12-04). Never from a simulator with the production default or a test launch (`configuresOnEnable`).
    @MainActor func joinDefaultHubIfNeeded(parts: HarnessParts) {
        guard HubDefaults.configuresOnEnable() else { return }
        let node = parts.node
        Task {
            guard await node.status().hubURL == nil else { return }
            try? await node.configureHub(HubDefaults.url(), expectedHubAID: nil)
            await NodeModel.shared.refresh()
        }
    }

    @MainActor func disable(hub: CommandHub?) {
        settings.enabled = false
        NodeModel.shared.enabled = false
        NodeModel.shared.detach()
        hub?.setClient(UnpairedANetClient())
        // Nothing may wake the app for a node the owner turned off: pending refresh/processing requests, the poll loop, the notification floor.
        backgroundTasks.cancelAll()
        PushCenter.shared.featureOff()             // the relay forgets this phone; no ping for a node the owner turned off
        HarnessLifecycle.shared.harnessDisabled()
        Task { await Self.notifier.clearFloor() }
    }

    /// The UI reads the node through `NodeModel`.
    @MainActor func attachModel(parts: HarnessParts, runtime rt: HarnessRuntime) {
        NodeModel.shared.attach(node: parts.node, residency: rt.residencyUpdates,
                                check: { _ = await rt.wake(reason: .foreground, deadline: .after(20)) })
    }

    /// The hub exists now: replay what the mirror buffered while there was none, and observe approvals.
    @MainActor func attach(hub: CommandHub) {
        // Local-agent approvals must reach the kernel with the node switch off too: the shared kernel is always an observer target.
        var engines: [any HarnessEngine] = [kernelEngine]
        if let e = parts?.engine, (e as AnyObject) !== kernelEngine { engines.append(e) }
        hub.setApprovalObserver(EngineApprovalObserver(engines: engines))
        if settings.enabled, let parts, let rt = runtime() {
            attachModel(parts: parts, runtime: rt)
            joinDefaultHubIfNeeded(parts: parts)       // first launch: node on by default, join the default hub in the background
        }
        if let client = inboxClient {
            InboxWiring.attach(client: client, hub: hub)
            InboxWiring.followAppState()          // contract 1.3: the center starts from the app's state (`appLaunched` looks again)
        }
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

    static var notifier: LocalNotifier { LocalNotifier(texts: notifierTexts) }

    static var notifierTexts: LocalNotifier.Texts {
        LocalNotifier.Texts(waitingOne: { V4.node("bg.notify.one") }, waitingMany: { V4.node("bg.notify.many", $0) },
                            approval: { V4.node("bg.notify.approval") }, due: { V4.node("bg.notify.due") })
    }
}

/// Tells the kernel what the person decided. C3 may replace it with WP-B's `ApprovalBridge`; the kernel side is idempotent.
nonisolated struct EngineApprovalObserver: ApprovalDecisionObserver {
    let engines: [any HarnessEngine]
    func approvalDecided(id: String, allow: Bool, scope: ApprovalRecord.Scope) async {
        for e in engines { await e.deliverApproval(approvalID: id, allow: allow, scope: scope) }
    }
}
