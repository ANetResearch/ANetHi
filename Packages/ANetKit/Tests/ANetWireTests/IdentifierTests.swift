import Foundation
import Testing
@testable import ANetWire

@Suite struct IdentifierTests {
    @Test func vecAetCid1() throws {
        let pre = try CoreDet.encodeBytes(.map([1: .map([1: .uint(1)]), 4: .array([.map([1: .text("s1"), 3: .text("do x")])])]))
        #expect(hexs(pre) == "a201a101010481a2016273310364646f2078")
        #expect(CID.dagCBOR(pre) == "bafyreibgtk5ei4nbd2vho4ty7ws3z3ovqq243iu2pcjixu7bgdvqz67wdm")
        #expect(AID.isValid(CID.dagCBOR(pre)))
    }
    @Test func vecTsirCid1() throws {
        let pre = try CoreDet.encodeBytes(.map([1: .map([1: .uint(1)]), 4: .array([.map([1: .text("t1"), 10: .map([3: .text("do x")])])])]))
        #expect(hexs(pre) == "a201a101010481a2016274310aa10364646f2078")
        #expect(CID.dagCBOR(pre) == "bafyreif46dhnfcecy7fapphwd5y5fqht3c454h24haarppz6g2ez44qafq")
    }
    @Test func vecCidRaw1() {
        #expect(CID.raw(Array("anet-attachment-vector-1".utf8)) == "bafkreif2oxdrzwsd6eevltslywywuu3o4sgj2vkyvhkfjqyj2vycd3sbqm")
        #expect(AID("bafkreif2oxdrzwsd6eevltslywywuu3o4sgj2vkyvhkfjqyj2vycd3sbqm") == nil)   // raw codec is not an AID
    }
    @Test func aidStrictness() throws {
        let good = "bafyreibgtk5ei4nbd2vho4ty7ws3z3ovqq243iu2pcjixu7bgdvqz67wdm"
        #expect(AID(good) != nil)
        #expect(AID(good)?.digest.count == 32)
        #expect(AID(String(good.dropLast())) == nil)                       // short
        #expect(AID(good.uppercased()) == nil)                              // upper case
        #expect(AID("B" + good.dropFirst()) == nil)
        #expect(AID(good + "a") == nil)
        #expect(AID(String(good.dropLast()) + "\u{0}") == nil)             // NUL
        // spare bits: the last char carries 2 spare bits; change them without changing the 36 bytes -> not canonical
        let last = good.last!
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz234567")
        let idx = alphabet.firstIndex(of: last)!
        #expect(idx & 3 == 0, "this vector's last char has zero spare bits")
        let alt = String(good.dropLast()) + String(alphabet[idx | 1])
        #expect(AID(alt) == nil)
    }
    @Test func base32Strict() {
        #expect(Base32Lower.encode([]) == "")
        #expect(Base32Lower.encode(Array("foobar".utf8)) == "mzxw6ytboi")   // RFC 4648 vectors, lower case, no padding
        #expect(Base32Lower.encode(Array("fooba".utf8)) == "mzxw6ytb")
        #expect(Base32Lower.encode(Array("foob".utf8)) == "mzxw6yq")
        #expect(Base32Lower.encode(Array("foo".utf8)) == "mzxw6")
        #expect(Base32Lower.encode(Array("fo".utf8)) == "mzxq")
        #expect(Base32Lower.encode(Array("f".utf8)) == "my")
        for s in ["", "my", "mzxq", "mzxw6", "mzxw6yq", "mzxw6ytb", "mzxw6ytboi"] { #expect(Base32Lower.decodeStrict(s) != nil, "\(s)") }
        #expect(Base32Lower.decodeStrict("mz") == nil)       // spare bits non-zero
        #expect(Base32Lower.decodeStrict("MY") == nil)       // upper case
        #expect(Base32Lower.decodeStrict("my======") == nil) // padding
        #expect(Base32Lower.decodeStrict("m") == nil)        // impossible length
        #expect(Base32Lower.decodeStrict("my1") == nil)      // not in alphabet
    }
    @Test func base64urlStrict() {
        #expect(B64URL.encode(Array("foobar".utf8)) == "Zm9vYmFy")
        #expect(B64URL.encode([0xfb, 0xff]) == "-_8")
        #expect(B64URL.decodeStrict("-_8") == [0xfb, 0xff])
        #expect(B64URL.decodeStrict("-_9") == nil)           // spare bits
        #expect(B64URL.decodeStrict("-_8=") == nil)          // padding
        #expect(B64URL.decodeStrict("+/8") == nil)           // std alphabet
        #expect(B64URL.decodeStrict("Zm9v\n") == nil)
        #expect(B64URL.decodeStrict("A") == nil)
        #expect(B64URL.decodeStrict(B64URL.encode([UInt8](repeating: 7, count: 64)), count: 64)?.count == 64)
        #expect(B64URL.encode([UInt8](repeating: 7, count: 64)).count == 86)
        #expect(B64URL.decodeStrict(B64URL.encode([UInt8](repeating: 7, count: 32)), count: 64) == nil)
    }
}
