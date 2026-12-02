import Foundation
import CryptoKit
import Testing
@testable import ANetWire

/// Doc10 R7: the vector set is pinned by tag and by the hash of every file; a change to a file fails here.
@Suite struct VectorsVersionTests {
    @Test func everyFileMatchesItsRecordedHash() throws {
        let text = String(decoding: try Vec.data("VERSION"), as: UTF8.self)
        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines.first == "ANetCore v0.16.2")
        var n = 0
        for l in lines.dropFirst() {
            let parts = l.components(separatedBy: "  ")
            #expect(parts.count == 2, "\(l)")
            let data = try Vec.data("core/" + parts[1])
            #expect(hexs(sha256(data)) == parts[0], "\(parts[1]) changed")
            n += 1
        }
        #expect(n == 18)
    }

    @Test func goldenIndexFormat() throws {
        let idx = try Vec.json("core/index.json")
        #expect(idx.str("format") == "anet-golden-index/1")
    }
}
