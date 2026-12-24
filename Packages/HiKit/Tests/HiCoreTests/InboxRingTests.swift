import Foundation
import Testing
@testable import HiCore

// ANet Inbox 0.4.1 on the phone (feature `ring`, design "Audible push" 4.3.4 to 4.3.9): the declaration in `hello`, the report rules,
// the ledger check before the app's own notices, answering from a ring's banner, closes of unknown requests, failure banners, and the
// live list of sessions with its reserved slot, against the fake Inbox.

/// The app's side of rings, as a test sets it.
final class FakeRingSource: InboxRingSource, @unchecked Sendable {
    static let s1 = (key: "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8", url: "https://hub.agentnetwork.org.cn/push/v1/ring", tag: "d5ea348b")
    static let s2 = (key: "4OHi4-Tl5ufo6err7O3u7_Dx8vP09fb3-Pn6-_z9_v8", url: "https://push.example.net:8443/push/v1/ring", tag: "4fdf1260")
    private let lock = NSLock()
    private var _wanted = true, _key = FakeRingSource.s1.key, _url = FakeRingSource.s1.url, _seq: Int64 = 1_766_570_000_000
    private var _reregistered = 0, _reports: [InboxRingReport?] = [], _armed: [Bool] = [], _rang: Set<String> = []
    var wanted: Bool { get { lock.withLock { _wanted } } set { lock.withLock { _wanted = newValue } } }
    var reregistered: Int { lock.withLock { _reregistered } }
    var reports: [InboxRingReport?] { lock.withLock { _reports } }
    var armed: [Bool] { lock.withLock { _armed } }
    func use(key: String, url: String) { lock.withLock { _key = key; _url = url } }
    /// The next declaration reuses the last sequence number (a phone whose counter went back).
    func rewind() { lock.withLock { _seq -= 1 } }
    func markRang(_ id: String) { _ = lock.withLock { _rang.insert(id) } }

    func wantedTag(inbox: String) async -> String? { lock.withLock { _wanted ? InboxRingDecl.tag(key: _key, url: _url) : nil } }
    func declare(inbox: String) async -> InboxRingDecl? {
        lock.withLock {
            guard _wanted else { return nil }
            _seq += 1
            return InboxRingDecl(key: _key, url: _url, seq: _seq)
        }
    }
    func reregister(inbox: String) async { lock.withLock { _reregistered += 1 } }
    func reported(inbox: String, report: InboxRingReport?, armed: Bool) async { lock.withLock { _reports.append(report); _armed.append(armed) } }
    func rang(inbox: String, message: String) async -> Bool { lock.withLock { _rang.contains(message) } }
}

@Suite struct InboxRingWireTests {
    @Test func theTagIsTheContractsAndTheKeyMustBeCanonical() {
        #expect(InboxRingDecl.tag(key: FakeRingSource.s1.key, url: FakeRingSource.s1.url) == FakeRingSource.s1.tag)
        #expect(InboxRingDecl.tag(key: FakeRingSource.s2.key, url: FakeRingSource.s2.url) == FakeRingSource.s2.tag)
        #expect(InboxRingDecl.secret(FakeRingSource.s1.key) == Array(0..<32))
        #expect(InboxRingDecl.secret(String(FakeRingSource.s1.key.dropLast())) == nil)               // 42 characters
        #expect(InboxRingDecl.secret(String(FakeRingSource.s1.key.dropLast()) + "9") == nil)          // low bits set
        #expect(InboxRingDecl.secret(String(FakeRingSource.s1.key.dropLast()) + "g") != nil)
        #expect(InboxRingDecl.secret(String(FakeRingSource.s1.key.dropLast()) + "=") == nil)
        #expect(InboxRingDecl.tag(key: "short", url: FakeRingSource.s1.url) == "")
    }

    @Test func helloCarriesTheFeatureAndTheObjectOnlyWithADeclaration() throws {
        let d = InboxRingDecl(key: FakeRingSource.s1.key, url: FakeRingSource.s1.url, seq: 1_766_570_000_123)
        let with = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(InboxQuery.hello(name: "iPhone", ring: d))) as? [String: Any])
        #expect((with["features"] as? [String])?.last == "ring")
        let ring = try #require(with["ring"] as? [String: Any])
        #expect(ring["key"] as? String == FakeRingSource.s1.key && ring["url"] as? String == FakeRingSource.s1.url && ring["seq"] as? Int64 == 1_766_570_000_123)
        let without = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(InboxQuery.hello(name: "iPhone"))) as? [String: Any])
        #expect(without["ring"] == nil && (without["features"] as? [String]) == InboxWire.phoneFeatures)
        // The declaration line names the tag; the feature in effect is `ring`.
        #expect(InboxWire.declaration(ringTag: "d5ea348b") == InboxWire.declaration + ",ring:d5ea348b")
        #expect(InboxWire.declaration(ringTag: nil) == InboxWire.declaration)
        let info = InboxInfo(aid: "a", name: "n", contract: "1.3", features: InboxWire.phoneFeatures + ["ring"])
        #expect(InboxWire.featuresInEffect(info, declared: InboxWire.declaration(ringTag: "d5ea348b")).contains("ring"))
        #expect(!InboxWire.featuresInEffect(info, declared: InboxWire.declaration).contains("ring"))
    }

    @Test func reportsAreReadLeniently() throws {
        let h = try JSONDecoder().decode(InboxHelloReply.self, from: Data(#"{"inbox":{"aid":"a","name":"n"},"time":5,"ring":{"state":"armed","tag":"d5ea348b"}}"#.utf8))
        #expect(h.ring == InboxRingReport(state: "armed", tag: "d5ea348b"))
        let old = try JSONDecoder().decode(InboxHelloReply.self, from: Data(#"{"inbox":{"aid":"a","name":"n"},"ring":"x"}"#.utf8))
        #expect(old.ring == nil && old.time == nil)
        let s = try JSONDecoder().decode(InboxSyncReply.self, from: Data(#"{"messages":[],"cursor":3,"more":false,"ring":{"state":"none"}}"#.utf8))
        #expect(s.ring == InboxRingReport(state: "none", tag: ""))
        let s0 = try JSONDecoder().decode(InboxSyncReply.self, from: Data(#"{"messages":[],"cursor":3,"more":false}"#.utf8))
        #expect(s0.ring == nil)
    }

    @Test func refsAreThoseOfTheExtension() {
        // The same literal strings as ANetNotify's `RingRefs` (asserted there too, `RingInfoTests.refsAreThoseOfHiCore`).
        #expect(InboxRefs.task("1a2b3c4d", "t-1") == "inbt_1a2b3c4d_t-1")
        #expect(InboxRefs.request("1a2b3c4d", "a-1", approval: true) == "inba_1a2b3c4d_a-1")
        #expect(InboxRefs.request("1a2b3c4d", "a-1", approval: false) == "inbq_1a2b3c4d_a-1")
    }

    @Test func slotsCountPerInboxWithOneKeptForTheList() {
        let t0 = Date(timeIntervalSince1970: 1_796_800_000)
        var s = InboxLiveSlots()
        let ids = (1...3).compactMap { s.acquire(inbox: "i1", session: "s-\($0)", now: t0) }
        #expect(ids.count == 3)
        #expect(s.acquire(inbox: "i1", session: "s-4", now: t0) == nil)                          // the fourth is the list's
        let list = s.acquire(inbox: "i1", session: InboxLiveSlots.list, now: t0)
        #expect(list != nil && s.count(inbox: "i1") == 4)
        #expect(s.acquire(inbox: "i1", session: InboxLiveSlots.list, now: t0) == nil)            // one list read at a time
        // Another Inbox counts its own.
        let other = (1...3).compactMap { s.acquire(inbox: "i2", session: "s-\($0)", now: t0) }
        #expect(other.count == 3 && s.acquire(inbox: "i2", session: InboxLiveSlots.list, now: t0) != nil && s.count == 8)
        s.release(ids[0], abandoned: false, startedAt: t0, now: t0)
        #expect(s.acquire(inbox: "i1", session: "s-4", now: t0) != nil)
    }
}

@MainActor @Suite(.serialized) struct InboxRingClientTests {
    /// A paired phone whose Inbox (contract 1.3) offers rings, and the app's side of rings.
    private func ringRig(on: Bool = true, wanted: Bool = true) async throws -> (InboxRig, FakeRingSource) {
        let rig = try InboxRig()
        await rig.inbox.set(contract: "1.3")
        await rig.inbox.set(ring: on)
        let src = FakeRingSource()
        src.wanted = wanted
        await rig.client.configure(ringSource: src)
        try await rig.pair()
        return (rig, src)
    }

    private func hellos(_ rig: InboxRig) async -> [InboxQuery] { await rig.inbox.queries.filter { $0.op == "hello" } }
    private func peer(_ rig: InboxRig) -> InboxPeer? { rig.client.store.peer(rig.inbox.aid) }

    @Test func pairingDeclaresTheRingAndRecordsItsTag() async throws {
        let (rig, src) = try await ringRig()
        let h = await hellos(rig)
        #expect(h.count == 1 && h[0].ring?.key == FakeRingSource.s1.key && h[0].features?.contains("ring") == true)
        #expect(await rig.inbox.ringStored?.tag == FakeRingSource.s1.tag)
        #expect(peer(rig)?.declared == InboxWire.declaration(ringTag: FakeRingSource.s1.tag))
        #expect(peer(rig)?.ring?.report == InboxRingReport(state: "armed", tag: FakeRingSource.s1.tag) && peer(rig)?.ring?.notArmedSince == nil)
        #expect(src.armed.last == true)
        // An armed sync does nothing more.
        await rig.sync()
        #expect(await hellos(rig).count == 1)
        #expect(src.armed.last == true)
    }

    @Test func anInboxWithoutRingIsNeverDeclaredTo() async throws {
        let (rig, src) = try await ringRig(on: false)
        await rig.sync()
        await rig.sync()
        let h = await hellos(rig)
        #expect(h.count == 1 && h.allSatisfy { $0.ring == nil && $0.features?.contains("ring") != true })
        #expect(peer(rig)?.declared == InboxWire.declaration && src.reregistered == 0)
    }

    @Test func aNewSecretIsDeclaredAtTheNextSync() async throws {
        let (rig, src) = try await ringRig()
        src.use(key: FakeRingSource.s2.key, url: FakeRingSource.s2.url)
        await rig.sync()
        let h = await hellos(rig)
        #expect(h.count == 2 && h[1].ring?.key == FakeRingSource.s2.key)
        #expect(await rig.inbox.ringStored?.tag == FakeRingSource.s2.tag)
        #expect(src.armed.last == true)
        #expect(peer(rig)?.declared == InboxWire.declaration(ringTag: FakeRingSource.s2.tag))
    }

    @Test func aDeclarationTheInboxLostIsDeclaredAgainOncePerSync() async throws {
        let (rig, src) = try await ringRig()
        await rig.inbox.forgetRing()
        await rig.sync()                                                    // `none` → hello with a new seq in the same sync
        let h = await hellos(rig)
        #expect(h.count == 2 && (h[1].ring?.seq ?? 0) > (h[0].ring?.seq ?? 0))
        #expect(await rig.inbox.ringStored != nil)
        #expect(src.armed.last == true)
        // A report the hello cannot fix (`unsupported`, `error`, `off`) sends nothing.
        for st in ["unsupported", "error", "off"] {
            await rig.inbox.set(ringSync: st)
            await rig.sync()
        }
        #expect(await hellos(rig).count == 2)
        #expect(src.armed.suffix(3) == [false, false, false])
        #expect(peer(rig)?.ring?.notArmedSince != nil)
    }

    @Test func anUnknownRingRegistersAgainThenDeclares() async throws {
        let (rig, src) = try await ringRig()
        await rig.inbox.set(ringSync: "unknown_ring")
        await rig.sync()
        #expect(src.reregistered == 1)
        #expect(await hellos(rig).count == 2)
        await rig.inbox.set(ringSync: .some(nil))
        await rig.sync()
        #expect(src.reregistered == 1)
        #expect(await hellos(rig).count == 2)
        #expect(src.armed.last == true)
    }

    @Test func aStaleOrRefusedTagIsHeldUntilTheRefresh() async throws {
        let (rig, src) = try await ringRig()
        // The phone's counter went back: `stale`; the stored declaration stays and is not the phone's tag any more after a new secret.
        src.use(key: FakeRingSource.s2.key, url: FakeRingSource.s2.url)
        src.rewind()
        await rig.sync()                                                    // redeclare: stale
        #expect(await rig.inbox.ringStored?.tag == FakeRingSource.s1.tag)
        #expect(peer(rig)?.ring?.heldTag == FakeRingSource.s2.tag)
        let n = await hellos(rig).count
        await rig.sync()                                                    // armed with the old tag: held, no hello
        await rig.sync()
        #expect(await hellos(rig).count == n)
        #expect(src.armed.last == false)
        // The registration refresh lifts the hold: the next sync declares again (and the sequence is higher now).
        await rig.client.ringRefresh()
        await rig.sync()
        #expect(await hellos(rig).count == n + 1)
        #expect(await rig.inbox.ringStored?.tag == FakeRingSource.s2.tag)
        #expect(src.armed.last == true)
        // A bad URL is held the same way.
        src.use(key: FakeRingSource.s1.key, url: "https://hub.agentnetwork.org.cn/push/v2/ring")
        await rig.sync()
        #expect(peer(rig)?.ring?.heldTag == InboxRingDecl.tag(key: FakeRingSource.s1.key, url: "https://hub.agentnetwork.org.cn/push/v2/ring"))
        #expect(src.reports.dropLast().last??.state == "bad_url")
        let m = await hellos(rig).count
        await rig.sync()
        #expect(await hellos(rig).count == m)
    }

    @Test func ringsNoLongerWantedAreWithdrawnWithHello() async throws {
        let (rig, src) = try await ringRig()
        src.wanted = false
        await rig.sync()                                                    // the wanted line changed: hello without ring
        let h = await hellos(rig)
        #expect(h.count == 2 && h[1].ring == nil && h[1].features?.contains("ring") != true)
        #expect(await rig.inbox.ringStored == nil)
        #expect(peer(rig)?.declared == InboxWire.declaration)
        await rig.sync()
        #expect(await hellos(rig).count == 2)                               // no report any more: nothing
    }

    @Test func theBackstopSaysHelloAgainAfter24Hours() async throws {
        let (rig, _) = try await ringRig(on: false)
        // The Inbox was updated to 0.4.1 after pairing; the phone learns it at the backstop.
        await rig.inbox.set(ring: true)
        await rig.sync()
        #expect(await hellos(rig).count == 1)
        if var p = peer(rig) { p.ring?.helloAt = Date().addingTimeInterval(-25 * 3600); try rig.client.store.put(p) }
        await rig.sync()                                                    // backstop: hello, which learns `ring`
        #expect(await hellos(rig).count == 2)
        #expect(InboxANetClient.offersRing(try #require(peer(rig))))
        await rig.sync()                                                    // the wanted line now names the tag: declared
        #expect(await hellos(rig).count == 3)
        #expect(await rig.inbox.ringStored?.tag == FakeRingSource.s1.tag)
    }

    @Test func anInboxThatRefusesHelloIsNotAskedAgainAtEverySync() async throws {
        // An Inbox before contract 1.3 refuses `hello` (`bad_op`). With a ring source configured, as in the app, the refusal is recorded
        // and counts for the 24 h backstop, so the following syncs send no `hello`.
        let (rig, _) = try await ringRig(on: false)
        if var p = peer(rig) { p.declared = nil; p.ring = nil; try rig.client.store.put(p) }
        await rig.inbox.refuseHello(Array(repeating: InboxReason.badOp, count: 8))
        let n = await hellos(rig).count
        for _ in 0..<4 { await rig.sync() }
        #expect(await hellos(rig).count == n + 1)
        #expect(peer(rig)?.declared == "refused " + InboxWire.declaration && peer(rig)?.ring?.helloAt != nil)
        // The backstop tries once more after 24 h, and the refusal holds again.
        if var p = peer(rig) { p.ring?.helloAt = Date().addingTimeInterval(-25 * 3600); try rig.client.store.put(p) }
        for _ in 0..<3 { await rig.sync() }
        #expect(await hellos(rig).count == n + 2)
        // A call without an answer is no refusal: tried again at the next sync.
        await rig.inbox.refuseHello(["no_answer"])
        if var p = peer(rig) { p.declared = nil; p.ring = nil; try rig.client.store.put(p) }
        await rig.sync()
        await rig.sync()
        #expect(await hellos(rig).count == n + 4 && peer(rig)?.declared == InboxWire.declaration)
    }

    @Test func aSyncReportsTheInboxesItFetchedEverythingFrom() async throws {
        let (rig, _) = try await ringRig()
        let key = InboxIDs.key(rig.inbox.aid)
        #expect(await rig.sync().synced == [key])
        await rig.inbox.drop(next: 1)
        let failed = await rig.sync()
        #expect(failed.synced.isEmpty && !failed.errors.isEmpty)
        var a = InboxSyncReport(); a.synced = ["a"]
        var b = InboxSyncReport(); b.synced = ["b"]
        a.add(b)
        #expect(a.synced == ["a", "b"])
    }

    @Test func whatTheVaultKnowsOfARingsItem() async throws {
        let (rig, _) = try await ringRig()
        let key = InboxIDs.key(rig.inbox.aid)
        let t = await rig.inbox.startTask(title: "Release")
        let a = await rig.inbox.ask(t, text: "Run npm test", ask: InboxClientTests.ask1, pri: 0)
        let ref = InboxRefs.request(key, a, approval: true)
        #expect(await rig.client.ringItem(ref: ref) == .unknown)                        // not fetched yet: never settled
        await rig.sync()
        #expect(await rig.client.ringItem(ref: ref) == .open)
        #expect(await rig.client.ringItem(ref: InboxRefs.task(key, t)) == .settled)
        #expect(await rig.client.ringItem(ref: InboxRefs.task(key, "t-unknown")) == .unknown)
        #expect(await rig.client.ringItem(ref: "") == .unknown)
        #expect(await rig.inbox.answerFromOtherDevice(a, choice: 1))
        await rig.sync()
        #expect(await rig.client.ringItem(ref: ref) == .settled)
    }

    @Test func noNoticeForAMessageWhoseRingWasDelivered() async throws {
        let (rig, src) = try await ringRig()
        let t = await rig.inbox.startTask(title: "Release")
        let a = await rig.inbox.ask(t, text: "Run npm test", ask: InboxClientTests.ask1)
        let q = await rig.inbox.ask(t, text: "Which channel?", ask: InboxClientTests.question)
        src.markRang(a)
        await rig.sync()
        let posted = rig.notices.posted
        #expect(posted.count == 1 && posted[0].ref == InboxRefs.request(InboxIDs.key(rig.inbox.aid), q, approval: false))
        #expect(posted[0].inbox == rig.inbox.aid && posted[0].message == q && posted[0].form == "question")
        #expect(rig.client.store.request(InboxRefs.request(InboxIDs.key(rig.inbox.aid), a, approval: true))?.state == .open)
    }

    @Test func anAnswerFromARingsBannerWorksBeforeTheSync() async throws {
        let (rig, _) = try await ringRig()
        let key = InboxIDs.key(rig.inbox.aid)
        let a = await rig.inbox.ask(nil, text: "Run npm test", ask: InboxClientTests.ask1)
        let ring = InboxRingAsk(inboxKey: key, id: a, type: "approval", form: "", risk: 1, deny: 1, free: 0, expires: InboxClientTests.ask1.expires)
        let o = await rig.client.answer(ring: ring, .allow(scope: "once", until: nil), surface: .notification)
        #expect(o == .accepted)
        let ref = InboxRefs.request(key, a, approval: true)
        let stub = try #require(rig.client.store.request(ref))
        #expect(stub.state == .answered && stub.fromRing == true && stub.outcome == "allowed")
        #expect(await rig.inbox.answers.last?.choice == 0)
        #expect(rig.notices.withdrawn.contains(ref))
        // The request arrives with the sync: it takes the stub's place, stays answered, and no notice is posted.
        await rig.sync()
        let r = try #require(rig.client.store.request(ref))
        #expect(r.state == .answered && r.fromRing == nil && r.ask?.options == ["Allow once", "Deny"])
        #expect(rig.vault.approvalState(ref) == .allowed && rig.notices.posted.isEmpty)
        // High risk from a banner is refused by the phone's own check; Deny is not.
        let h = await rig.inbox.ask(nil, text: "rm -rf build", ask: InboxClientTests.askHigh)
        let hr = InboxRingAsk(inboxKey: key, id: h, type: "approval", form: "", risk: 2, deny: 1, free: 0, expires: InboxClientTests.askHigh.expires)
        #expect(await rig.client.answer(ring: hr, .allow(scope: "once", until: nil), surface: .notification) == .refused(InboxReason.remoteSurface))
        #expect(rig.client.store.request(InboxRefs.request(key, h, approval: true)) == nil)
        #expect(await rig.client.answer(ring: hr, .decline, surface: .notification) == .accepted)
        // A question's Reply: free text within its limit.
        let q = await rig.inbox.ask(nil, text: "Which channel?", ask: InboxClientTests.question)
        let qr = InboxRingAsk(inboxKey: key, id: q, type: "choice", form: "question", risk: 0, deny: 2, free: 40, expires: InboxClientTests.question.expires)
        #expect(await rig.client.answer(ring: qr, .choose(choice: nil, choices: nil, text: "Beta", values: nil), surface: .notification) == .accepted)
        #expect(await rig.inbox.answers.last?.text == "Beta")
        // An Inbox this phone does not hold, or an expired request: refused, nothing stored.
        let unknown = InboxRingAsk(inboxKey: "ffffffff", id: a, type: "approval", form: "", risk: 1, deny: 1, free: 0, expires: InboxClientTests.ask1.expires)
        #expect(await rig.client.answer(ring: unknown, .decline, surface: .notification) == .refused(InboxReason.unknown))
        let late = InboxRingAsk(inboxKey: key, id: "a-late", type: "approval", form: "", risk: 1, deny: 1, free: 0, expires: Int64(Date().timeIntervalSince1970) - 1)
        #expect(await rig.client.answer(ring: late, .decline, surface: .notification) == .refused(InboxReason.expired))
    }

    @Test func anAnswerFromABannerThatLostCloses() async throws {
        let (rig, _) = try await ringRig()
        let key = InboxIDs.key(rig.inbox.aid)
        let a = await rig.inbox.ask(nil, text: "Run npm test", ask: InboxClientTests.ask1)
        #expect(await rig.inbox.answerFromOtherDevice(a, choice: 1))
        let ring = InboxRingAsk(inboxKey: key, id: a, type: "approval", form: "", risk: 1, deny: 1, free: 0, expires: InboxClientTests.ask1.expires)
        let o = await rig.client.answer(ring: ring, .allow(scope: "once", until: nil), surface: .notification)
        #expect(o == .closed(by: "AA74"))
        // The close was seen: both references of that id are withdrawn, though the Vault never held the request.
        #expect(rig.notices.withdrawn.contains(InboxRefs.request(key, a, approval: true)) && rig.notices.withdrawn.contains(InboxRefs.request(key, a, approval: false)))
    }

    @Test func theCloseOfAnUnknownRequestWithdrawsItsBanners() async throws {
        let (rig, _) = try await ringRig()
        let key = InboxIDs.key(rig.inbox.aid)
        let a = await rig.inbox.ask(nil, text: "Run npm test", ask: InboxClientTests.ask1)
        await rig.sync()
        // Forget it here (as if the sync that brings it had not run yet), then let another device decide it.
        let ref = InboxRefs.request(key, a, approval: true)
        try rig.vault.withLock { try rig.vault.exec("DELETE FROM inbox_requests WHERE id='\(ref)'") }
        #expect(await rig.inbox.answerFromOtherDevice(a, choice: 1))
        await rig.sync()
        #expect(rig.notices.withdrawn.contains(ref) && rig.notices.withdrawn.contains(InboxRefs.request(key, a, approval: false)))
    }

    @Test func aNoticeIsCompleteOnlyWithPreviewsAndTheWholeRequestAlone() async throws {
        let (rig, _) = try await ringRig()
        let key = InboxIDs.key(rig.inbox.aid)
        await rig.client.configure(notifyPolicy: { (true, true) })
        var bare = InboxClientTests.ask1; bare.detail = nil
        let a = await rig.inbox.ask(nil, text: "Bash: npm test", ask: bare)
        let b = await rig.inbox.ask(nil, text: "Write: notes.md", ask: InboxClientTests.ask1)          // its content is in `detail`
        var plan = bare; plan.form = InboxAsk.formPlan
        let c = await rig.inbox.ask(nil, text: "The plan", ask: plan)
        await rig.sync()
        func notice(_ id: String) -> InboxNotice? { rig.notices.posted.last { $0.ref == InboxRefs.request(key, id, approval: true) } }
        #expect(notice(a)?.complete == true && notice(a)?.summary == "Bash: npm test")
        #expect(notice(b)?.complete == false && notice(c)?.complete == false && notice(c)?.form == InboxAsk.formPlan)
        // Previews off: never complete, and no text.
        await rig.client.configure(notifyPolicy: { (true, false) })
        let d = await rig.inbox.ask(nil, text: "Bash: ls", ask: bare)
        await rig.sync()
        #expect(notice(d)?.complete == false && notice(d)?.summary == nil)
        // A failure banner stands for a ring: reposted whatever `bg.remind` says, when the caller says so.
        await rig.client.configure(notifyPolicy: { (false, true) })
        #expect(!(await rig.client.repost(kind: "ask", ref: InboxRefs.request(key, a, approval: true))))
        #expect(await rig.client.repost(kind: "ask", ref: InboxRefs.request(key, a, approval: true), policy: false))
    }

    @Test func failureBannersAreRepostedForWhatIsStillOpen() async throws {
        let (rig, _) = try await ringRig()
        let key = InboxIDs.key(rig.inbox.aid)
        let t = await rig.inbox.startTask(title: "Release")
        let a = await rig.inbox.ask(t, text: "Run npm test", ask: InboxClientTests.ask1, pri: 0)
        await rig.sync()
        #expect(rig.notices.posted.isEmpty)
        let ref = InboxRefs.request(key, a, approval: true)
        #expect(await rig.client.repost(kind: "ask", ref: ref))
        #expect(rig.notices.posted.last?.ref == ref && rig.notices.posted.last?.kind == .approval)
        let tref = InboxRefs.task(key, t)
        #expect(await rig.client.repost(kind: "failed", ref: tref))
        #expect(rig.notices.posted.last?.ref == tref && rig.notices.posted.last?.kind == .result && rig.notices.posted.last?.urgent == true)
        // Decided meanwhile, or unknown here: nothing is posted.
        #expect(await rig.inbox.answerFromOtherDevice(a, choice: 1))
        await rig.sync()
        let n = rig.notices.posted.count
        #expect(!(await rig.client.repost(kind: "ask", ref: ref)))
        #expect(!(await rig.client.repost(kind: "done", ref: InboxRefs.task(key, "t-unknown"))))
        #expect(rig.notices.posted.count == n)
        // Opening a task withdraws its notices.
        await rig.client.opened(taskRef: tref)
        #expect(rig.notices.withdrawn.last == tref)
    }
}

@MainActor @Suite(.serialized) struct InboxListLiveTests {
    @MainActor
    private func eventually(_ timeout: Double = 3, _ cond: () async -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if await cond() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return await cond()
    }

    @Test func theListIsFollowedWhileVisibleWithItsOwnSlot() async throws {
        let rig = try InboxRig()
        await rig.inbox.set(contract: "1.3")
        try await rig.pair()
        await rig.client.setLivePauseScale(0.01)
        #expect(await rig.client.listLive.isEmpty)                                         // not visible
        rig.center.setForeground(true)
        #expect(await eventually { await rig.client.listLive == [rig.inbox.aid] })
        #expect(await eventually { await rig.inbox.queries.contains { $0.op == "sessions" && $0.waitS == InboxWire.maxWaitS && $0.cursor != nil } })
        // A session started on the computer appears without a refresh.
        let s = await rig.inbox.startSession(prompt: "Fix the login timeout")
        let ref = InboxRefs.session(InboxIDs.key(rig.inbox.aid), s.session)
        #expect(await eventually { rig.client.store.session(ref) != nil })
        let lists = await rig.inbox.queries.filter { $0.op == "sessions" && $0.waitS != nil }
        #expect(lists.allSatisfy { $0.roots == true })                                       // subtasks in effect: roots only
        rig.center.setForeground(false)
        #expect(await eventually { await rig.client.listLive.isEmpty })
        #expect(await eventually { await rig.inbox.waitingNow == 0 })
    }

    @Test func anInboxWithoutLiveHasNoListLoop() async throws {
        let rig = try InboxRig()
        try await rig.pair()                                                                 // contract 1.2
        rig.center.setForeground(true)
        try? await Task.sleep(nanoseconds: 100_000_000)
        #expect(await rig.client.listLive.isEmpty)
        #expect(await rig.inbox.queries.filter { $0.waitS != nil }.isEmpty)
        rig.center.setForeground(false)
    }

    @Test func removingTheInboxStopsItsLoop() async throws {
        let rig = try InboxRig()
        await rig.inbox.set(contract: "1.3")
        try await rig.pair()
        await rig.client.setLivePauseScale(0.01)
        rig.center.setForeground(true)
        #expect(await eventually { await rig.client.listLive == [rig.inbox.aid] })
        await rig.center.remove(rig.inbox.aid)
        #expect(await eventually { await rig.client.listLive.isEmpty })
        rig.center.setForeground(false)
    }
}
