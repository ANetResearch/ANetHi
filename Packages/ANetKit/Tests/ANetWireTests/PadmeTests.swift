import Foundation
import Testing
@testable import ANetWire

@Suite struct PadmeTests {
    @Test func tableEqualsGo() throws {
        let v = try Vec.json("generated/padme.json")
        let n = Int(v.int("n"))
        #expect(n == 70000)
        let vals = v.str("values_csv").split(separator: ",").map { Int($0)! }
        #expect(vals.count == n)
        for i in 1...n { if Padme.length(i) != vals[i - 1] { Issue.record("padme(\(i)) = \(Padme.length(i)), Go \(vals[i - 1])"); break } }
        for b in v.arr("big") { #expect(Padme.length(Int(b.int("n"))) == Int(b.int("padme"))) }
        #expect(Padme.length(0) == 0)
    }
    @Test func applyPadReachesPadmeLengthAndSkipsUnreachable() {
        // For every base length, the final length is a Padme length >= base and the pad is encodable exactly.
        for base in 2...5000 {
            let (pad, total) = Padme.applyPad(baseLen: base)
            #expect(total >= base)
            #expect(Padme.length(total) == total || total == Padme.length(Padme.length(total)), "total \(total) for base \(base)")
            #expect(base + pad + Padme.headLen(UInt64(pad)) - 1 == total, "pad \(pad) base \(base) total \(total)")
        }
        // 24-byte pad header growth: d = 24 has no solution, so a base that would need d = 24 moves to the next Padme length.
        for base in [100, 1000, 70000] { let r = Padme.applyPad(baseLen: base); #expect(r.total == Padme.length(r.total)) }
    }
}
