import CryptoKit
import Foundation
import Testing
@testable import ANetWire

/// The vectors of the Inbox's `contract/vectors/ring.json`, copied byte for byte to `Resources/ring-vectors.json`.
enum RingVec {
    static func load() throws -> [String: Any] {
        guard let base = Bundle.module.resourceURL else { throw WireError.invalid("no resource bundle") }
        let d = try Data(contentsOf: base.appendingPathComponent("Resources/ring-vectors.json"))
        guard let o = try JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw WireError.invalid("ring vectors") }
        return o
    }
    static func raw() throws -> Data {
        guard let base = Bundle.module.resourceURL else { throw WireError.invalid("no resource bundle") }
        return try Data(contentsOf: base.appendingPathComponent("Resources/ring-vectors.json"))
    }
    /// SHA-256 of the Inbox's `contract/vectors/ring.json` at the contract commit (ANet Inbox 0.4.1): a copy that differs fails.
    static let sha256 = "0e89bcbc935494beafa5c2cb77629d53e2d2c24868e6405ab709cb5c74befc58"
    static func secrets(_ v: [String: Any]) -> [String: [String: Any]] {
        Dictionary(uniqueKeysWithValues: v.arr("secrets").map { ($0.str("name"), $0) })
    }
}

@Suite struct InboxRingVectorTests {
    @Test func theCopyIsTheInboxsFile() throws {
        let v = try RingVec.load()
        #expect(Hex.encode(Array(SHA256.hash(data: try RingVec.raw()))) == RingVec.sha256)
        #expect(v.str("contract") == "ANet Inbox contract 1.3, feature ring")
        #expect(v.arr("secrets").count == 2 && v.arr("seals").count == 17 && v.arr("fails").count == 8 && v.arr("texts").count == 24)
    }

    @Test func keysTokenHashAndTag() throws {
        for s in try RingVec.load().arr("secrets") {
            let secret = try #require(InboxRing.parseKey(s.str("key")), "\(s.str("name"))")
            #expect(InboxRing.key(secret) == s.str("key"))
            let k = try InboxRing.derive(secret: secret)
            #expect(hexs(k.seal) == s.str("seal_key"))
            #expect(hexs(k.collapse) == s.str("collapse_key"))
            #expect(B64URL.encode(k.token) == s.str("token"))
            #expect(InboxRing.tokenHash(k.token) == s.str("token_hash"))
            #expect(InboxRing.tag(secret: secret, url: s.str("url")) == s.str("tag"))
        }
    }

    @Test func sealsOpenAndSealAgainByteForByte() throws {
        let v = try RingVec.load()
        let secrets = RingVec.secrets(v)
        for s in v.arr("seals") {
            let name = s.str("name")
            let secret = try #require(InboxRing.parseKey(secrets[s.str("secret")]?.str("key") ?? ""))
            let k = try InboxRing.derive(secret: secret)
            #expect(InboxRing.collapse(key: k.collapse, group: s.str("group")) == s.str("collapse"), "\(name)")
            let sealed = try #require(InboxRing.decodeSealed(s.str("sealed")), "\(name)")
            #expect(sealed.count == InboxRing.sealedBytes && s.str("sealed").count == InboxRing.sealedLen)
            let plain = try InboxRing.open(key: k.seal, collapse: s.str("collapse"), sealed: sealed)
            #expect(String(decoding: plain, as: UTF8.self) == s.str("body"), "\(name)")
            let again = try InboxRing.seal(key: k.seal, collapse: s.str("collapse"), body: Array(s.str("body").utf8), nonce: hx(s.str("nonce")))
            #expect(B64URL.encode(again) == s.str("sealed"), "\(name)")
            // A receiver accepts what the vector says it accepts, and the canonical text of what it read is the text it read.
            let valid = (s["valid"] as? Bool) ?? true
            let parsed = try? InboxRing.Body.parse(plain)
            #expect((parsed != nil) == valid, "\(name)")
            if let parsed, s["text"] == nil {
                #expect(String(decoding: parsed.encoded(), as: UTF8.self) == s.str("body"), "\(name)")
                #expect(parsed.group == s.str("group"))
            }
        }
    }

    @Test func aBodyOfALaterKindIsReadWithItsCommonMembers() throws {
        let s = try #require(try RingVec.load().arr("seals").first { $0.str("name") == "later kind with an unknown member" })
        let b = try InboxRing.Body.parse(Array(s.str("body").utf8))
        #expect(b.kind == "later" && !b.isKnown && b.urgency == 2 && b.ref == "" && b.group == b.id)
    }

    @Test func failsDoNotOpen() throws {
        let v = try RingVec.load()
        let secrets = RingVec.secrets(v)
        for f in v.arr("fails") {
            let secret = try #require(InboxRing.parseKey(secrets[f.str("secret")]?.str("key") ?? ""))
            let k = try InboxRing.derive(secret: secret)
            let sealed = B64URL.decodeStrict(f.str("sealed")) ?? []
            #expect(throws: WireError.self, "\(f.str("name"))") { _ = try InboxRing.open(key: k.seal, collapse: f.str("collapse"), sealed: sealed) }
            if f["size"] != nil { #expect(InboxRing.decodeSealed(f.str("sealed")) == nil) }
        }
    }

    @Test func theCallCarriesTheTokenTheSealedTextAndTheCollapseValue() throws {
        let v = try RingVec.load()
        let call = v.obj("call")
        let seal = try #require(v.arr("seals").first { $0.str("name") == call.str("seal") })
        let o = try #require(try JSONSerialization.jsonObject(with: Data(call.str("text").utf8)) as? [String: Any])
        #expect(o.str("token") == RingVec.secrets(v)["s1"]?.str("token") && o.str("body") == seal.str("sealed") && o.str("collapse") == seal.str("collapse"))
    }

    @Test func sanitisation() throws {
        // Read with JSONDecoder: JSONSerialization drops a leading U+FEFF from a string value.
        struct Case: Decodable { var name: String; var `in`: String?; var in_hex: String?; var out: String; var replaced: Bool }
        struct File: Decodable { var texts: [Case] }
        let cases = try JSONDecoder().decode(File.self, from: try RingVec.raw()).texts
        #expect(cases.count == 24)
        for t in cases {
            let r: (text: String, replaced: Bool)
            if let h = t.in_hex { r = InboxRing.text(bytes: hx(h)) } else {
                let s = t.in ?? ""
                r = InboxRing.text(s)
                #expect(InboxRing.text(bytes: Array(s.utf8)) == r, "\(t.name)")
            }
            #expect(r.text == t.out, "\(t.name)")
            #expect(r.replaced == t.replaced, "\(t.name)")
        }
    }

    @Test func declaredKeys() throws {
        // The phone checks only the key; the URL rules and the policy's ring hosts are the Inbox's.
        for d in try RingVec.load().arr("decls") where d.str("state") == "" || d.str("state") == "bad_key" {
            #expect((InboxRing.parseKey(d.str("key")) != nil) == (d.str("state") == ""), "\(d.str("name"))")
        }
    }
}

@Suite struct InboxRingBodyTests {
    static let secret = [UInt8](0..<32)

    func sealed(_ text: String, group: String) throws -> (InboxRing.Keys, String, [UInt8]) {
        let k = try InboxRing.derive(secret: Self.secret)
        let c = InboxRing.collapse(key: k.collapse, group: group)
        return (k, c, try InboxRing.seal(key: k.seal, collapse: c, body: Array(text.utf8)))
    }

    @Test func wrongKeyTamperedByteWrongCollapseAndWrongSize() throws {
        let (k, c, s) = try sealed(#"{"v":1,"id":"r-1","kind":"done","ref":"t-1","at":5,"sent":6,"title":"","body":"","agent":"","urgency":1}"#, group: "r-1")
        #expect(throws: Never.self) { _ = try InboxRing.open(key: k.seal, collapse: c, sealed: s) }
        let other = try InboxRing.derive(secret: [UInt8](repeating: 7, count: 32))
        #expect(throws: WireError.self) { _ = try InboxRing.open(key: other.seal, collapse: c, sealed: s) }
        #expect(throws: WireError.self) { _ = try InboxRing.open(key: k.seal, collapse: InboxRing.collapse(key: k.collapse, group: "r-2"), sealed: s) }
        for i in [0, 12, 700, s.count - 1] {
            var t = s; t[i] ^= 1
            #expect(throws: WireError.self) { _ = try InboxRing.open(key: k.seal, collapse: c, sealed: t) }
        }
        #expect(throws: WireError.self) { _ = try InboxRing.open(key: k.seal, collapse: c, sealed: Array(s.dropLast())) }
        #expect(throws: WireError.self) { _ = try InboxRing.open(key: k.seal, collapse: c, sealed: s + [0]) }
        #expect(throws: WireError.self) { _ = try InboxRing.seal(key: k.seal, collapse: "short", body: []) }
        #expect(throws: WireError.self) { _ = try InboxRing.seal(key: k.seal, collapse: c, body: [UInt8](repeating: 0x41, count: InboxRing.plainBytes + 1)) }
    }

    @Test func boundsAndTypes() throws {
        func ok(_ s: String) -> Bool { (try? InboxRing.Body.parse(Array(s.utf8))) != nil }
        let base = #"{"v":1,"id":"r-1","kind":"done","ref":"t-1","at":5,"sent":6,"title":"T","body":"B","agent":"A","urgency":1}"#
        #expect(ok(base))
        #expect(!ok(base.replacingOccurrences(of: #""v":1"#, with: #""v":2"#)))
        #expect(!ok(base.replacingOccurrences(of: #""sent":6"#, with: #""sent":0"#)))                    // not sealed
        #expect(!ok(base.replacingOccurrences(of: #""urgency":1"#, with: #""urgency":2"#)))              // urgency of the kind
        #expect(!ok(base.replacingOccurrences(of: #""urgency":1"#, with: #""urgency":true"#)))           // a boolean is not a number
        #expect(!ok(base.replacingOccurrences(of: #""at":5"#, with: #""at":5.5"#)))
        #expect(!ok(base.replacingOccurrences(of: #""title":"T""#, with: #""title":1"#)))
        #expect(!ok(base.replacingOccurrences(of: #""ref":"t-1""#, with: #""ref":"""#)))                // done needs its task
        #expect(!ok(base.replacingOccurrences(of: #""id":"r-1""#, with: #""id":"r 1""#)))
        #expect(!ok(base.replacingOccurrences(of: #""title":"T""#, with: "\"title\":\"" + String(repeating: "x", count: 121) + "\"")))
        #expect(ok(base.replacingOccurrences(of: #""title":"T""#, with: "\"title\":\"" + String(repeating: "x", count: 120) + "\"")))
        #expect(!ok(base.replacingOccurrences(of: #""agent":"A""#, with: "\"agent\":\"" + String(repeating: "字", count: 11) + "\"")))   // 33 bytes
        #expect(!ok(#"["v"]"#) && !ok("not json"))
        #expect(!ok(String(repeating: " ", count: 1537)))
        let ask = #"{"v":1,"id":"a-1","kind":"ask","ref":"a-1","task":"t-1","at":5,"sent":6,"title":"","body":"Bash: ls","agent":"","urgency":2,"ask":{"type":"approval","form":"","risk":1,"deny":1,"free":0,"expires":9,"clipped":false}}"#
        #expect(ok(ask))
        #expect(!ok(ask.replacingOccurrences(of: #""risk":1"#, with: #""risk":3"#)))
        #expect(!ok(ask.replacingOccurrences(of: #""form":"""#, with: #""form":"poem""#)))
        #expect(!ok(ask.replacingOccurrences(of: #""deny":1"#, with: #""deny":8"#)))
        #expect(!ok(ask.replacingOccurrences(of: #""clipped":false"#, with: #""clipped":0"#)))
        // Absent or null, `clipped` and `risk` fail closed: the banner is taken as incomplete and the request as high risk.
        func askOf(_ text: String) throws -> InboxRing.Ask { try #require(try InboxRing.Body.parse(Array(text.utf8)).ask) }
        #expect(try askOf(ask).clipped == false && askOf(ask).risk == 1)
        #expect(try askOf(ask.replacingOccurrences(of: #","clipped":false"#, with: "")).clipped == true)
        #expect(try askOf(ask.replacingOccurrences(of: #""clipped":false"#, with: #""clipped":null"#)).clipped == true)
        #expect(try askOf(ask.replacingOccurrences(of: #""risk":1,"#, with: "")).risk == 2)
        #expect(try askOf(ask.replacingOccurrences(of: #""risk":1"#, with: #""risk":null"#)).risk == 2)
        #expect(try askOf(ask.replacingOccurrences(of: #""risk":1"#, with: #""risk":0"#)).risk == 0)
        #expect(!ok(ask.replacingOccurrences(of: #""type":"approval""#, with: #""type":"vote""#)))
        let close = #"{"v":1,"id":"c-1","kind":"close","ref":"a-1","at":5,"sent":6,"title":"","body":"","agent":"","urgency":0,"close":{"reason":"answered","by":"Terminal"}}"#
        #expect(ok(close) && !ok(close.replacingOccurrences(of: "answered", with: "superseded")))
    }

    @Test func theCanonicalTextEscapesAsTheInboxDoes() throws {
        let b = InboxRing.Body(id: "r-1", kind: "done", ref: "t-1", at: 5, sent: 6, title: "3 < 4 & \"ok\"", body: "a\\b\u{2028}\u{1}", agent: "A")
        #expect(String(decoding: b.encoded(), as: UTF8.self) ==
                #"{"v":1,"id":"r-1","kind":"done","ref":"t-1","at":5,"sent":6,"title":"3 < 4 & \"ok\"","body":"a\\b\u2028\u0001","agent":"A","urgency":1}"#)
        #expect(try InboxRing.Body.parse(b.encoded()) == b)
    }

    @Test func theMACCoversEveryFieldAndItsName() {
        let key = [UInt8](repeating: 3, count: 32)
        let f = ["anet.ref": "inba_k_a-1", "anet.kind": "ask"]
        let m = InboxRing.mac(key: key, fields: f)
        #expect(m.count == 43 && InboxRing.sameMAC(m, InboxRing.mac(key: key, fields: f)))
        #expect(!InboxRing.sameMAC(m, InboxRing.mac(key: key, fields: ["anet.ref": "inba_k_a-2", "anet.kind": "ask"])))
        #expect(!InboxRing.sameMAC(m, InboxRing.mac(key: key, fields: ["anet.ref": "inba_k_a-1", "anet.kind": "ask", "anet.x": ""])))
        #expect(!InboxRing.sameMAC(m, InboxRing.mac(key: [UInt8](repeating: 4, count: 32), fields: f)))
    }
}
