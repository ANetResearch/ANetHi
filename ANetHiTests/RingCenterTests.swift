import ANetNotify
import ANetWire
import Foundation
import HiCore
import Testing
import UserNotifications
@testable import ANetHi

// Rings of ANet Inbox 0.4.1 in the app (design "Audible push", revision 2, 4.3.1 to 4.3.9 and 7.3): the secrets and their keys, the
// order of registration and declaration, rotation, the warnings, the responses from a ring's banner, withdrawal and the poll cadence.

nonisolated let ringInboxAID = "bafyreih4w3kq2mqn7xg5rj6tqzv3yb2lq4c7a5xk3ufdm6s2ov5hpe4ziy"
private nonisolated let ringInbox = ringInboxAID
private nonisolated let ringKey = InboxIDs.key(ringInbox)

nonisolated final class RingCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var _now = 0, _later = 0, _refresh = 0
    var now: Int { lock.withLock { _now } }
    var later: Int { lock.withLock { _later } }
    var refresh: Int { lock.withLock { _refresh } }
    func addNow() { lock.withLock { _now += 1 } }
    func addLater() { lock.withLock { _later += 1 } }
    func addRefresh() { lock.withLock { _refresh += 1 } }
}

nonisolated final class DeliveryBox: @unchecked Sendable {
    private let lock = NSLock()
    private var d = RingDelivery(authorized: true, alerts: true)
    var value: RingDelivery { get { lock.withLock { d } } set { lock.withLock { d = newValue } } }
}

/// A phone with one paired Inbox that offers rings, a relay registration the test controls, and fake keychains for the app's own group
/// and the group shared with the extension.
@MainActor
final class RingAppRig {
    let defaults: UserDefaults
    let settings: HarnessSettings
    let appKeychain = MemKeychain()
    let sharedKeychain = MemKeychain()
    let keys: RingKeyStore
    let ledger: RingLedger
    let names: URL
    let center: RingCenter
    let clock = ClockBox()
    let calls = RingCalls()
    let delivery = DeliveryBox()
    var peers: [InboxPeer]
    var record: PushRecord?
    var token: String? = tokenA

    init(settings: HarnessSettings? = nil, defaults: UserDefaults? = nil, features: [String] = ["ring"]) {
        let d = defaults ?? UserDefaults(suiteName: "ring.test.\(UUID().uuidString)")!
        let s = settings ?? HarnessSettings(defaults: d)
        if settings == nil { s.enabled = true; s.pushWake = true }
        self.defaults = d; self.settings = s
        keys = RingKeyStore(store: SharedKeyStore(accessGroup: "TEAM.chat.anet.hi.shared", service: RingKeyStore.service, shim: sharedKeychain.shim))
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ring-app-\(UUID().uuidString)", isDirectory: true)
        ledger = RingLedger(dir: tmp.appendingPathComponent("ring-ledger", isDirectory: true))
        names = tmp.appendingPathComponent(RingInboxes.file)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        peers = [InboxPeer(aid: ringInbox, name: "Office Mac", info: InboxInfo(aid: ringInbox, name: "Office Mac", features: features), pairedAt: Date())]
        center = RingCenter(settings: s, defaults: d, secrets: RingSecretStore(store: SharedKeyStore(accessGroup: nil, service: RingKeyStore.service, shim: appKeychain.shim)),
                            keys: keys, ledger: ledger, namesFile: names)
        let clock = self.clock, calls = self.calls, delivery = self.delivery
        center.peers = { [unowned self] in self.peers }
        center.pushWanted = { s.enabled && s.pushWake }
        center.pushToken = { [unowned self] in self.token }
        center.record = { [unowned self] in self.record }
        center.registerNow = { calls.addNow() }
        center.registerLater = { calls.addLater() }
        center.readDelivery = { delivery.value }
        center.requestPermission = {}
        center.now = { clock.now }
    }

    /// The relay took `hashes` (anet-push 0.3.0).
    func relayTook(_ hashes: [String]) {
        record = PushRecord(fingerprint: "f", at: clock.now, origin: "https://hub.agentnetwork.org.cn", aid: "aid", tokenHex: tokenA,
                            rings: hashes, ringFeature: true)
    }

    func secret() throws -> RingSecret { try #require(try center.secrets.load(ringKey)) }
    var url: String { center.ringURL ?? "" }
    func tag(_ key: String) -> String { InboxRing.tag(secret: InboxRing.parseKey(key) ?? [], url: url) }
}

@Suite @MainActor struct RingCenterTests {
    @Test func aWantedInboxGetsASecretItsKeysAndIsDeclaredOnlyAfterTheRelayTookTheHash() async throws {
        let r = RingAppRig()
        let hashes = try #require(await r.center.prepare(endpoint: rigEndpoint))
        let s = try r.secret()
        #expect(hashes == [RingCenter.hash(s.key)].compactMap { $0 })
        #expect(r.url == "https://hub.agentnetwork.org.cn/push/v1/ring")
        // The extension holds the seal and collapse keys derived from S, never S; S is only in the app's own group.
        let k = try InboxRing.derive(secret: try #require(InboxRing.parseKey(s.key)))
        let sets = try r.keys.sets(inbox: ringKey)
        #expect(sets.count == 1 && sets[0].seal == k.seal && sets[0].collapse == k.collapse && !sets[0].previous)
        #expect(r.appKeychain.items.keys.sorted() == ["ring." + ringKey])
        #expect(r.sharedKeychain.items.keys.sorted() == ["col." + ringKey, "seal." + ringKey])
        #expect(!r.sharedKeychain.items.values.contains(Data(k.token)) && !r.sharedKeychain.items.values.contains(Data(InboxRing.parseKey(s.key)!)))
        #expect(RingInboxes.read(from: r.names) == [ringKey: "Office Mac"])
        // Not declared before the relay took the hash.
        #expect(await r.center.wantedTag(inbox: ringInbox) == nil)
        #expect(await r.center.declare(inbox: ringInbox) == nil)
        r.relayTook(hashes)
        let tag = try #require(await r.center.wantedTag(inbox: ringInbox))
        #expect(tag == r.tag(s.key) && tag.count == 8)
        let d1 = try #require(await r.center.declare(inbox: ringInbox))
        let d2 = try #require(await r.center.declare(inbox: ringInbox))
        #expect(d1.key == s.key && d1.url == r.url && d1.tag == tag && d2.seq > d1.seq)        // HiCore's tag is the same as ANetWire's
        #expect(try r.secret().seq == d2.seq)
        // The same secret at the next pass.
        #expect(await r.center.prepare(endpoint: rigEndpoint) == hashes)
    }

    @Test func ringsAreWantedOnlyWhenEverythingHolds() async throws {
        let r = RingAppRig()
        let hashes = try #require(await r.center.prepare(endpoint: rigEndpoint))
        r.relayTook(hashes)
        #expect(await r.center.wantedTag(inbox: ringInbox) != nil)
        r.settings.inboxAlerts = false
        #expect(await r.center.wantedTag(inbox: ringInbox) == nil)
        r.settings.inboxAlerts = true
        r.delivery.value = RingDelivery(authorized: false, alerts: true)
        await r.center.refreshDelivery()
        #expect(await r.center.wantedTag(inbox: ringInbox) == nil)                    // provisional or denied: a ring could not be heard
        r.delivery.value = RingDelivery(authorized: true, alerts: false)
        await r.center.refreshDelivery()
        #expect(await r.center.wantedTag(inbox: ringInbox) == nil)
        r.delivery.value = RingDelivery(authorized: true, alerts: true)
        await r.center.refreshDelivery()
        r.token = nil
        #expect(await r.center.wantedTag(inbox: ringInbox) == nil)
        r.token = tokenA
        r.record?.ringFeature = false
        #expect(await r.center.wantedTag(inbox: ringInbox) == nil)                    // the relay does not take rings
        r.relayTook(hashes)
        r.settings.pushWake = false
        #expect(await r.center.wantedTag(inbox: ringInbox) == nil)
        r.settings.pushWake = true
        #expect(await r.center.wantedTag(inbox: ringInbox) != nil)
        // An Inbox before 0.4.1 is never declared to, and gets no secret.
        let old = RingAppRig(features: ["live"])
        #expect(await old.center.prepare(endpoint: rigEndpoint) == [])
        #expect(old.appKeychain.items.isEmpty && old.sharedKeychain.items.isEmpty)
    }

    @Test func stoppingTellsTheInboxFirstThenTheRelayThenTheKeysGo() async throws {
        let r = RingAppRig()
        let hashes = try #require(await r.center.prepare(endpoint: rigEndpoint))
        r.relayTook(hashes)
        r.settings.inboxAlerts = false
        // Until a `hello` without `ring` reached the Inbox, the hash stays registered: rings it sends meanwhile still arrive.
        #expect(await r.center.prepare(endpoint: rigEndpoint) == hashes)
        #expect(await r.center.wantedTag(inbox: ringInbox) == nil)
        await r.center.reported(inbox: ringInbox, report: nil, armed: false)       // hello without ring answered
        #expect(r.calls.later == 1)                                                // the registration follows at once
        #expect(await r.center.prepare(endpoint: rigEndpoint) == [])
        #expect(!r.sharedKeychain.items.isEmpty)                                   // rings sealed before may still arrive
        r.clock.advance(RingCenter.overlap + 1)
        #expect(await r.center.prepare(endpoint: rigEndpoint) == [])
        #expect(r.sharedKeychain.items.isEmpty && r.appKeychain.items.isEmpty)
    }

    @Test func anInboxThatIsNeverToldStillLosesTheHashAfterADay() async throws {
        let r = RingAppRig()
        let hashes = try #require(await r.center.prepare(endpoint: rigEndpoint))
        r.settings.inboxAlerts = false
        #expect(await r.center.prepare(endpoint: rigEndpoint) == hashes)
        r.clock.advance(RingCenter.tellWithin + 1)
        #expect(await r.center.prepare(endpoint: rigEndpoint) == [])
        r.clock.advance(RingCenter.overlap)
        _ = await r.center.prepare(endpoint: rigEndpoint)
        #expect(r.sharedKeychain.items.isEmpty && r.appKeychain.items.isEmpty)
    }

    @Test func aRotationRegistersBothHashesAndKeepsTheOldKeysUntilTheInboxHasTheNewTag() async throws {
        let r = RingAppRig()
        let first = try #require(await r.center.prepare(endpoint: rigEndpoint))
        r.relayTook(first)
        let s1 = try r.secret()
        r.clock.advance(RingCenter.rotateEvery + 1)
        let both = try #require(await r.center.prepare(endpoint: rigEndpoint))
        let s2 = try r.secret()
        #expect(s2.key != s1.key && s2.prev == s1.key && both.count == 2 && both.contains(first[0]))
        #expect(try r.keys.sets(inbox: ringKey).map(\.previous) == [false, true])
        // Until the relay took the new hash the old secret stays the one declared.
        #expect(await r.center.wantedTag(inbox: ringInbox) == r.tag(s1.key))
        r.relayTook(both)
        #expect(await r.center.wantedTag(inbox: ringInbox) == r.tag(s2.key))
        // The Inbox reports the old tag: nothing ends yet. The new one: the old keys go after the ring expiry and the skew.
        await r.center.reported(inbox: ringInbox, report: InboxRingReport(state: "armed", tag: r.tag(s1.key)), armed: false)
        #expect(try r.secret().prevUntil == nil)
        await r.center.reported(inbox: ringInbox, report: InboxRingReport(state: "armed", tag: r.tag(s2.key)), armed: true)
        #expect(try r.secret().prevUntil == r.clock.now.addingTimeInterval(RingCenter.overlap))
        #expect(await r.center.prepare(endpoint: rigEndpoint) == both)
        r.clock.advance(RingCenter.overlap)
        let last = try #require(await r.center.prepare(endpoint: rigEndpoint))
        #expect(last == [RingCenter.hash(s2.key)].compactMap { $0 })
        #expect(try r.secret().prev == nil)
        #expect(try r.keys.sets(inbox: ringKey).map(\.previous) == [false])
    }

    @Test func aHashAnotherAIDHoldsGetsANewSecretOnce() async throws {
        let r = RingAppRig()
        let hashes = try #require(await r.center.prepare(endpoint: rigEndpoint))
        let s1 = try r.secret()
        r.center.taken(hashes)
        let s2 = try r.secret()
        #expect(s2.key != s1.key && s2.prev == nil && r.calls.later == 1)        // the taken secret is not kept
        r.center.taken([RingCenter.hash(s2.key)!])                               // again within the hour: once is enough
        #expect(try r.secret().key == s2.key && r.calls.later == 1)
        r.center.taken([String(repeating: "f", count: 64)])                     // someone else's: nothing
        #expect(try r.secret().key == s2.key)
    }

    @Test func unreadableRingsRenewTheSecrets() async throws {
        let r = RingAppRig()
        _ = await r.center.prepare(endpoint: rigEndpoint)
        let s1 = try r.secret()
        r.ledger.noteFailure(now: r.clock.now); r.ledger.noteFailure(now: r.clock.now)
        _ = await r.center.prepare(endpoint: rigEndpoint)
        #expect(try r.secret().key == s1.key)
        r.ledger.noteFailure(now: r.clock.now)
        _ = await r.center.prepare(endpoint: rigEndpoint)
        let s2 = try r.secret()
        #expect(s2.key != s1.key && s2.prev == s1.key)
        #expect(r.center.warnings().contains(.unreadable))
    }

    @Test func aRemovedInboxLosesItsKeysAtOnce() async throws {
        let r = RingAppRig()
        _ = await r.center.prepare(endpoint: rigEndpoint)
        r.peers = []
        #expect(await r.center.prepare(endpoint: rigEndpoint) == [])
        #expect(r.appKeychain.items.isEmpty && r.sharedKeychain.items.isEmpty)
        #expect(RingInboxes.read(from: r.names) == [:])
    }

    @Test func theSourceIsWhatHiCoreAsks() async throws {
        let r = RingAppRig()
        let src = r.center.source
        let hashes = try #require(await r.center.prepare(endpoint: rigEndpoint))
        r.relayTook(hashes)
        let key = try r.secret().key
        #expect(await src.wantedTag(inbox: ringInbox) == r.tag(key))
        #expect(await src.declare(inbox: ringInbox)?.key == key)
        await src.reregister(inbox: ringInbox)
        #expect(r.calls.now == 1)
        #expect(!(await src.rang(inbox: ringInbox, message: "r-1")))
        try r.ledger.record(RingLedger.Entry(ref: "inbt_x", kind: "done", at: 1, sent: 1, sound: true), inbox: ringKey, id: "r-1")
        #expect(await src.rang(inbox: ringInbox, message: "r-1"))
    }

    @Test func theDrawerWarnsAboutWhatStopsRings() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var p = InboxPeer(aid: ringInbox, name: "Office Mac", info: InboxInfo(aid: ringInbox, name: "Office Mac", features: ["ring"]), pairedAt: now)
        let ok = RingDelivery(authorized: true, alerts: true)
        #expect(RingCenter.warnings(delivery: ok, inboxAlerts: true, peers: [p], now: now, failureAt: nil).isEmpty)
        #expect(RingCenter.warnings(delivery: RingDelivery(), inboxAlerts: true, peers: [p], now: now, failureAt: nil) == [.notifications])
        #expect(RingCenter.warnings(delivery: RingDelivery(), inboxAlerts: false, peers: [p], now: now, failureAt: nil).isEmpty)
        let all = RingDelivery(authorized: true, alerts: true, sound: false, timeSensitive: false, lockScreen: false, notificationCenter: false, scheduled: true)
        #expect(RingCenter.warnings(delivery: all, inboxAlerts: true, peers: [p], now: now, failureAt: nil)
                == [.sound, .timeSensitive, .lockScreen, .notificationCenter, .scheduled])
        var st = InboxRingState(); st.notArmedSince = now.addingTimeInterval(-599)
        p.ring = st
        #expect(RingCenter.warnings(delivery: ok, inboxAlerts: true, peers: [p], now: now, failureAt: nil).isEmpty)
        st.notArmedSince = now.addingTimeInterval(-600); p.ring = st
        #expect(RingCenter.warnings(delivery: ok, inboxAlerts: true, peers: [p], now: now, failureAt: nil) == [.notWorking("Office Mac")])
        st.report = InboxRingReport(state: "off"); p.ring = st
        #expect(RingCenter.warnings(delivery: ok, inboxAlerts: true, peers: [p], now: now, failureAt: now.addingTimeInterval(-60)) == [.off("Office Mac"), .unreadable])
        // An Inbox before 0.4.1: nothing to warn about.
        let old = InboxPeer(aid: ringInbox, name: "Office Mac", info: InboxInfo(aid: ringInbox, name: "Office Mac", features: ["live"]), pairedAt: now)
        #expect(RingCenter.warnings(delivery: RingDelivery(), inboxAlerts: true, peers: [old], now: now, failureAt: nil).isEmpty)
        // Every warning has words in both languages, without the key itself.
        for w in [RingWarning.notifications, .sound, .timeSensitive, .lockScreen, .notificationCenter, .scheduled, .notWorking("Office Mac"), .off("Office Mac"), .unreadable] {
            #expect(!w.text.hasPrefix("bg.ring") && !w.text.isEmpty, "\(w)")
        }
        #expect(RingWarning.notWorking("Office Mac").text.contains("Office Mac"))
    }

    @Test func theSwitchesDefaultOn() {
        let d = UserDefaults(suiteName: "ring.switch.\(UUID().uuidString)")!
        #expect(HarnessSettings(defaults: d).inboxAlerts)
        #expect(RingPrefs.previews(defaults: d))
        RingPrefs.setPreviews(false, defaults: d)
        #expect(!RingPrefs.previews(defaults: d))
    }

    @Test func aFailureBannerGoesOnlyWhenSomethingStandsInForItOrItsItemIsSettled() async throws {
        let r = RingAppRig()
        _ = await r.center.prepare(endpoint: rigEndpoint)
        let s = try #require(InboxRing.parseKey(try r.secret().key))
        let k = try InboxRing.derive(secret: s)
        func banner(_ body: InboxRing.Body) throws -> [AnyHashable: Any] {
            let c = InboxRing.collapse(key: k.collapse, group: body.group)
            return ["anet.fail": "locked", "anet.s": B64URL.encode(try InboxRing.seal(key: k.seal, collapse: c, body: body.encoded())), "anet.c": c]
        }
        func ask(_ id: String) -> InboxRing.Body {
            InboxRing.Body(id: id, kind: "ask", ref: id, at: 1, sent: 2, body: "Bash: npm test", agent: "Claude Code",
                           ask: InboxRing.Ask(type: "approval", risk: 1, deny: 1, expires: 1_900_000_000, clipped: false))
        }
        let done = InboxRing.Body(id: "r-k3m5n7p2q4r6s8t2", kind: "done", ref: "t-a2b3c4d5e6f7g2h3", at: 1, sent: 2)
        let close = InboxRing.Body(id: "c-p3q4r5s6t7u2v3w4", kind: "close", ref: "a-z2n3p4q5r6s7t2u3", at: 1, sent: 2, agent: "Claude Code",
                                   close: InboxRing.Close(reason: "answered", by: "Terminal"))
        let (open, unknown, closed, answered) = ("a-m2n3p4q5r6s7t2u3", "a-n2n3p4q5r6s7t2u4", "a-p2n3p4q5r6s7t2u5", "a-q2n3p4q5r6s7t2u6")
        func req(_ id: String) -> String { RingRefs.request(ringKey, id, approval: true) }
        let task = RingRefs.task(ringKey, "t-a2b3c4d5e6f7g2h3")
        try r.ledger.recordClosed(RingLedger.Closed(reason: "answered", by: "Terminal", at: 1), inbox: ringKey, ref: closed)
        nonisolated(unsafe) let other: [AnyHashable: Any] = ["anet.fail": "locked", "anet.s": try banner(done)["anet.s"]!, "anet.c": String(repeating: "A", count: 22)]
        let box = BannerBox()
        box.items = [("ring-done", try banner(done)), ("ring-open", try banner(ask(open))), ("ring-unknown", try banner(ask(unknown))),
                     ("ring-closed", try banner(ask(closed))), ("ring-answered", try banner(ask(answered))), ("ring-close", try banner(close)),
                     ("ring-unreadable", other), ("other", ["aps": 1]), ("chat.anet.hi.inbox.x", ["anet.ref": "x"])]
        let removed = RemovedBox(), reposted = RemovedBox()
        let states: [String: InboxRingItem] = [task: .settled, req(open): .open, req(answered): .settled]
        r.center.delivered = { box.items }
        r.center.removeDelivered = { ids in removed.ids += ids; box.items.removeAll { ids.contains($0.id) } }
        r.center.itemState = { states[$0] ?? .unknown }
        r.center.repostItem = { _, ref in reposted.ids.append(ref); return states[ref] == .open || states[ref] == .settled && ref == task }
        // No sync of this Inbox answered (the wake's sync failed, or it was another Inbox's): every banner stays.
        await r.center.reopenFailures(foreground: false, synced: [])
        await r.center.reopenFailures(foreground: false, synced: ["ffffffff"])
        #expect(removed.ids.isEmpty && reposted.ids.isEmpty)
        // In front: nothing is posted; the result whose task the Vault holds, the close, the request with a close record and the answered
        // one go. The open request stays, and so does the request the Vault does not hold yet, and the banner that still cannot be read.
        await r.center.reopenFailures(foreground: true, synced: [ringKey])
        #expect(Set(removed.ids) == ["ring-done", "ring-close", "ring-closed", "ring-answered"] && reposted.ids.isEmpty)
        #expect(box.items.map(\.id) == ["ring-open", "ring-unknown", "ring-unreadable", "other", "chat.anet.hi.inbox.x"])
        // In the background: the open request is posted again as the app's own notice, and only then its banner goes. The unknown one stays.
        removed.ids = []
        await r.center.reopenFailures(foreground: false, synced: [ringKey])
        #expect(removed.ids == ["ring-open"] && reposted.ids == [req(open), req(unknown)])
        #expect(box.items.map(\.id) == ["ring-unknown", "ring-unreadable", "other", "chat.anet.hi.inbox.x"])
        // A banner of an Inbox that is no longer paired goes.
        removed.ids = []
        r.peers = []
        await r.center.reopenFailures(foreground: false, synced: [ringKey])
        #expect(removed.ids == ["ring-unknown"])
    }
}

@MainActor final class BannerBox { var items: [(id: String, userInfo: [AnyHashable: Any])] = [] }

@MainActor final class RemovedBox { var ids: [String] = [] }

/// The app's side of a ring's banner: references only from a verified `userInfo`, the answer inside a background-task assertion, the
/// banner removed only after the Inbox took it, withdrawal by verified reference, and the sound record of a ring shown in front.
@Suite @MainActor struct RingResponseTests {
    static func keys() throws -> (RingKeyStore, InboxRing.Keys) {
        let kc = MemKeychain()
        let store = RingKeyStore(store: SharedKeyStore(accessGroup: "TEAM.chat.anet.hi.shared", service: RingKeyStore.service, shim: kc.shim))
        let k = try InboxRing.derive(secret: [UInt8](0..<32))
        try store.put(inbox: ringKey, seal: k.seal, collapse: k.collapse)
        return (store, k)
    }

    static let ask = RingInfo(ref: "inba_\(ringKey)_a-m2n3p4q5r6s7t2u3", msg: "a-m2n3p4q5r6s7t2u3", inbox: ringKey, kind: "ask",
                              ask: RingInfo.Ask(id: "a-m2n3p4q5r6s7t2u3", type: "approval", form: "", risk: 1, deny: 1, free: 0, expires: 1_900_000_000))

    @Test func didReceiveActsOnlyOnVerifiedReferences() throws {
        let (keys, k) = try Self.keys()
        let info: [AnyHashable: Any] = Self.ask.userInfo(collapseKey: k.collapse)
        let t = try #require(InboxWiring.target(identifier: "B5C1", userInfo: info, keys: keys))
        #expect(t.ref == Self.ask.ref && t.ring == Self.ask)
        // A forged reference without a valid MAC only opens the app.
        var forged = info; forged["anet.ref"] = "inba_\(ringKey)_a-other"
        #expect(InboxWiring.target(identifier: "B5C1", userInfo: forged, keys: keys) == nil)
        #expect(InboxWiring.target(identifier: "B5C1", userInfo: ["anet.ref": Self.ask.ref], keys: keys) == nil)
        #expect(InboxWiring.target(identifier: "B5C1", userInfo: info, keys: nil) == nil)
        // The app's own notice: its identifier names the item, as before.
        #expect(InboxWiring.target(identifier: InboxNotifier.prefix + "inbq_k_a-2", userInfo: [:], keys: nil) == InboxWiring.Target(ref: "inbq_k_a-2", ring: nil))
    }

    @Test func theAnswerHoldsABackgroundTaskAndTheBannerGoesOnlyWhenTheInboxTookIt() async {
        let t = InboxWiring.Target(ref: Self.ask.ref, ring: Self.ask)
        for (outcome, removes) in [(InboxAnswerOutcome.accepted, true), (.closed(by: "Terminal"), true), (.refused(InboxReason.expired), true),
                                   (.refused(InboxReason.remoteSurface), false), (.unavailable, false)] {
            let time = FakeBackgroundTime(remaining: 30)
            let removed = RemovedBox(), held = RemovedBox()
            let out = await InboxWiring.respond(t, .allow(scope: InboxPolicy.scopeOnce, until: nil), time: time, answer: { target, _ in
                if time.begun.count == 1, time.ended.isEmpty, target.ring?.ask?.deny == 1 { held.ids.append("held") }
                return outcome
            }, removeBanner: { removed.ids.append("banner") })
            #expect(out == outcome && held.ids == ["held"] && time.ended == [1], "\(outcome)")
            #expect(removed.ids == (removes ? ["banner"] : []), "\(outcome)")
        }
        // The system refused the assertion: the answer is still sent.
        let refused = FakeBackgroundTime(remaining: 0); refused.refuse = true
        #expect(await InboxWiring.respond(t, .decline, time: refused, answer: { _, _ in .accepted }, removeBanner: {}) == .accepted)
        #expect(refused.ended.isEmpty)
    }

    @Test func actionsMapToAnswers() {
        #expect(InboxWiring.response(action: InboxNotifier.Action.allow, text: nil) == .allow(scope: InboxPolicy.scopeOnce, until: nil))
        #expect(InboxWiring.response(action: InboxNotifier.Action.deny, text: nil) == .decline)
        #expect(InboxWiring.response(action: InboxNotifier.Action.skip, text: nil) == .decline)
        #expect(InboxWiring.response(action: InboxNotifier.Action.reply, text: "  ") == nil)
        #expect(InboxWiring.response(action: InboxNotifier.Action.reply, text: " yes ") == .choose(choice: nil, choices: nil, text: "yes", values: nil))
        #expect(InboxWiring.response(action: UNNotificationDefaultActionIdentifier, text: nil) == nil)
    }

    @Test func withdrawingRemovesTheRingsOfTheseReferencesOnly() throws {
        let (keys, k) = try Self.keys()
        let mine: [AnyHashable: Any] = Self.ask.userInfo(collapseKey: k.collapse)
        let task = RingInfo(ref: "inbt_\(ringKey)_t-1", msg: "r-1", inbox: ringKey, kind: "done").userInfo(collapseKey: k.collapse)
        var forged = mine; forged["anet.ref"] = "inbt_\(ringKey)_t-1"
        let delivered: [(String, [AnyHashable: Any])] = [("ring-ask", mine), ("ring-task", task), ("ring-forged", forged),
                                                         (InboxNotifier.prefix + Self.ask.ref, ["anet.ref": Self.ask.ref])]
        #expect(InboxNotifier.ringIdentifiers(delivered, refs: [Self.ask.ref], keys: keys) == ["ring-ask"])
        #expect(InboxNotifier.ringIdentifiers(delivered, refs: ["inbt_\(ringKey)_t-1"], keys: keys) == ["ring-task"])
        #expect(InboxNotifier.ringIdentifiers(delivered, refs: ["inbq_\(ringKey)_unknown"], keys: keys).isEmpty)
    }

    @Test func aCloseRingStandsForTheApprovalAndTheQuestionOfItsRequest() throws {
        let (keys, k) = try Self.keys()
        let close = RingInfo(ref: "inba_\(ringKey)_a-1", msg: "c-1", inbox: ringKey, kind: "close").userInfo(collapseKey: k.collapse)
        let delivered: [(String, [AnyHashable: Any])] = [("ring-close", close)]
        #expect(InboxNotifier.ringIdentifiers(delivered, refs: ["inbq_\(ringKey)_a-1"], keys: keys) == ["ring-close"])
        #expect(InboxNotifier.ringIdentifiers(delivered, refs: ["inba_\(ringKey)_a-1"], keys: keys) == ["ring-close"])
        #expect(InboxNotifier.ringIdentifiers(delivered, refs: ["inbq_\(ringKey)_a-2"], keys: keys).isEmpty)
        // A tap opens the reference the Vault holds.
        let t = try #require(InboxWiring.target(identifier: "B5C1", userInfo: close, keys: keys))
        #expect(InboxWiring.tapRef(t, held: { $0 == "inbq_\(ringKey)_a-1" }) == "inbq_\(ringKey)_a-1")
        #expect(InboxWiring.tapRef(t, held: { _ in false }) == "inba_\(ringKey)_a-1")
        // Any other ring opens its own reference.
        #expect(InboxWiring.tapRef(InboxWiring.Target(ref: Self.ask.ref, ring: Self.ask), held: { _ in true }) == Self.ask.ref)
        #expect(InboxWiring.tapRef(InboxWiring.Target(ref: "inbq_k_a-2", ring: nil), held: { _ in true }) == "inbq_k_a-2")
    }

    @Test func aRingShownInFrontMadeNoSound() throws {
        let ledger = RingLedger(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ring-fg-\(UUID().uuidString)", isDirectory: true))
        let now = Date()
        try ledger.record(RingLedger.Entry(ref: "inbt_x", kind: "done", at: 1, sent: 1, sound: true), inbox: ringKey, id: "r-1")
        try ledger.noteSound(urgency: 1, inbox: ringKey, id: "r-1", now: now)
        #expect(!ledger.sounds(urgency: 1, now: now))
        let info = RingInfo(ref: "inbt_x", msg: "r-1", inbox: ringKey, kind: "done").userInfo(collapseKey: [UInt8](repeating: 1, count: 32))
        ForegroundNotice.ringNotSounded(info, ledger: ledger)
        #expect(ledger.entry(inbox: ringKey, id: "r-1")?.sound == false && ledger.lastSound() == nil && ledger.sounds(urgency: 1, now: now))
        ForegroundNotice.ringNotSounded(["aps": 1], ledger: ledger)                // not a ring: nothing
    }
}

/// The app's own Inbox notices follow the rule of a ring's banner (design 4.3.6): Allow only with previews on and the whole request shown.
@Suite struct InboxNoticeRingRuleTests {
    static func approval(summary: String?, complete: Bool = true, risk: Int = 1, form: String? = nil, kind: InboxNotice.Kind = .approval) -> InboxNotice {
        InboxNotice(ref: "inba_k_a-1", kind: kind, agent: "Claude Code", risk: risk, urgent: true, summary: summary, form: form, complete: complete)
    }

    @Test func allowOnlyWithPreviewsAndTheWholeRequest() {
        #expect(InboxNotifier.category(Self.approval(summary: "Bash: npm test")) == InboxNotifier.Category.approval)
        #expect(InboxNotifier.category(Self.approval(summary: nil)) == InboxNotifier.Category.approvalHigh)                 // previews off
        #expect(InboxNotifier.category(Self.approval(summary: "Write: notes.md", complete: false)) == InboxNotifier.Category.approvalHigh)
        #expect(InboxNotifier.category(Self.approval(summary: "Bash: a\nb")) == InboxNotifier.Category.approvalHigh)        // folded
        #expect(InboxNotifier.category(Self.approval(summary: "Bash: rm \u{202E}fdp.exe")) == InboxNotifier.Category.approvalHigh)
        #expect(InboxNotifier.category(Self.approval(summary: "Bash: npm test", risk: 2)) == InboxNotifier.Category.approvalHigh)
        #expect(InboxNotifier.category(Self.approval(summary: "The plan", form: "plan")) == InboxNotifier.Category.approvalHigh)
        #expect(InboxNotifier.category(Self.approval(summary: "Bash: npm test", kind: .approvalHigh)) == InboxNotifier.Category.approvalHigh)
    }

    @Test func theTextShownHasNoControlOrFormatCharacters() {
        let w = InboxNotifier.content(Self.approval(summary: "Bash: rm \u{202E}fdp.exe\u{200B}"))
        #expect(!w.body.unicodeScalars.contains { $0.value == 0x202E || $0.value == 0x200B } && w.body.contains("\u{FFFD}"))
        #expect(InboxNotifier.body(Self.approval(summary: nil)) == V4.node("inbox.notify.approval"))     // a low-risk approval reads as one
        #expect(InboxNotifier.body(Self.approval(summary: nil, risk: 2)) == V4.node("inbox.notify.high"))
    }
}

@Suite struct PollLoopInboxCadenceTests {
    @Test func withAnInboxPairedTheDoorbellWaitIsTenSeconds() {
        #expect(PollLoop.bellTimeout(inboxPaired: true) == 10)
        #expect(PollLoop.bellTimeout(inboxPaired: false) == PollLoop.pushIdle)
    }
}
