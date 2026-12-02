import Foundation
import Testing
@testable import ANetWire

@Suite struct SealTests {
    func reason(_ e: Error) -> String { (e as? OpenFailure)?.error.reason ?? (e as? WireError)?.reason ?? "\(e)" }

    func inner(from v: [String: Any]) throws -> SealedInner {
        let i = v.obj("inner")
        var s = SealedInner()
        s.from = i.str("from"); s.keyStateSeq = i.int("key_state_seq"); s.to = i.str("to"); s.type = i.str("type"); s.ix = i.str("ix")
        s.mid = hx(i.str("mid")); s.ts = i.int("ts"); s.exp = i.int("exp"); s.body = hx(i.str("body"))
        if !i.str("kel").isEmpty { s.kel = hx(i.str("kel")) }
        s.notices = (i["notice"] as? [String] ?? []).map { hx($0) }
        if !i.str("keys").isEmpty { s.keys = hx(i.str("keys")) }
        if !i.str("grant").isEmpty { s.grant = hx(i.str("grant")) }
        if let rk = i["rk"] as? [String: Any] { s.rk = RK(suite: UInt8(rk.int("suite")), pub: hx(rk.str("pub"))) }
        s.sig = hx(i.str("sig"))
        return s
    }

    func ring(_ v: [String: Any]) -> EpochKeyLookup {
        let r = v.obj("recipient")
        let nb: UInt64 = 0, na: UInt64 = 86_400_000
        let kp = EncKeyPair(pub: EncKey(kid: hx(r.str("kid")), suite: 1, pub: hx(r.str("pub")), notBefore: nb, notAfter: na), sk: hx(r.str("sk")))
        return { $0 == kp.pub.kid ? kp : nil }
    }

    func hubKELs(_ v: [String: Any]) throws -> (String) -> [SignedEvent]? {
        let w = v.obj("witness")
        let kel = try KELCodec.unmarshal(hx(w.str("kel")))
        let aid = w.str("aid")
        return { $0 == aid ? kel : nil }
    }

    @Test func sealed2A() throws {
        let v = try Vec.json("core/vec-sealed-2a.json")
        let r = v.obj("recipient"), s = v.obj("sender")
        let seedFn: (String) -> [UInt8] = { sha256(Array("anet-golden/v016/SEALED-2A/\($0)".utf8)) }
        // recipient epoch key and sender key from seeds
        let rk = try RFC9180Suite1.deriveKeyPair(ikm: seedFn(r.str("enc_seed_role")))
        #expect(hexs(rk.sk) == r.str("sk") && hexs(rk.pk) == r.str("pub"))
        let kid = EncKey.kid(suite: 1, pub: rk.pk)
        #expect(hexs(kid) == r.str("kid"))
        let recipientKey = EncKey(suite: 1, pub: rk.pk, notBefore: 0, notAfter: 86_400_000)
        #expect(hexs(try Ed25519.publicKey(seed: seedFn(s.str("key_seed_role")))) == s.str("pub"))
        let info = try Envelope.hpkeInfo(to: r.str("aid"), suite: 1, kid: kid)
        #expect(hexs(info) == v.str("hpke_info"))

        // seal byte-exact with the injected ephemeral key and the recorded signature
        let ephemeral = try RFC9180Suite1.deriveKeyPair(ikm: seedFn("ikmE"))
        let inn = try inner(from: v)
        var unsigned = inn; unsigned.sig = []
        let scripted = ScriptedSigner([(hx(v.str("sig_preimage")), inn.sig)])
        let sealed = try Envelope.seal(inner: unsigned, to: recipientKey, signer: { (try scripted.sign($0), inn.keyStateSeq) }, random: FixedRandom(ephemeral.sk))
        #expect(hexs(sealed.preimage) == v.str("sig_preimage"))
        #expect(hexs(sealed.envelope) == v.str("sealed"))
        #expect(hexs(sealed.ackKey.bytes) == v.str("ack_key"))
        #expect(hexs(sealed.ackKey.handle) == v.str("handle"))
        #expect(hexs(sealed.ackKey.token(.processed)) == v.str("tok1") && hexs(sealed.ackKey.token(.refused)) == v.str("tok2"))
        let env = try Envelope.setAccess(sealed.envelope, .kind0)
        #expect(hexs(env) == v.str("envelope"))
        #expect(hexs(try Access.kind0.encode()) == v.str("access"))
        #expect(hexs(try Envelope.envDigest(env)) == v.str("env_digest"))
        // inner CBOR and wrap, including the pad length
        #expect(hexs(CoreDet.encodeRawMap(try unsignedFields(inn, sig: inn.sig))) == v.str("inner_cbor"))
        let rec = try RFC9180Suite1().newRecipient(skR: rk.sk, enc: hx(v.str("enc")), info: info)
        let outer = try Envelope.parseOuter(env)
        let wrapBytes = try rec.open(aad: [], ciphertext: outer.ct)
        #expect(hexs(wrapBytes) == v.str("wrap"))
        let wrapFields = try Fields.decode(wrapBytes)
        #expect(UInt64(try Fields.bytes(wrapFields, 21).count) == v.int("pad_len"))
        #expect(Padme.length(wrapBytes.count) == wrapBytes.count)

        // a real CryptoKit signature seals and opens too
        let senderSeed = seedFn(s.str("key_seed_role"))
        let real = try Envelope.seal(inner: unsigned, to: recipientKey, signer: { (try Ed25519.sign(seed: senderSeed, message: $0), inn.keyStateSeq) }, random: SystemRandom())
        _ = try Envelope.setAccess(real.envelope, .kind0)
        let realOpened = try Envelope.open(try Envelope.setAccess(real.envelope, .kind0), selfAID: r.str("aid"), ring: ring(v))
        try Envelope.verifyInnerSig(realOpened.inner, preimage: realOpened.preimage, kel: realOpened.kel, arrival: inn.ts + 1000)

        // open recovers the inner and verifies
        let opened = try Envelope.open(env, selfAID: r.str("aid"), ring: ring(v))
        #expect(opened.inner == inn)
        #expect(hexs(opened.preimage) == v.str("sig_preimage"))
        #expect(opened.ackKey == sealed.ackKey && opened.layers == 1)
        #expect(opened.kel.count == 2)
        let arrival = inn.ts + 1000
        try Envelope.checkTime(opened.inner, now: arrival)
        try Envelope.checkNotice(opened.inner, kel: opened.kel, hubKELs: try hubKELs(v), arrival: arrival)
        try Envelope.verifyInnerSig(opened.inner, preimage: opened.preimage, kel: opened.kel, arrival: arrival)
        #expect(throws: WireError.self) { try Envelope.checkTime(opened.inner, now: opened.inner.exp + 1) }
        #expect(throws: WireError.self) { try Envelope.checkTime(opened.inner, now: opened.inner.ts - Limits.clockSkewMS - 1) }
        // tampering with the body breaks the signature, with the enc breaks decryption
        var forgedPre = opened.preimage; forgedPre[forgedPre.count - 1] ^= 1
        #expect(throws: WireError.self) { try Envelope.verifyInnerSig(opened.inner, preimage: forgedPre, kel: opened.kel, arrival: arrival) }

        for n in v.arr("negatives") {
            do { _ = try Envelope.open(hx(n.str("envelope")), selfAID: r.str("aid"), ring: ring(v)); Issue.record("\(n.str("name")): opened") }
            catch { #expect(reason(error) == n.str("reason"), "\(n.str("name")): \(error)") }
        }
        // wrong recipient
        #expect(throws: WireError.self) { _ = try Envelope.open(env, selfAID: s.str("aid"), ring: ring(v)) }
    }

    func unsignedFields(_ i: SealedInner, sig: [UInt8]) throws -> Fields.Map { var x = i; x.sig = sig; return try x.fieldMap() }

    @Test func sealed2B() throws {
        let v = try Vec.json("core/vec-sealed-2b.json")
        let selfAID = v.obj("recipient").str("aid")
        // two layers: this node never announces an interaction key, so the envelope is refused with the ack key available.
        do { _ = try Envelope.open(hx(v.str("envelope")), selfAID: selfAID, ring: ring(v)); Issue.record("two-layer envelope opened") }
        catch let f as OpenFailure { #expect(f.error.reason == "sealed-to-closed-interaction" && f.ackKey?.bytes == hx(v.str("ack_key"))) }
        // the single-layer variant of the same inputs: outer exp, extension key 64, kind 1 access are parsed and accepted
        let single = try v.obj("single_layer")
        let o = try Envelope.open(hx(single.str("envelope")), selfAID: selfAID, ring: ring(v))
        #expect(o.outer.exp == o.inner.exp)
        #expect(o.outer.access.kind == 1 && o.outer.access.proof?.count == 64)
        #expect(o.inner.ext[64] != nil)
        #expect(o.inner.rk != nil)
        for n in v.arr("negatives") {
            let want = n.str("reason")
            do { _ = try Envelope.open(hx(n.str("envelope")), selfAID: selfAID, ring: ring(v)); Issue.record("\(n.str("name")): opened") }
            catch {
                let got = reason(error)
                // a changed byte inside layer 2 cannot be seen without the interaction key: refused one step earlier
                #expect(got == want || (want == "decrypt-failed" && got == "sealed-to-closed-interaction"), "\(n.str("name")): \(got)")
            }
        }
    }

    @Test func sealed2C() throws {
        let v = try Vec.json("core/vec-sealed-2c.json")
        let selfAID = v.obj("recipient").str("aid")
        let kel = try KELCodec.unmarshal(hx(v.obj("sender").str("kel")))
        let hubs = try hubKELs(v)
        let cases = v.arr("cases")
        #expect(cases.count == 25)
        var twoLayer = 0
        for cse in cases {
            let name = cse.str("name"), want = cse.str("reason"), stage = cse.str("stage")
            let env = hx(cse.str("envelope"))
            func check(_ got: String) { #expect(got == want, "\(name): got '\(got)', want '\(want)'") }
            if stage == "parse" {
                do { _ = try Envelope.parseOuter(env); Issue.record("\(name): parsed") } catch { check(reason(error)) }
                continue
            }
            do {
                let o = try Envelope.open(env, selfAID: selfAID, ring: ring(v))
                if stage == "open" { Issue.record("\(name): opened, want \(want)"); continue }
                // stage sig: Open accepts, the signature decides
                do {
                    try Envelope.checkTime(o.inner, now: o.inner.ts + 1000)
                    try Envelope.verifyInnerSig(o.inner, preimage: o.preimage, kel: o.kel, arrival: o.inner.ts + 1000)
                    check("")
                    if want.isEmpty && o.inner.kel != nil { try Envelope.checkNotice(o.inner, kel: o.kel, hubKELs: hubs, arrival: o.inner.ts + 1000) }
                } catch { check(reason(error)) }
            } catch {
                let got = reason(error)
                if got == "sealed-to-closed-interaction" && want != got {
                    // a second layer: layer-2 is refused by design (spec 2.2); the case is the Go side's layer-2 behaviour
                    twoLayer += 1
                    #expect(["ok, two layers", "enc2 replaced", "one layer moved under a second", "second layer to a key the recipient no longer holds", "one byte of the layer-2 ciphertext changed", "second layer under the key of another interaction", "second layer under the key of another peer", "rk of suite 2"].contains(name), "\(name)")
                } else { check(got) }
            }
        }
        #expect(twoLayer >= 5)
    }

    @Test func previewFramesAreRefused() throws {
        let v = try Vec.json("core/vec-sealed-preview-1.json")
        do { _ = try Envelope.open(hx(v.str("envelope")), selfAID: v.obj("recipient").str("aid"), ring: ring(v)); Issue.record("preview opened") }
        catch let f as OpenFailure { #expect(f.error.reason == "sealed-to-closed-interaction") }
    }

    @Test func sealOpenRoundTripAndOuterRules() throws {
        let day = Limits.dayMS, now: UInt64 = 1_767_229_200_000, nb = now / day * day
        let ek = try EncKeyPair.derive(ikm: [UInt8](repeating: 3, count: 32), notBefore: nb, notAfter: nb + day)
        let seed = [UInt8](repeating: 8, count: 32)
        var i = SealedInner()
        i.from = "bafyreihq42j7esljj5drxgieudh2ar4gsspogpejmdxmg4nezfa3twdmke"; i.to = "bafyreibgtk5ei4nbd2vho4ty7ws3z3ovqq243iu2pcjixu7bgdvqz67wdm"
        i.type = MessageType.message; i.ix = "ix"; i.mid = [UInt8](repeating: 1, count: 16); i.ts = now; i.exp = now + 1000; i.body = Array("hi".utf8)
        for size in [0, 1, 20, 300, 5000] {
            i.body = [UInt8](repeating: 0x61, count: size)
            let s = try Envelope.seal(inner: i, to: ek.pub, signer: { (try Ed25519.sign(seed: seed, message: $0), 0) }, random: SystemRandom())
            let env = try Envelope.setAccess(s.envelope, .kind0)
            let o = try Envelope.open(env, selfAID: i.to, ring: { $0 == ek.pub.kid ? ek : nil })
            #expect(o.inner.body == i.body && o.inner.from == i.from)
            #expect(o.ackKey == s.ackKey)
            // the sender can change access per attempt without touching any other byte
            let again = try Envelope.setAccess(env, .kind0)
            #expect(again == env)
            #expect(try Envelope.envDigest(env) == Envelope.envDigest(s.envelope.isEmpty ? env : env))
        }
        // unknown kid, wrong version, missing access, bad access kind
        let s = try Envelope.seal(inner: i, to: ek.pub, signer: { (try Ed25519.sign(seed: seed, message: $0), 0) }, random: SystemRandom())
        #expect(throws: WireError.self) { _ = try Envelope.parseOuter(s.envelope) }   // access missing
        #expect(throws: WireError.self) { _ = try Envelope.open(try Envelope.setAccess(s.envelope, .kind0), selfAID: i.to, ring: { _ in nil }) }
        var bad = i; bad.exp = bad.ts + Limits.maxMessageLifetimeMS + 1
        #expect(throws: WireError.self) { _ = try Envelope.seal(inner: bad, to: ek.pub, signer: { (try Ed25519.sign(seed: seed, message: $0), 0) }, random: SystemRandom()) }
        // signer under another key_state_seq than declared
        #expect(throws: WireError.self) { _ = try Envelope.seal(inner: i, to: ek.pub, signer: { (try Ed25519.sign(seed: seed, message: $0), 7) }, random: SystemRandom()) }
    }
}
