import Foundation
import Testing
@testable import ANetWire

@Suite struct CoreDetTests {
    /// Build the Swift value for each generated "accept" case by name, encode it, compare to Go's bytes, then decode and re-encode.
    func value(for name: String) -> CBOR? {
        if name.hasPrefix("uint-"), let n = UInt64(name.dropFirst(5)) { return .map([1: .uint(n)]) }
        if name.hasPrefix("bstr-len-"), let n = Int(name.dropFirst(9)) { return .map([1: .bytes(Data(repeating: 0, count: n))]) }
        switch name {
        case "keys-sorted":
            return .map([64: .text("x"), 30: .text("e"), 24: .text("d"), 23: .text("c"), 20: .text("b"), 1: .text("a"), 255: .text("f"), 256: .text("g"), 65536: .text("h")])
        case "text-utf8": return .map([1: .text("中文 \u{2028} \u{1F600} e\u{301}")])
        case "nested": return .map([1: .array([.bytes(Data([1])), .text("a"), .uint(7), .bool(true)]), 2: .map([3: .bool(false)])])
        case "neg": return .map([1: .int(-1), 2: .int(-24), 3: .int(-25), 4: .int(-256), 5: .int(-257)])
        default: return nil
        }
    }

    @Test func goAcceptCasesAreReproducedByteForByte() throws {
        let v = try Vec.json("generated/coredet.json")
        let accept = v.arr("accept")
        #expect(accept.count == 22)
        for c in accept {
            let name = c.str("name"), want = hx(c.str("cbor"))
            let val = try #require(value(for: name), "no Swift value for \(name)")
            #expect(try CoreDet.encodeBytes(val) == want, "encode \(name)")
            let item = try CoreDet.decodeCanonical(Data(want))
            #expect(item.raw == want, "raw \(name)")
            #expect(try CoreDet.encodeBytes(item.value) == want, "re-encode \(name)")
        }
    }

    @Test func goRejectCasesAreRefused() throws {
        let v = try Vec.json("generated/coredet.json")
        let reject = v.arr("reject")
        #expect(reject.count == 10)
        for c in reject {
            #expect(throws: WireError.self, "\(c.str("name"))") { _ = try CoreDet.decodeStrict(Data(hx(c.str("cbor")))) }
        }
    }

    @Test func nullIsLegalOnlyWhenAsked() throws {
        let b = Data(hx("a101f6"))
        #expect(throws: WireError.self) { _ = try CoreDet.decodeStrict(b) }
        let item = try CoreDet.decodeStrict(b, allowNull: true)
        #expect(try item.map()[1]?.isNull == true)
    }

    @Test func rawSlicesKeepReceivedBytes() throws {
        // key 64 holds a map whose inner keys are encoded as received; raw must be the exact slice.
        let b = hx("a2" + "01" + "41aa" + "1840" + "a1" + "01" + "02")
        let item = try CoreDet.decodeCanonical(Data(b))
        #expect(item.entries[1]?.raw == hx("41aa"))
        #expect(item.entries[64]?.raw == hx("a10102"))
    }

    @Test func refusals() throws {
        let cases: [(String, String)] = [
            ("float16", "f93c00"), ("float64", "fb3ff0000000000000"), ("tag", "c101"), ("break", "ff"),
            ("text key", "a1616101"), ("negative key", "a12001"), ("length 25 non-shortest", "1900ff"), ("uint 1b non-shortest", "1b0000000000000001"),
            ("reserved ai 28", "1c"), ("truncated bstr", "4201"), ("truncated array", "8201"), ("huge array count", "9bffffffffffffffff"),
            ("simple 16", "f0"), ("simple 255 1-byte", "f8ff"), ("surrogate utf8", "63eda080"), ("overlong utf8", "62c080"),
            ("empty input", ""),
        ]
        for (n, h) in cases {
            #expect(throws: WireError.self, "\(n)") { _ = try CoreDet.decodeStrict(Data(hx(h))) }
        }
        // nesting beyond the limit
        let deep = [UInt8](repeating: 0x81, count: 40) + [0x01]
        #expect(throws: WireError.self) { _ = try CoreDet.decodeStrict(deep) }
    }

    @Test func fuzzRoundTripNeverTraps() throws {
        // deterministic pseudo-random bytes: decode must either throw or round-trip, never trap.
        var x: UInt64 = 0x9e3779b97f4a7c15
        func next() -> UInt8 { x = x &* 6364136223846793005 &+ 1442695040888963407; return UInt8(truncatingIfNeeded: x >> 33) }
        var accepted = 0
        for _ in 0..<20000 {
            let n = Int(next() % 24)
            let b = (0..<n).map { _ in next() }
            if let item = try? CoreDet.decodeStrict(b, allowNull: true) {
                #expect(try CoreDet.encodeBytes(item.value) == b)
                accepted += 1
            }
        }
        #expect(accepted > 0)
    }
}
