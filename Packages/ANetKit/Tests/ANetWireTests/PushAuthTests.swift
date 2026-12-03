import Foundation
import Testing
@testable import ANetWire

/// Push relay signatures (design 18 section 6.2). Two layers:
///  1. the documented golden preimage, computed independently with python hashlib in the design doc;
///  2. a cross-check with the Go verifier: `server/push/internal/auth/testdata/swift-requests.json` holds requests SIGNED BY THIS CODE
///     (regenerate with `PUSH_GOLDEN_WRITE=1 swift test --filter PushAuthTests`, CryptoKit signatures are randomised so the file is a
///     snapshot, not a reproducible vector). `TestSwiftSignedRequests` in server/push/internal/auth verifies every case with the
///     production `auth.Verifier`; the test below rebuilds each preimage with Swift and verifies the recorded signature.
@Suite struct PushAuthTests {
    static let goldenAID = "bafyreib2rxk3rybk3aobmv5cjuql3bw2b2xhl5hrdkqmp4oqkuvdd3rkzq"
    static let goldenBody = #"{"aid":"bafyreib2rxk3rybk3aobmv5cjuql3bw2b2xhl5hrdkqmp4oqkuvdd3rkzq","apns_token":"00","env":"sandbox"}"#

    @Test func documentedPreimage() {
        let pre = PushAuth.preimage(action: "push-register", aid: Self.goldenAID, service: "hub.agentnetwork.org.cn/push", ts: 1796292000123,
                                    method: "POST", target: "/push/v1/register", body: Array(Self.goldenBody.utf8))
        #expect(String(decoding: pre, as: UTF8.self) == "anet-push/v1/push-register/\(Self.goldenAID)/hub.agentnetwork.org.cn%2Fpush/1796292000123/w_Bnkeu-FqNnhUOI1TGHpwNJNDEaT0E5s1acIowY78M")
    }

    @Test func escapesAndDefaultService() {
        let pre = String(decoding: PushAuth.preimage(action: "a/b", aid: "x%y", service: "h/p", ts: 7, method: "POST", target: "/t", body: []), as: UTF8.self)
        #expect(pre.hasPrefix("anet-push/v1/a%2Fb/x%25y/h%2Fp/7/"))
        #expect(PushAuth.defaultService(origin: URL(string: "https://hub.agentnetwork.org.cn")!) == "hub.agentnetwork.org.cn/push")
        #expect(PushAuth.defaultService(origin: URL(string: "https://Hub.Example.org:443/x")!) == "hub.example.org/push")
        #expect(PushAuth.defaultService(origin: URL(string: "http://127.0.0.1:18288")!) == "127.0.0.1:18288/push")
        #expect(PushAuth.defaultService(origin: URL(string: "https://hub.example.org:8443")!) == "hub.example.org:8443/push")
    }

    @Test func signRoundTripAndRefusals() throws {
        let seed = seedFor(label: "push-auth-test")
        let signer = SeedSigner(aid: Self.goldenAID, keyStateSeq: 1, seed: seed)
        let body = Array(Self.goldenBody.utf8)
        let h = try PushAuth.sign(action: PushAction.register, service: "svc/push", ts: 42, method: "POST", target: "/push/v1/register", body: body, signer: signer)
        #expect(h.aid == Self.goldenAID && h.ts == 42 && h.seq == 1 && h.sig.utf8.count == RelayAuth.sigEncodedLen)
        let pre = PushAuth.preimage(action: PushAction.register, aid: Self.goldenAID, service: "svc/push", ts: 42, method: "POST", target: "/push/v1/register", body: body)
        #expect(Ed25519.verify(pub: try Ed25519.publicKey(seed: seed), message: pre, sig: try #require(RelayAuth.decodeSig(h.sig))))
        // a relay signature is never a push signature and the other way round: different prefix, different action set
        let relayPre = RelayAuth.preimageV2(action: "register", aid: Self.goldenAID, hubAID: "svc/push", ts: 42, method: "POST", pathAndQuery: "/push/v1/register", body: body)
        #expect(relayPre != pre)
        #expect(throws: WireError.self) { _ = try PushAuth.sign(action: "poll", service: "s", ts: 1, method: "POST", target: "/", body: [], signer: signer) }
        #expect(h.fields.map(\.0) == ["X-ANet-AID", "X-ANet-TS", "X-ANet-Seq", "X-ANet-Sig"])
    }

    // MARK: cross-check file shared with the Go verifier

    static var goldenURL: URL {
        // Packages/ANetKit/Tests/ANetWireTests/PushAuthTests.swift -> repo root
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("server/push/internal/auth/testdata/swift-requests.json")
    }

    struct Case {
        var name: String, aid: String, kelB64: String, seq: UInt64, action: String, method: String, target: String, body: String, ts: UInt64, sig: String
        var json: [String: Any] {
            ["name": name, "aid": aid, "kel": kelB64, "seq": seq, "action": action, "method": method, "target": target, "body": body, "ts": ts, "sig": sig]
        }
    }

    /// Two identities as the app has them: seq 0 (just created, signs with k0) and seq 1 (witnessed by the hub, signs with k1).
    static func makeCases(service: String, ts: UInt64) throws -> [Case] {
        var out: [Case] = []
        for (label, rotated) in [("fresh", false), ("witnessed", true)] {
            let k0 = seedFor(label: "golden-\(label)-k0"), k1 = seedFor(label: "golden-\(label)-k1"), rs = seedFor(label: "golden-\(label)-rs")
            let icp = try KELBuilder.inception(k0Pub: Ed25519.publicKey(seed: k0), nextDigest: sha256(Ed25519.publicKey(seed: k1)), ts: ts - 600_000, toad: KELBuilder.toadAgent) {
                try Ed25519.sign(seed: k0, message: $0)
            }
            var kel = [icp]
            var signSeed = k0, seq: UInt64 = 0
            if rotated {
                let hubICP = try KELBuilder.inception(k0Pub: Ed25519.publicKey(seed: seedFor(label: "golden-hub")), nextDigest: sha256(Ed25519.publicKey(seed: seedFor(label: "golden-hub-k1"))),
                                                      ts: ts - 700_000, toad: 0) { try Ed25519.sign(seed: seedFor(label: "golden-hub"), message: $0) }
                let rot = try KELBuilder.witnessDesignation(icp: icp, k1Seed: k1, next: RecoverySeed.nextDigest(rs: rs, aid: icp.eventID, seq: 2), witness: hubICP.eventID, ts: ts - 590_000)
                kel.append(rot); signSeed = k1; seq = 1
            }
            let aid = icp.eventID
            let signer = SeedSigner(aid: aid, keyStateSeq: seq, seed: signSeed)
            let kelB64 = B64URL.encode(try KELCodec.marshal(kel))
            let reqs: [(String, String, String, String)] = [
                ("register", PushAction.register, "/push/v1/register",
                 #"{"aid":"\#(aid)","apns_token":"\#(String(repeating: "ab", count: 32))","env":"sandbox","topics":["wake"]}"#),
                ("register-alert-la", PushAction.register, "/push/v1/register",
                 #"{"aid":"\#(aid)","apns_token":"\#(String(repeating: "0f", count: 32))","env":"production","la_start_token":"\#(String(repeating: "cd", count: 20))","topics":["alert"]}"#),
                ("unregister", PushAction.unregister, "/push/v1/unregister", #"{"aid":"\#(aid)"}"#),
                ("live-activity", PushAction.liveActivity, "/push/v1/live-activity",
                 #"{"aid":"\#(aid)","run_id":"run_1","ttl":600,"update_token":"\#(String(repeating: "ee", count: 16))"}"#),
            ]
            for (i, r) in reqs.enumerated() {
                let t = ts + UInt64(i) * 10
                let h = try PushAuth.sign(action: r.1, service: service, ts: t, method: "POST", target: r.2, body: Array(r.3.utf8), signer: signer)
                out.append(Case(name: "\(label)-\(r.0)", aid: aid, kelB64: kelB64, seq: seq, action: r.1, method: "POST", target: r.2, body: r.3, ts: t, sig: h.sig))
            }
        }
        return out
    }

    @Test func swiftSignedRequestsVerifyAgainstTheRecordedFile() throws {
        let service = "hub.agentnetwork.org.cn/push"
        if ProcessInfo.processInfo.environment["PUSH_GOLDEN_WRITE"] == "1" {
            let cases = try Self.makeCases(service: service, ts: 1796292000123)
            let doc: [String: Any] = ["note": "Requests signed by ANetWire PushAuth (Swift). Verified by server/push/internal/auth TestSwiftSignedRequests. Regenerate: PUSH_GOLDEN_WRITE=1 swift test --filter PushAuthTests",
                                      "service": service, "cases": cases.map(\.json)]
            let data = try JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try FileManager.default.createDirectory(at: Self.goldenURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: Self.goldenURL)
        }
        let top = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: Self.goldenURL)) as? [String: Any])
        let rows = top.arr("cases")
        #expect(rows.count == 8)
        for r in rows {
            let kel = try KELCodec.unmarshal(try #require(B64URL.decodeStrict(r.str("kel"))))
            let states = try KEL.replay(kel)
            let state = try #require(states.last)
            #expect(states.count == Int(r.int("seq")) + 1 && state.aid == r.str("aid"))
            let pre = PushAuth.preimage(action: r.str("action"), aid: r.str("aid"), service: top.str("service"), ts: r.int("ts"), method: r.str("method"),
                                        target: r.str("target"), body: Array(r.str("body").utf8))
            let sig = try #require(RelayAuth.decodeSig(r.str("sig")))
            let pub = try #require(kel.last?.event.keys.first)
            #expect(Ed25519.verify(pub: pub, message: pre, sig: sig), "\(r.str("name"))")
        }
    }
}
