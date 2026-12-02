import Foundation
import Testing
@testable import ANetWire

@Suite struct NoticeTests {
    @Test func ksn1() throws {
        let v = try Vec.json("core/vec-ksn-1.json")
        var kels: [String: [SignedEvent]] = [:]
        for k in v.arr("kels") { kels[k.str("name")] = try KELCodec.unmarshal(hx(k.str("kel"))) }
        let cases = v.arr("cases")
        #expect(cases.count == 42)
        for (i, c) in cases.enumerated() {
            var hubs: [String: [SignedEvent]] = [:]
            for h in c.arr("hub_kels") { hubs[h.str("aid")] = kels[h.str("kel")] }
            let want = c.str("reason")
            do {
                try Notice.verify(hx(c.str("notice")), subjectKEL: kels[c.str("subject")]!, hubKELs: { hubs[$0] }, arrival: c.int("arrival"))
                #expect(want.isEmpty, "case \(i) \(c.str("name")): accepted, want \(want)")
            } catch let w as WireError {
                #expect(!want.isEmpty && w.reason == want, "case \(i) \(c.str("name")): \(w.reason) \(w.detail), want '\(want)'")
            }
        }
    }
}
