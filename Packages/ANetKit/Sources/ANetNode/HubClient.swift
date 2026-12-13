import Foundation
import ANetWire

// The hub as the node sees it (Doc11 s2-s4, spec 2.5): two ephemeral URLSessions (signed / anonymous), strict JSON, `X-ANet-Wire: 4`
// (connectivity v2 section 7.4; the answers of the routes this node uses are byte-identical to wire 3),
// no redirects, a per-hub monotone clock, one retry on `ts_stale`.

public enum HubSide: Sendable { case signed, anonymous }

public struct HubRequest: Sendable {
    public var method: String
    public var path: String               // percent-encoded absolute path, as signed
    public var query: String?             // percent-encoded
    public var headers: [String: String]
    public var body: [UInt8]
    public var side: HubSide
    public var timeout: TimeInterval
    public var maxResponseBytes: Int
    public init(method: String, path: String, query: String? = nil, headers: [String: String] = [:], body: [UInt8] = [], side: HubSide,
                timeout: TimeInterval = 15, maxResponseBytes: Int = 8 << 20) {
        self.method = method; self.path = path; self.query = query; self.headers = headers; self.body = body; self.side = side
        self.timeout = timeout; self.maxResponseBytes = maxResponseBytes
    }
    /// The origin-form request target exactly as it is signed and sent.
    public var target: String { query.map { path + "?" + $0 } ?? path }
}

public struct HubResponse: Sendable {
    public var status: Int
    public var headers: [String: String]       // lower-cased names
    public var body: [UInt8]
    public init(status: Int, headers: [String: String] = [:], body: [UInt8] = []) { self.status = status; self.headers = headers; self.body = body }
}

public enum HubTransportError: Error, Sendable, Equatable { case timeout, network(String), tooLarge, hostNotAllowed(String), cancelled }

public protocol HubTransport: Sendable {
    func send(_ request: HubRequest, base: URL) async throws -> HubResponse
}

/// A non-2xx hub answer, by its `reason` code (branch on the code, never the sentence).
public struct HubError: Error, Sendable, Equatable, CustomStringConvertible {
    public var status: Int
    public var reason: String
    public var retryAfter: TimeInterval?
    public var body: [UInt8]
    public var description: String { "hub \(status) \(reason)" }
    public init(status: Int, reason: String, retryAfter: TimeInterval? = nil, body: [UInt8] = []) { self.status = status; self.reason = reason; self.retryAfter = retryAfter; self.body = body }
    public var json: [String: Any]? { JSONCodec.object(body) }
}

/// A JSON request body, encoded where it is built so no non-Sendable dictionary crosses into the hub actor.
public struct JSONBody: Sendable {
    public var bytes: [UInt8]
    init(_ o: [String: Any]) { bytes = JSONCodec.encode(o) }
}

enum JSONCodec {
    static func object(_ b: [UInt8]) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: Data(b))) as? [String: Any] }
    static func encode(_ o: [String: Any]) -> [UInt8] {
        Array((try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8))
    }
    static func reason(_ b: [UInt8]) -> String {
        guard let r = object(b)?["reason"] as? String, r.range(of: "^[a-z][a-z0-9_]{0,29}$", options: .regularExpression) != nil else { return "" }
        return r
    }
}

extension HubResponse {
    var json: [String: Any]? { JSONCodec.object(body) }
    var retryAfter: TimeInterval? { headers["retry-after"].flatMap { Double($0.trimmingCharacters(in: .whitespaces)) } }
    func asError() -> HubError { HubError(status: status, reason: JSONCodec.reason(body), retryAfter: retryAfter, body: body) }
    /// Returns self for 2xx, throws the hub error otherwise.
    func ok() throws -> HubResponse { if (200..<300).contains(status) { return self }; throw asError() }
}

/// Two ephemeral URLSessions that never share cookies, caches or credentials (spec 2.5).
public final class URLSessionHubTransport: HubTransport, @unchecked Sendable {
    private let signedSession: URLSession
    private let anonSession: URLSession
    private let allowedHosts: Set<String>?

    /// `allowedHosts`: when set, any request to another host fails before it leaves the process (the test guard of spec 8.2).
    public init(allowedHosts: Set<String>? = nil) {
        self.allowedHosts = allowedHosts
        signedSession = Self.makeSession()
        anonSession = Self.makeSession()
    }

    static func makeSession() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCredentialStorage = nil
        c.waitsForConnectivity = false
        c.tlsMinimumSupportedProtocolVersion = .TLSv12
        c.httpMaximumConnectionsPerHost = 2
        c.timeoutIntervalForRequest = 30
        c.timeoutIntervalForResource = 600
        return URLSession(configuration: c, delegate: NoRedirect(), delegateQueue: nil)
    }

    final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    public func send(_ r: HubRequest, base: URL) async throws -> HubResponse {
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw HubTransportError.network("bad base url") }
        if let allowed = allowedHosts, let h = comps.host?.lowercased(), !allowed.contains(h) { throw HubTransportError.hostNotAllowed(h) }
        comps.percentEncodedPath = r.path
        comps.percentEncodedQuery = r.query
        guard let url = comps.url else { throw HubTransportError.network("bad url") }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: r.timeout)
        req.httpMethod = r.method
        for (k, v) in r.headers { req.setValue(v, forHTTPHeaderField: k) }
        if !r.body.isEmpty { req.httpBody = Data(r.body) }
        let session = r.side == .signed ? signedSession : anonSession
        do {
            let (bytes, resp) = try await session.bytes(for: req)
            guard let http = resp as? HTTPURLResponse else { throw HubTransportError.network("not an HTTP response") }
            var buf = [UInt8]()
            for try await b in bytes {
                buf.append(b)
                if buf.count > r.maxResponseBytes { throw HubTransportError.tooLarge }
            }
            var headers: [String: String] = [:]
            for (k, v) in http.allHeaderFields { if let k = k as? String, let v = v as? String { headers[k.lowercased()] = v } }
            return HubResponse(status: http.statusCode, headers: headers, body: buf)
        } catch let e as HubTransportError {
            throw e
        } catch let e as URLError {
            if e.code == .timedOut { throw HubTransportError.timeout }
            if e.code == .cancelled { throw HubTransportError.cancelled }
            throw HubTransportError.network("\(e.code.rawValue)")
        } catch is CancellationError {
            throw HubTransportError.cancelled
        } catch {
            throw HubTransportError.network("\(error)")
        }
    }
}

/// An open first-contact session (Doc10 8.1), in memory only.
struct HubSession: Sendable {
    var sid: [UInt8]
    var key: [UInt8]
    var exp: UInt64
}

public actor HubClient {
    public let base: URL
    private let transport: HubTransport
    private let clock: NodeClock
    private let random: RandomSource
    private var mono: MonoClock
    private let persistFloor: @Sendable (String, Int64) -> Void
    private var hubAID: String?
    private var session: HubSession?
    /// hub `Date` minus our clock, in ms, from the latest answer (1 s resolution).
    public private(set) var dateOffsetMS: Int64?

    public init(base: URL, transport: HubTransport, clock: NodeClock, random: RandomSource, hubAID: String? = nil, floors: [String: Int64] = [:],
                persistFloor: @escaping @Sendable (String, Int64) -> Void = { _, _ in }) {
        self.base = base; self.transport = transport; self.clock = clock; self.random = random
        self.mono = MonoClock(last: floors); self.persistFloor = persistFloor; self.hubAID = hubAID
    }

    public func setHubAID(_ aid: String?) { hubAID = aid; session = nil }
    public func dropSession() { session = nil }
    var target: String { base.absoluteString }

    // MARK: transport

    func perform(_ r: HubRequest) async throws -> HubResponse {
        var r = r
        r.headers["X-ANet-Wire"] = String(Limits.wireVersion)
        let resp = try await transport.send(r, base: base)
        if let d = resp.headers["date"], let t = Self.parseHTTPDate(d) {
            dateOffsetMS = Int64(t * 1000) - Int64(clock.nowMS())
        }
        return resp
    }

    static func parseHTTPDate(_ s: String) -> TimeInterval? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f.date(from: s)?.timeIntervalSince1970
    }

    /// Anonymous call (`/hub/identity`, `/directory:bucket`, `/relay/status`).
    public func anonymous(method: String, path: String, json: JSONBody? = nil, timeout: TimeInterval = 15, maxBytes: Int = 8 << 20) async throws -> HubResponse {
        var h: [String: String] = [:]
        var body: [UInt8] = []
        if let json { body = json.bytes; h["Content-Type"] = "application/json" }
        return try await perform(HubRequest(method: method, path: path, headers: h, body: body, side: .anonymous, timeout: timeout, maxResponseBytes: maxBytes))
    }

    /// Signed call: relayauth v2, `ts` from the per-hub monotone clock, floor persisted before sending, re-signed once on `ts_stale`.
    public func signed(action: String, method: String = "POST", path: String, query: String? = nil, body: [UInt8], signer: Signer,
                       timeout: TimeInterval = 15, maxBytes: Int = 8 << 20) async throws -> HubResponse {
        guard let hubAID else { throw NodeError.notReady("hub AID not pinned") }
        var attempt = 0
        while true {
            let ts = nextSigningTS()
            var req = HubRequest(method: method, path: path, query: query, body: body, side: .signed, timeout: timeout, maxResponseBytes: maxBytes)
            let h = try RelayAuth.sign(action: action, hubAID: hubAID, ts: UInt64(ts), method: method, pathAndQuery: req.target, body: body, signer: signer)
            for (k, v) in h.fields { req.headers[k] = v }
            if !body.isEmpty { req.headers["Content-Type"] = "application/json" }
            let resp = try await perform(req)
            if resp.status == 401, JSONCodec.reason(resp.body) == "ts_stale", attempt == 0 {
                attempt += 1
                let fl = resp.json?["floor"] as? NSNumber
                let hdr = resp.headers["x-anet-ts-floor"].flatMap { Int64($0) }
                if let floor = fl?.int64Value ?? hdr, mono.raise(target: target, floor: floor, now: Int64(clock.nowMS())) {
                    persistFloor(target, floor)
                    continue
                }
            }
            return resp
        }
    }

    /// The next signing time at this hub: strictly above every time this node has signed for the hub (signed requests and push
    /// `sub` frames share the hub's per-signer floor, RC1), persisted before it is used.
    public func nextSigningTS() -> Int64 {
        let now = Int64(clock.nowMS())
        var ts = mono.next(target: target, now: now)
        if ts > now + RelayAuth.maxSkewMillis - RelayAuth.floorClampMillis {
            // A floor far ahead of the clock can only come from a clock that was wrong (the hub accepts nothing beyond 5 minutes): start over.
            mono = MonoClock(last: [target: now - 1])
            ts = mono.next(target: target, now: now)
        }
        persistFloor(target, ts)
        return ts
    }

    /// The pinned hub AID, for the push channel's `hello` check.
    public var pinnedHubAID: String? { hubAID }

    public func signedJSON(action: String, path: String, json: JSONBody, signer: Signer, timeout: TimeInterval = 15, maxBytes: Int = 8 << 20) async throws -> HubResponse {
        try await signed(action: action, path: path, body: json.bytes, signer: signer, timeout: timeout, maxBytes: maxBytes)
    }

    // MARK: first-contact session and send

    func ensureSession(signer: Signer, timeout: TimeInterval) async throws -> HubSession {
        let now = clock.nowMS()
        if let s = session, s.exp > now + 5 * Limits.minuteMS { return s }
        guard let hubAID else { throw NodeError.notReady("hub AID not pinned") }
        let (esk, epk) = try SessionKey.newOneTimeKey(random: random)
        let resp = try await signedJSON(action: RelayAction.session, path: "/relay/session", json: JSONBody(["epk": B64URL.encode(epk)]), signer: signer, timeout: timeout).ok()
        guard let j = resp.json, let sidS = j["sid"] as? String, let sid = SessionMAC.decodeSessionID(sidS), let exp = (j["exp"] as? NSNumber)?.uint64Value,
              let enc = (j["enc"] as? String).flatMap({ B64URL.decodeStrict($0, count: 32) }), let ct = (j["ct"] as? String).flatMap({ B64URL.decodeStrict($0, count: 48) }) else {
            throw HubError(status: resp.status, reason: "bad_session_answer", body: resp.body)
        }
        let k = try SessionKey.open(esk: esk, hubAID: hubAID, sid: sid, enc: enc, ct: ct)
        let s = HubSession(sid: sid, key: k, exp: min(exp, now + 2 * Limits.hourMS))
        session = s
        return s
    }

    /// POST /relay/send, access kind 0 on the signed connection.
    /// `home`: the recipient's hub to name in `X-ANet-Home` (a standby hub of the recipient's grant key 8 after `home_unreachable`,
    /// connectivity v2 section 3.3.4); nil sends without the header, as before.
    public func sendEnvelope(_ envelope: [UInt8], access: [UInt8], signer: Signer, timeout: TimeInterval, home: String? = nil) async throws -> HubResponse {
        let s = try await ensureSession(signer: signer, timeout: timeout)
        let ts = clock.nowMS()
        let path = "/relay/send"
        let mac = try SessionMAC.compute(k: s.key, sid: s.sid, ts: ts, method: "POST", pathAndQuery: path, home: home ?? "", body: envelope)
        var headers = ["Content-Type": "application/vnd.anet.envelope+cbor", "X-ANet-Access": B64URL.encode(access), "X-ANet-Session": SessionMAC.encodeSessionID(s.sid),
                       "X-ANet-TS": String(ts), "X-ANet-MAC": SessionMAC.encodeMAC(mac)]
        if let home { headers["X-ANet-Home"] = home }
        return try await perform(HubRequest(method: "POST", path: path, headers: headers, body: envelope, side: .signed, timeout: timeout))
    }
}
