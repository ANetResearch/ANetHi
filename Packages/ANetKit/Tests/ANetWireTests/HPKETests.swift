import Foundation
import Testing
@testable import ANetWire

@Suite struct HPKETests {
    @Test func rfc5869Vectors() throws {
        // Test case 1
        var prk = HKDF256.extract(salt: hx("000102030405060708090a0b0c"), ikm: [UInt8](repeating: 0x0b, count: 22))
        #expect(hexs(prk) == "077709362c2e32df0ddc3f0dc47bba6390b6c73bb50f9c3122ec844ad7c2b3e5")
        #expect(hexs(try HKDF256.expand(prk: prk, info: hx("f0f1f2f3f4f5f6f7f8f9"), length: 42)) == "3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865")
        // Test case 3: zero-length salt and info
        prk = HKDF256.extract(salt: [], ikm: [UInt8](repeating: 0x0b, count: 22))
        #expect(hexs(prk) == "19ef24a32c717b167f33a91d6f648bdf96596776afdb6377ac434c1c293ccb04")
        #expect(hexs(try HKDF256.expand(prk: prk, info: [], length: 42)) == "8da4e775a563c18f715f802a063c5a31b8a11f5c5ee1879ec3454e5f3c738d2d9d201395faa4b61a96c8")
        // empty salt == 32 zero bytes
        #expect(HKDF256.extract(salt: [], ikm: [1, 2, 3]) == HKDF256.extract(salt: [UInt8](repeating: 0, count: 32), ikm: [1, 2, 3]))
    }

    /// RFC 9180 A.2.1: the recipient key is derived from ikmR, the ephemeral key from ikmE (both in Go's rfc9180.json test data
    /// for this suite); seq-0 encryption and the three exports are byte-exact.
    @Test func rfc9180A21() throws {
        let v = try Vec.json("core/rfc9180-a2-1.json")
        let ikmR = hx(v.str("ikmR")), ikmE = hx("909a9b35d3dc4713a5e72a4da274b55d3d3821a37e5d099e74a647db583a904b")
        let r = try RFC9180Suite1.deriveKeyPair(ikm: ikmR)
        #expect(hexs(r.pk) == v.str("pkRm"))
        let e = try RFC9180Suite1.deriveKeyPair(ikm: ikmE)
        #expect(hexs(e.pk) == v.str("enc"))
        let info = hx(v.str("info"))
        let s = try RFC9180Suite1().newSender(recipientPub: r.pk, info: info, ephemeral: e.sk)
        #expect(hexs(s.enc) == v.str("enc"))
        let enc0 = v.arr("encryptions")[0]
        let ct = try s.seal(aad: hx(enc0.str("aad")), plaintext: hx(enc0.str("pt")))
        #expect(hexs(ct) == enc0.str("ct"))
        for x in v.arr("exports") { #expect(hexs(try s.export(context: hx(x.str("exporter_context")), length: Int(x.int("L")))) == x.str("exported_value")) }
        let rc = try RFC9180Suite1().newRecipient(skR: r.sk, enc: s.enc, info: info)
        #expect(try rc.open(aad: hx(enc0.str("aad")), ciphertext: ct) == hx(enc0.str("pt")))
        for x in v.arr("exports") { #expect(hexs(try rc.export(context: hx(x.str("exporter_context")), length: Int(x.int("L")))) == x.str("exported_value")) }
    }

    @Test func sequenceNumbersAdvance() throws {
        let r = try RFC9180Suite1.deriveKeyPair(ikm: [UInt8](repeating: 9, count: 32))
        let s = try RFC9180Suite1().newSender(recipientPub: r.pk, info: [1], ephemeral: [UInt8](repeating: 7, count: 32))
        let rc = try RFC9180Suite1().newRecipient(skR: r.sk, enc: s.enc, info: [1])
        let c1 = try s.seal(aad: [], plaintext: [1, 2, 3]), c2 = try s.seal(aad: [], plaintext: [1, 2, 3])
        #expect(c1 != c2)
        #expect(try rc.open(aad: [], ciphertext: c1) == [1, 2, 3])
        #expect(try rc.open(aad: [], ciphertext: c2) == [1, 2, 3])
        #expect(throws: WireError.self) { _ = try rc.open(aad: [], ciphertext: c1) }   // seq is now 2
    }

    @Test func lowOrderEncIsRefused() throws {
        let r = try RFC9180Suite1.deriveKeyPair(ikm: [UInt8](repeating: 9, count: 32))
        for enc in [[UInt8](repeating: 0, count: 32), [1] + [UInt8](repeating: 0, count: 31)] {
            #expect(throws: WireError.self) { _ = try RFC9180Suite1().newRecipient(skR: r.sk, enc: enc, info: []) }
            #expect(throws: WireError.self) { _ = try RFC9180Suite1().newSender(recipientPub: enc, info: [], ephemeral: [UInt8](repeating: 3, count: 32)) }
        }
    }

    @Test func goDeriveKeyPairMatches() throws {
        let v = try Vec.json("generated/hpke.json")
        for c in v.arr("cases") {
            let kp = try RFC9180Suite1.deriveKeyPair(ikm: hx(c.str("ikm")))
            var clamped = kp.sk; clamped[0] &= 248; clamped[31] &= 127; clamped[31] |= 64   // Go's ecdh returns the clamped scalar
            #expect(hexs(clamped) == c.str("sk"))
            #expect(hexs(kp.pk) == c.str("pk"))
        }
        #expect(v.arr("cases").count >= 4)
    }

    @Test func cryptoKitDifferential() throws {
        let r = try RFC9180Suite1.deriveKeyPair(ikm: [UInt8](repeating: 4, count: 32))
        for n in [0, 1, 100, 5000] {
            let pt = (0..<n).map { UInt8($0 & 0xff) }
            #expect(try HPKECryptoKitCheck.ourSenderToCryptoKit(skR: r.sk, info: Array("info".utf8), ephemeral: [UInt8](repeating: 5, count: 32), aad: [1, 2], plaintext: pt, exportContext: Array("anet-dack/v1".utf8)))
            #expect(try HPKECryptoKitCheck.cryptoKitSenderToOurs(skR: r.sk, info: Array("info".utf8), aad: [], plaintext: pt, exportContext: Array("anet-dack/v1".utf8)))
        }
    }
}
