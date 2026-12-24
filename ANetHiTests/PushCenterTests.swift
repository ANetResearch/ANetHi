import ANetNotify
import Foundation
import Security
import Testing
import HiCore
@testable import ANetHi

// When the app registers, withdraws and mirrors (design 18 section 7.3 items 2 and 5): the switches and the node state decide;
// the registrar and the network are fakes.

nonisolated final class MemKeychain: @unchecked Sendable {
    private let lock = NSLock(); var items: [String: Data] = [:]
    var shim: SharedKeychainShim {
        SharedKeychainShim(
            add: { [self] q in lock.withLock { let k = q[kSecAttrAccount as String] as! String; if items[k] != nil { return errSecDuplicateItem }; items[k] = q[kSecValueData as String] as? Data; return errSecSuccess } },
            update: { [self] q, a in lock.withLock { items[q[kSecAttrAccount as String] as! String] = a[kSecValueData as String] as? Data; return errSecSuccess } },
            copy: { [self] q in lock.withLock { guard let d = items[q[kSecAttrAccount as String] as! String] else { return (errSecItemNotFound, nil) }; return (errSecSuccess, d) } },
            delete: { [self] q in lock.withLock { items[q[kSecAttrAccount as String] as! String] = nil; return errSecSuccess } },
            list: { [self] _ in lock.withLock { items.isEmpty ? (errSecItemNotFound, []) : (errSecSuccess, Array(items.keys)) } })
    }
}

@MainActor
private struct CenterRig {
    let defaults: UserDefaults
    let settings: HarnessSettings
    let center: PushCenter
    let access: FakePushNode
    let http = ScriptedHTTP()
    let node: FakeNodeControl
    let keychain = MemKeychain()
    let snapshot = FileManager.default.temporaryDirectory.appendingPathComponent("center-\(UUID().uuidString).json")
    let counters = Counters()

    final class Counters: @unchecked Sendable { var requests = 0; var drops = 0 }

    init(state: NodeState = .ready, wake: Bool = true, remind: Bool = false) {
        let d = UserDefaults(suiteName: "pushcenter.test.\(UUID().uuidString)")!
        let s = HarnessSettings(defaults: d)
        s.enabled = true; s.pushWake = wake; s.remind = remind
        let acc = FakePushNode()
        let n = FakeNodeControl(status: NodeStatus(aid: acc.aid, hubURL: HubDefaults.productionURL, hubAID: "hubaid", state: state), peers: DebugHarnessParts.peers(paired: true))
        let c = PushCenter(settings: s, defaults: d)
        defaults = d; settings = s; access = acc; node = n; center = c
        let h = http, cnt = counters, kc = keychain, snap = snapshot
        c.http = h
        c.requestToken = { cnt.requests += 1 }
        c.dropToken = { cnt.drops += 1 }
        c.nodeAccess = { (acc, n) }
        c.notificationsAllowed = { true }
        let src = SecretSource(get: { $0 == "sign.current" ? Data(repeating: 1, count: 32) : (($0.hasPrefix("epoch.")) ? Data(repeating: 2, count: 32) : nil) },
                               names: { $0 == "epoch." ? ["epoch.20261203"] : [] })
        c.mirror = NotifyMirror(store: SharedKeyStore(accessGroup: nil, shim: kc.shim), source: src, snapshotURL: snap)
        d.set(tokenA, forKey: "push.token")
    }
}

struct NoRequest: Error {}
func json(_ r: PushRequest?) throws -> [String: Any] {
    guard let r, let o = try JSONSerialization.jsonObject(with: Data(r.body)) as? [String: Any] else { throw NoRequest() }
    return o
}

@Suite @MainActor struct PushCenterTests {
    @Test func wakeDefaultsOnButOnlyActsWithTheNode() {
        let s = HarnessSettings(defaults: UserDefaults(suiteName: "pushcenter.default.\(UUID().uuidString)")!)
        #expect(s.pushWake)                                                  // owner decision 2026-12-04: on by default
        s.enabled = false
        #expect(!PushCenter(settings: s, defaults: s.defaults).isWanted)    // node off: nothing
        s.enabled = true
        #expect(PushCenter(settings: s, defaults: s.defaults).isWanted)
    }

    @Test func wakeTurnedOffNothingIsSent() async {
        let r = CenterRig(wake: false)
        #expect(!r.center.isWanted)
        await r.center.reconcile()
        #expect(r.http.requests.isEmpty && r.center.lastOutcome == .nothingToDo)
        r.center.appLaunched()
        #expect(r.counters.requests == 0)                                   // does not even ask iOS for a token
    }

    @Test func nodeOffMeansNoPush() async {
        let r = CenterRig()
        r.settings.enabled = false
        #expect(!r.center.isWanted)
        r.center.appLaunched()
        await r.center.reconcile()
        #expect(r.http.requests.isEmpty && r.counters.requests == 0)
    }

    @Test func registersWakeTopicWhenReady() async throws {
        let r = CenterRig()
        await r.center.reconcile()
        #expect(r.center.lastOutcome == .registered)
        let o = try json(r.http.requests.first)
        #expect(o["topics"] as? [String] == ["wake"] && o["env"] as? String == "sandbox" && o["apns_token"] as? String == tokenA)
        #expect(r.http.requests.first?.url.host == "hub.agentnetwork.org.cn")
        #expect(r.keychain.items.isEmpty && !FileManager.default.fileExists(atPath: r.snapshot.path))      // silent wakes need no key in the shared group
        await r.center.reconcile()
        #expect(r.http.requests.count == 1)                                                               // unchanged: not sent again
    }

    @Test func notJoinedOrNoTokenIsDeferredNotFailed() async {
        let joining = CenterRig(state: .joining(.register))
        await joining.center.reconcile()
        #expect(joining.center.lastOutcome == .deferred("not_ready") && joining.http.requests.isEmpty)
        let noToken = CenterRig()
        noToken.defaults.removeObject(forKey: "push.token")
        await noToken.center.reconcile()
        #expect(noToken.center.lastOutcome == .deferred("no_token") && noToken.counters.requests == 1)     // asks iOS once
        await noToken.center.reconcile()
        #expect(noToken.counters.requests == 1)
    }

    @Test func visibleNotificationsUseTheAlertTopicAndShareKeysWithTheExtension() async throws {
        let r = CenterRig(remind: true)
        await r.center.reconcile()
        let o = try json(r.http.requests.first)
        #expect(o["topics"] as? [String] == ["wake", "alert"])          // visible notifications never cost the phone its wakes
        #expect(r.keychain.items.keys.sorted() == ["epoch.20261203", "sign.current"])
        guard case .synced(let copied, _)? = r.center.lastMirror else { Issue.record("not synced: \(String(describing: r.center.lastMirror))"); return }
        #expect(copied == 2)
        let snap = try #require(NotifySnapshot.read(from: r.snapshot))
        #expect(snap.aid == r.access.aid && snap.hubAID == "hubaid" && snap.keyStateSeq == 1 && snap.hubURL == "https://hub.agentnetwork.org.cn")
        #expect(snap.peers == [DebugHarnessParts.ownerAID: "Office computer"])
        // turning visible notifications off removes the copy
        r.settings.remind = false
        await r.center.reconcile()
        #expect(r.keychain.items.isEmpty && !FileManager.default.fileExists(atPath: r.snapshot.path))
        #expect(r.http.requests.count == 2)                                                              // topics changed: registered again
    }

    /// Reminders on but notifications refused in iOS Settings: no banner can ever show, so the extension holds no keys.
    @Test func noKeyCopyWhenNotificationsAreNotAllowed() async throws {
        let r = CenterRig(remind: true)
        await r.center.reconcile()
        #expect(!r.keychain.items.isEmpty)
        r.center.notificationsAllowed = { false }
        await r.center.reconcile()
        #expect(r.keychain.items.isEmpty && !FileManager.default.fileExists(atPath: r.snapshot.path) && r.center.lastMirror == nil)
    }

    @Test func switchingOffWithdrawsAndDropsTheToken() async throws {
        let r = CenterRig(remind: true)
        await r.center.reconcile()
        r.settings.pushWake = false
        r.center.settingsChanged()
        for _ in 0..<50 where r.http.requests.count < 2 { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(r.http.requests.map(\.url.path) == ["/push/v1/register", "/push/v1/unregister"])
        #expect(r.keychain.items.isEmpty)
        for _ in 0..<50 where r.counters.drops == 0 { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(r.counters.drops == 1)
    }

    @Test func forgettingTheHubWithdrawsBeforeTheKeyGoes() async {
        let r = CenterRig()
        await r.center.reconcile()
        await r.center.withdrawNow()
        #expect(r.http.requests.map(\.url.path) == ["/push/v1/register", "/push/v1/unregister"])
        #expect(r.center.lastOutcome == .unregistered)
    }

    @Test func liveActivityTokensWaitForTheDeviceAndEndWithTheActivity() async throws {
        let r = CenterRig()
        r.center.liveActivityToken(runID: "run_1", token: Data(repeating: 0x7f, count: 32), ttl: 600)
        for _ in 0..<25 { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(r.http.requests.isEmpty)                                                    // not registered yet: remembered only
        await r.center.reconcile()
        #expect(r.http.requests.map(\.url.path) == ["/push/v1/register", "/push/v1/live-activity"])
        r.center.liveActivityEnded(runID: "run_1")
        for _ in 0..<50 where r.http.requests.count < 3 { try? await Task.sleep(for: .milliseconds(20)) }
        let last = try #require(r.http.requests.last)
        let o = try json(last)
        #expect(o["ttl"] as? Int == 0 && o["run_id"] as? String == "run_1")
        // a push-to-start token is stored and carried by the next registration
        r.center.pushToStartToken(Data(repeating: 0x11, count: 32))
        await r.center.reconcile()
        let reg = try #require(r.http.requests.last { $0.url.path == "/push/v1/register" })
        let b = try json(reg)
        #expect(b["la_start_token"] as? String == String(repeating: "11", count: 32))
    }
}

/// Owner decision 2026-12-12 (4.4): while an ANet Inbox is paired the phone takes silent wakes only, so the relay never shows a generic
/// banner for Inbox traffic; the app posts its own Inbox notice after the wake's sync. Without an Inbox nothing changes.
@Suite @MainActor struct PushInboxTopicsTests {
    @Test func theTopicsForEveryCombination() async throws {
        for wake in [false, true] {
            for remind in [false, true] {
                for inbox in [false, true] {
                    let r = CenterRig(wake: wake, remind: remind)
                    r.center.inboxPaired = { inbox }
                    await r.center.reconcile()
                    let label = "wake \(wake) remind \(remind) inbox \(inbox)"
                    guard wake else { #expect(r.http.requests.isEmpty, "\(label)"); continue }
                    let alert = remind && !inbox
                    #expect(try json(r.http.requests.first)["topics"] as? [String] == (alert ? ["wake", "alert"] : ["wake"]), "\(label)")
                    // The extension holds the node's keys only while the relay sends it something to word.
                    #expect(r.keychain.items.isEmpty == !alert, "\(label)")
                }
            }
        }
    }

    @Test func theFirstInboxAndTheLastRemovalReRegister() async throws {
        let r = CenterRig(remind: true)
        let vault = try Vault(directory: FileManager.default.temporaryDirectory.appendingPathComponent("push-inbox-\(UUID())"))
        let fake = FakeInbox(name: "ink-mac")
        let inbox = InboxCenter(client: InboxANetClient(store: try InboxVault(vault: vault), transport: fake))
        r.center.inboxPaired = { inbox.isPaired }
        InboxWiring.pushFollows(inbox, push: r.center)
        await r.center.settled()
        #expect(try json(r.http.requests.last)["topics"] as? [String] == ["wake", "alert"])
        #expect(!r.keychain.items.isEmpty)
        let before = r.http.requests.count
        _ = try await inbox.pair(await fake.pairText)                     // the first Inbox: silent wakes only
        await r.center.settled()
        #expect(r.http.requests.count == before + 1)
        #expect(try json(r.http.requests.last)["topics"] as? [String] == ["wake"])
        #expect(r.keychain.items.isEmpty && !FileManager.default.fileExists(atPath: r.snapshot.path))
        inbox.reload()                                                    // no change of pairing: nothing is sent
        await r.center.settled()
        #expect(r.http.requests.count == before + 1)
        await inbox.remove(fake.aid)                                      // the last one removed: reminders use the relay again
        await r.center.settled()
        #expect(r.http.requests.count == before + 2)
        #expect(try json(r.http.requests.last)["topics"] as? [String] == ["wake", "alert"])
    }

    @Test func theReminderSwitchReRegistersUnderTheSameRule() async throws {
        let r = CenterRig(remind: false)
        r.center.inboxPaired = { true }
        await r.center.reconcile()
        #expect(try json(r.http.requests.last)["topics"] as? [String] == ["wake"])
        r.settings.remind = true
        r.center.settingsChanged()
        await r.center.settled()
        // Same topics with an Inbox paired: the forced pass registers again, still without `alert`, and gives the extension no keys.
        #expect(try json(r.http.requests.last)["topics"] as? [String] == ["wake"])
        #expect(r.keychain.items.isEmpty)
        r.center.inboxPaired = { false }
        r.center.settingsChanged()
        await r.center.settled()
        #expect(try json(r.http.requests.last)["topics"] as? [String] == ["wake", "alert"])
    }
}

/// ANet Inbox 0.4.1 (rings, design "Audible push" 4.3.3): the registration carries the hashes of the wanted Inboxes, the topics stay
/// `wake`, a relay without rings is not offered them again for a day, and a hash another AID holds makes a new secret.
@Suite @MainActor struct PushRingTests {
    private static func rig(_ ok: String = #"{"ok":true,"features":["ring"]}"#) -> (CenterRig, RingAppRig) {
        let r = CenterRig()
        r.center.inboxPaired = { true }
        let ring = RingAppRig(settings: r.settings, defaults: r.defaults)
        let c = r.center
        ring.center.pushWanted = { c.isWanted }
        ring.center.pushToken = { c.tokenHex }
        ring.center.record = { await c.registrationRecord() }
        r.center.ringCenter = ring.center
        let calls = ring.calls
        r.center.ringRefresh = { calls.addRefresh() }
        r.http.fallback = PushResponse(status: 200, body: Array(ok.utf8))
        return (r, ring)
    }

    @Test func theRegistrationCarriesTheHashesAndTheTopicsStayWake() async throws {
        let (r, ring) = Self.rig()
        await r.center.reconcile()
        let o = try json(r.http.requests.last)
        let hash = try #require(RingCenter.hash(try ring.secret().key))
        #expect(o["topics"] as? [String] == ["wake"] && o["rings"] as? [String] == [hash])
        #expect(r.keychain.items.isEmpty)                                   // the notify mirror is unchanged: no node keys for the extension
        // Registered first: now the Inbox may be told.
        #expect(await ring.center.wantedTag(inbox: ringInboxAID) == ring.tag(try ring.secret().key))
        #expect(ring.calls.refresh == 1)                                    // refused tags may be declared again
        await r.center.reconcile()
        #expect(r.http.requests.count == 1)                                 // unchanged
        // Rings off: the hash stays until the Inbox was told, then the registration goes without it.
        r.settings.inboxAlerts = false
        await r.center.reconcile()
        #expect(try json(r.http.requests.last)["rings"] as? [String] == [hash])
        await ring.center.reported(inbox: ringInboxAID, report: nil, armed: false)
        await r.center.reconcile()
        #expect(try json(r.http.requests.last)["rings"] == nil)
        #expect(try json(r.http.requests.last)["topics"] as? [String] == ["wake"])
    }

    @Test func aRelayWithoutRingsIsNotOfferedThemForADay() async throws {
        let (r, ring) = Self.rig(#"{"ok":true}"#)
        r.http.script = [ScriptedHTTP.reason(400, "bad_body")]
        await r.center.reconcile()
        #expect(r.center.lastOutcome == .registered && r.http.requests.count == 2)
        #expect(try json(r.http.requests[0])["rings"] != nil)
        #expect(try json(r.http.requests[1])["rings"] == nil)
        #expect(await ring.center.wantedTag(inbox: ringInboxAID) == nil)
        await r.center.reconcile(force: true)
        #expect(r.http.requests.count == 3)
        #expect(try json(r.http.requests[2])["rings"] == nil)                // held: not offered again
        #expect(ring.calls.refresh == 0)
    }

    @Test func pushWakeOffRetiresTheSecretsAndTheKeysGoInTime() async throws {
        let (r, ring) = Self.rig()
        await r.center.reconcile()
        #expect(!ring.sharedKeychain.items.isEmpty)
        r.settings.pushWake = false
        r.center.settingsChanged()
        await r.center.retiring?.value
        let retired = try ring.secret()
        #expect(retired.retiring != nil && retired.told == nil)
        #expect(!ring.sharedKeychain.items.isEmpty)                         // rings sealed before may still arrive
        // The Inbox is told at its next sync (`hello` without `ring`); the keys go 4 h 5 min later, at the next foreground.
        await ring.center.reported(inbox: ringInboxAID, report: nil, armed: false)
        #expect(try ring.secret().told != nil)
        r.center.becameActive()
        await r.center.retiring?.value
        #expect(!ring.sharedKeychain.items.isEmpty)
        ring.clock.advance(RingCenter.overlap + 1)
        r.center.wakeFinished(background: true)
        await r.center.retiring?.value
        #expect(ring.sharedKeychain.items.isEmpty && ring.appKeychain.items.isEmpty)
    }

    @Test func theHarnessOffRetiresTheSecretsToo() async throws {
        let (r, ring) = Self.rig()
        await r.center.reconcile()
        r.settings.enabled = false
        ring.peers = []                                                     // the client is not built: the paired Inboxes are not known
        r.center.featureOff()
        await r.center.retiring?.value
        #expect(try ring.secret().retiring != nil && !ring.sharedKeychain.items.isEmpty)
        // Never told (no sync while the harness is off): the keys go a day plus 4 h 5 min after the retirement.
        ring.clock.advance(RingCenter.tellWithin)
        r.center.appLaunched()
        await r.center.retiring?.value
        #expect(!ring.sharedKeychain.items.isEmpty)
        ring.clock.advance(RingCenter.overlap + 1)
        r.center.appLaunched()
        await r.center.retiring?.value
        #expect(ring.sharedKeychain.items.isEmpty && ring.appKeychain.items.isEmpty)
    }

    @Test func aHashAnotherAIDHoldsGetsANewSecret() async throws {
        let (r, ring) = Self.rig()
        await r.center.reconcile()
        let first = try ring.secret().key
        let hash = try #require(RingCenter.hash(first))
        r.http.fallback = PushResponse(status: 200, body: Array(#"{"ok":true,"features":["ring"],"rings_taken":["\#(hash)"]}"#.utf8))
        await r.center.reconcile(force: true)
        #expect(try ring.secret().key != first && ring.calls.later == 1)
        #expect(await ring.center.wantedTag(inbox: ringInboxAID) == nil)    // the taken hash is not the phone's, the new one is not registered yet
    }
}
