import ANetWire
import Foundation
import Testing
import HiCore
@testable import ANetHi

// The phone's side of the push relay API (design 18). Fakes for the node, the network and the clock; the real signing is covered by
// ANetWireTests/PushAuthTests and the Go verifier (server/push/internal/auth TestSwiftSignedRequests).

nonisolated final class FakePushNode: PushNodeAccess, @unchecked Sendable {
    private let lock = NSLock()
    var aid = "bafyreib2rxk3rybk3aobmv5cjuql3bw2b2xhl5hrdkqmp4oqkuvdd3rkzq"
    var seq: UInt64 = 1
    var hasIdentity = true
    var failSigning = false
    private(set) var signed: [(action: String, service: String, target: String, body: String)] = []
    private(set) var raised: [(String, UInt64)] = []
    private var clock: UInt64 = 1_800_000_000_000
    func sign(action: String, service: String, method: String, target: String, body: [UInt8]) async throws -> PushSignature {
        try lock.withLock {
            guard hasIdentity else { throw PushSignError.noIdentity }
            if failSigning { throw PushSignError.unavailable }
            signed.append((action, service, target, String(decoding: body, as: UTF8.self)))
            clock += 1
            return PushSignature(aid: aid, ts: clock, seq: seq, sig: String(repeating: "A", count: 86))
        }
    }
    func raiseClock(service: String, floor: UInt64) async { lock.withLock { raised.append((service, floor)); clock = max(clock, floor) } }
    func identityTip() async -> (aid: String, keyStateSeq: UInt64)? { lock.withLock { hasIdentity ? (aid, seq) : nil } }
}

nonisolated final class ScriptedHTTP: PushHTTP, @unchecked Sendable {
    private let lock = NSLock()
    var script: [Result<PushResponse, any Error>] = []
    var fallback = PushResponse(status: 200, body: Array(#"{"ok":true}"#.utf8))
    private(set) var requests: [PushRequest] = []
    func post(_ r: PushRequest) async throws -> PushResponse {
        let next: Result<PushResponse, any Error>? = lock.withLock { requests.append(r); return script.isEmpty ? nil : script.removeFirst() }
        switch next { case .success(let v)?: return v; case .failure(let e)?: throw e; case nil: return fallback }
    }
    static func reason(_ status: Int, _ reason: String) -> Result<PushResponse, any Error> { .success(PushResponse(status: status, body: Array(#"{"error":"x","reason":"\#(reason)"}"#.utf8))) }
}

nonisolated final class MemoryPushState: PushStateStore, @unchecked Sendable {
    private let lock = NSLock(); private var r: PushRecord?
    func record() -> PushRecord? { lock.withLock { r } }
    func save(_ x: PushRecord?) { lock.withLock { r = x } }
}

nonisolated final class Lines: @unchecked Sendable {
    private let lock = NSLock(); private var l: [String] = []
    func add(_ s: String) { lock.withLock { l.append(s) } }
    var all: [String] { lock.withLock { l } }
}

nonisolated final class Sleeps: @unchecked Sendable {
    private let lock = NSLock(); private var s: [TimeInterval] = []
    func add(_ t: TimeInterval) { lock.withLock { s.append(t) } }
    var all: [TimeInterval] { lock.withLock { s } }
}

let tokenA = String(repeating: "ab", count: 32)
let tokenB = String(repeating: "cd", count: 32)
let rigEndpoint = PushEndpoint(origin: URL(string: "https://hub.agentnetwork.org.cn")!, service: "hub.agentnetwork.org.cn/push")

private struct Rig {
    let node = FakePushNode(), http = ScriptedHTTP(), state = MemoryPushState(), lines = Lines(), sleeps = Sleeps()
    let clock = ClockBox()
    let reg: PushRegistrar
    init() {
        let node = self.node, http = self.http, state = self.state, lines = self.lines, sleeps = self.sleeps, clock = self.clock
        reg = PushRegistrar(node: node, http: http, store: state, sleep: { sleeps.add($0) }, now: { clock.now }, log: { lines.add($0) })
    }
    func desired(token: String = tokenA, topics: [String] = ["wake"], la: String? = nil, env: PushEnvironment = .sandbox) -> PushDesired {
        PushDesired(tokenHex: token, env: env, topics: topics, laStartHex: la, endpoint: rigEndpoint, aid: node.aid)
    }
}

nonisolated final class ClockBox: @unchecked Sendable {
    private let lock = NSLock(); private var t = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.withLock { t } }
    func advance(_ s: TimeInterval) { lock.withLock { t = t.addingTimeInterval(s) } }
}

@Suite struct PushRegistrarTests {
    @Test func registerSignsTheExactBodyItSends() async throws {
        let r = Rig()
        #expect(await r.reg.apply(r.desired(topics: ["alert"], la: String(repeating: "ef", count: 32))) == .registered)
        let req = try #require(r.http.requests.first)
        let signed = try #require(r.node.signed.first)
        #expect(req.url.absoluteString == "https://hub.agentnetwork.org.cn/push/v1/register")
        #expect(signed.action == "push-register" && signed.service == "hub.agentnetwork.org.cn/push" && signed.target == "/push/v1/register")
        #expect(String(decoding: req.body, as: UTF8.self) == signed.body)          // the signed bytes are the sent bytes
        let o = try json(req)
        #expect(o["aid"] as? String == r.node.aid && o["apns_token"] as? String == tokenA && o["env"] as? String == "sandbox")
        #expect(o["topics"] as? [String] == ["alert"] && o["la_start_token"] as? String == String(repeating: "ef", count: 32))
        #expect(Set(o.keys) == ["aid", "apns_token", "env", "topics", "la_start_token"])        // the relay refuses unknown fields
        for h in ["X-ANet-AID", "X-ANet-TS", "X-ANet-Seq", "X-ANet-Sig"] { #expect(req.headers[h]?.isEmpty == false) }
        #expect(req.headers["X-ANet-Seq"] == "1" && req.headers["Content-Type"] == "application/json")
        // the token apns_token is lower-case hex 64..200 chars: the relay's own rule
        #expect(tokenA.range(of: "^[0-9a-f]{64,200}$", options: .regularExpression) != nil)
    }

    @Test func unchangedIsNotSentAgainUntilADayPasses() async {
        let r = Rig()
        #expect(await r.reg.apply(r.desired()) == .registered)
        #expect(await r.reg.apply(r.desired()) == .unchanged)
        #expect(r.http.requests.count == 1)
        r.clock.advance(23 * 3600)
        #expect(await r.reg.apply(r.desired()) == .unchanged)
        r.clock.advance(2 * 3600)
        #expect(await r.reg.apply(r.desired()) == .registered)
        #expect(await r.reg.apply(r.desired(token: tokenB)) == .registered)               // a new token registers at once
        #expect(await r.reg.apply(r.desired(token: tokenB, topics: ["alert"])) == .registered)   // so do changed topics
        #expect(await r.reg.apply(r.desired(token: tokenB, topics: ["alert"]), force: true) == .registered)
        #expect(r.http.requests.count == 5)
    }

    @Test func backoffOnNetworkAnd5xxThenGivesUp() async {
        let r = Rig()
        r.http.script = [.failure(URLError(.notConnectedToInternet)), ScriptedHTTP.reason(503, "busy"), ScriptedHTTP.reason(429, "rate_limited")]
        #expect(await r.reg.apply(r.desired()) == .registered)
        #expect(r.sleeps.all == [1, 4, 16])
        #expect(r.http.requests.count == 4)
        // every attempt signs again: a signed time is accepted once
        #expect(r.node.signed.count == 4)
        // never succeeds: stops after the allowed attempts, no endless loop
        let r2 = Rig()
        r2.http.fallback = PushResponse(status: 500, body: [])
        #expect(await r2.reg.apply(r2.desired(), attempts: 3) == .failed("http_500"))
        #expect(r2.http.requests.count == 3 && r2.sleeps.all == [1, 4])
        #expect(r2.state.record() == nil)
        // a wake gets only the short schedule
        let r3 = Rig()
        r3.http.fallback = PushResponse(status: 502, body: [])
        #expect(await r3.reg.apply(r3.desired(), attempts: PushRegistrar.backgroundAttempts) == .failed("http_502"))
        #expect(r3.http.requests.count == 2)
    }

    @Test func clockRefusalsSignAgainAboveTheFloor() async {
        let r = Rig()
        r.http.script = [ScriptedHTTP.reason(401, "ts_stale"), ScriptedHTTP.reason(401, "replayed")]
        #expect(await r.reg.apply(r.desired()) == .registered)
        #expect(r.node.raised.count == 2 && r.sleeps.all.isEmpty)
        // more than twice is a refusal, not a loop
        let r2 = Rig()
        r2.http.fallback = ScriptedHTTP.reason(401, "ts_stale").mapSuccess
        #expect(await r2.reg.apply(r2.desired()) == .refused("ts_stale"))
        #expect(r2.http.requests.count == 3)
    }

    @Test func notNowIsNotAnError() async {
        let r = Rig()
        r.http.script = [ScriptedHTTP.reason(401, "unknown_aid")]
        #expect(await r.reg.apply(r.desired()) == .deferred("unknown_aid"))
        r.http.script = [ScriptedHTTP.reason(404, "")]                         // a hub that does not serve /push/
        #expect(await r.reg.apply(r.desired()) == .deferred("no_relay"))
        r.http.script = [ScriptedHTTP.reason(401, "ts_outside_window")]
        #expect(await r.reg.apply(r.desired()) == .deferred("clock"))
        r.node.hasIdentity = false
        #expect(await r.reg.apply(r.desired()) == .deferred("no_identity"))
        r.node.hasIdentity = true; r.node.failSigning = true                 // locked keychain
        #expect(await r.reg.apply(r.desired()) == .deferred("sign"))
        #expect(r.state.record() == nil)
        // a refusal that will not change: no retry
        let r2 = Rig()
        r2.http.script = [ScriptedHTTP.reason(400, "bad_token")]
        #expect(await r2.reg.apply(r2.desired()) == .refused("bad_token"))
        #expect(r2.http.requests.count == 1 && r2.sleeps.all.isEmpty)
    }

    /// Seen on the simulator: a refused registration was sent again after every wake (every few seconds in the e2e loop).
    @Test func aRefusalIsHeldUntilSomethingChanges() async {
        let r = Rig()
        r.http.script = [ScriptedHTTP.reason(400, "bad_token")]
        #expect(await r.reg.apply(r.desired()) == .refused("bad_token"))
        #expect(await r.reg.apply(r.desired()) == .refused("held"))
        #expect(await r.reg.apply(r.desired()) == .refused("held"))
        #expect(r.http.requests.count == 1)
        #expect(await r.reg.apply(r.desired(token: tokenB)) == .registered)         // a new token is a new request
        #expect(r.http.requests.count == 2)
        r.http.script = [ScriptedHTTP.reason(400, "bad_body")]
        #expect(await r.reg.apply(r.desired(token: tokenA)) == .refused("bad_body"))
        r.clock.advance(PushRegistrar.refusalHold + 1)                              // and after the hold, once more
        #expect(await r.reg.apply(r.desired(token: tokenA)) == .registered)
        #expect(await r.reg.apply(r.desired(token: tokenA), force: true) == .registered)
    }

    /// A token of a shape the relay refuses is never sent; a bad Live Activity token is left out instead of sinking the registration.
    @Test func tokenShapesFollowTheRelayRule() async throws {
        #expect(PushRegistrar.validToken(tokenA) && PushRegistrar.validToken(String(repeating: "0a", count: 100)))
        #expect(PushRegistrar.validToken(String(repeating: "ab", count: 128)))      // a simulator's push-to-start token
        #expect(!PushRegistrar.validToken(String(repeating: "ab", count: 20)) && !PushRegistrar.validToken(String(repeating: "ab", count: 257)))
        #expect(!PushRegistrar.validToken(String(repeating: "AB", count: 32)) && !PushRegistrar.validToken(String(repeating: "a", count: 65)))
        let r = Rig()
        #expect(await r.reg.apply(r.desired(token: String(repeating: "ab", count: 257))) == .refused("token_shape"))
        #expect(r.http.requests.isEmpty)
        #expect(await r.reg.apply(r.desired(la: String(repeating: "ef", count: 300))) == .registered)
        let o = try json(r.http.requests.first)
        #expect(o["la_start_token"] == nil && o["apns_token"] as? String == tokenA)
    }

    /// An older relay (200 characters at most) refuses a 256-character push-to-start token with `bad_token`: the phone registers for the
    /// wake without it instead of not at all, and does not send the refused body again on every wake.
    @Test func aRefusedLiveActivityTokenDoesNotCostTheWake() async throws {
        let r = Rig()
        let la = String(repeating: "ef", count: 128)
        r.http.script = [ScriptedHTTP.reason(400, "bad_token")]
        #expect(await r.reg.apply(r.desired(la: la)) == .registered)
        #expect(r.http.requests.count == 2)
        #expect(try json(r.http.requests[0])["la_start_token"] as? String == la && json(r.http.requests[1])["la_start_token"] == nil)
        #expect(await r.reg.apply(r.desired(la: la)) == .unchanged)
        #expect(r.http.requests.count == 2)
    }

    @Test func unregisterWithdrawsAndForgets() async throws {
        let r = Rig()
        #expect(await r.reg.unregister() == .nothingToDo)
        _ = await r.reg.apply(r.desired())
        #expect(await r.reg.apply(nil) == .unregistered)
        let req = try #require(r.http.requests.last)
        #expect(req.url.path == "/push/v1/unregister")
        let o = try json(req)
        #expect(o["apns_token"] as? String == tokenA && o["aid"] as? String == r.node.aid && o.count == 2)
        #expect(r.node.signed.last?.action == "push-unregister")
        #expect(r.state.record() == nil)
        #expect(await r.reg.apply(nil) == .nothingToDo)
    }

    @Test func failedWithdrawalIsKeptForTheNextTry() async {
        let r = Rig()
        _ = await r.reg.apply(r.desired())
        r.http.fallback = PushResponse(status: 503, body: [])
        #expect(await r.reg.unregister(attempts: 1) == .failed("http_503"))
        #expect(r.state.record() != nil)
        r.http.fallback = PushResponse(status: 200, body: [])
        #expect(await r.reg.unregister() == .unregistered)
        #expect(r.state.record() == nil)
        // a key that no longer exists, or a relay that no longer knows us, leaves nothing to withdraw
        let r2 = Rig()
        _ = await r2.reg.apply(r2.desired()); r2.node.hasIdentity = false
        #expect(await r2.reg.unregister() == .unregistered && r2.state.record() == nil)
    }

    @Test func movingToAnotherHubWithdrawsFromTheOldOne() async {
        let r = Rig()
        _ = await r.reg.apply(r.desired())
        let other = PushEndpoint(origin: URL(string: "https://hub.example.org")!, service: "hub.example.org/push")
        var d = r.desired(); d.endpoint = other
        #expect(await r.reg.apply(d) == .registered)
        #expect(r.http.requests.map(\.url.absoluteString) == ["https://hub.agentnetwork.org.cn/push/v1/register", "https://hub.agentnetwork.org.cn/push/v1/unregister",
                                                               "https://hub.example.org/push/v1/register"])
    }

    @Test func liveActivityTokensFollowTheRegistration() async throws {
        let r = Rig()
        let la = String(repeating: "7f", count: 32)
        // before the device is registered the token is only remembered
        #expect(await r.reg.liveActivity(runID: "task 1/ä", tokenHex: la, ttl: 3600, endpoint: rigEndpoint, aid: r.node.aid) == .deferred("not_registered"))
        #expect(r.http.requests.isEmpty)
        _ = await r.reg.apply(r.desired())
        #expect(r.http.requests.map(\.url.path) == ["/push/v1/register", "/push/v1/live-activity"])
        var o = try json(r.http.requests[1])
        #expect(o["run_id"] as? String == "task_1__" && o["update_token"] as? String == la && o["ttl"] as? Int == 3600)
        // the activity ends: ttl 0, no token in the body, and it is not re-sent after the next registration
        #expect(await r.reg.liveActivity(runID: "task 1/ä", tokenHex: nil, ttl: 0, endpoint: rigEndpoint, aid: r.node.aid) == .registered)
        o = try json(r.http.requests[2])
        #expect(o["ttl"] as? Int == 0 && o["update_token"] == nil)
        _ = await r.reg.apply(r.desired(), force: true)
        #expect(r.http.requests.count == 4)
        #expect(r.node.signed.allSatisfy { ["push-register", "push-live-activity"].contains($0.action) })
        #expect(PushRegistrar.runID("") == "_" && PushRegistrar.runID(String(repeating: "a", count: 80)).count == 64)
    }

    @Test func neitherTokensNorAIDsReachTheLog() async {
        let r = Rig()
        let la = String(repeating: "7f", count: 32)
        r.http.script = [.failure(URLError(.timedOut)), ScriptedHTTP.reason(401, "unknown_aid")]
        _ = await r.reg.apply(r.desired(la: la))
        r.http.script = []
        _ = await r.reg.apply(r.desired(la: la), force: true)
        _ = await r.reg.liveActivity(runID: "run-secret-id", tokenHex: la, ttl: 600, endpoint: rigEndpoint, aid: r.node.aid)
        _ = await r.reg.apply(nil)
        let text = r.lines.all.joined(separator: "\n")
        #expect(!text.isEmpty)
        for secret in [tokenA, la, r.node.aid, "run-secret-id", String(repeating: "A", count: 20)] { #expect(!text.contains(secret), "\(secret.prefix(8))") }
        #expect(text.contains(PushLog.tag(tokenA)))
        #expect(PushLog.tag(tokenA).count == 8)
    }

    @Test func aNewerApplySupersedesARetryInFlight() async {
        let node = FakePushNode(), http = ScriptedHTTP(), state = MemoryPushState()
        http.script = [.success(PushResponse(status: 503, body: []))]                          // the first attempt fails, then the retry sleeps
        let reg = PushRegistrar(node: node, http: http, store: state, sleep: { _ in try? await Task.sleep(for: .milliseconds(300)) })
        func d(_ t: String) -> PushDesired { PushDesired(tokenHex: t, env: .sandbox, topics: ["wake"], laStartHex: nil, endpoint: rigEndpoint, aid: node.aid) }
        let first = Task { await reg.apply(d(tokenA)) }
        try? await Task.sleep(for: .milliseconds(80))                                         // the first is now asleep between attempts
        #expect(await reg.apply(d(tokenB)) == .registered)                                    // the token changed: the newer call wins
        #expect(await first.value == .superseded)                                             // and the old retry gives up instead of sending a stale token
        #expect(state.record()?.tokenHex == tokenB)
        #expect(http.requests.count == 2)
    }
}

private extension Result where Success == PushResponse, Failure == any Error {
    var mapSuccess: PushResponse { if case .success(let r) = self { return r }; return PushResponse(status: 500, body: []) }
}

@Suite struct PushConfigTests {
    @Test func environmentFollowsTheProfileNotTheConfiguration() throws {
        func profile(_ aps: String?) -> Data {
            let ents = aps.map { "<key>aps-environment</key><string>\($0)</string>" } ?? ""
            let xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\"><dict><key>Name</key><string>x</string><key>Entitlements</key><dict>\(ents)</dict></dict></plist>"
            return Data([0x30, 0x82, 0x01]) + Data(xml.utf8) + Data([0x00, 0x01, 0x02])           // CMS junk around the plist
        }
        #expect(PushEnvironment.detect(profile: profile("development"), isSimulator: false) == .sandbox)
        #expect(PushEnvironment.detect(profile: profile("production"), isSimulator: false) == .production)
        #expect(PushEnvironment.detect(profile: profile(nil), isSimulator: false) == .production)
        #expect(PushEnvironment.detect(profile: Data([1, 2, 3]), isSimulator: false) == .production)
        #expect(PushEnvironment.detect(profile: nil, isSimulator: false) == .production)             // App Store / TestFlight: no profile
        #expect(PushEnvironment.detect(profile: profile("production"), isSimulator: true) == .sandbox)
    }

    @Test func endpointFromTheHub() {
        let prod = PushEndpoint.resolve(hubURL: URL(string: "https://hub.agentnetwork.org.cn"), arguments: [], debugBuild: false)
        #expect(prod == PushEndpoint(origin: URL(string: "https://hub.agentnetwork.org.cn")!, service: "hub.agentnetwork.org.cn/push"))
        #expect(prod?.url("register").absoluteString == "https://hub.agentnetwork.org.cn/push/v1/register")
        #expect(PushEndpoint.target("live-activity") == "/push/v1/live-activity")
        #expect(PushEndpoint.resolve(hubURL: nil, arguments: [], debugBuild: false) == nil)
        // Release ignores the rig arguments; DEBUG honours them
        let args = ["-HiPushOrigin", "http://127.0.0.1:19099", "-HiPushService", "rig.test/push"]
        #expect(PushEndpoint.resolve(hubURL: URL(string: "https://hub.agentnetwork.org.cn"), arguments: args, debugBuild: false)?.service == "hub.agentnetwork.org.cn/push")
        #expect(PushEndpoint.resolve(hubURL: nil, arguments: args, debugBuild: true) == PushEndpoint(origin: URL(string: "http://127.0.0.1:19099")!, service: "rig.test/push"))
        #expect(PushEndpoint.resolve(hubURL: nil, arguments: ["-HiPushOrigin", "http://127.0.0.1:19099"], debugBuild: true)?.service == "127.0.0.1:19099/push")
        // a plain-http hub that is not local is refused in every build
        #expect(PushEndpoint.resolve(hubURL: URL(string: "http://example.com"), arguments: [], debugBuild: true) == nil)
    }

    @Test func hexOfAToken() {
        #expect(PushHex.encode(Data([0x00, 0xab, 0x0f, 0xff])) == "00ab0fff")
    }
}

/// ANet Inbox 0.4.1 (rings, design "Audible push" 4.3.3): the registration carries the ring hashes, a relay without rings is registered
/// again without them, and the answer says which hashes another AID holds.
@Suite struct PushRegistrarRingTests {
    static let h1 = String(repeating: "1a", count: 32), h2 = String(repeating: "2b", count: 32)

    @Test func theBodyCarriesTheSortedHashesAndTheFingerprintFollows() async throws {
        let r = Rig()
        var d = r.desired(); d.rings = [Self.h2, Self.h1, Self.h2, "not-a-hash"]
        r.http.fallback = PushResponse(status: 200, body: Array(#"{"ok":true,"features":["ring"]}"#.utf8))
        #expect(await r.reg.apply(d) == .registered)
        let o = try json(r.http.requests.first)
        #expect(o["rings"] as? [String] == [Self.h1, Self.h2] && o["topics"] as? [String] == ["wake"])
        let rec = try #require(await r.reg.record())
        #expect(rec.rings == [Self.h1, Self.h2] && rec.ringFeature == true && rec.ringsRefused == nil)
        #expect(PushRegistrar.fingerprint(d) != PushRegistrar.fingerprint(r.desired()))
        #expect(await r.reg.apply(d) == .unchanged)
        // A registration without rings: the relay removes them, and the record holds none.
        #expect(await r.reg.apply(r.desired()) == .registered)
        #expect(Set(try json(r.http.requests.last).keys) == ["aid", "apns_token", "env", "topics"])
        #expect(await r.reg.record()?.rings == nil)
    }

    @Test func aRelayWithoutRingsIsRegisteredAgainWithoutThem() async throws {
        let r = Rig()
        r.http.script = [ScriptedHTTP.reason(400, "bad_body")]
        r.http.fallback = PushResponse(status: 200, body: Array(#"{"ok":true}"#.utf8))
        var d = r.desired(); d.rings = [Self.h1]
        #expect(await r.reg.apply(d) == .registered)
        #expect(r.http.requests.count == 2)
        #expect(try json(r.http.requests[0])["rings"] as? [String] == [Self.h1])
        #expect(try json(r.http.requests[1])["rings"] == nil)
        let rec = try #require(await r.reg.record())
        #expect(rec.ringsRefused == true && rec.rings == nil && rec.ringFeature == false)
        // The record's fingerprint is the one without rings: what the phone asks for while the refusal holds.
        #expect(await r.reg.apply(r.desired()) == .unchanged)
        #expect(r.lines.all.contains { $0.contains("retry without rings") })
    }

    @Test func hashesAnotherAIDHoldsAreReportedAndNotRecorded() async throws {
        let r = Rig()
        r.http.fallback = PushResponse(status: 200, body: Array(#"{"ok":true,"features":["ring"],"rings_taken":["\#(Self.h2)"]}"#.utf8))
        var d = r.desired(); d.rings = [Self.h1, Self.h2]
        #expect(await r.reg.apply(d) == .registered)
        #expect(await r.reg.lastReply == PushRegisterReply(features: ["ring"], ringsTaken: [Self.h2]))
        #expect(await r.reg.record()?.rings == [Self.h1])
        // A relay 0.2 that took the registration without listing `ring` (it cannot, it refuses the member) holds no rings.
        let old = Rig()
        #expect(await old.reg.apply(d) == .registered)
        let oldRec = await old.reg.record()
        #expect(oldRec?.rings == nil && oldRec?.ringFeature == false)
    }

    @Test func ringHashesNeverReachTheLog() async {
        let r = Rig()
        var d = r.desired(); d.rings = [Self.h1]
        _ = await r.reg.apply(d)
        #expect(!r.lines.all.joined(separator: "\n").contains(Self.h1))
    }
}
