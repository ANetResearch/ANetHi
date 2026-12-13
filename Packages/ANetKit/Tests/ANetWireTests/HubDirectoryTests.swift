import Foundation
import Testing
@testable import ANetWire

/// The federation roster, its key state and hub records (connectivity v2 3.4.2, 3.4.3): vectors ROSTER-1 and HUBREC-1 of ANetCore
/// v0.17.1, and the acceptance rules of `fedroster` (`KeyState.Accept`, `VerifyRecord`).
private let day: UInt64 = 86_400_000

@Suite struct HubDirectoryTests {
    @Test func roster1() throws {
        let v = try Vec.json("v017/vec-roster-1.json")
        let doc = Array(v.str("document").utf8)
        #expect(hexs(sha256(doc)) == v.str("sha256"))
        #expect(hexs(Roster.message(doc)) == v.str("message"))
        let pub = try Ed25519.publicKey(seed: seedFor(label: v.str("signer_label")))
        #expect(hexs(pub) == v.str("signer_pub"))
        #expect(Roster.verifySig(pub: pub, bytes: doc, sig: hx(v.str("sig"))))
        let r = try Roster.parse(doc)
        #expect(r.seq == 1 && r.hubs.count == 2 && r.nextKey == nil)
        #expect(r.hubs[0].api == "https://hub.agentnetwork.org.cn" && r.hubs[0].relay == "https://hub.agentnetwork.org.cn:8443/" && r.hubs[0].qadPort == 7842)
        #expect(r.isMailboxHub(r.hubs[1].aid) && r.hubs[1].region == "cn-north")
        // a fresh party takes it under its compiled key, and not under another
        let st = try RosterKeyState().accept(SignedDoc(bytes: doc, sig: hx(v.str("sig"))), compiled: [pub], now: v.int("now"))
        #expect(st.current == pub && st.held?.seq == 1)
        #expect(throws: WireError.self) { try RosterKeyState().accept(SignedDoc(bytes: doc, sig: hx(v.str("sig"))), compiled: [[UInt8](repeating: 7, count: 32)], now: v.int("now")) }
    }

    @Test func hubrec1() throws {
        let v = try Vec.json("v017/vec-hubrec-1.json")
        let doc = Array(v.str("document").utf8)
        #expect(hexs(HubRecord.message(doc)) == v.str("message"))
        let pub = try Ed25519.publicKey(seed: seedFor(label: v.str("signer_label")))
        #expect(hexs(pub) == v.str("signer_pub") && Ed25519.verify(pub: pub, message: HubRecord.message(doc), sig: hx(v.str("sig"))))
        let r = try HubRecord.parse(doc)
        #expect(r.seq == 7 && r.wire == [3, 4] && r.tokens.map(\.kid) == [2922, 2923] && r.standby == "open" && r.relay?.state == "up")
        // the record agrees with ROSTER-1: its push URLs are the ones the roster entry allows (SR-1)
        let roster = try Roster.parse(Array(try Vec.json("v017/vec-roster-1.json").str("document").utf8))
        let h = try #require(roster.hub(r.aid))
        #expect(r.push.allSatisfy { HubRecord.allowedPushURLs(h).contains($0) })
        // an unknown member is refused (the record is the hub's own document)
        let extra = Array(v.str("document").replacingOccurrences(of: "\"seq\":7,", with: "\"seq\":7,\"x\":1,").utf8)
        #expect(throws: WireError.self) { try HubRecord.parse(extra) }
    }

    // MARK: key state (3.4.2)

    struct Fed {
        let k1 = sha256(Array("fed/k1".utf8)), k2 = sha256(Array("fed/k2".utf8))
        var p1: [UInt8] { try! Ed25519.publicKey(seed: k1) }
        var p2: [UInt8] { try! Ed25519.publicKey(seed: k2) }
        func roster(seq: UInt64, issued: UInt64, next: [UInt8]? = nil, signer: [UInt8], hubs: String? = nil) -> SignedDoc {
            let aid = "bafyreicg3paeuo2nt4n575adgnovtr2y7aizti7643fxhk6zbmiaaa7q7y"
            let h = hubs ?? #"[{"aid":"\#(aid)","api":"https://h1.test","region":"r1","roles":["mailbox"]}]"#
            let b = Array(#"{"format":"anet-roster/1","seq":\#(seq),"issued":\#(issued),"expires":\#(issued + 20 * day),"hubs":\#(h),"next_key":"\#(next.map { B64URL.encode($0) } ?? "")"}"#.utf8)
            return SignedDoc(bytes: b, sig: try! Ed25519.sign(seed: signer, message: Roster.message(b)))
        }
    }

    @Test func keyStateRules() throws {
        let f = Fed(), t0: UInt64 = 1_800_000_000_000
        let s1 = try RosterKeyState().accept(f.roster(seq: 1, issued: t0, next: f.p2, signer: f.k1), compiled: [f.p1], now: t0)
        // rollback, an equal seq with other bytes, and a later seq signed by a key that is neither current nor pending are refused
        #expect(throws: WireError.self) { try s1.accept(f.roster(seq: 0, issued: t0, signer: f.k1), compiled: [f.p1], now: t0) }
        #expect(throws: WireError.self) { try s1.accept(f.roster(seq: 1, issued: t0 + 1, signer: f.k1), compiled: [f.p1], now: t0) }
        #expect(throws: WireError.self) { try s1.accept(f.roster(seq: 2, issued: t0, signer: sha256(Array("other".utf8))), compiled: [f.p1], now: t0) }
        // the same roster again keeps the state
        #expect(try s1.accept(f.roster(seq: 1, issued: t0, next: f.p2, signer: f.k1), compiled: [f.p1], now: t0 + 1) == s1)
        // the pending next_key promotes within its window (expires plus 7 days), and the old key is never accepted again
        let s2 = try s1.accept(f.roster(seq: 2, issued: t0 + day, signer: f.k2), compiled: [f.p1], now: t0 + day)
        #expect(s2.current == f.p2)
        #expect(throws: WireError.self) { try s2.accept(f.roster(seq: 3, issued: t0 + 2 * day, signer: f.k1), compiled: [f.p1], now: t0 + 2 * day) }
        // after the window the named key is void (roster_key_void), whatever the new roster's own dates
        let late = t0 + 28 * day
        do { _ = try s1.accept(f.roster(seq: 2, issued: late - day, signer: f.k2), compiled: [f.p1], now: late); Issue.record("void key accepted") }
        catch let w as WireError { #expect(w.reason == "roster_key_void") }
        // an expired roster is refused as a new roster
        #expect(throws: WireError.self) { try RosterKeyState().accept(f.roster(seq: 1, issued: t0, signer: f.k1), compiled: [f.p1], now: t0 + 21 * day) }
        // a chain promotes a key the party never saw named, when each element names the key that signs the next
        let chained = try RosterKeyState(current: f.p1, held: try Roster.parse(f.roster(seq: 1, issued: t0, signer: f.k1).bytes), heldSig: [])
            .accept(f.roster(seq: 3, issued: t0 + day, signer: f.k2), chain: [f.roster(seq: 2, issued: t0, next: f.p2, signer: f.k1)], compiled: [], now: t0 + day)
        #expect(chained.current == f.p2 && chained.held?.seq == 3)
    }

    @Test func keyEpochRule() throws {                                                   // 3.4.2 rule 7, StartKeyState
        let f = Fed(), t0: UInt64 = 1_800_000_000_000
        var s = try RosterKeyState(epoch: 1).accept(f.roster(seq: 1, issued: t0, signer: f.k1), compiled: [f.p1], now: t0)
        s = try s.accept(f.roster(seq: 3, issued: t0 + 1, signer: f.k1), compiled: [f.p1], now: t0 + 1)
        #expect(s.epoch == 1 && s.held?.seq == 3 && s.current == f.p1)                     // accepting keeps the state's epoch
        #expect(RosterKeyState.start(s, binaryEpoch: 1) == s && RosterKeyState.start(s, binaryEpoch: 0) == s)   // equal or lower: kept
        let reset = RosterKeyState.start(s, binaryEpoch: 2)
        #expect(reset == RosterKeyState(epoch: 2) && reset.current == nil && reset.held == nil)
        // a party without state again: the compiled key (here the new one) verifies its first roster, and the seq floor restarts
        let again = try reset.accept(f.roster(seq: 2, issued: t0 + 2, signer: f.k2), compiled: [f.p2], now: t0 + 2)
        #expect(again.current == f.p2 && again.held?.seq == 2 && again.epoch == 2)
        #expect(throws: WireError.self) { try reset.accept(f.roster(seq: 4, issued: t0 + 2, signer: f.k1), compiled: [f.p2], now: t0 + 2) }
    }

    @Test func rosterMemberRules() throws {
        let f = Fed(), t0: UInt64 = 1_800_000_000_000
        let aid = "bafyreicg3paeuo2nt4n575adgnovtr2y7aizti7643fxhk6zbmiaaa7q7y"
        for bad in [#"[{"aid":"\#(aid)","api":"https://h1.test:443","region":"r","roles":[]}]"#,          // api with a port
                    #"[{"aid":"\#(aid)","api":"http://h1.test","region":"r","roles":[]}]"#,
                    #"[{"aid":"\#(aid)","api":"https://h1.test","region":"r","roles":["relay"]}]"#,      // role relay without relay
                    #"[{"aid":"\#(aid)","api":"https://h1.test","region":"r","roles":["mailbox","mailbox"]}]"#,
                    #"[{"aid":"\#(aid)","api":"https://h1.test","region":"r","roles":[]},{"aid":"\#(aid)","api":"https://h2.test","region":"r","roles":[]}]"#] {
            #expect(throws: WireError.self) { try Roster.parse(f.roster(seq: 1, issued: t0, signer: f.k1, hubs: bad).bytes) }
        }
        // unknown members of the roster and of an entry are ignored
        let ok = #"[{"aid":"\#(aid)","api":"https://h1.test","region":"r","roles":["mailbox"],"later":true}]"#
        #expect(try Roster.parse(f.roster(seq: 1, issued: t0, signer: f.k1, hubs: ok).bytes).hubs.count == 1)
    }
}
