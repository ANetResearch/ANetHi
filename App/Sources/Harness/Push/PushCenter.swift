import ANetNotify
import Foundation
import HiCore
import OSLog
import UIKit
import UserNotifications

private nonisolated let pushLog = Logger(subsystem: "chat.anet.hi", category: "push")

/// Everything the app does about push, in one place (design 18 section 7.3 items 2, 3, 5): asks iOS for a device token, keeps the push relay
/// told about it, withdraws it, and carries Live Activity tokens. The registrar, the wake handler and the mirror hold the logic; this class
/// only decides WHEN, from the owner's switches and the node's state, and never throws at the UI: a phone with no relay works as before.
///
/// Wanted = the node switch is on AND "Wake this phone when messages arrive" is on. Topics = `wake` (silent, content-free), plus `alert`
/// when "Remind me about waiting messages" is on: the relay then sends one visible push that the extension turns into words and that also
/// carries `content-available`, so turning reminders on never costs the phone the wakes that keep its tasks going (design 18 section 10.2).
/// While an ANet Inbox is paired the topic is `wake` alone (owner decision 2026-12-12): the relay would otherwise show a generic banner
/// for every Inbox wake beside the app's own Inbox notice, which the app posts after the wake's sync (`bg.remind`, not in front). The
/// registration follows the first Inbox paired and the last one removed (`inboxPairingChanged`).
///
/// ANet Inbox 0.4.1 (rings, design "Audible push" 4.3.3): the registration also carries the ring hashes `RingCenter` answers (`rings`),
/// the topics stay `wake`. A relay that refuses `rings` (0.2, `bad_body`) is registered again without them, and they are not offered to it
/// again before the refusal is a day old; a hash the relay keeps for another AID (`rings_taken`) makes that Inbox's secret new.
@MainActor
final class PushCenter {
    static let shared: PushCenter = { let p = PushCenter(); p.ringCenter = RingCenter.shared; return p }()

    private let settings: HarnessSettings
    private let defaults: UserDefaults
    private var registrar: PushRegistrar?
    private var running: Task<Void, Never>?
    private var again = false
    private var lastReady = false
    private var asked = false
    /// Latest result of `reconcile`, for the Background drawer and tests.
    private(set) var lastOutcome: PushOutcome?
    private(set) var lastMirror: NotifyMirror.Outcome?
    var http: any PushHTTP = URLSessionPushHTTP()
    var mirror: NotifyMirror?
    /// Replaced by tests: how the OS is asked for a token, and who the node is.
    var requestToken: @MainActor () -> Void = { UIApplication.shared.registerForRemoteNotifications() }
    var dropToken: @MainActor () -> Void = { UIApplication.shared.unregisterForRemoteNotifications() }
    /// Whether iOS lets this app show notifications. Without it a reminder can never appear, so the extension's key copy is not kept.
    var notificationsAllowed: @Sendable () async -> Bool = {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: true
        default: false
        }
    }
    /// Whether an ANet Inbox is paired. Replaced by tests.
    var inboxPaired: @MainActor () -> Bool = { InboxWiring.center?.isPaired ?? HarnessHost.shared.inboxPaired }
    var nodeAccess: @MainActor () -> (access: (any PushNodeAccess)?, node: (any ANetNodeControl)?) = {
        let p = HarnessHost.shared.parts; return (p?.push, p?.node)
    }
    /// Rings (ANet Inbox 0.4.1); nil: the registration carries none (tests, and before the shared center is made).
    var ringCenter: RingCenter?
    /// The registration refresh lets refused ring tags be declared again (`InboxANetClient.ringRefresh`). Replaced by tests.
    var ringRefresh: @MainActor () async -> Void = { await HarnessHost.shared.inboxClient?.ringRefresh() }

    init(settings: HarnessSettings = .shared, defaults: UserDefaults = .standard) { self.settings = settings; self.defaults = defaults }

    // MARK: state

    private enum Key { static let token = "push.token", laStart = "push.laStart", ringsRefusedAt = "push.ringsRefusedAt" }

    var tokenHex: String? {
        #if DEBUG
        if let t = HarnessSettings.launchArgument("-HiPushToken"), t.range(of: "^[0-9a-f]{64,200}$", options: .regularExpression) != nil { return t }
        #endif
        return defaults.string(forKey: Key.token)
    }

    var laStartHex: String? { defaults.string(forKey: Key.laStart) }

    var isWanted: Bool { settings.enabled && settings.pushWake }
    var topics: [String] { Self.topics(remind: settings.remind, inboxPaired: inboxPaired()) }

    /// `wake` always; `alert` for reminders only while no ANet Inbox is paired.
    static func topics(remind: Bool, inboxPaired: Bool) -> [String] { remind && !inboxPaired ? ["wake", "alert"] : ["wake"] }
    /// Live Activities ask for update tokens only when someone is going to use them.
    var wantsLiveActivityTokens: Bool { isWanted }

    // MARK: OS callbacks (AppDelegate)

    /// Launch: ask for the token again (it can change), but only for a person who asked for pushes. Never prompts.
    func appLaunched() {
        guard isWanted else { retireRings(); return }
        requestToken()
        reconcileLater()
    }

    func tokenArrived(_ data: Data) {
        let hex = PushHex.encode(data)
        let changed = defaults.string(forKey: Key.token) != hex
        defaults.set(hex, forKey: Key.token)
        pushLog.info("push token received tag=\(PushLog.tag(hex), privacy: .public) changed=\(changed, privacy: .public)")
        reconcileLater(force: changed)
    }

    func registrationFailed(_ error: Error) {
        // The code only: the localized text of this error can carry the bundle id and the environment, nothing secret, but also nothing useful.
        pushLog.error("push registration failed code=\((error as NSError).code, privacy: .public)")
    }

    // MARK: switches

    /// "Wake this phone when messages arrive" or "Remind me..." changed.
    func settingsChanged() {
        if isWanted { requestToken(); reconcileLater(force: true) }
        else { featureOff() }
    }

    /// The feature is off, the hub is forgotten or the node is switched off: withdraw from the relay, drop the mirror, tell iOS.
    func featureOff() {
        (mirror ?? NotifyMirror.live()).wipe()
        retireRings()
        let (access, _) = nodeAccess()
        guard let access else { return }
        let reg = registrarFor(access)
        Task {
            let o = await reg.unregister()
            await MainActor.run { self.lastOutcome = o; if !self.isWanted { self.dropToken() } }
        }
    }

    /// Before the hub is forgotten or the identity is reset: await the withdrawal while the key still exists.
    func withdrawNow() async {
        let (access, _) = nodeAccess()
        (mirror ?? NotifyMirror.live()).wipe()
        guard let access else { return }
        lastOutcome = await registrarFor(access).unregister(attempts: 2)
    }

    // MARK: node events

    /// `NodeModel` saw a new status: the first `.ready` is the moment a registration can succeed (before it the relay does not know us).
    func nodeStatusChanged(ready: Bool) {
        defer { lastReady = ready }
        if ready, !lastReady, isWanted { reconcileLater() }
    }

    /// After every wake (foreground tick excluded): keep the mirror and the registration current without extra work when nothing changed.
    func wakeFinished(background: Bool) {
        guard isWanted else { retireRings(); return }
        reconcileLater(background: background)
    }

    /// The first ANet Inbox was paired or adopted, or the last one removed: the topics change, so the registration follows.
    func inboxPairingChanged() {
        guard isWanted else { return }
        reconcileLater()
    }

    /// The first ANet Inbox was paired: notifications are asked for now (4.3.1), once; the registration follows the answer.
    func firstInboxPaired() {
        guard let rc = ringCenter else { return }
        Task { await rc.askPermissionIfNeeded() }
    }

    /// What the relay holds for this phone as far as the phone knows (`RingCenter`: which ring hashes it took).
    func registrationRecord() async -> PushRecord? { DefaultsPushState(defaults: defaults).record() }

    /// The relay refused `rings` less than a day ago (`PushRecord.ringsRefused`, kept as `push.ringsRefusedAt`): the registration goes
    /// without them until the daily refresh.
    static func ringsHeld(since: Date?, now: Date) -> Bool {
        guard let since else { return false }
        return now.timeIntervalSince(since) < PushRegistrar.refreshEvery
    }

    /// Push wake or the harness is off (design 18 section 10.5): the ring secrets retire. The relay registration is already withdrawn;
    /// the Inbox is told at its next sync (`hello` without `ring`), and the keys go the ring expiry and the skew after that, or after a
    /// day and that time when the Inbox is never reached. Called again at launch, on every foreground and after every wake while push is
    /// not wanted, so the keys do go in time. Nothing to do once no secret is kept.
    func retireRings() {
        guard let rc = ringCenter, rc.holdsSecrets else { return }
        retiring = Task { _ = await rc.prepare(endpoint: nil) }
    }
    /// The retirement pass in flight (tests).
    private(set) var retiring: Task<Void, Never>?

    /// Waits for the pass in flight (tests).
    func settled() async { while let t = running { await t.value } }

    func becameActive() {
        guard isWanted else { retireRings(); return }
        requestToken()
        reconcileLater()
    }

    // MARK: Live Activities

    func liveActivityToken(runID: String, token: Data, ttl: Int) {
        guard isWanted else { return }
        let hex = PushHex.encode(token)
        Task {
            guard let (reg, ctx) = await self.registrarAndContext() else { return }
            _ = await reg.liveActivity(runID: runID, tokenHex: hex, ttl: ttl, endpoint: ctx.endpoint, aid: ctx.aid)
        }
    }

    func liveActivityEnded(runID: String) {
        guard isWanted else { return }
        Task {
            guard let (reg, ctx) = await self.registrarAndContext() else { return }
            _ = await reg.liveActivity(runID: runID, tokenHex: nil, ttl: 0, endpoint: ctx.endpoint, aid: ctx.aid)
        }
    }

    func pushToStartToken(_ token: Data) {
        let hex = PushHex.encode(token)
        guard defaults.string(forKey: Key.laStart) != hex else { return }
        defaults.set(hex, forKey: Key.laStart)
        if isWanted { reconcileLater() }
    }

    // MARK: reconcile

    struct Context { var aid: String; var endpoint: PushEndpoint; var keyStateSeq: UInt64; var peers: [String: String]; var hubURL: URL; var hubAID: String }

    private func registrarFor(_ access: any PushNodeAccess) -> PushRegistrar {
        if let registrar { return registrar }
        let r = PushRegistrar(node: access, http: http, store: DefaultsPushState(defaults: defaults), log: { line in
            pushLog.info("\(line, privacy: .public)")
            #if DEBUG
            print("PUSH " + line)
            #endif
        })
        registrar = r
        return r
    }

    /// nil while the node is not joined (state != ready), has no hub, or push is off in this build.
    private func context() async -> Context? {
        let (access, node) = nodeAccess()
        guard let access, let node else { return nil }
        let st = await node.status()
        guard case .ready = st.state, let aid = st.aid, let hub = st.hubURL, let hubAID = st.hubAID,
              let ep = PushEndpoint.resolve(hubURL: hub), let tip = await access.identityTip(), tip.aid == aid else { return nil }
        let peers = await node.peers().filter { $0.pairing != .refused && ($0.role == .owner || $0.role == .trust) }
        return Context(aid: aid, endpoint: ep, keyStateSeq: tip.keyStateSeq, peers: Dictionary(peers.map { ($0.aid, $0.name) }, uniquingKeysWith: { a, _ in a }),
                       hubURL: hub, hubAID: hubAID)
    }

    private func registrarAndContext() async -> (PushRegistrar, Context)? {
        let (access, _) = nodeAccess()
        guard let access, let ctx = await context() else { return nil }
        return (registrarFor(access), ctx)
    }

    func reconcileLater(force: Bool = false, background: Bool = false) {
        guard running == nil else { again = true; forceNext = forceNext || force; return }
        running = Task { [weak self] in
            var f = force
            while let self {
                await self.reconcile(force: f, background: background)
                if !self.again { break }
                self.again = false; f = self.forceNext; self.forceNext = false
            }
            self?.running = nil
        }
    }
    private var forceNext = false

    /// One pass. Safe to call at any time and from tests (`await`).
    func reconcile(force: Bool = false, background: Bool = false) async {
        let (access, _) = nodeAccess()
        guard let access else { return }
        let reg = registrarFor(access)
        guard isWanted else {
            lastOutcome = await reg.apply(nil)
            _ = await ringCenter?.prepare(endpoint: nil)          // rings are no longer wanted: their keys go in time
            return
        }
        guard let token = tokenHex else { requestTokenOnce(); lastOutcome = .deferred("no_token"); return }
        guard let ctx = await context() else { lastOutcome = .deferred("not_ready"); return }
        let topics = self.topics
        var desired = PushDesired(tokenHex: token, env: PushEnvironment.current, topics: topics, laStartHex: laStartHex, endpoint: ctx.endpoint, aid: ctx.aid)
        if let rc = ringCenter {
            // Hashes first, `hello` with the declaration only once the relay took them (`RingCenter.wantedTag`). A keychain that cannot be
            // read now keeps what the relay holds.
            let held = await reg.record()
            let prepared = await rc.prepare(endpoint: ctx.endpoint)
            let refusedAt = defaults.object(forKey: Key.ringsRefusedAt) as? Date
            desired.rings = Self.ringsHeld(since: refusedAt, now: Date()) ? [] : (prepared ?? held?.rings ?? [])
        }
        lastOutcome = await reg.apply(desired, force: force, attempts: background ? PushRegistrar.backgroundAttempts : PushRegistrar.backoff.count + 1)
        if lastOutcome == .registered, let rc = ringCenter {
            let rec = await reg.record()
            if let rec, rec.ringsRefused == true { defaults.set(rec.at, forKey: Key.ringsRefusedAt) }
            else if !desired.rings.isEmpty { defaults.removeObject(forKey: Key.ringsRefusedAt) }
            if let reply = await reg.lastReply { rc.taken(reply.ringsTaken) }
            if rec?.rings?.isEmpty == false { await ringRefresh() }
        }
        // The extension gets the node's keys only while a worded reminder can actually be shown: the `alert` topic (reminders on and no
        // ANet Inbox paired) AND notifications allowed in iOS Settings. Losing either removes the copy at the next pass.
        if topics.contains("alert"), await notificationsAllowed() {
            let m = mirror ?? NotifyMirror.live()
            lastMirror = m.sync(NotifySnapshot(aid: ctx.aid, hubURL: ctx.hubURL.absoluteString, hubAID: ctx.hubAID, keyStateSeq: ctx.keyStateSeq, peers: ctx.peers))
        } else {
            (mirror ?? NotifyMirror.live()).wipe(); lastMirror = nil
        }
    }

    private func requestTokenOnce() { guard !asked else { return }; asked = true; requestToken() }
}
