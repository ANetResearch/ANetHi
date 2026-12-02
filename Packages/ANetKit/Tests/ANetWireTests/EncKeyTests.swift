import Foundation
import Testing
@testable import ANetWire

@Suite struct EncKeyTests {
    func seed(_ role: String) -> [UInt8] { sha256(Array("anet-golden/v016/ENCKEYS-2/\(role)".utf8)) }

    @Test func enckeys2() throws {
        let v = try Vec.json("core/vec-enckeys-2.json")
        let aid = v.obj("aid").str("value")
        let identityPub = hx(v.obj("identity").str("public"))
        #expect(hexs(try Ed25519.publicKey(seed: seed("identity"))) == hexs(identityPub))
        var keys: [EncKey] = []
        for k in v.arr("keys") {
            let kp = try EncKeyPair.derive(ikm: seed(k.str("role")), notBefore: k.int("not_before"), notAfter: k.int("not_after"))
            #expect(hexs(kp.pub.pub) == k.str("pub"), cm(k.str("role")))
            #expect(hexs(kp.pub.kid) == k.str("kid"), cm(k.str("role")))
            keys.append(kp.pub)
        }
        #expect(keys.count == 15)
        let mbox = Mbox(epoch: v.obj("mbox").int("epoch"), pub: hx(v.obj("mbox").str("pub")))
        #expect(hexs(try Ed25519.publicKey(seed: seed("mbox"))) == hexs(mbox.pub))
        let want = hx(v.str("set"))
        let decoded = try EncKeySet.decode(want)
        let set = EncKeySet(aid: aid, seq: decoded.seq, keys: keys, issuedAt: v.int("issued_at"), mbox: mbox)
        #expect(try set.marshal() == want, "set bytes")
        #expect(decoded == set)
        // signing: scripted (CryptoKit signatures are randomized), the signature itself verifies
        let sig = hx(v.str("sig"))
        #expect(Ed25519.verify(pub: identityPub, message: want, sig: sig))
        let scripted = ScriptedSigner([(want, sig)])
        let signed = try KeySets.sign(set) { (try scripted.sign($0), 0) }
        #expect(try signed.marshal() == hx(v.str("signed")))
        let back = try SignedEncKeySet.unmarshal(hx(v.str("signed")))
        #expect(back == signed)
        // a real CryptoKit signature over the same set also verifies
        let real = try Ed25519.sign(seed: seed("identity"), message: want)
        #expect(Ed25519.verify(pub: identityPub, message: want, sig: real))

        for c in v.arr("verify") {
            let now = c.int("now"), name = c.str("name")
            do {
                let s = try KeySets.verifyContent(signed, expectAID: aid, now: now)
                #expect(c.str("result") == "ok", "\(name): accepted")
                let sel = try KeySets.select(s, now: now)
                #expect(sel.kid == keys[Int(c.int("select"))].kid, "\(name): select")
            } catch let w as WireError {
                #expect(w.reason == c.str("result"), "\(name): \(w)")
            }
        }
        for a in v.arr("accepted") {
            let s = SignedEncKeySet(set: hx(a.str("set")), keyStateSeq: 0, sig: hx(a.str("sig")))
            #expect(Ed25519.verify(pub: identityPub, message: s.set, sig: s.sig), cm(a.str("name")))
            let ok = try KeySets.verifyContent(s, expectAID: aid, now: v.int("issued_at"))
            #expect(ok.keys.count >= 1)
            if a.str("name") == "keys_32" { #expect(ok.keys.count == 32) }
        }
        let negatives = v.arr("negatives")
        #expect(negatives.count == 14)
        for n in negatives {
            let s = SignedEncKeySet(set: hx(n.str("set")), keyStateSeq: 0, sig: hx(n.str("sig")))
            #expect(throws: WireError.self, "\(n.str("name"))") { _ = try KeySets.verifyContent(s, expectAID: aid, now: v.int("issued_at")) }
            do { _ = try KeySets.verifyContent(s, expectAID: aid, now: v.int("issued_at")) } catch let w as WireError { #expect(w.reason == n.str("reason"), "\(n.str("name"))") }
        }
        let fl = v.obj("flipped")
        let fset = hx(fl.str("set"))
        _ = try EncKeySet.decode(fset)                       // it still decodes
        #expect(!Ed25519.verify(pub: identityPub, message: fset, sig: sig))   // and the signature fails (reason bad-sig)
    }

    @Test func signedSetThroughKEL() throws {
        // A real identity: icp + witness rot from seeds, a key set signed with CryptoKit, verified against the KEL.
        let hubAID = "bafyreihq42j7esljj5drxgieudh2ar4gsspogpejmdxmg4nezfa3twdmke"
        let k0 = [UInt8](repeating: 1, count: 32), k1 = [UInt8](repeating: 2, count: 32), k2 = [UInt8](repeating: 3, count: 32)
        let icp = try KELBuilder.inception(k0Pub: try Ed25519.publicKey(seed: k0), nextDigest: sha256(try Ed25519.publicKey(seed: k1)), ts: 1_767_225_600_000, toad: 1) { try Ed25519.sign(seed: k0, message: $0) }
        let rot = try KELBuilder.witnessDesignation(icp: icp, k1Seed: k1, next: sha256(try Ed25519.publicKey(seed: k2)), witness: hubAID, ts: 1_767_225_660_000)
        let kel = [icp, rot]
        let day = Limits.dayMS, now: UInt64 = 1_767_229_200_000, nb = now / day * day
        let ek = try EncKeyPair.derive(ikm: [UInt8](repeating: 9, count: 32), notBefore: nb, notAfter: nb + day)
        let set = EncKeySet(aid: icp.eventID, seq: now, keys: [ek.pub], issuedAt: now, mbox: Mbox(epoch: 1, pub: try Ed25519.publicKey(seed: [UInt8](repeating: 4, count: 32))))
        let signer = SeedSigner(aid: icp.eventID, keyStateSeq: 1, seed: k1)
        let signed = try KeySets.sign(set) { try signer.sign($0) }
        let ok = try KeySets.verify(signed, expectAID: icp.eventID, kel: kel, now: now)
        #expect(ok == set)
        // wrong AID, signature by the retired key state 0, tampered set
        #expect(throws: WireError.self) { _ = try KeySets.verify(signed, expectAID: hubAID, kel: kel, now: now) }
        var tampered = signed; tampered.sig[0] ^= 1
        #expect(throws: WireError.self) { _ = try KeySets.verify(tampered, expectAID: icp.eventID, kel: kel, now: now) }
        var oldState = signed; oldState.keyStateSeq = 0
        #expect(throws: WireError.self) { _ = try KeySets.verify(oldState, expectAID: icp.eventID, kel: kel, now: now) }
    }
}
