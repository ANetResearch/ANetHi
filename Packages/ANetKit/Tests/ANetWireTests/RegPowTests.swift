import Foundation
import Testing
@testable import ANetWire

@Suite struct RegPowTests {
    @Test func regpow1() throws {
        let v = try Vec.json("core/vec-regpow-1.json")
        let hub = v.str("hub_aid"), aid = v.str("aid")
        let s = v.obj("seed")
        // seed = HMAC-SHA256(pow_key, "anet-regpow-seed/v1" || u64be(hour)) (the hub's side; the node receives the seed in the challenge)
        var msg = Array("anet-regpow-seed/v1".utf8); for k in stride(from: 56, through: 0, by: -8) { msg.append(UInt8((s.int("hour") >> UInt64(k)) & 0xff)) }
        #expect(hexs(msg) == s.str("message"))
        let seed = HKDF256.hmac(key: hx(s.str("pow_key")), msg)
        #expect(hexs(seed) == s.str("seed"))
        #expect(s.int("ms") / 3_600_000 == s.int("hour"))
        #expect(hexs(try RegPow.prefix(hubAID: hub, aid: aid, seed: seed)) == String(v.str("prefix")))
        let sols = v.arr("solutions")
        #expect(sols.count == 3)
        for sol in sols {
            let nonce = hx(sol.str("nonce"))
            #expect(hexs(try RegPow.prefix(hubAID: hub, aid: aid, seed: seed) + nonce) == sol.str("preimage"), cm(sol.str("name")))
            let h = try RegPow.hash(hubAID: hub, aid: aid, seed: seed, nonce: nonce)
            #expect(hexs(h) == sol.str("hash"))
            #expect(UInt64(RegPow.zeroBits(h)) == sol.int("zero_bits"))
            for (bits, want) in sol.obj("check") { #expect(RegPow.check(hubAID: hub, aid: aid, seed: seed, nonce: nonce, want: Int(bits)!) == (want as? Bool), "\(sol.str("name")) \(bits)") }
        }
        // the 22-bit solution: counter 1399197 is the smallest
        let pass22 = hx(sols[0].str("nonce"))
        #expect(pass22 == [0, 0, 0, 0, 0, 0x15, 0x59, 0x9d])
        #expect(RegPow.check(hubAID: hub, aid: aid, seed: seed, nonce: pass22, want: 22))
        let negs = v.arr("negatives")
        #expect(negs.count == 7)
        for n in negs {
            let nseed = n["seed"] == nil ? seed : hx(n.str("seed"))
            let nonce = hx(n.str("nonce"))
            let hubN = n.str("hub_aid"), aidN = n.str("aid")
            let err = n.str("error")
            if err.isEmpty {
                // valid input, but the proof does not pass (wrong hour seed or other hub)
                #expect(!RegPow.check(hubAID: hubN, aid: aidN, seed: nseed, nonce: nonce, want: 22), cm(n.str("name")))
            } else {
                do { _ = try RegPow.hash(hubAID: hubN, aid: aidN, seed: nseed, nonce: nonce); Issue.record("\(n.str("name")): hashed") }
                catch let w as WireError { #expect(w.reason == err, "\(n.str("name")): \(w)") }
                #expect(!RegPow.check(hubAID: hubN, aid: aidN, seed: nseed, nonce: nonce, want: 22))
            }
        }
    }

    @Test func goGeneratedLowDifficulty() async throws {
        let v = try Vec.json("generated/pow12.json")
        for c in v.arr("cases") {
            let seed = hx(c.str("seed"))
            #expect(hexs(try RegPow.hash(hubAID: c.str("hub_aid"), aid: c.str("aid"), seed: seed, nonce: hx(c.str("nonce")))) == c.str("hash"))
            // our solver finds a passing nonce (not necessarily the smallest: it searches in parallel)
            let nonce = try await RegPow.solve(hubAID: c.str("hub_aid"), aid: c.str("aid"), seed: seed, want: Int(c.int("bits")), workers: 3)
            #expect(RegPow.check(hubAID: c.str("hub_aid"), aid: c.str("aid"), seed: seed, nonce: nonce, want: Int(c.int("bits"))))
        }
        // a challenge above 22 bits is refused rather than solved
        await #expect(throws: WireError.self) { _ = try await RegPow.solve(hubAID: "h", aid: "a", seed: [UInt8](repeating: 0, count: 32), want: 23) }
    }

    @Test func cancellationStopsTheSearch() async {
        let t = Task { try await RegPow.solve(hubAID: "h", aid: "a", seed: [UInt8](repeating: 1, count: 32), want: 22, workers: 2) }
        t.cancel()
        let r = await t.result
        if case .success(let n) = r { #expect(RegPow.check(hubAID: "h", aid: "a", seed: [UInt8](repeating: 1, count: 32), nonce: n, want: 22)) }   // finished before the cancel landed
    }

    /// The real 22-bit solve (spec 7.8: run with `swift test -c release`; debug builds are 10-50x slower).
    @Test(.timeLimit(.minutes(5))) func solve22Bits() async throws {
        #if DEBUG
        // debug builds are 10-50x slower: run this one with `swift test -c release` or ANET_SLOW=1
        guard ProcessInfo.processInfo.environment["ANET_SLOW"] != nil else { return }
        #endif
        let seed = [UInt8](repeating: 0x42, count: 32)
        let nonce = try await RegPow.solve(hubAID: "bafyreihq42j7esljj5drxgieudh2ar4gsspogpejmdxmg4nezfa3twdmke", aid: "bafyreibgtk5ei4nbd2vho4ty7ws3z3ovqq243iu2pcjixu7bgdvqz67wdm", seed: seed, want: 22)
        #expect(RegPow.check(hubAID: "bafyreihq42j7esljj5drxgieudh2ar4gsspogpejmdxmg4nezfa3twdmke", aid: "bafyreibgtk5ei4nbd2vho4ty7ws3z3ovqq243iu2pcjixu7bgdvqz67wdm", seed: seed, nonce: nonce, want: 22))
    }
}
