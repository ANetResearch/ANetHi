import Foundation
import Testing
@testable import ANetWire

/// Connectivity v2 (hub wire 4) vectors of ANetCore v0.17.1 (Appendix A and golden/testdata), copied by
/// scripts/sync-vectors-v4.sh into Vectors/v017/.
@Suite struct V4WireTests {
    @Test func v017FilesMatchTheirRecordedHashes() throws {
        let lines = String(decoding: try Vec.data("v017/VERSION"), as: UTF8.self).split(separator: "\n").map(String.init)
        #expect(lines.first == "ANetCore v0.17.1")
        var n = 0
        for l in lines.dropFirst() {
            let parts = l.components(separatedBy: "  ")
            #expect(parts.count == 2, "\(l)")
            #expect(hexs(sha256(try Vec.data("v017/" + parts[1]))) == parts[0], "\(parts[1]) changed")
            n += 1
        }
        #expect(n == 10)
    }

    // MARK: PUSH-1 and STANDBY-1

    @Test func push1() throws {
        let v = try Vec.json("v017/vec-push-1.json")
        let url = try #require(URL(string: v.str("dialled_url")))
        #expect(PushSub.authority(of: url) == v.str("authority"))
        let nonce = hx(v.str("nonce"))
        #expect(B64URL.encode(nonce) == v.str("nonce_b64url"))
        #expect(hexs(try #require(PushSub.body(nonce: nonce, authority: v.str("authority")))) == v.str("body_hex"))
        let pre = try #require(PushSub.preimage(aid: v.str("aid"), pinnedHubAID: v.str("hub_aid"), ts: v.int("ts"), nonce: nonce, authority: v.str("authority")))
        #expect(String(decoding: pre, as: UTF8.self) == v.str("preimage"))
        let pub = try Ed25519.publicKey(seed: seedFor(label: v.str("signer_label")))
        #expect(hexs(pub) == v.str("signer_pub"))
        let sig = hx(v.str("sig"))
        #expect(Ed25519.verify(pub: pub, message: pre, sig: sig))
        #expect(B64URL.encode(sig) == v.str("sig_b64url"))
        // the frame this node writes is the vector's frame byte for byte, and a valid node frame of the push channel
        let frame = PushNodeFrame.sub(aid: v.str("aid"), seq: 0, ts: v.int("ts"), authority: v.str("authority"), sig: sig, after: 0)
        #expect(String(decoding: frame, as: UTF8.self) == v.str("sub_frame"))
        #expect(try WSFrame.validate(WSFrame.push, from: .node, frame).t == "sub")
        // a signature for another hub's AID or another authority is a different preimage (SR-1)
        let other = try #require(PushSub.preimage(aid: v.str("aid"), pinnedHubAID: v.str("aid"), ts: v.int("ts"), nonce: nonce, authority: v.str("authority")))
        #expect(!Ed25519.verify(pub: pub, message: other, sig: sig))
        let otherAuth = try #require(PushSub.preimage(aid: v.str("aid"), pinnedHubAID: v.str("hub_aid"), ts: v.int("ts"), nonce: nonce, authority: "hub.agentnetwork.org.cn"))
        #expect(!Ed25519.verify(pub: pub, message: otherAuth, sig: sig))
        #expect(PushSub.body(nonce: Array(nonce.dropLast()), authority: v.str("authority")) == nil)
    }

    @Test func standby1() throws {
        let v = try Vec.json("v017/vec-standby-1.json")
        #expect(RelayAction.isValid(v.str("action")))
        let pre = RelayAuth.preimageV2(action: RelayAction.standby, aid: v.str("aid"), hubAID: v.str("hub_aid"), ts: v.int("ts"), method: v.str("method"),
                                       pathAndQuery: v.str("path"), body: hx(v.str("body_hex")))
        #expect(String(decoding: pre, as: UTF8.self) == v.str("preimage"))
        let pub = try Ed25519.publicKey(seed: seedFor(label: v.str("signer_label")))
        #expect(Ed25519.verify(pub: pub, message: pre, sig: hx(v.str("sig"))))
    }

    @Test func wire4Actions() {
        for a in ["push", "peer_token", "standby", "standby_leave", "fed_peer_admit", "fed_peer_ban", "fed_standby_bucket", "fed_roster", "fed_events"] {
            #expect(RelayAction.isValid(a), "\(a)")
        }
        #expect(!RelayAction.isValid("peer_admit"))       // redemption is anonymous: no such action (4.2.6)
        #expect(Limits.wireVersion == 4)
    }

    @Test func authorities() throws {
        let cases: [(String, String?)] = [
            ("https://hub.agentnetwork.org.cn", "hub.agentnetwork.org.cn"),
            ("https://hub.agentnetwork.org.cn:443/x", "hub.agentnetwork.org.cn"),
            ("wss://HUB.agentnetwork.org.cn:8443/v4/push", "hub.agentnetwork.org.cn:8443"),
            ("http://127.0.0.1:18088", "127.0.0.1:18088"),
            ("http://127.0.0.1", "127.0.0.1:80"),
            ("wss://[2001:DB8::7]:8443/", "[2001:db8::7]:8443"),
            ("https://user@hub.example", nil),
            ("ftp://hub.example", nil),
        ]
        for (u, want) in cases { #expect(PushSub.authority(of: URL(string: u)!) == want, "\(u)") }
        for ok in ["hub.agentnetwork.org.cn", "hub.agentnetwork.org.cn:8443", "127.0.0.1:18088", "[2001:db8::7]", "[2001:db8::7]:1"] {
            #expect(PushSub.validAuthority(ok), "\(ok)")
        }
        for bad in ["", "Hub.example", "hub.example:443", "hub.example:0", "hub.example:080", "hub.example:", "01.2.3.4", "1.2.3", "[2001:DB8::7]",
                    "[2001:db8:0:0:0:0:0:7]", "[::ffff:1.2.3.4]", "hub.example/x", "a_b.example", String(repeating: "a", count: 256)] {
            #expect(!PushSub.validAuthority(bad), "\(bad)")
        }
    }

    // MARK: PeerCred and Grant keys

    @Test func peercred1() throws {
        let v = try Vec.json("v017/vec-peercred-1.json")
        for c in v.arr("valid") {
            let raw = hx(c.str("hex"))
            let p = try PeerCred.decode(raw)
            #expect(hexs(p.id) == v.str("endpoint"), cm(c.str("name")))
            #expect(p.relay == (c["relay"] as? String), cm(c.str("name")))
            #expect(p.direct.map(hexs) == (c["direct"] as? [String] ?? []), cm(c.str("name")))
            #expect(p.exp == c.int("exp"), cm(c.str("name")))
            #expect(try p.marshal() == raw, cm(c.str("name")))
            #expect(raw.count <= PeerCred.maxLen)
        }
        let invalid = v.arr("invalid")
        #expect(invalid.count >= 25)
        for c in invalid {
            #expect(throws: WireError.self, cm(c.str("name"))) { _ = try PeerCred.decode(hx(c.str("hex"))) }
        }
        let v2 = try Vec.json("v017/vec-peercred-2.json")
        let p2 = try PeerCred.decode(hx(v2.str("hex")))
        #expect(p2.relay == v2.str("relay") && p2.direct.isEmpty && p2.exp == v2.int("exp") && hexs(p2.id) == v2.str("endpoint"))
        #expect(hx(v2.str("hex")).count == 89)
        #expect(hx(v.arr("valid")[0].str("hex")).count == 116)
    }

    @Test func relayURLRules() throws {
        for ok in ["https://hub.agentnetwork.org.cn:8443/", "https://relay.example/", "https://a-b.example:1/"] { try PeerCred.validRelayURL(ok, pinned: false) }
        for ok in ["https://192.0.2.1:8443/", "https://[2001:db8::1]:8443/"] { try PeerCred.validRelayURL(ok, pinned: true) }
        for bad in ["https://192.0.2.1:8443/", "https://[2001:db8::1]/", "http://relay.example/", "https://relay.example", "https://relay.example/x",
                    "https://u@relay.example/", "https://relay.example/?q", "https://Relay.example/", "https://relay.example:0/", "https://relay.example:/",
                    "https://[2001:db8:0::1]/"] {
            #expect(throws: WireError.self, cm(bad)) { try PeerCred.validRelayURL(bad, pinned: bad.contains("[2001:db8:0::1]")) }
        }
    }

    @Test func grantKey8() throws {
        let hub = "bafyreicg3paeuo2nt4n575adgnovtr2y7aizti7643fxhk6zbmiaaa7q7y"
        for f in ["v017/vec-grant-key8-1.json", "v017/vec-grant-key8-2.json"] {
            let v = try Vec.json(f)
            let aids = v["aids"] as? [String] ?? []
            #expect(try Grant.decodeMbox(hx(v.str("hex")), home: hub) == aids, cm(f))
            #expect(hexs(try CoreDet.encodeBytes(.array(aids.map { .text($0) }))) == v.str("hex"), cm(f))
        }
        #expect(hx(try Vec.json("v017/vec-grant-key8-1.json").str("hex")).count == 62)
    }

    /// GRANT-2: every grant decodes and is kept by `Grant.check` for a message from the issuer; every case fails at its step.
    @Test func grant2() throws {
        let v = try Vec.json("v017/vec-grant-2.json")
        let mb = v.obj("mbox")
        let mpub = try Ed25519.publicKey(seed: seedFor(label: mb.str("seed_label")))
        #expect(hexs(mpub) == mb.str("pub"))
        let keys = EncKeySet(aid: v.str("issuer"), seq: 1, keys: [], issuedAt: v.int("now"), mbox: Mbox(epoch: mb.int("epoch"), pub: mpub))
        func inner(_ grant: [UInt8], ts: UInt64) -> SealedInner {
            var i = SealedInner(); i.from = v.str("issuer"); i.ix = v.str("ix"); i.ts = ts; i.grant = grant
            return i
        }
        let grants = v.arr("grants")
        #expect(grants.count == 7)
        for g in grants {
            let raw = hx(g.str("grant"))
            let (got, body) = try Grant.check(inner(raw, ts: v.int("ts")), keys: keys, now: v.int("now"))
            #expect(hexs(body.holder) == g.obj("cap_body").str("holder"), cm(g.str("name")))
            #expect(got.home == g.str("home"), cm(g.str("name")))
            #expect(got.mbox == (g["mbox"] as? [String]), cm(g.str("name")))
            #expect(got.peer.map { hexs(try! $0.marshal()) } == (g["peer"] as? String), cm(g.str("name")))
            #expect(got.pay == (g["pay"] as? Bool), cm(g.str("name")))
            #expect(got.hadP2P == (g["p2p"] != nil), cm(g.str("name")))
            #expect(got.carriesV2Keys == (g["mbox"] != nil || g["peer"] != nil), cm(g.str("name")))
        }
        let cases = v.arr("cases")
        #expect(cases.count >= 30)
        for c in cases {
            let step = c.str("step")
            do {
                _ = try Grant.check(inner(hx(c.str("grant")), ts: c.int("ts")), keys: keys, now: c.int("now"))
                #expect(step.isEmpty, cm("\(c.str("name")): kept, want a failure at \(step)"))
            } catch let w as WireError {
                #expect(w.reason == "access-invalid", cm(c.str("name")))
                #expect(w.detail.hasPrefix(step + ":") && !step.isEmpty, cm("\(c.str("name")): \(w.detail), want step \(step)"))
            }
        }
        // the key set must be the sender's, at the capability's epoch
        let first = hx(grants[0].str("grant"))
        let otherAID = EncKeySet(aid: v.str("ix"), seq: 1, keys: [], issuedAt: 0, mbox: keys.mbox)
        #expect(throws: WireError("access-invalid", "keys: no verified key set of the sender")) { _ = try Grant.check(inner(first, ts: v.int("ts")), keys: otherAID, now: v.int("now")) }
        let epoch2 = EncKeySet(aid: v.str("issuer"), seq: 1, keys: [], issuedAt: 0, mbox: Mbox(epoch: 2, pub: mpub))
        do { _ = try Grant.check(inner(first, ts: v.int("ts")), keys: epoch2, now: v.int("now")); Issue.record("epoch 2 accepted") }
        catch let w as WireError { #expect(w.detail.hasPrefix("epoch:")) }
    }

    @Test func p2pAddressRule() {
        for ok in ["192.0.2.10:4710", "[2001:db8::1]:1", "host.example:65535", "h:1"] { #expect((try? Grant.checkP2PAddr(ok)) != nil, "\(ok)") }
        for bad in ["host", ":80", "host:0", "host:65536", "2001:db8::1:80", "[h]x:1", "host:+1", "host:", String(repeating: "a", count: 261) + ":1"] {
            #expect((try? Grant.checkP2PAddr(bad)) == nil, "\(bad)")
        }
    }

    @Test func ipv6Canonical() {
        let ok = ["2001:db8::7", "::1", "::", "1::", "2001:db8:0:1:1:1:1:1", "fe80::1:2", "1:0:0:2::3"]
        for s in ok { #expect(HostRules.canonicalIPv6(s), "\(s)") }
        let bad = ["2001:DB8::7", "2001:db8:0:0:0:0:0:7", "::0:1", "2001:db8::0:1", "::ffff:1.2.3.4", "fe80::1%en0", "1:2:3:4:5:6:7:8:9", "1::2::3", "02001:db8::1",
                   "2001:db8:0:1:1:1:1::"]
        for s in bad { #expect(!HostRules.canonicalIPv6(s), "\(s)") }
        #expect(HostRules.formatIPv6(HostRules.parseIPv6("1:0:0:2:0:0:0:3")!) == "1:0:0:2::3")
        #expect(HostRules.formatIPv6(HostRules.parseIPv6("1:0:0:2:0:0:3:4")!) == "1::2:0:0:3:4")
    }

    // MARK: frames

    @Test func wsFramesGolden() throws {
        let g = try Vec.json("v017/ws-frames-v4.json")
        #expect(g.str("format") == "anet-ws-frames/1")
        var checked = 0
        for ch in g.arr("channels") {
            let name = ch.str("channel")
            guard name == "push" || name == "watch" else { continue }      // fed_events is hub to hub
            let channel = name == "push" ? WSFrame.push : WSFrame.watch
            for f in ch.arr("frames") {
                let dir: WSFrame.Dir = f.str("from") == "hub" ? .hub : .node
                for valid in f["valid"] as? [String] ?? [] {
                    let r = try WSFrame.validate(channel, from: dir, Array(valid.utf8))
                    #expect(r.t == f.str("t"), cm(valid))
                    if dir == .hub && name == "push" { _ = try PushHubFrame.decode(Array(valid.utf8)) }
                    if dir == .hub && name == "watch" { _ = try WatchHubFrame.decode(Array(valid.utf8)) }
                    checked += 1
                }
                for inv in f.arr("invalid") {
                    #expect(throws: WSFrame.Failure.self, cm("\(name) \(f.str("t")): \(inv.str("why"))")) {
                        _ = try WSFrame.validate(channel, from: dir, Array(inv.str("frame").utf8))
                    }
                    checked += 1
                }
            }
            for r in ch.arr("reasons") {
                let dir: WSFrame.Dir = r.str("from") == "hub" ? .hub : .node
                _ = try WSFrame.validate(channel, from: dir, Array(r.str("valid").utf8))
                #expect(throws: WSFrame.Failure.self, cm("\(name) reason \(r.str("reason")): \(r.str("why"))")) {
                    _ = try WSFrame.validate(channel, from: dir, Array(r.str("invalid").utf8))
                }
                checked += 2
            }
            if let s = ch["strict"] as? [String: Any] {
                let dir: WSFrame.Dir = (s["from"] as? String) == "hub" ? .hub : .node
                for inv in s.arr("invalid") {
                    let bytes = inv["frame_hex"] != nil ? hx(inv.str("frame_hex")) : Array(inv.str("frame").utf8)
                    #expect(throws: WSFrame.Failure.self, cm("strict: \(inv.str("why"))")) { _ = try WSFrame.validate(channel, from: dir, bytes) }
                    checked += 1
                }
            }
        }
        #expect(checked > 100)
        // size limits of each direction (close 1009)
        let big = Array("{\"t\":\"unsub\",\"aid\":\"".utf8) + [UInt8](repeating: 0x61, count: 1 << 20) + Array("\"}".utf8)
        #expect(throws: WSFrame.Failure.tooLarge) { _ = try WSFrame.validate(WSFrame.push, from: .node, big) }
    }

    @Test func nodeFramesAreValid() throws {
        let aid = "bafyreihnnooeomsi5widaw5oc2xiisivmuipzalyxxb7mybqwu4uj7ipay"
        let frames: [[UInt8]] = [
            PushNodeFrame.unsub(aid: aid),
            PushNodeFrame.ack(ref: 7, aid: aid, items: [.init(id: 41, handle: [UInt8](repeating: 1, count: 16), dack: [UInt8](repeating: 2, count: 80)), .init(id: 42)]),
            PushNodeFrame.deferRows(aid: aid, ids: [1, 2, 3]),
            PushNodeFrame.redo(aid: aid, after: 40),
            PushNodeFrame.noticeReq(aid: aid),
        ]
        for f in frames { _ = try WSFrame.validate(WSFrame.push, from: .node, f) }
        _ = try WSFrame.validate(WSFrame.watch, from: .node, WatchNodeFrame.watch(items: [([UInt8](repeating: 3, count: 16), [UInt8](repeating: 4, count: 16))], viaHub: nil))
        _ = try WSFrame.validate(WSFrame.watch, from: .node, WatchNodeFrame.got(rids: [[UInt8](repeating: 3, count: 16)]))
    }

    @Test func helloAndMailDecode() throws {
        let hello = #"{"t":"hello","v":4,"hub":"bafyreicg3paeuo2nt4n575adgnovtr2y7aizti7643fxhk6zbmiaaa7q7y","nonce":"AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8","ts":1767225600000,"inline_max":262144,"hb":25,"roster_seq":1}"#
        guard case .hello(let hub, let nonce, let ts, let inl, let hb, let rs) = try PushHubFrame.decode(Array(hello.utf8)) else { Issue.record("hello"); return }
        #expect(hub == "bafyreicg3paeuo2nt4n575adgnovtr2y7aizti7643fxhk6zbmiaaa7q7y" && nonce == (0..<32).map { UInt8($0) } && ts == 1767225600000 && inl == 262144 && hb == 25 && rs == 1)
        let mail = #"{"t":"mail","aid":"bafyreihnnooeomsi5widaw5oc2xiisivmuipzalyxxb7mybqwu4uj7ipay","items":[{"id":41,"at":1767225601234,"size":3,"env":"AQID"},{"id":42,"at":1767225601300,"size":5242880}],"more":false}"#
        guard case .mail(_, let items, let more) = try PushHubFrame.decode(Array(mail.utf8)) else { Issue.record("mail"); return }
        #expect(items.count == 2 && items[0].env == [1, 2, 3] && items[1].env == nil && !more)
    }

    // MARK: gate and order

    @Test func gateProbeVerdictAndReprobe() {
        let day = Limits.dayMS
        var g = GrantGate()
        func carries(_ gate: inout GrantGate, _ now: UInt64, oneShot: Bool = false) -> Bool { gate.carriesKeys(now: now, oneShot: oneShot) }
        var c = carries(&g, 1_000); #expect(c)                                   // unknown: probe
        c = carries(&g, 1_000, oneShot: true); #expect(!c)                       // never in a one-shot envelope
        g.probeConfirmed(arrival: 10_000)                                        // X dacked a message that carried the probe
        c = carries(&g, 11_000); #expect(!c)                                     // until the verdict, grants omit the keys
        // a grant in a message X sent before it could have processed the probe is not judged
        g.grantReceived(carriesV2Keys: false, innerTS: 10_000 + GrantGate.verdictSkewMS, now: 20_000)
        #expect(g.state == .unknown)
        g.grantReceived(carriesV2Keys: false, innerTS: 10_001 + GrantGate.verdictSkewMS, now: 400_000)
        #expect(g.state == .no)
        c = carries(&g, 400_000 + 6 * day); #expect(!c)
        c = carries(&g, 400_000 + 7 * day); #expect(c)                           // 7 days later: a new probe cycle
        #expect(g.state == .unknown && g.probeConfirmedAt == 0)
        // any grant with key 7 or 8, in any state, moves to yes, which never reverts
        g.grantReceived(carriesV2Keys: true, innerTS: 1, now: 400_000 + 7 * day)
        #expect(g.state == .yes)
        g.grantReceived(carriesV2Keys: false, innerTS: UInt64.max, now: UInt64.max)
        c = carries(&g, UInt64.max, oneShot: true)
        #expect(g.state == .yes && c)
        // a lost probe dack keeps probing (repeated until dacked)
        var h = GrantGate()
        for t in stride(from: UInt64(1), to: 100, by: 10) { c = carries(&h, t); #expect(c) }
        h.grantReceived(carriesV2Keys: false, innerTS: 50, now: 60)
        #expect(h.state == .unknown)
    }

    @Test func newestPeerCredWins() {
        #expect(PeerCredOrder.replaces(ts: 5, exp: 1, heldTS: nil, heldExp: nil))
        #expect(PeerCredOrder.replaces(ts: 6, exp: 1, heldTS: 5, heldExp: 9))
        #expect(!PeerCredOrder.replaces(ts: 4, exp: 99, heldTS: 5, heldExp: 9))     // a pre-rotation envelope arriving late
        #expect(PeerCredOrder.replaces(ts: 5, exp: 10, heldTS: 5, heldExp: 9))      // tie on ts: later exp
        #expect(!PeerCredOrder.replaces(ts: 5, exp: 9, heldTS: 5, heldExp: 9))
    }

    @Test func strictJSONRules() throws {
        #expect(try StrictJSON.parse(Array(#" {"a":[1,true,null,"xé😀"]} "#.utf8)).member("a")?.items?.count == 4)
        for bad in [#"{"a":1,"a":2}"#, #"{"a":"\u0000"}"#, #"{"a":"\ud800"}"#, #"{"a":"\udc00x"}"#, #"{"a":1}x"#, #"{"a":01}"#, #"{"a":1.}"#, #"{'a':1}"#,
                    "{\"a\":\"\u{1}\"}", #"[1,]"#, #"{"a":1,}"#, ""] {
            #expect(throws: StrictJSON.ParseError.self, cm(bad)) { _ = try StrictJSON.parse(Array(bad.utf8)) }
        }
        #expect(throws: StrictJSON.ParseError.self) { _ = try StrictJSON.parse([0x22, 0xff, 0x22]) }
        #expect(StrictJSON.number("9007199254740991").uint == 9007199254740991)
        #expect(StrictJSON.number("9007199254740992").uint == nil)
        #expect(StrictJSON.number("1e3").uint == nil && StrictJSON.number("-1").uint == nil)
    }
}
