import Foundation
import Testing
@testable import ANetWire

@Suite struct KELTests {
    /// KEL-2A / KEL-2B: bytes decode, replay reproduces every state, and the builder reproduces every preimage and event id from seeds.
    func checkPositive(_ file: String) throws {
        let v = try Vec.json("core/\(file).json")
        let kel = try KELCodec.unmarshal(hx(v.str("kel")))
        #expect(try KELCodec.marshal(kel) == hx(v.str("kel")), "\(file): canonical re-marshal")
        let states = try KEL.replay(kel)
        #expect(states.last?.aid == v.str("aid"))
        var pubs: [String: [UInt8]] = [:], seeds: [String: [UInt8]] = [:]
        for k in v.arr("keys") {
            let s = seedFor(label: k.str("label")); seeds[k.str("name")] = s
            pubs[k.str("name")] = try Ed25519.publicKey(seed: s)
            #expect(hexs(pubs[k.str("name")]!) == k.str("pub"), "\(file) seed->pub \(k.str("name"))")
        }
        let events = v.arr("events")
        #expect(events.count == kel.count)
        for (i, ev) in events.enumerated() {
            #expect(try kel[i].event.preimage() == hx(ev.str("preimage")), "\(file) event \(i) preimage")
            #expect(kel[i].eventID == ev.str("event_id"))
            #expect(kel[i].sig == hx(ev.str("sig")))
            #expect(Ed25519.verify(pub: kel[i].event.keys[0], message: hx(ev.str("preimage")), sig: hx(ev.str("sig"))))
        }
        for (i, st) in v.arr("states").enumerated() {
            let s = states[i]
            #expect(s.keyStateSeq == st.int("seq"))
            #expect(s.status.rawValue == st.str("status"), "\(file) status \(i)")
            #expect(s.toad == st.int("toad"))
            #expect(s.witness == st.str("witness"), "\(file) witness \(i)")
            #expect(s.supersededAt == st.int("superseded_at"))
            #expect(s.retiredUrgently == st.bool("retired_urgently"))
            if st.str("key").isEmpty == false { #expect(s.currentKey == pubs[st.str("key")], "\(file) key \(i)") }
        }
        // Rebuild every event from seeds with a scripted signer and compare preimage + id.
        let names = v.arr("keys").map { $0.str("name") }
        let signer = ScriptedSigner()
        for ev in events { signer.expect(pre: hx(ev.str("preimage")), sig: hx(ev.str("sig"))) }
        var built: [SignedEvent] = []
        for (i, ev) in events.enumerated() {
            let old = kel[i].event
            let keyName = ev.str("signer")
            if i == 0 {
                let next = sha256(pubs[names[1]]!)
                built.append(try KELBuilder.inception(k0Pub: pubs[keyName]!, nextDigest: next, ts: old.ts, toad: old.toad ?? 99, sign: signer.sign))
            } else if old.type == EventType.rotation {
                let next = sha256(pubs[names[i + 1]]!)
                built.append(try KELBuilder.rotation(after: built[i - 1], aid: built[0].eventID, revealedPub: pubs[keyName]!, nextDigest: next,
                                                     witness: old.witnesses.first, toad: old.toad ?? 99, emergency: old.emergency, ts: old.ts, sign: signer.sign))
            } else {
                built.append(try KELBuilder.deactivation(after: built[i - 1], aid: built[0].eventID, revealedPub: pubs[keyName]!, ts: old.ts, sign: signer.sign))
            }
            #expect(built[i].eventID == ev.str("event_id"), "\(file) rebuilt id \(i)")
            #expect(built[i] == kel[i], "\(file) rebuilt event \(i)")
        }
        _ = try KEL.replay(built)
    }

    @Test func kel2A() throws { try checkPositive("vec-kel-2a") }
    @Test func kel2B() throws { try checkPositive("vec-kel-2b") }

    @Test func kel2NCounterexamplesAreRefusedWithTheListedText() throws {
        let v = try Vec.json("core/vec-kel-2n.json")
        let cases = v.arr("cases")
        #expect(cases.count == 63)
        for (i, c) in cases.enumerated() {
            let want = c.str("error")
            do {
                let kel = try KELCodec.unmarshal(hx(c.str("kel")))
                _ = try KEL.replay(kel)
                Issue.record("case \(i) \(c.str("name")): accepted")
            } catch let w as WireError {
                #expect(w.detail == want, "case \(i) \(c.str("name")): got \(w.detail)")
            }
        }
    }

    @Test func suiteIdentityAIDs() throws {
        let cur = sha256(Array("anet-suite-identity-v1/cur".utf8)), nxt = sha256(Array("anet-suite-identity-v1/nxt".utf8))
        let k0 = try Ed25519.publicKey(seed: cur), k1 = try Ed25519.publicKey(seed: nxt)
        let hub = try KELBuilder.inception(k0Pub: k0, nextDigest: sha256(k1), ts: 1760000000000, toad: 0) { try Ed25519.sign(seed: cur, message: $0) }
        #expect(hub.eventID == "bafyreihq42j7esljj5drxgieudh2ar4gsspogpejmdxmg4nezfa3twdmke")
        _ = try KEL.replay([hub])
        let agent = try KELBuilder.inception(k0Pub: k0, nextDigest: sha256(k1), ts: 1760000000000, toad: 1) { try Ed25519.sign(seed: cur, message: $0) }
        #expect(agent.eventID != hub.eventID)
        _ = try KEL.replay([agent])
    }

    @Test func recovery1() throws {
        let v = try Vec.json("core/vec-recovery-1.json")
        let rs = hx(v.str("rs")), aid = v.str("aid")
        #expect(hexs(seedFor(label: v.str("rs_label"))) == v.str("rs"))
        for k in v.arr("next_keys") {
            let seq = k.int("seq")
            let seed = try RecoverySeed.derive(rs: rs, aid: aid, seq: seq)
            #expect(hexs(seed) == k.str("seed"))
            #expect(hexs(try Ed25519.publicKey(seed: seed)) == k.str("pub"))
            #expect(hexs(try RecoverySeed.nextDigest(rs: rs, aid: aid, seq: seq)) == k.str("next_digest"))
        }
        for n in v.arr("derive_negatives") {
            #expect(throws: WireError.self, "\(n.str("name"))") { _ = try RecoverySeed.derive(rs: rs, aid: n.str("aid"), seq: n.int("seq")) }
        }
        #expect(throws: WireError.self) { _ = try RecoverySeed.derive(rs: [UInt8](repeating: 0, count: 32), aid: aid, seq: 2) }
    }

    @Test func mergeRules() throws {
        let v = try Vec.json("core/vec-kel-2b.json")
        let full = try KELCodec.unmarshal(hx(v.str("kel")))
        let short = Array(full.prefix(2))
        let now = full.last!.event.ts
        // nothing stored: trust on first use
        let a = try KEL.merge(stored: [], incoming: short, now: now); #expect(a.replace && a.use == short)
        // extension replaces
        let b = try KEL.merge(stored: short, incoming: full, now: now); #expect(b.replace && b.use == full)
        // a shorter prefix keeps the stored KEL
        let c = try KEL.merge(stored: full, incoming: short, now: now); #expect(!c.replace && c.use == full)
        // equal does not replace
        let d = try KEL.merge(stored: full, incoming: full, now: now); #expect(!d.replace)
        // new events dated more than 5 min ahead of the local clock are refused
        #expect(throws: WireError.self) { _ = try KEL.merge(stored: short, incoming: full, now: full.last!.event.ts - 5 * 60_000 - 1) }
        _ = try KEL.merge(stored: short, incoming: full, now: full.last!.event.ts - 5 * 60_000)   // boundary is inclusive
        // fork: the other KEL (KEL-2A) differs at event 0
        let other = try KELCodec.unmarshal(hx(try Vec.json("core/vec-kel-2a.json").str("kel")))
        #expect(throws: WireError.self) { _ = try KEL.merge(stored: short, incoming: other, now: now) }
    }
}
