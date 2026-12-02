import Foundation
import Testing
@testable import ANetWire

@Suite struct DirBoxTests {
    @Test func dir1() throws {
        let v = try Vec.json("core/vec-dir-1.json")
        for c in v.arr("cases") {
            let aid = c.str("aid")
            #expect(hexs(try DirBox.hash(aid: aid)) == c.str("h"), "h \(aid)")
            #expect(hexs(try DirBox.key(aid: aid)) == c.str("k"), "K \(aid)")
            let e = c.obj("entry")
            let entry = DirEntry(aid: e.str("aid"), home: e.str("home"), kel: hx(e.str("kel")), keys: hx(e.str("keys")),
                                 card: e["card"] == nil ? nil : hx(e.str("card")), notice: e["notice"] == nil ? nil : hx(e.str("notice")))
            #expect(hexs(try DirBox.marshal(entry)) == c.str("plaintext"), cm(c.str("name")))
            let box = try DirBox.seal(aid: aid, entry: entry, nonce: hx(c.str("nonce")))
            #expect(hexs(box) == c.str("box"), cm(c.str("name")))
            let opened = try DirBox.open(aid: aid, h: hx(c.str("h")), box: box)
            #expect(opened == entry)
        }
        let refused = v.arr("refused")
        #expect(refused.count == 16)
        for r in refused {
            do { _ = try DirBox.open(aid: r.str("aid"), h: hx(r.str("h")), box: hx(r.str("box"))); Issue.record("\(r.str("name")): opened") }
            catch let w as WireError { #expect(w.reason == r.str("error"), "\(r.str("name")): \(w)") }
        }
        for r in v.arr("hash_refused") {
            do { _ = try DirBox.hash(aid: r.str("aid")); Issue.record("\(r.str("name")): hashed") }
            catch let w as WireError { #expect(w.reason == r.str("error")) }
        }
    }

    @Test func goGeneratedBucketsAndBoxes() throws {
        let v = try Vec.json("generated/dir.json")
        let cases = v.arr("cases")
        #expect(cases.count == 4)
        for (i, c) in cases.enumerated() {
            let aid = c.str("aid"), h = hx(c.str("h"))
            #expect(try DirBox.hash(aid: aid) == h)
            #expect(try DirBox.key(aid: aid) == hx(c.str("key")))
            for p in c.arr("prefixes") {
                let bits = Int(p.int("bits"))
                let want = hx(p.str("prefix"))
                #expect(try DirBox.prefix(h: h, bits: bits) == want, "bits \(bits)")
                #expect(DirBox.inBucket(h: h, prefix: want, bits: bits))
            }
            let opened = try DirBox.open(aid: aid, h: h, box: hx(c.str("box")))
            #expect(opened.aid == aid)
            // sealing the opened entry again under the box's own nonce reproduces Go's bytes
            let nonce = Array(sha256(Array("anetvec/v1/dir/nonce\(i)".utf8)).prefix(12))
            #expect(try DirBox.seal(aid: aid, entry: opened, nonce: nonce) == hx(c.str("box")))
        }
        #expect(!DirBox.inBucket(h: [UInt8](repeating: 0xff, count: 32), prefix: [0], bits: 8))
        #expect(throws: WireError.self) { _ = try DirBox.prefix(h: [UInt8](repeating: 0, count: 31), bits: 8) }
        #expect(throws: WireError.self) { _ = try DirBox.prefix(h: [UInt8](repeating: 0, count: 32), bits: 257) }
    }
}
