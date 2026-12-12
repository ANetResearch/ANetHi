import ANetWire
import Foundation
import Security
import Testing
@testable import ANetNotify

/// An in-memory keychain behind the shim; records the access group of every query.
final class FakeKeychain: @unchecked Sendable {
    private let lock = NSLock()
    var items: [String: Data] = [:]
    var groups: Set<String> = []
    var failWith: OSStatus?
    var shim: SharedKeychainShim {
        SharedKeychainShim(
            add: { [self] q in lock.withLock {
                if let f = failWith { return f }
                note(q)
                let k = q[kSecAttrAccount as String] as! String
                if items[k] != nil { return errSecDuplicateItem }
                items[k] = (q[kSecValueData as String] as! Data); return errSecSuccess } },
            update: { [self] q, a in lock.withLock {
                note(q)
                items[q[kSecAttrAccount as String] as! String] = (a[kSecValueData as String] as! Data); return errSecSuccess } },
            copy: { [self] q in lock.withLock {
                if let f = failWith { return (f, nil) }
                note(q)
                guard let d = items[q[kSecAttrAccount as String] as! String] else { return (errSecItemNotFound, nil) }
                return (errSecSuccess, d) } },
            delete: { [self] q in lock.withLock { note(q); items[q[kSecAttrAccount as String] as! String] = nil; return errSecSuccess } },
            list: { [self] q in lock.withLock { note(q); return items.isEmpty ? (errSecItemNotFound, []) : (errSecSuccess, Array(items.keys)) } })
    }
    private func note(_ q: NSDictionary) { if let g = q[kSecAttrAccessGroup as String] as? String { groups.insert(g) } }
}

func utcName(day: UInt64) -> String {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let c = cal.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: Double(day) * 86400))
    return String(format: "epoch.%04d%02d%02d", c.year!, c.month!, c.day!)
}

@Suite struct SharedKeyStoreTests {
    @Test func putUpdatesAndUsesTheAccessGroup() throws {
        let kc = FakeKeychain()
        let s = SharedKeyStore(accessGroup: "TEAM.chat.anet.hi.shared", shim: kc.shim)
        try s.put("sign.current", Data(repeating: 1, count: 32))
        try s.put("sign.current", Data(repeating: 2, count: 32))              // duplicate -> update
        #expect(try s.get("sign.current") == Data(repeating: 2, count: 32))
        #expect(try s.get("missing") == nil)
        #expect(try s.names(prefix: "sign") == ["sign.current"])
        try s.wipe()
        #expect(try s.names().isEmpty)
        #expect(kc.groups == ["TEAM.chat.anet.hi.shared"])
    }

    @Test func statusMapping() {
        let kc = FakeKeychain()
        let s = SharedKeyStore(accessGroup: nil, shim: kc.shim)
        kc.failWith = errSecInteractionNotAllowed
        #expect(throws: SharedKeyError.protectedDataUnavailable) { _ = try s.get("x") }
        kc.failWith = errSecMissingEntitlement
        #expect(throws: SharedKeyError.missingEntitlement) { try s.put("x", Data([1])) }
        kc.failWith = -12345
        #expect(throws: SharedKeyError.status(-12345)) { _ = try s.get("x") }
        #expect(kc.groups.isEmpty)           // nil group: the process default, no kSecAttrAccessGroup in the query
    }
}

@Suite struct KeyMirrorTests {
    final class Source: @unchecked Sendable { var items: [String: Data] = [:]; var locked = false }

    func source(_ s: Source) -> SecretSource {
        SecretSource(get: { n in if s.locked { throw SharedKeyError.protectedDataUnavailable }; return s.items[n] },
                     names: { p in if s.locked { throw SharedKeyError.protectedDataUnavailable }; return s.items.keys.filter { $0.hasPrefix(p) }.sorted() })
    }

    @Test func syncCopiesOnlyWhatTheExtensionNeeds() throws {
        let src = Source()
        src.items = ["sign.current": Data(repeating: 1, count: 32), "epoch.20261203": Data(repeating: 2, count: 32), "epoch.20261204": Data(repeating: 3, count: 32),
                     "rs": Data(repeating: 9, count: 32), "k1": Data(repeating: 8, count: 32), "mbox": Data(repeating: 7, count: 60), "node.install": Data(repeating: 6, count: 16)]
        let kc = FakeKeychain()
        let dst = SharedKeyStore(accessGroup: "g", shim: kc.shim)
        let r = try KeyMirror.sync(from: source(src), to: dst)
        #expect(r == .init(copied: 3, removed: 0, unchanged: 0))
        #expect(try dst.names() == ["epoch.20261203", "epoch.20261204", "sign.current"])      // no rs, k0/k1, mbox, install id
        #expect(try KeyMirror.sync(from: source(src), to: dst) == .init(copied: 0, removed: 0, unchanged: 3))
        // rotation of the signing key and a pruned epoch key
        src.items["sign.current"] = Data(repeating: 5, count: 32); src.items["epoch.20261203"] = nil
        #expect(try KeyMirror.sync(from: source(src), to: dst) == .init(copied: 1, removed: 1, unchanged: 1))
        #expect(try dst.get("sign.current") == Data(repeating: 5, count: 32))
        // a locked source leaves the shared copy as it was
        src.locked = true
        #expect(throws: SharedKeyError.protectedDataUnavailable) { _ = try KeyMirror.sync(from: source(src), to: dst) }
        #expect(try dst.names() == ["epoch.20261204", "sign.current"])
    }

    @Test func dayNames() {
        #expect(KeyMirror.day(name: "epoch.19700101") == 0)
        #expect(KeyMirror.day(name: "epoch.20261203") == 20_790)
        #expect(KeyMirror.day(name: "epoch.2026120") == nil && KeyMirror.day(name: "sign.current") == nil && KeyMirror.day(name: "epoch.20261303") == nil)
    }
}

/// A scripted hub: answers `/relay/poll` with envelopes sealed to the phone, checks the signature headers the way the hub does.
final class FakeHubHTTP: NotifyHTTP, @unchecked Sendable {
    let phonePub: [UInt8], aid: String, hubAID: String
    var envelopes: [[UInt8]] = []
    var staleOnce = false
    var requests: [(url: URL, headers: [String: String], body: [UInt8])] = []
    var status = 200
    init(phonePub: [UInt8], aid: String, hubAID: String) { self.phonePub = phonePub; self.aid = aid; self.hubAID = hubAID }
    func post(_ url: URL, headers: [String: String], body: [UInt8], timeout: TimeInterval) async throws -> (status: Int, body: [UInt8]) {
        requests.append((url, headers, body))
        if staleOnce { staleOnce = false; return (401, Array(#"{"reason":"ts_stale","floor":5000000000000}"#.utf8)) }
        if status != 200 { return (status, Array(#"{"reason":"unauthorized"}"#.utf8)) }
        // signature as the hub verifies it
        let ts = UInt64(headers["X-ANet-TS"] ?? "0") ?? 0
        let pre = RelayAuth.preimageV2(action: "poll", aid: aid, hubAID: hubAID, ts: ts, method: "POST", pathAndQuery: url.path, body: body)
        let ok = Ed25519.verify(pub: phonePub, message: pre, sig: RelayAuth.decodeSig(headers["X-ANet-Sig"] ?? "") ?? [])
        guard ok else { return (401, Array(#"{"reason":"unauthorized"}"#.utf8)) }
        let msgs = envelopes.enumerated().map { (i, e) in #"{"id":\#(i + 1),"envelope":"\#(B64URL.encode(e))","accepted_at":1}"# }
        return (200, Array(#"{"messages":[\#(msgs.joined(separator: ","))],"more":false}"#.utf8))
    }
}

@Suite struct MailPeekTests {
    static let now: UInt64 = 1_767_229_200_000
    let phoneSeed = [UInt8](repeating: 4, count: 32)
    let phoneAID = "bafyreibgtk5ei4nbd2vho4ty7ws3z3ovqq243iu2pcjixu7bgdvqz67wdm"
    let peerAID = "bafyreihq42j7esljj5drxgieudh2ar4gsspogpejmdxmg4nezfa3twdmke"
    let hubAID = "bafyreib2rxk3rybk3aobmv5cjuql3bw2b2xhl5hrdkqmp4oqkuvdd3rkzq"

    func seal(_ type: String, to ek: EncKeyPair, from: String? = nil, outerExp: Bool = false, body: [UInt8]? = nil) throws -> [UInt8] {
        var i = SealedInner()
        i.from = from ?? peerAID; i.to = phoneAID; i.type = type; i.ix = "ix1"; i.mid = [UInt8](repeating: 1, count: 16)
        i.ts = Self.now; i.exp = Self.now + 60_000; i.body = body ?? Array("secret text".utf8)
        let s = try Envelope.seal(inner: i, to: ek.pub, signer: { (try Ed25519.sign(seed: [UInt8](repeating: 8, count: 32), message: $0), 0) }, random: SystemRandom(),
                                  outerExp: outerExp ? i.exp : 0)
        return try Envelope.setAccess(s.envelope, .kind0)
    }

    func fixture(types: [String] = [MessageType.result]) throws -> (peek: MailPeek, http: FakeHubHTTP, store: SharedKeyStore) {
        let day = Limits.dayMS, nb = Self.now / day * day
        let ek = try EncKeyPair.derive(ikm: [UInt8](repeating: 3, count: 32), notBefore: nb, notAfter: nb + day)
        let store = SharedKeyStore(accessGroup: nil, shim: FakeKeychain().shim)
        try store.put(utcName(day: nb / day), Data(ek.sk)); try store.put("sign.current", Data(phoneSeed))
        let http = FakeHubHTTP(phonePub: try Ed25519.publicKey(seed: phoneSeed), aid: phoneAID, hubAID: hubAID)
        http.envelopes = try types.map { try seal($0, to: ek) }
        let snap = NotifySnapshot(aid: phoneAID, hubURL: "https://hub.example.org", hubAID: hubAID, keyStateSeq: 1, peers: [peerAID: "Office computer"])
        let peek = MailPeek(snapshot: snap, signSeed: phoneSeed, ring: try KeyMirror.ring(from: store), http: http, now: { Self.now })
        return (peek, http, store)
    }

    @Test func opensEnvelopesAndNeverAcks() async throws {
        let (peek, http, _) = try fixture(types: [MessageType.result, MessageType.delegate])
        let got = try await peek.peek(deadline: Date().addingTimeInterval(20))
        #expect(got == [PeekedMessage(kind: .result, fromAID: peerAID), PeekedMessage(kind: .task, fromAID: peerAID)])
        #expect(http.requests.count == 1 && http.requests[0].url.path == "/relay/poll" && http.requests[0].url.host == "hub.example.org")
        #expect(http.requests.allSatisfy { $0.url.path != "/relay/ack" })
        #expect(String(decoding: http.requests[0].body, as: UTF8.self) == #"{"limit":20}"#)
        #expect(http.requests[0].headers["X-ANet-Seq"] == "1" && http.requests[0].headers["X-ANet-AID"] == phoneAID)
    }

    /// A capability call's delegation body, as an ANet Inbox's node sends one (the signature is not checked by the extension).
    func callBody(_ capability: String, args: String) throws -> [UInt8] {
        let doc = TaskDoc(tasks: [TaskEntry(intent: TaskIntent(body: "invoke capability " + capability),
                                            requires: [TaskRequire(id: capability, type: "capability", necessity: "must")],
                                            contexts: [TaskContext(key: "args", value: args, format: "json")])])
        let req = DelegateReq(taskDoc: try doc.marshal(), envelope: SigEnvelope(signerAID: peerAID, keyStateSeq: 0, sig: [UInt8](repeating: 7, count: 64)),
                              interactionID: "ix1")
        return try req.marshal()
    }

    @Test func anInboxWakeIsNeverAnnouncedAsATask() async throws {
        // Phase 4.4: an Inbox's wake holds nothing to show; another call of the same Inbox is still a task to the extension.
        let (peek, http, _) = try fixture()
        let day = Limits.dayMS, nb = Self.now / day * day
        let ek = try EncKeyPair.derive(ikm: [UInt8](repeating: 3, count: 32), notBefore: nb, notAfter: nb + day)
        http.envelopes = [try seal(MessageType.delegate, to: ek, body: try callBody("message.send/1", args: #"{"kind":"wake","n":4}"#))]
        let got = try await peek.peek(deadline: Date().addingTimeInterval(20))
        #expect(got == [PeekedMessage(kind: .other, fromAID: peerAID)])
        #expect(NotifyText.plan(got, peers: [peerAID: "Office computer"]) == .generic)
        http.envelopes = [try seal(MessageType.delegate, to: ek, body: try callBody("message.send/1", args: #"{"kind":"text","text":"hi"}"#))]
        #expect(try await peek.peek(deadline: Date().addingTimeInterval(20)) == [PeekedMessage(kind: .task, fromAID: peerAID)])
    }

    @Test func plainTextNeverLeavesTheEnvelope() async throws {
        let (peek, _, _) = try fixture()
        let got = try await peek.peek(deadline: Date().addingTimeInterval(20))
        let s = String(describing: got) + String(describing: NotifyText.plan(got, peers: [peerAID: "Office computer"]))
        #expect(!s.contains("secret text"))
    }

    @Test func staleFloorIsRetriedOnceAboveIt() async throws {
        let (peek, http, _) = try fixture()
        http.staleOnce = true
        let got = try await peek.peek(deadline: Date().addingTimeInterval(20))
        #expect(got.count == 1 && http.requests.count == 2)
        #expect(UInt64(http.requests[1].headers["X-ANet-TS"]!)! == 5_000_000_000_001)
    }

    @Test func failuresSayWhy() async throws {
        var (peek, http, _) = try fixture()
        http.status = 401
        await #expect(throws: PeekError.hub(401, "unauthorized")) { _ = try await peek.peek(deadline: Date().addingTimeInterval(20)) }
        await #expect(throws: PeekError.deadline) { _ = try await peek.peek(deadline: Date().addingTimeInterval(0.5)) }
        peek.ring = [:]
        await #expect(throws: PeekError.noKeys) { _ = try await peek.peek(deadline: Date().addingTimeInterval(20)) }
    }

    @Test func envelopeForAnotherKeyIsSkipped() async throws {
        var (peek, http, _) = try fixture()
        let other = try EncKeyPair.derive(ikm: [UInt8](repeating: 9, count: 32), notBefore: Self.now / Limits.dayMS * Limits.dayMS, notAfter: Self.now / Limits.dayMS * Limits.dayMS + Limits.dayMS)
        http.envelopes.append(try seal(MessageType.message, to: other))
        peek.http = http
        let got = try await peek.peek(deadline: Date().addingTimeInterval(20))
        #expect(got.count == 1)
    }
}

@Suite struct NotifyTextTests {
    let a = "aid-a", b = "aid-b"
    let peers = ["aid-a": "Office computer", "aid-b": "Laptop"]

    @Test func plans() {
        #expect(NotifyText.plan([], peers: peers) == .init(title: .app, body: .generic))
        #expect(NotifyText.plan([.init(kind: .other, fromAID: a)], peers: peers) == .init(title: .app, body: .generic))
        #expect(NotifyText.plan([.init(kind: .result, fromAID: a)], peers: peers) == .init(title: .peer("Office computer"), body: .kind(.result)))
        #expect(NotifyText.plan([.init(kind: .message, fromAID: a), .init(kind: .message, fromAID: a)], peers: peers) == .init(title: .peer("Office computer"), body: .kind(.message)))
        #expect(NotifyText.plan([.init(kind: .message, fromAID: a), .init(kind: .result, fromAID: a)], peers: peers) == .init(title: .peer("Office computer"), body: .many(2)))
        #expect(NotifyText.plan([.init(kind: .message, fromAID: a), .init(kind: .result, fromAID: b)], peers: peers) == .init(title: .app, body: .many(2)))
        // an unknown sender is never named
        #expect(NotifyText.plan([.init(kind: .task, fromAID: "stranger")], peers: peers) == .init(title: .app, body: .generic))
        // long names are cut
        #expect(NotifyText.plan([.init(kind: .task, fromAID: a)], peers: [a: String(repeating: "x", count: 100)]).title == .peer(String(repeating: "x", count: 40)))
    }

    @Test func wordsInBothLanguages() {
        let r = NotifyPlan(title: .peer("Office computer"), body: .kind(.result))
        #expect(NotifyStrings.content(r, language: "en").body == "Sent you a result")
        #expect(NotifyStrings.content(r, language: "zh-Hans").body == "发来了结果")
        #expect(NotifyStrings.content(r, language: nil).title == "Office computer")
        #expect(NotifyStrings.content(.init(title: .app, body: .generic), language: "zh-Hans") == ("ANet Hi", "有新动态"))
        #expect(NotifyStrings.content(.init(title: .app, body: .many(3)), language: "en").body == "3 new messages")
        #expect(NotifyStrings.content(.init(title: .app, body: .many(3)), language: "zh-Hans").body == "3 条新消息")
        for k in ["task", "message", "result", "status"] {
            let key = PeekedMessage.Kind(rawValue: k)!
            let en = NotifyStrings.content(.init(title: .app, body: .kind(key)), language: "en").body
            #expect(!en.hasPrefix("notify."), "\(k)")
        }
    }
}

@Suite struct SnapshotTests {
    @Test func roundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("snap-\(UUID().uuidString).json")
        let s = NotifySnapshot(aid: "a", hubURL: "https://h", hubAID: "h", keyStateSeq: 1, peers: ["p": "Name"], updatedAt: Date(timeIntervalSince1970: 100))
        try s.write(to: url)
        #expect(NotifySnapshot.read(from: url) == s)
        NotifySnapshot.remove(at: url)
        #expect(NotifySnapshot.read(from: url) == nil)
    }
}

/// A hub that never answers within the test: the extension must still deliver.
final class SlowHTTP: NotifyHTTP, @unchecked Sendable {
    func post(_ url: URL, headers: [String: String], body: [UInt8], timeout: TimeInterval) async throws -> (status: Int, body: [UInt8]) {
        try await Task.sleep(for: .seconds(30))
        return (200, [])
    }
}

@Suite struct NotifyRunTests {
    let fx = MailPeekTests()

    func files(_ store: SharedKeyStore, peers: [String: String]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("run-\(UUID().uuidString).json")
        try NotifySnapshot(aid: fx.phoneAID, hubURL: "https://hub.example.org", hubAID: fx.hubAID, keyStateSeq: 1, peers: peers, updatedAt: Date()).write(to: url)
        return url
    }

    @Test func namesTheSenderAndTheKindInTheAppsLanguage() async throws {
        let (_, http, store) = try fx.fixture(types: [MessageType.result])
        let url = try files(store, peers: [fx.peerAID: "Office computer"])
        let en = await NotifyRun.run(snapshotURL: url, keys: store, http: http, language: "en", deadline: Date().addingTimeInterval(20), now: { MailPeekTests.now })
        #expect(en == .init(title: "Office computer", body: "Sent you a result", detail: .opened(1)))
        let zh = await NotifyRun.run(snapshotURL: url, keys: store, http: http, language: "zh-Hans", deadline: Date().addingTimeInterval(20), now: { MailPeekTests.now })
        #expect(zh.title == "Office computer" && zh.body == "发来了结果")
    }

    @Test func everyFailureEndsInTheGenericText() async throws {
        let (_, http, store) = try fx.fixture()
        let url = try files(store, peers: [:])
        let far = Date().addingTimeInterval(20)
        // no snapshot at all
        var o = await NotifyRun.run(snapshotURL: nil, keys: store, http: http, language: "en", deadline: far)
        #expect(o == .init(title: "ANet Hi", body: "You have new activity", detail: .generic("no_snapshot")))
        // hub refuses
        http.status = 401
        o = await NotifyRun.run(snapshotURL: url, keys: store, http: http, language: "zh-Hans", deadline: far, now: { MailPeekTests.now })
        #expect(o.body == "有新动态" && o.detail == .generic("hub_401"))
        // keys removed (sign-out) or never shared
        try store.wipe()
        o = await NotifyRun.run(snapshotURL: url, keys: store, http: http, language: "en", deadline: far)
        #expect(o.detail == .generic("no_keys"))
        // the phone is locked before first unlock / the build has no keychain group
        let kc = FakeKeychain(); kc.failWith = errSecInteractionNotAllowed
        o = await NotifyRun.run(snapshotURL: url, keys: SharedKeyStore(accessGroup: nil, shim: kc.shim), http: http, language: "en", deadline: far)
        #expect(o.detail == .generic("locked"))
        kc.failWith = errSecMissingEntitlement
        o = await NotifyRun.run(snapshotURL: url, keys: SharedKeyStore(accessGroup: nil, shim: kc.shim), http: http, language: "en", deadline: far)
        #expect(o.detail == .generic("entitlement"))
    }

    @Test func neverWaitsPastTheBudget() async throws {
        let (_, _, store) = try fx.fixture()
        let url = try files(store, peers: [:])
        let t0 = Date()
        let o = await NotifyRun.run(snapshotURL: url, keys: store, http: SlowHTTP(), language: "en", deadline: Date().addingTimeInterval(2.5), now: { MailPeekTests.now })
        #expect(o.detail == .generic("timeout") && o.body == "You have new activity")
        #expect(Date().timeIntervalSince(t0) < 4)
    }

    @Test func unknownSenderIsNeverNamed() async throws {
        let (_, http, store) = try fx.fixture(types: [MessageType.message])
        let url = try files(store, peers: ["someone-else": "Not this one"])
        let o = await NotifyRun.run(snapshotURL: url, keys: store, http: http, language: "en", deadline: Date().addingTimeInterval(20), now: { MailPeekTests.now })
        #expect(o.title == "ANet Hi" && o.body == "You have new activity")
    }
}
