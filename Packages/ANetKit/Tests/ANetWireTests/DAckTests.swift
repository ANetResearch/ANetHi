import Foundation
import Testing
@testable import ANetWire

@Suite struct DAckTests {
    @Test func dack1() throws {
        let v = try Vec.json("core/vec-dack-1.json")
        var keys: [AckKey] = []
        for k in v.arr("keys") {
            let ak = try #require(AckKey(hx(k.str("ack_key"))))
            keys.append(ak)
            #expect(hexs(ak.handle) == k.str("handle"))
            #expect(hexs(ak.token(.processed)) == k.str("tok1"))
            #expect(hexs(ak.token(.refused)) == k.str("tok2"))
            #expect(hexs(ak.noteKey) == k.str("note_key"))
        }
        for d in v.arr("dacks") {
            let k = keys[Int(d.int("key"))]
            let o = try #require(DAckOutcome(rawValue: UInt8(d.int("outcome"))))
            let note = DAckNote(reason: d.str("reason"), retryAfterS: UInt32(d.int("retry_after")))
            let got = try k.makeDAck(o, note: note, nonce: hx(d.str("nonce")))
            #expect(hexs(got) == d.str("dack"), "\(d.str("name"))")
            #expect(hexs(AckKey.encodeNotePT(note)) == d.str("pt"), "\(d.str("name"))")
        }
        for c in v.arr("verify") {
            let idxs = (c["keys"] as? [NSNumber])?.map { Int(truncating: $0) } ?? []
            let got = DAck.verify(keys: idxs.map { keys[$0] }, dack: hx(c.str("dack")))
            let name = c.str("name")
            if c.bool("ok") {
                let g = try #require(got, "\(name): not verified")
                #expect(g.index == Int(c.int("index")), "\(name)")
                #expect(UInt64(g.outcome.rawValue) == c.int("outcome"), "\(name)")
                #expect(g.noteOK == c.bool("note_ok"), "\(name)")
                if g.noteOK { #expect(g.note.reason == c.str("reason") && UInt64(g.note.retryAfterS) == c.int("retry_after"), "\(name)") }
            } else {
                #expect(got == nil, "\(name): verified, want refusal")
            }
        }
        #expect(v.arr("verify").count == 29)
        for m in v.arr("make_refuses") {
            guard let o = DAckOutcome(rawValue: UInt8(m.int("outcome"))) else { continue }   // outcome 0 and 3 are unrepresentable
            #expect(throws: WireError.self, "\(m)") { _ = try keys[0].makeDAck(o, note: DAckNote(reason: m.str("reason"), retryAfterS: UInt32(m.int("retry_after"))), nonce: [UInt8](repeating: 0, count: 12)) }
        }
        #expect(throws: WireError.self) { _ = try AckKey([UInt8](repeating: 0, count: 32))!.makeDAck(.processed, nonce: [UInt8](repeating: 0, count: 12)) }
        for r in v.arr("retry_bucket") {
            #expect(UInt64(DAck.retryBucket(seconds: UInt32(r.int("seconds")), dayWindow: r.bool("day_window"), nowMS: r.int("now_ms"))) == r.int("want"), "\(r)")
        }
    }
}
