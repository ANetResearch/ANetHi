import Foundation
import Testing
@testable import ANetWire

@Suite struct RelayAuthTests {
    @Test func relayauth3() throws {
        let v = try Vec.json("core/relayauth-3.json")
        let rows = v.arr("rows")
        #expect(rows.count == 21)
        let hub = v.str("hub_aid"), ts = v.int("ts")
        for r in rows {
            let action = r.str("action")
            #expect(RelayAction.isValid(action), "\(action)")
            let role = r.str("signer")
            let seed = sha256(Array("anet-golden/v016/RELAYAUTH-3/\(role)".utf8))
            let aid = role == "peer-hub" ? v.str("peer_aid") : v.str("agent_aid")
            let pre = RelayAuth.preimageV2(action: action, aid: aid, hubAID: hub, ts: ts, method: r.str("method"), pathAndQuery: r.str("path"), body: hx(r.str("body")))
            #expect(String(decoding: pre, as: UTF8.self) == r.str("preimage"), "\(action) preimage")
            let pub = try Ed25519.publicKey(seed: seed)
            #expect(Ed25519.verify(pub: pub, message: pre, sig: hx(r.str("sig"))), "\(action) signature verifies")
            // our own signature over the same preimage verifies too, and round-trips through the header encoding
            let signer = SeedSigner(aid: aid, keyStateSeq: 0, seed: seed)
            let h = try RelayAuth.sign(action: action, hubAID: hub, ts: ts, method: r.str("method"), pathAndQuery: r.str("path"), body: hx(r.str("body")), signer: signer)
            #expect(Ed25519.verify(pub: pub, message: pre, sig: try #require(RelayAuth.decodeSig(h.sig))))
        }
        // retired actions are refused
        for retired in ["relay_poll", "send", "inbox", "mailbox", "register/v1", "", "POLL"] { #expect(!RelayAction.isValid(retired), "\(retired)") }
        #expect(throws: WireError.self) { _ = try RelayAuth.sign(action: "send", hubAID: hub, ts: 1, method: "POST", pathAndQuery: "/", body: [], signer: SeedSigner(aid: "a", keyStateSeq: 0, seed: [UInt8](repeating: 1, count: 32))) }
    }

    @Test func goGeneratedCases() throws {
        let v = try Vec.json("generated/relayauth.json")
        let seed = hx(v.str("signer_seed_k1"))
        let pub = try Ed25519.publicKey(seed: seed)
        var seen = 0
        for c in v.arr("cases") {
            if c.str("note") == "escape" {
                #expect(String(decoding: RelayAuth.preimageV2(action: "po/ll", aid: "a%b", hubAID: "h/h", ts: 1, method: "POST", pathAndQuery: "/", body: []), as: UTF8.self) == c.str("preimage"))
                seen += 1; continue
            }
            // the body is not in the file; rebuild it from its recorded shape
            let target = c.str("target"), n = Int(c.int("body_len"))
            let body: [UInt8]
            switch c.str("action") {
            case "poll": body = Array(#"{"limit":100}"#.utf8)
            case "ack": body = Array(#"{"items":[]}"#.utf8)
            case "keys": body = [UInt8](repeating: 0xff, count: 70000)
            default: body = []
            }
            #expect(body.count == n)
            #expect(hexs(sha256(body)) == c.str("body_sha256"))
            let pre = RelayAuth.preimageV2(action: c.str("action"), aid: c.str("aid"), hubAID: c.str("hub_aid"), ts: c.int("ts"), method: c.str("method"), pathAndQuery: target, body: body)
            #expect(String(decoding: pre, as: UTF8.self) == c.str("preimage"), cm(c.str("action")))
            #expect(Ed25519.verify(pub: pub, message: pre, sig: hx(c.str("sig_hex"))))
            #expect(RelayAuth.encodeSig(hx(c.str("sig_hex"))) == c.str("sig_b64"))
            #expect(RelayAuth.decodeSig(c.str("sig_b64")) == hx(c.str("sig_hex")))
            seen += 1
        }
        #expect(seen == 6)
        // strict signature header: wrong length, padding, bad alphabet
        let good = RelayAuth.encodeSig([UInt8](repeating: 3, count: 64))
        #expect(good.count == 86 && RelayAuth.decodeSig(good) != nil)
        #expect(RelayAuth.decodeSig(good + "=") == nil && RelayAuth.decodeSig(String(good.dropLast())) == nil && RelayAuth.decodeSig(String(good.dropLast()) + "+") == nil)
    }

    @Test func monoClock() {
        let c = MonoClock()
        #expect(c.next(target: "h", now: 100) == 100)
        #expect(c.next(target: "h", now: 100) == 101)
        #expect(c.next(target: "h", now: 50) == 102)
        #expect(c.next(target: "other", now: 50) == 50)
        #expect(c.next(target: "h", now: 500) == 500)
        // raise: only to a floor at most 4 minutes ahead
        #expect(c.raise(target: "h", floor: 500 + 240_000, now: 500))
        #expect(c.next(target: "h", now: 500) == 500 + 240_001)
        #expect(!c.raise(target: "h", floor: 500 + 240_001 + 240_000, now: 500))
        let snap = c.snapshot(); let hLast: Int64 = 500 + 240_001
        #expect(snap["h"] == hLast)
        let restored = MonoClock(last: c.snapshot())
        #expect(restored.next(target: "h", now: 1) == 500 + 240_002)
    }
}
