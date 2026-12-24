import ANetWire
import Foundation

// The phone's side of the push relay API (design 18 section 6.2, server/push). Registers the APNs device token, the environment, the
// topics and the Live Activity tokens, signed with the node key; unregisters; retries with back-off. Nothing here knows about UIKit,
// the node actor or the runtime: those are injected, so the whole thing is unit tested with fakes.
//
// Privacy: tokens and AIDs never reach a log line in full (`PushLog.tag`), and no body or header is logged.

nonisolated struct PushSignature: Sendable, Equatable { var aid: String, ts: UInt64, seq: UInt64, sig: String }

nonisolated enum PushSignError: Error, Equatable { case noIdentity, unavailable }

/// What the registrar needs of the node: sign with the current key state, and move the signing clock above a relay refusal.
nonisolated protocol PushNodeAccess: Sendable {
    func sign(action: String, service: String, method: String, target: String, body: [UInt8]) async throws -> PushSignature
    func raiseClock(service: String, floor: UInt64) async
    func identityTip() async -> (aid: String, keyStateSeq: UInt64)?
}

nonisolated struct PushRequest: Sendable { var url: URL; var headers: [String: String]; var body: [UInt8]; var timeout: TimeInterval }
nonisolated struct PushResponse: Sendable { var status: Int; var body: [UInt8] }

nonisolated protocol PushHTTP: Sendable { func post(_ r: PushRequest) async throws -> PushResponse }

/// Ephemeral session: no cookies, no cache, no credentials, no redirects, and nothing logged.
nonisolated final class URLSessionPushHTTP: PushHTTP, @unchecked Sendable {
    private let session: URLSession
    init() {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil; c.httpCookieStorage = nil; c.httpShouldSetCookies = false; c.urlCredentialStorage = nil
        c.waitsForConnectivity = false
        c.tlsMinimumSupportedProtocolVersion = .TLSv12
        session = URLSession(configuration: c, delegate: NoRedirect(), delegateQueue: nil)
    }
    nonisolated final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest q: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }
    func post(_ r: PushRequest) async throws -> PushResponse {
        var req = URLRequest(url: r.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: r.timeout)
        req.httpMethod = "POST"
        for (k, v) in r.headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = Data(r.body)
        let (data, resp) = try await session.data(for: req)
        return PushResponse(status: (resp as? HTTPURLResponse)?.statusCode ?? 0, body: Array(data.prefix(64 << 10)))
    }
}

/// What the relay holds for this phone as far as the phone knows (UserDefaults; nothing secret, and the token never leaves it).
nonisolated struct PushRecord: Codable, Equatable, Sendable {
    var fingerprint: String
    var at: Date
    var origin: String
    var aid: String
    var tokenHex: String
    /// ANet Inbox 0.4.1 (rings, design "Audible push" 4.3.3): the ring hashes the relay took with this registration, whether its answer
    /// listed the feature `ring`, and whether it refused `rings` (relay 0.2: `bad_body`), so that this registration went without them.
    var rings: [String]? = nil
    var ringFeature: Bool? = nil
    var ringsRefused: Bool? = nil
}

nonisolated protocol PushStateStore: Sendable {
    func record() -> PushRecord?
    func save(_ r: PushRecord?)
}

nonisolated final class DefaultsPushState: PushStateStore, @unchecked Sendable {
    private let defaults: UserDefaults
    private let key = "push.record"
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    func record() -> PushRecord? { defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(PushRecord.self, from: $0) } }
    func save(_ r: PushRecord?) {
        if let r, let d = try? JSONEncoder().encode(r) { defaults.set(d, forKey: key) } else { defaults.removeObject(forKey: key) }
    }
}

/// What the person and the OS want registered right now.
nonisolated struct PushDesired: Equatable, Sendable {
    var tokenHex: String
    var env: PushEnvironment
    var topics: [String]
    var laStartHex: String?
    var endpoint: PushEndpoint
    var aid: String
    /// ANet Inbox 0.4.1: `hex(SHA-256(T))` of the ring token of every Inbox this phone wants rings from (two during a rotation of its
    /// secret), sorted; empty: the registration carries no `rings`, and the relay removes any it held.
    var rings: [String] = []
}

/// What the relay answered to a registration (anet-push 0.3.0): its features and the ring hashes another AID holds.
nonisolated struct PushRegisterReply: Equatable, Sendable {
    var features: [String] = []
    var ringsTaken: [String] = []

    static func parse(_ body: [UInt8]) -> PushRegisterReply {
        guard let o = try? JSONSerialization.jsonObject(with: Data(body)) as? [String: Any] else { return PushRegisterReply() }
        func strings(_ k: String) -> [String] { (o[k] as? [Any])?.compactMap { $0 as? String } ?? [] }
        return PushRegisterReply(features: strings("features"), ringsTaken: strings("rings_taken").filter(PushRegistrar.validRing))
    }
}

nonisolated enum PushOutcome: Equatable, Sendable {
    case registered, unchanged, unregistered, nothingToDo
    /// Not now, try again at the next opportunity (not joined yet, no identity, clock off, relay unknown): no user-visible error.
    case deferred(String)
    /// The relay said no and asking again will not change that.
    case refused(String)
    /// Back-off ran out (network, 429, 5xx).
    case failed(String)
    case superseded
}

actor PushRegistrar {
    /// Re-register at least this often even when nothing changed: the relay forgets a device on `410` and a restored backup may have lost it.
    static let refreshEvery: TimeInterval = 24 * 3600
    /// Back-off between attempts. Foreground work takes all of them; a wake takes the first `backgroundAttempts`.
    static let backoff: [TimeInterval] = [1, 4, 16, 64, 256]
    static let backgroundAttempts = 2
    /// A registration the relay refused (`bad_token`, `bad_body`, ...) is not sent again for this long unless something changed or the
    /// caller forces it: the same request would be refused again, and every wake would otherwise send it.
    static let refusalHold: TimeInterval = 6 * 3600

    private let node: any PushNodeAccess
    private let http: any PushHTTP
    private let store: any PushStateStore
    private let sleep: @Sendable (TimeInterval) async -> Void
    private let now: @Sendable () -> Date
    private let log: @Sendable (String) -> Void
    private var generation = 0
    private var laTokens: [String: (hex: String, ttl: Int)] = [:]
    private var refused: (fingerprint: String, at: Date)?
    /// The body of the last 2xx answer, and what the last registration's answer said (rings).
    private var okBody: [UInt8] = []
    private(set) var lastReply: PushRegisterReply?

    init(node: any PushNodeAccess, http: any PushHTTP = URLSessionPushHTTP(), store: any PushStateStore = DefaultsPushState(),
         sleep: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) },
         now: @escaping @Sendable () -> Date = { Date() }, log: @escaping @Sendable (String) -> Void = { _ in }) {
        self.node = node; self.http = http; self.store = store; self.sleep = sleep; self.now = now; self.log = log
    }

    // MARK: fingerprint

    static func body(for d: PushDesired) -> [UInt8] {
        var o: [String: Any] = ["aid": d.aid, "apns_token": d.tokenHex, "env": d.env.rawValue, "topics": d.topics]
        if let la = d.laStartHex, validToken(la) { o["la_start_token"] = la }      // an unusable Live Activity token never costs the wake
        let rings = Self.rings(d.rings)
        if !rings.isEmpty { o["rings"] = rings }
        return json(o)
    }

    /// The relay's rule for a ring hash: 64 lower-case hex characters (at most 8 per registration).
    static func validRing(_ s: String) -> Bool { s.count == 64 && s.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) } }
    static let maxRings = 8
    /// The hashes a registration carries: well formed, once each, sorted, at most `maxRings`.
    static func rings(_ r: [String]) -> [String] { Array(Array(Set(r.filter(validRing))).sorted().prefix(maxRings)) }

    /// What the relay holds for this phone as far as the phone knows (the rings it took, its features).
    func record() -> PushRecord? { store.record() }

    /// The relay's rule for any APNs token (server/push internal/store ValidToken): lower-case hex, even length, 64 to 512 characters.
    /// (A relay older than that took 200 at most; a simulator's push-to-start token is 256: see the fallback in `apply`.)
    static func validToken(_ s: String) -> Bool {
        s.count >= 64 && s.count <= 512 && s.count % 2 == 0 && s.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }

    static func json(_ o: [String: Any]) -> [UInt8] {
        Array((try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8))
    }

    static func fingerprint(_ d: PushDesired) -> String { PushLog.tag(String(decoding: body(for: d), as: UTF8.self) + "|" + d.endpoint.origin.absoluteString + "|" + d.endpoint.service) }

    // MARK: register

    /// Brings the relay to `desired`. `desired == nil` means "this phone should not be registered": a previous registration is withdrawn.
    @discardableResult
    func apply(_ desired: PushDesired?, force: Bool = false, attempts: Int = PushRegistrar.backoff.count + 1) async -> PushOutcome {
        generation += 1
        let mine = generation
        lastReply = nil
        guard let d = desired else {
            guard let r = store.record() else { return .nothingToDo }
            return await withdraw(r, mine: mine, attempts: attempts)
        }
        let fp = Self.fingerprint(d)
        if let r = store.record(), !force, r.fingerprint == fp, now().timeIntervalSince(r.at) < Self.refreshEvery { return .unchanged }
        if !force, let r = refused, r.fingerprint == fp, now().timeIntervalSince(r.at) < Self.refusalHold { return .refused("held") }
        guard Self.validToken(d.tokenHex) else {
            refused = (fp, now())
            log("push register refused(token_shape) token=\(PushLog.tag(d.tokenHex)) len=\(d.tokenHex.count)")
            return .refused("token_shape")
        }
        // A different origin or AID than before: the old registration is withdrawn first (best effort), so one install is registered once.
        if let r = store.record(), r.origin != d.endpoint.origin.absoluteString || r.aid != d.aid { _ = await withdraw(r, mine: mine, attempts: 1) }
        var sent = d
        var outcome = await post(action: PushAction.register, endpoint: d.endpoint, body: Self.body(for: sent), mine: mine, attempts: attempts)
        var ringsRefused = false
        if outcome == .refused("bad_body"), !d.rings.isEmpty {
            // A relay without rings (0.2) refuses the unknown member: register for the wake without them rather than not at all. The record
            // says so, and the phone does not want rings from this relay until the next daily refresh (`PushCenter.reconcile`).
            log("push register retry without rings n=\(d.rings.count)")
            sent.rings = []
            ringsRefused = true
            outcome = await post(action: PushAction.register, endpoint: d.endpoint, body: Self.body(for: sent), mine: mine, attempts: attempts)
        }
        if outcome == .refused("bad_token"), let la = sent.laStartHex, Self.validToken(la) {
            // The device token was fine but the Live Activity token was not, for this relay: register for the wake without it rather than
            // not at all. The fingerprint stays the full one, so this is tried again only when something changes or a day has passed.
            log("push register retry without la_start_token la_len=\(la.count)")
            sent.laStartHex = nil
            outcome = await post(action: PushAction.register, endpoint: d.endpoint, body: Self.body(for: sent), mine: mine, attempts: attempts)
        }
        if outcome == .registered {
            let reply = PushRegisterReply.parse(okBody)
            lastReply = reply
            let ringFeature = reply.features.contains("ring")
            // The fingerprint of what was asked for; after a refusal of `rings` that of the registration without them, which is what
            // the phone asks for until the refusal is a day old.
            let kept = ringsRefused ? Self.fingerprint(sent) : fp
            let took = ringFeature ? Self.rings(sent.rings).filter { !reply.ringsTaken.contains($0) } : []
            store.save(PushRecord(fingerprint: kept, at: now(), origin: d.endpoint.origin.absoluteString, aid: d.aid, tokenHex: d.tokenHex,
                                  rings: took.isEmpty ? nil : took, ringFeature: ringFeature, ringsRefused: ringsRefused ? true : nil))
            refused = nil
            log("push registered token=\(PushLog.tag(d.tokenHex)) env=\(d.env.rawValue) topics=\(d.topics.joined(separator: ",")) rings=\(took.count) taken=\(reply.ringsTaken.count)")
            await flushLiveActivities(endpoint: d.endpoint, aid: d.aid, mine: mine)
        } else {
            if case .refused = outcome { refused = (fp, now()) }
            // Lengths are not secret and say at once whether a token has the shape the relay accepts.
            log("push register \(outcome) token=\(PushLog.tag(d.tokenHex)) len=\(d.tokenHex.count) la_len=\(d.laStartHex?.count ?? 0)")
        }
        return outcome
    }

    /// Withdraws whatever is registered (feature off, hub forgotten, identity reset). The record is dropped only when the relay accepted,
    /// or when there is nothing the phone can still sign for (no identity): a failed withdrawal is retried at the next opportunity.
    @discardableResult
    func unregister(endpoint: PushEndpoint? = nil, attempts: Int = PushRegistrar.backoff.count + 1) async -> PushOutcome {
        generation += 1
        guard let r = store.record() else { return .nothingToDo }
        return await withdraw(r, endpoint: endpoint, mine: generation, attempts: attempts)
    }

    private func withdraw(_ r: PushRecord, endpoint: PushEndpoint? = nil, mine: Int, attempts: Int) async -> PushOutcome {
        guard let ep = endpoint ?? URL(string: r.origin).flatMap({ o in PushAuth.defaultService(origin: o).map { PushEndpoint(origin: o, service: $0) } }) else {
            store.save(nil); return .unregistered
        }
        let body = Self.json(["aid": r.aid, "apns_token": r.tokenHex])
        let o = await post(action: PushAction.unregister, endpoint: ep, body: body, mine: mine, attempts: attempts)
        switch o {
        case .registered:
            store.save(nil); laTokens = [:]
            log("push unregistered token=\(PushLog.tag(r.tokenHex))")
            return .unregistered
        case .deferred(let why) where why == "unknown_aid" || why == "not_registered" || why == "no_identity":
            store.save(nil); return .unregistered                     // the relay no longer knows us, or the key is gone: nothing left to withdraw
        default:
            log("push unregister \(o) token=\(PushLog.tag(r.tokenHex))")
            return o
        }
    }

    // MARK: Live Activities

    /// The update token of one run's activity. Kept in memory and re-sent after every registration. No token or `ttl` 0 withdraws it
    /// (the activity ended); the relay also drops a token on its own after `ttl` seconds.
    @discardableResult
    func liveActivity(runID: String, tokenHex: String?, ttl: Int, endpoint: PushEndpoint, aid: String) async -> PushOutcome {
        let id = Self.runID(runID)
        if let tokenHex, ttl > 0 { laTokens[id] = (tokenHex, ttl) } else { laTokens[id] = nil }
        guard store.record() != nil else { return .deferred("not_registered") }       // sent after the next registration
        generation += 1
        return await sendLiveActivity(runID: id, tokenHex: ttl > 0 ? tokenHex : nil, ttl: ttl, endpoint: endpoint, aid: aid, mine: generation)
    }

    /// The relay accepts 1 to 64 of A-Z a-z 0-9 . _ - as a run id.
    static func runID(_ s: String) -> String {
        let ok = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
        let t = String(s.map { ok.contains($0) ? $0 : "_" }.prefix(64))
        return t.isEmpty ? "_" : t
    }

    private func flushLiveActivities(endpoint: PushEndpoint, aid: String, mine: Int) async {
        for (run, t) in laTokens.sorted(by: { $0.key < $1.key }) where generation == mine {
            _ = await sendLiveActivity(runID: run, tokenHex: t.hex, ttl: t.ttl, endpoint: endpoint, aid: aid, mine: mine)
        }
    }

    private func sendLiveActivity(runID: String, tokenHex: String?, ttl: Int, endpoint: PushEndpoint, aid: String, mine: Int) async -> PushOutcome {
        var o: [String: Any] = ["aid": aid, "run_id": runID, "ttl": ttl]
        if let tokenHex { o["update_token"] = tokenHex }
        let r = await post(action: PushAction.liveActivity, endpoint: endpoint, body: Self.json(o), mine: mine, attempts: Self.backgroundAttempts)
        log("push live-activity run=\(PushLog.tag(runID)) ttl=\(ttl) -> \(r)")
        return r
    }

    // MARK: transport with back-off

    /// One signed POST with back-off. Returns `.registered` for any 2xx (the caller names the success it means).
    private func post(action: String, endpoint: PushEndpoint, body: [UInt8], mine: Int, attempts: Int) async -> PushOutcome {
        var attempt = 0, clockRetries = 0
        let target = PushEndpoint.target(String(action.dropFirst("push-".count)))
        while true {
            if generation != mine { return .superseded }
            let sig: PushSignature
            do { sig = try await node.sign(action: action, service: endpoint.service, method: "POST", target: target, body: body) }
            catch PushSignError.noIdentity { return .deferred("no_identity") }
            catch { return .deferred("sign") }
            var headers = ["Content-Type": "application/json", "X-ANet-AID": sig.aid, "X-ANet-TS": String(sig.ts), "X-ANet-Seq": String(sig.seq), "X-ANet-Sig": sig.sig]
            headers["Accept"] = "application/json"
            let url = endpoint.origin.appendingPathComponent(String(target.dropFirst()))
            let resp: PushResponse
            do { resp = try await http.post(PushRequest(url: url, headers: headers, body: body, timeout: 15)) }
            catch {
                guard await backoff(&attempt, attempts) else { return .failed("network") }
                continue
            }
            switch resp.status {
            case 200..<300: okBody = resp.body; return .registered
            case 401:
                let reason = Self.reason(resp.body)
                // The relay's clock rule: a time it has seen (or one below its floor) is refused; sign again above ours, at once, twice at most.
                if (reason == "ts_stale" || reason == "replayed"), clockRetries < 2 {
                    clockRetries += 1
                    await node.raiseClock(service: endpoint.service, floor: sig.ts + UInt64(clockRetries) * 1000)
                    continue
                }
                // Not joined at the hub yet (or the hub is down): nothing to register against, try at the next opportunity.
                if reason == "unknown_aid" || reason == "not_registered" || reason == "hub_unavailable" { return .deferred(reason) }
                if reason == "ts_outside_window" { return .deferred("clock") }
                return .refused(reason.isEmpty ? "unauthorized" : reason)
            case 404, 405: return .deferred("no_relay")                  // a hub that does not serve /push/: not an error
            case 429, 500..<600:
                guard await backoff(&attempt, attempts) else { return .failed("http_\(resp.status)") }
            default:
                return .refused(Self.reason(resp.body).isEmpty ? "http_\(resp.status)" : Self.reason(resp.body))
            }
        }
    }

    /// True when the caller should try again (after sleeping).
    private func backoff(_ attempt: inout Int, _ attempts: Int) async -> Bool {
        attempt += 1
        guard attempt < attempts, attempt - 1 < Self.backoff.count else { return false }
        await sleep(Self.backoff[attempt - 1])
        return true
    }

    static func reason(_ body: [UInt8]) -> String {
        guard let o = try? JSONSerialization.jsonObject(with: Data(body)) as? [String: Any], let r = o["reason"] as? String,
              r.range(of: "^[a-z][a-z0-9_]{0,39}$", options: .regularExpression) != nil else { return "" }
        return r
    }
}
