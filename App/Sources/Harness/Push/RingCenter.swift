import ANetNotify
import ANetWire
import Foundation
import HiCore
import Observation
import OSLog
import UserNotifications

private nonisolated let ringLog = Logger(subsystem: "chat.anet.hi", category: "ring")

// Audible notifications from the paired ANet Inboxes (ANet Inbox 0.4.1, feature `ring`; design "Audible push", revision 2, 4.3.1 to
// 4.3.3). For each paired Inbox the phone makes a ring secret S, keeps it in its own keychain group, gives the extension only the two keys
// derived from it (seal and collapse), registers the hash of the ring token derived from it with the push relay, and declares S to the
// Inbox with `hello` once the relay took the hash. The Inbox then seals each result, failure and request it wants the owner to hear and
// hands it to the relay, which pushes it through Apple; the extension opens it on the phone (`RingRun`). Nothing here sees a ring's text.
//
// Order (4.3.2): the hashes are registered with the relay first, and `hello` carries the declaration only after the relay accepted them;
// to stop, `hello` without `ring` first, then the registration without the hash, then the keys go after the ring expiry and the skew.
// Rotation every 30 days: a new secret, both hashes registered, `hello` with the new one, and the old keys kept until the Inbox reports
// the new tag plus 4 h 5 min.

/// What iOS lets ANet Hi's notifications do, read with `notificationSettings()` when rings are wanted and on every foreground (4.3.1).
nonisolated struct RingDelivery: Equatable, Sendable {
    /// `.authorized` (provisional delivery is silent, so it does not count), and banners or alerts enabled.
    var authorized = false
    var alerts = false
    var notDetermined = false
    var sound = true
    /// False only when the owner turned Time Sensitive Notifications off for the app (not when the system does not offer the setting).
    var timeSensitive = true
    var lockScreen = true
    var notificationCenter = true
    /// The app is in the Scheduled Summary.
    var scheduled = false

    /// Rings are wanted only when a ring can be heard.
    var allowsRings: Bool { authorized && alerts }

    init(authorized: Bool = false, alerts: Bool = false, notDetermined: Bool = false, sound: Bool = true, timeSensitive: Bool = true,
         lockScreen: Bool = true, notificationCenter: Bool = true, scheduled: Bool = false) {
        self.authorized = authorized; self.alerts = alerts; self.notDetermined = notDetermined; self.sound = sound; self.timeSensitive = timeSensitive
        self.lockScreen = lockScreen; self.notificationCenter = notificationCenter; self.scheduled = scheduled
    }

    init(_ s: UNNotificationSettings) {
        self.init(authorized: s.authorizationStatus == .authorized, alerts: s.alertSetting == .enabled, notDetermined: s.authorizationStatus == .notDetermined,
                  sound: s.soundSetting != .disabled, timeSensitive: s.timeSensitiveSetting != .disabled, lockScreen: s.lockScreenSetting != .disabled,
                  notificationCenter: s.notificationCenterSetting != .disabled, scheduled: s.scheduledDeliverySetting == .enabled)
    }

    static func system() async -> RingDelivery { RingDelivery(await UNUserNotificationCenter.current().notificationSettings()) }
}

/// One paired Inbox's ring secret and its marks, in the app's own keychain group (never the extension's).
nonisolated struct RingSecret: Codable, Equatable, Sendable {
    /// S, 32 bytes, base64url without padding.
    var key: String
    /// The last sequence number declared (milliseconds of the declaration, strictly increasing).
    var seq: Int64 = 0
    var created: Date
    /// The previous secret during a rotation, until `prevUntil` (set when the Inbox reports the new tag).
    var prev: String?
    var prevUntil: Date?
    /// Rings are no longer wanted from this Inbox since `retiring`; `told`: a `hello` without `ring` reached it.
    var retiring: Date?
    var told: Date?
    /// The last rotation forced by the relay (`rings_taken`) or by unreadable rings, so that one cause rotates once.
    var forced: Date?
}

/// The ring secrets in the keychain group of the app alone (the first entry of `keychain-access-groups`, the process default), service
/// `chat.anet.hi.ring`, account `ring.<inbox key>`, this device only, readable after the first unlock. The extension's keys live in the
/// shared group under the same service with other account names (`RingKeyStore`), so the two never collide.
nonisolated final class RingSecretStore: @unchecked Sendable {
    static let prefix = "ring."
    let store: SharedKeyStore
    init(store: SharedKeyStore = SharedKeyStore(accessGroup: nil, service: RingKeyStore.service)) { self.store = store }

    func load(_ inbox: String) throws -> RingSecret? {
        guard let d = try store.get(Self.prefix + inbox) else { return nil }
        return try? JSONDecoder().decode(RingSecret.self, from: d)
    }
    func save(_ inbox: String, _ s: RingSecret) throws { try store.put(Self.prefix + inbox, try JSONEncoder().encode(s)) }
    func delete(_ inbox: String) throws { try store.delete(Self.prefix + inbox) }
    func inboxes() throws -> [String] { try store.names(prefix: Self.prefix).map { String($0.dropFirst(Self.prefix.count)) } }
}

/// What the Background drawer warns about (4.3.1).
nonisolated enum RingWarning: Equatable, Sendable, Hashable {
    case notifications, sound, timeSensitive, lockScreen, notificationCenter, scheduled
    /// Rings from this computer have not been armed for 10 minutes, or are turned off there.
    case notWorking(String), off(String)
    /// A ring could not be read in the last day.
    case unreadable

    var text: String {
        switch self {
        case .notifications: V4.node("bg.ring.warn.notifications")
        case .sound: V4.node("bg.ring.warn.sound")
        case .timeSensitive: V4.node("bg.ring.warn.timeSensitive")
        case .lockScreen: V4.node("bg.ring.warn.lockScreen")
        case .notificationCenter: V4.node("bg.ring.warn.center")
        case .scheduled: V4.node("bg.ring.warn.scheduled")
        case .notWorking(let name): V4.node("bg.ring.warn.inbox", name)
        case .off(let name): V4.node("bg.ring.warn.off", name)
        case .unreadable: V4.node("bg.ring.warn.unreadable")
        }
    }
}

@MainActor @Observable
final class RingCenter {
    static let shared = RingCenter()

    /// A new secret every 30 days (Q11).
    nonisolated static let rotateEvery: TimeInterval = 30 * 86400
    /// The ring expiry plus the freshness skew: rings sealed under keys that go may arrive this long.
    nonisolated static let overlap: TimeInterval = TimeInterval(InboxRing.ttlS + InboxRing.skewS)
    /// A hash stays registered at most this long after rings stopped being wanted, when no `hello` without `ring` reached the Inbox.
    nonisolated static let tellWithin: TimeInterval = 24 * 3600
    /// The drawer warns when a computer's rings have not been armed for this long.
    nonisolated static let warnAfter: TimeInterval = 600
    /// Unreadable rings that rotate the secrets (the ring token may be known to someone else).
    nonisolated static let failuresToRotate = 3

    let settings: HarnessSettings
    let defaults: UserDefaults
    @ObservationIgnored var secrets: RingSecretStore
    /// The keys the extension reads (shared group); nil: a build without the group.
    @ObservationIgnored var keys: RingKeyStore?
    @ObservationIgnored var ledger: RingLedger?
    @ObservationIgnored var namesFile: URL?
    @ObservationIgnored var peers: @MainActor () -> [InboxPeer] = { HarnessHost.shared.inboxClient?.peers ?? [] }
    /// Failure banners (`reopenFailures`): the item posted again as the app's own notice, and what the Vault knows of it.
    @ObservationIgnored var repostItem: @MainActor (_ kind: String, _ ref: String) async -> Bool = { kind, ref in
        await HarnessHost.shared.inboxClient?.repost(kind: kind, ref: ref, policy: false) ?? false
    }
    @ObservationIgnored var itemState: @MainActor (_ ref: String) async -> InboxRingItem = { ref in
        await HarnessHost.shared.inboxClient?.ringItem(ref: ref) ?? .unknown
    }
    @ObservationIgnored var pushWanted: @MainActor () -> Bool = { PushCenter.shared.isWanted }
    @ObservationIgnored var pushToken: @MainActor () -> String? = { PushCenter.shared.tokenHex }
    @ObservationIgnored var record: @MainActor () async -> PushRecord? = { await PushCenter.shared.registrationRecord() }
    /// Registers with the relay at once (`unknown_ring`); later (a hash to add or withdraw).
    @ObservationIgnored var registerNow: @MainActor () async -> Void = { await PushCenter.shared.reconcile(force: true, background: true) }
    @ObservationIgnored var registerLater: @MainActor () -> Void = { PushCenter.shared.reconcileLater(force: true) }
    @ObservationIgnored var readDelivery: @Sendable () async -> RingDelivery = { await RingDelivery.system() }
    @ObservationIgnored var requestPermission: @Sendable () async -> Void = {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }
    @ObservationIgnored var delivered: @MainActor () async -> [(id: String, userInfo: [AnyHashable: Any])] = {
        await UNUserNotificationCenter.current().deliveredNotifications().map { ($0.request.identifier, $0.request.content.userInfo) }
    }
    @ObservationIgnored var removeDelivered: @MainActor ([String]) -> Void = { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: $0) }
    @ObservationIgnored var random: @Sendable (Int) -> [UInt8] = { n in
        var b = [UInt8](repeating: 0, count: n)
        _ = SecRandomCopyBytes(kSecRandomDefault, n, &b)
        return b
    }
    @ObservationIgnored var now: @Sendable () -> Date = { Date() }

    /// What iOS allows, as last read (nil: not read yet in this process).
    private(set) var delivery: RingDelivery?
    /// Grows with every change the drawer shows.
    private(set) var revision = 0

    private enum Key { static let url = "ring.url", failuresSeen = "ring.failuresSeen" }

    init(settings: HarnessSettings = .shared, defaults: UserDefaults = .standard, secrets: RingSecretStore = RingSecretStore(),
         keys: RingKeyStore? = NotifyShared.accessGroup().map { RingKeyStore(accessGroup: $0) }, ledger: RingLedger? = RingLedger.shared(),
         namesFile: URL? = RingInboxes.url()) {
        self.settings = settings; self.defaults = defaults; self.secrets = secrets; self.keys = keys; self.ledger = ledger; self.namesFile = namesFile
    }

    /// The source HiCore asks (`InboxRingSource`).
    var source: RingSource { RingSource(center: self) }

    // MARK: Wanting

    /// The relay's ring URL for the hub in use (`https://<hub>/push/v1/ring`), as last seen by the registration.
    var ringURL: String? { defaults.string(forKey: Key.url) }

    /// Whether the Inbox implements rings (it lists `ring` in its features).
    nonisolated static func offers(_ p: InboxPeer) -> Bool { p.info?.features?.contains(InboxWire.featRing) == true }

    /// Everything but the relay: the push registration is wanted, the switch is on, iOS lets a ring be heard, there is an APNs token, a
    /// ring URL, and the Inbox offers rings.
    func eligible(_ p: InboxPeer) -> Bool {
        pushWanted() && settings.inboxAlerts && (delivery?.allowsRings ?? false) && pushToken() != nil && ringURL != nil && Self.offers(p)
    }

    nonisolated static func secret(_ key: String) -> [UInt8]? { InboxRing.parseKey(key) }
    nonisolated static func hash(_ key: String) -> String? {
        guard let s = secret(key), let k = try? InboxRing.derive(secret: s) else { return nil }
        return InboxRing.tokenHash(k.token)
    }

    /// The secret whose hash the relay holds (the newest), nil while it holds none of them.
    nonisolated static func active(_ r: RingSecret, registered: Set<String>) -> String? {
        if let h = hash(r.key), registered.contains(h) { return r.key }
        if let p = r.prev, let h = hash(p), registered.contains(h) { return p }
        return nil
    }

    private func peer(_ aid: String) -> InboxPeer? { peers().first { $0.aid == aid } }

    private func ensureDelivery() async { if delivery == nil { await refreshDelivery() } }

    /// Reads what iOS allows (on wanting rings and on every foreground).
    func refreshDelivery() async {
        let d = await readDelivery()
        if d != delivery { delivery = d; revision &+= 1 }
    }

    /// The secret to declare to `aid` now, and the URL, when rings are wanted from it and the relay took that secret's hash.
    private func wanted(_ aid: String) async -> (key: String, url: String, record: RingSecret, inbox: String)? {
        await ensureDelivery()
        guard let p = peer(aid), eligible(p), let url = ringURL, let r = try? secrets.load(p.key), let rec = await record(), rec.ringFeature == true,
              let k = Self.active(r, registered: Set(rec.rings ?? [])) else { return nil }
        return (k, url, r, p.key)
    }

    func wantedTag(inbox aid: String) async -> String? {
        guard let w = await wanted(aid), let s = Self.secret(w.key) else { return nil }
        return InboxRing.tag(secret: s, url: w.url)
    }

    func declare(inbox aid: String) async -> InboxRingDecl? {
        guard let w = await wanted(aid) else { return nil }
        var r = w.record
        r.seq = max(Int64((now().timeIntervalSince1970 * 1000).rounded(.down)), r.seq + 1)
        do { try secrets.save(w.inbox, r) } catch { return nil }
        return InboxRingDecl(key: w.key, url: w.url, seq: r.seq)
    }

    /// The relay did not know the ring token: register again (the next declaration follows in the same sync).
    func reregister(inbox aid: String) async {
        ringLog.info("ring unknown at the relay inbox=\(InboxIDs.key(aid), privacy: .public)")
        await registerNow()
    }

    /// A report of `aid` (`report` nil: the Inbox holds no declaration of this phone, as after a `hello` without `ring`).
    func reported(inbox aid: String, report: InboxRingReport?, armed: Bool) async {
        defer { revision &+= 1 }
        guard let p = peer(aid), var r = try? secrets.load(p.key) else { return }
        var changed = false, register = false
        if armed, r.prev != nil, r.prevUntil == nil, let s = Self.secret(r.key), let url = ringURL, report?.tag == InboxRing.tag(secret: s, url: url) {
            r.prevUntil = now().addingTimeInterval(Self.overlap)          // the rotation is complete; the old keys go after the overlap
            changed = true
        }
        if report == nil, r.retiring != nil, r.told == nil {
            r.told = now()                                                  // the Inbox was told: the hash may go now
            changed = true; register = true
        }
        if changed { try? secrets.save(p.key, r) }
        if register { registerLater() }
    }

    func rang(inbox aid: String, message: String) async -> Bool { ledger?.rang(inbox: InboxIDs.key(aid), id: message) ?? false }

    // MARK: Registration (PushCenter.reconcile)

    /// Brings the secrets, the extension's keys and `ring-inboxes.json` up to date and answers the ring hashes the registration should
    /// carry (sorted, at most 8); nil when the keychain cannot be read now (the registration then keeps what the relay holds).
    /// `endpoint`: the relay the registration goes to (nil: keep the URL last seen).
    func prepare(endpoint: PushEndpoint?) async -> [String]? {
        if let endpoint {
            let url = endpoint.url("ring").absoluteString
            if defaults.string(forKey: Key.url) != url { defaults.set(url, forKey: Key.url) }
        }
        await refreshDelivery()
        let now = now()
        let paired = peers()
        var hashes: Set<String> = []
        do {
            let keep = Set(paired.map(\.key))
            // A removed Inbox: its keys go at once. With the harness off the client is not built and the paired Inboxes are not known:
            // their secrets retire as when rings are no longer wanted.
            for k in try secrets.inboxes() where !keep.contains(k) {
                if settings.enabled { try forget(k) } else if let rec = try secrets.load(k) { _ = try retire(k, rec, now: now) }
            }
            for p in paired {
                let rec = try secrets.load(p.key)
                if eligible(p) {
                    var r = try rec ?? create(p.key)
                    r.retiring = nil; r.told = nil
                    if let until = r.prevUntil, now >= until {
                        try keys?.dropPrevious(inbox: p.key); r.prev = nil; r.prevUntil = nil
                    }
                    if r.prev == nil, now.timeIntervalSince(r.created) >= Self.rotateEvery { r = try rotate(p.key, r, compromised: false) }
                    try ensureKeys(p.key, r)
                    if r != rec { try secrets.save(p.key, r) }
                    Self.hashes(r).forEach { hashes.insert($0) }
                } else if let r = rec {
                    try retire(p.key, r, now: now)?.forEach { hashes.insert($0) }
                }
            }
            try rotateAfterFailures(paired)
        } catch {
            ringLog.error("ring keys unavailable \(String(describing: error), privacy: .public)")
            return nil
        }
        writeNames(paired)
        ledger?.prune(now: now)
        revision &+= 1
        return Array(hashes.sorted().prefix(PushRegistrar.maxRings))
    }

    nonisolated static func hashes(_ r: RingSecret) -> [String] { [hash(r.key), r.prev.flatMap(hash)].compactMap { $0 } }

    /// Rings are no longer wanted from `inbox` (`rec`: its secret). The hashes stay registered until a `hello` without `ring` reached the
    /// Inbox (or a day passed), and the keys go the ring expiry and the skew after that. Returns the hashes to keep registered (none once
    /// the Inbox was told); nil when the keys went.
    @discardableResult
    private func retire(_ inbox: String, _ rec: RingSecret, now: Date) throws -> [String]? {
        var r = rec
        if r.retiring == nil { r.retiring = now }
        let told = r.told ?? r.retiring.flatMap { now.timeIntervalSince($0) >= Self.tellWithin ? $0.addingTimeInterval(Self.tellWithin) : nil }
        if let t = told, now.timeIntervalSince(t) >= Self.overlap { try forget(inbox); return nil }
        if r != rec { try secrets.save(inbox, r) }
        return told == nil ? Self.hashes(r) : []                          // until the Inbox was told, rings may still come
    }

    /// Whether any ring secret is kept (false also while the keychain cannot be read).
    var holdsSecrets: Bool { ((try? secrets.inboxes()) ?? []).isEmpty == false }

    /// The relay keeps a hash for another AID (`rings_taken`): that Inbox gets a new secret, once per registration.
    func taken(_ taken: [String]) {
        guard !taken.isEmpty else { return }
        let t = Set(taken)
        var any = false
        for p in peers() {
            guard var r = try? secrets.load(p.key) else { continue }
            if let pv = r.prev, let h = Self.hash(pv), t.contains(h) { try? keys?.dropPrevious(inbox: p.key); r.prev = nil; r.prevUntil = nil; any = true }
            if let h = Self.hash(r.key), t.contains(h), (r.forced.map { now().timeIntervalSince($0) >= 3600 } ?? true) {
                if let n = try? rotate(p.key, r, compromised: true) { r = n; r.forced = now(); any = true }
            }
            try? secrets.save(p.key, r)
        }
        if any {
            ringLog.info("ring hashes held elsewhere: rotated n=\(t.count, privacy: .public)")
            registerLater()
        }
    }

    private func create(_ inbox: String) throws -> RingSecret {
        let s = random(InboxRing.secretBytes)
        guard s.count == InboxRing.secretBytes else { throw SharedKeyError.status(-1) }
        try keys?.put(inbox: inbox, secret: s)
        let r = RingSecret(key: InboxRing.key(s), created: now())
        try secrets.save(inbox, r)
        ringLog.info("ring secret created inbox=\(inbox, privacy: .public)")
        return r
    }

    /// A new secret. `compromised`: the current one is not kept as the previous one (another AID holds its hash).
    private func rotate(_ inbox: String, _ r0: RingSecret, compromised: Bool) throws -> RingSecret {
        var r = r0
        let s = random(InboxRing.secretBytes)
        guard s.count == InboxRing.secretBytes else { throw SharedKeyError.status(-1) }
        if !compromised {
            try keys?.keepPrevious(inbox: inbox)
            r.prev = r.key; r.prevUntil = nil
        }
        try keys?.put(inbox: inbox, secret: s)
        r.key = InboxRing.key(s)
        r.created = now()
        try secrets.save(inbox, r)
        ringLog.info("ring secret rotated inbox=\(inbox, privacy: .public) compromised=\(compromised, privacy: .public)")
        return r
    }

    /// The extension's current pair matches the secret (it may have been written while the keychain was locked, or lost).
    private func ensureKeys(_ inbox: String, _ r: RingSecret) throws {
        guard let keys, let s = Self.secret(r.key) else { return }
        let k = try InboxRing.derive(secret: s)
        let cur = try keys.sets(inbox: inbox).first { !$0.previous }
        if cur?.seal != k.seal || cur?.collapse != k.collapse { try keys.put(inbox: inbox, seal: k.seal, collapse: k.collapse) }
    }

    private func forget(_ inbox: String) throws {
        try keys?.remove(inbox: inbox)
        try secrets.delete(inbox)
        ringLog.info("ring secret removed inbox=\(inbox, privacy: .public)")
    }

    /// Rings the extension could not read (`bad_ring`, `bad_size`): after a few, every secret is renewed, since someone else may hold a
    /// ring token. Once per count.
    private func rotateAfterFailures(_ paired: [InboxPeer]) throws {
        guard let ledger else { return }
        let count = ledger.failures().count
        let seen = defaults.integer(forKey: Key.failuresSeen)
        if count < seen { defaults.set(count, forKey: Key.failuresSeen); return }
        guard count - seen >= Self.failuresToRotate else { return }
        defaults.set(count, forKey: Key.failuresSeen)
        for p in paired {
            guard var r = try secrets.load(p.key), r.retiring == nil, r.prev == nil else { continue }
            r = try rotate(p.key, r, compromised: false)
            r.forced = now()
            try secrets.save(p.key, r)
        }
    }

    /// `ring-inboxes.json`: the name the phone records for each paired Inbox, for the extension's `{computer}`.
    private func writeNames(_ paired: [InboxPeer]) {
        guard let namesFile else { return }
        let names = Dictionary(paired.map { ($0.key, $0.name) }, uniquingKeysWith: { a, _ in a })
        if RingInboxes.read(from: namesFile) != names { try? RingInboxes.write(names, to: namesFile) }
    }

    // MARK: Permission and warnings

    /// The first Inbox was paired, or the switch was turned on: ask iOS once (never again after an answer), then register again.
    func askPermissionIfNeeded() async {
        guard settings.inboxAlerts else { return }
        await refreshDelivery()
        if delivery?.notDetermined == true {
            await requestPermission()
            await refreshDelivery()
        }
        registerLater()
    }

    /// What the drawer warns about now.
    func warnings() -> [RingWarning] {
        let at = ledger?.failures().at ?? 0
        return Self.warnings(delivery: delivery, inboxAlerts: settings.inboxAlerts, peers: peers(), now: now(),
                             failureAt: at > 0 ? Date(timeIntervalSince1970: at) : nil)
    }

    nonisolated static func warnings(delivery: RingDelivery?, inboxAlerts: Bool, peers: [InboxPeer], now: Date, failureAt: Date?) -> [RingWarning] {
        let offering = peers.filter(offers)
        guard inboxAlerts, !offering.isEmpty, let d = delivery else { return [] }
        guard d.allowsRings else { return [.notifications] }
        var out: [RingWarning] = []
        if !d.sound { out.append(.sound) }
        if !d.timeSensitive { out.append(.timeSensitive) }
        if !d.lockScreen { out.append(.lockScreen) }
        if !d.notificationCenter { out.append(.notificationCenter) }
        if d.scheduled { out.append(.scheduled) }
        for p in offering {
            if p.ring?.report?.state == InboxRingReport.off { out.append(.off(p.name)); continue }
            if let since = p.ring?.notArmedSince, now.timeIntervalSince(since) >= warnAfter { out.append(.notWorking(p.name)) }
        }
        if let f = failureAt, now.timeIntervalSince(f) < 86400 { out.append(.unreadable) }
        return out
    }

    // MARK: After a wake

    /// After a wake whose Inbox sync answered (`synced`: the keys of the Inboxes whose sync fetched everything waiting, design 4.3.6):
    /// failure banners (the keychain was locked, or there were no keys yet) are opened with the keys now readable. A banner goes only when
    /// something stands in for it or its item is settled (4.3.8): the item was posted again as the app's own notice (not in front), the
    /// ring was a close, the request has a close record in the ledger, or the Vault holds the request as answered, closed, cancelled or
    /// expired, or holds the task of a result or attention ring. It stays when it still cannot be opened, when its Inbox's sync did not
    /// answer, and for a request the Vault does not hold yet or holds as open while the app is in front.
    func reopenFailures(foreground: Bool, synced: Set<String>) async {
        guard let keys, !synced.isEmpty else { return }
        let failed = await delivered().filter { $0.userInfo[RingInfo.failKey] != nil && $0.userInfo[RingInfo.sealedKey] != nil }
        guard !failed.isEmpty else { return }
        var gone: [String] = []
        for n in failed {
            guard let r = RingRun.reopen(userInfo: n.userInfo, keys: keys, ledger: ledger) else { continue }
            guard peers().contains(where: { $0.key == r.inbox }) else { gone.append(n.id); continue }    // its Inbox was removed
            guard synced.contains(r.inbox) else { continue }
            if await settles(r, foreground: foreground) { gone.append(n.id) }
        }
        if !gone.isEmpty { removeDelivered(gone) }
    }

    /// Whether the failure banner of `r` may go now (`reopenFailures`).
    private func settles(_ r: RingRun.Reopened, foreground: Bool) async -> Bool {
        if r.kind == InboxRing.kindClose { return true }
        guard !r.ref.isEmpty else { return false }
        if !foreground, await repostItem(r.kind, r.ref) { return true }
        if r.kind == InboxRing.kindAsk, ledger?.closed(inbox: r.inbox, ref: r.subject) != nil { return true }
        return await itemState(r.ref) == .settled
    }
}

/// `InboxRingSource` for HiCore: every call goes to the center on the main actor (nil: the shared one, so the source can be made off the
/// main actor, where the runtime is built).
nonisolated struct RingSource: InboxRingSource {
    let center: RingCenter?
    init(center: RingCenter? = nil) { self.center = center }
    @MainActor private func c() -> RingCenter { center ?? RingCenter.shared }
    func wantedTag(inbox: String) async -> String? { await c().wantedTag(inbox: inbox) }
    func declare(inbox: String) async -> InboxRingDecl? { await c().declare(inbox: inbox) }
    func reregister(inbox: String) async { await c().reregister(inbox: inbox) }
    func reported(inbox: String, report: InboxRingReport?, armed: Bool) async { await c().reported(inbox: inbox, report: report, armed: armed) }
    func rang(inbox: String, message: String) async -> Bool { await c().rang(inbox: inbox, message: message) }
}
