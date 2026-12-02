import Foundation
import Testing
@testable import ANetWire

@Suite struct SessionTests {
    @Test func session1KeyDeliveryAndMAC() throws {
        let v = try Vec.json("core/vec-session-1.json")
        let kd = v.obj("key_delivery")
        let hub = kd.str("hub_aid"), sid = hx(kd.str("sid"))
        // skR = DeriveKeyPair(ikmR); info bytes
        let r = try RFC9180Suite1.deriveKeyPair(ikm: hx(kd.str("ikmR")))
        #expect(hexs(r.sk) == kd.str("skR") && hexs(r.pk) == kd.str("epk"))
        #expect(hexs(try SessionKey.info(hubAID: hub, sid: sid)) == kd.str("info"))
        // receiving side opens the recorded enc/ct
        let k = try SessionKey.open(esk: r.sk, hubAID: hub, sid: sid, enc: hx(kd.str("enc")), ct: hx(kd.str("ct")))
        #expect(hexs(k) == kd.str("k_sess"))
        // hub side reproduces enc/ct byte for byte with the recorded ephemeral
        let e = try RFC9180Suite1.deriveKeyPair(ikm: hx(kd.str("ikmE")))
        let sealed = try SessionKey.seal(epk: r.pk, hubAID: hub, sid: sid, k: k, ephemeral: e.sk)
        #expect(hexs(sealed.enc) == kd.str("enc") && hexs(sealed.ct) == kd.str("ct"))

        let refused = v.arr("key_delivery_refused")
        #expect(refused.count == 7)
        for c in refused {
            do { _ = try SessionKey.open(esk: r.sk, hubAID: c.str("hub_aid"), sid: hx(c.str("sid")), enc: hx(c.str("enc")), ct: hx(c.str("ct"))); Issue.record("\(c.str("name")): opened") }
            catch let w as WireError { #expect(w.reason == c.str("error"), "\(c.str("name")): \(w)") }
        }

        for m in v.arr("mac") {
            let body = hx(m.str("body")), sidm = hx(m.str("sid"))
            let input = try SessionMAC.input(sid: sidm, ts: m.int("ts"), method: m.str("method"), pathAndQuery: m.str("path_and_query"), home: m.str("home"), body: body)
            #expect(hexs(input) == m.str("input"), "\(m.str("name"))")
            let mac = try SessionMAC.compute(k: hx(m.str("k_sess")), sid: sidm, ts: m.int("ts"), method: m.str("method"), pathAndQuery: m.str("path_and_query"), home: m.str("home"), body: body)
            #expect(hexs(mac) == m.str("mac"), "\(m.str("name"))")
            try SessionMAC.verify(k: hx(m.str("k_sess")), sid: sidm, ts: m.int("ts"), method: m.str("method"), pathAndQuery: m.str("path_and_query"), home: m.str("home"), body: body, mac: mac)
        }
        let refusedMAC = v.arr("mac_refused")
        #expect(refusedMAC.count == 13)
        for c in refusedMAC {
            do {
                try SessionMAC.verify(k: hx(c.str("k_sess")), sid: hx(c.str("sid")), ts: c.int("ts"), method: c.str("method"), pathAndQuery: c.str("path_and_query"), home: c.str("home"), body: hx(c.str("body")), mac: hx(c.str("mac")))
                Issue.record("\(c.str("name")): verified")
            } catch let w as WireError { #expect(w.reason == c.str("error"), "\(c.str("name")): \(w)") }
        }
    }

    @Test func sessionHeaderEncodings() {
        #expect(SessionMAC.encodeSessionID([UInt8](repeating: 1, count: 16)).count == 22)
        #expect(SessionMAC.decodeSessionID(SessionMAC.encodeSessionID([UInt8](repeating: 1, count: 16))) != nil)
        #expect(SessionMAC.decodeSessionID("short") == nil)
        #expect(SessionMAC.encodeMAC([UInt8](repeating: 1, count: 32)).count == 43)
        #expect(SessionMAC.decodeMAC(SessionMAC.encodeMAC([UInt8](repeating: 2, count: 32))) != nil)
        #expect(SessionMAC.decodeMAC(String(repeating: "A", count: 44)) == nil)
    }

    @Test func goSideForASwiftOneTimeKeyRoundTrips() throws {
        // our one-time key, the hub side sealed by our provider, opened by ours: the wire format both sides share.
        let (esk, epk) = try SessionKey.newOneTimeKey(random: FixedRandom([UInt8](repeating: 9, count: 32)))
        let sid = [UInt8](repeating: 5, count: 16), key = [UInt8](repeating: 6, count: 32)
        let s = try SessionKey.seal(epk: epk, hubAID: "bafyreihq42j7esljj5drxgieudh2ar4gsspogpejmdxmg4nezfa3twdmke", sid: sid, k: key, ephemeral: [UInt8](repeating: 7, count: 32))
        #expect(try SessionKey.open(esk: esk, hubAID: "bafyreihq42j7esljj5drxgieudh2ar4gsspogpejmdxmg4nezfa3twdmke", sid: sid, enc: s.enc, ct: s.ct) == key)
    }
}
