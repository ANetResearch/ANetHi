import Foundation

/// Why a picture did not come (doc 31 section 3.2). Stored in `cards.failure`.
public enum CardFailure: String, Sendable, Codable, CaseIterable {
    /// 200, but the body could not be read as an image.
    case decode
    /// 400: the service refused the content. Never retried.
    case refused
    /// 401 / 403: the key. Never retried; availability becomes `keyRejected`.
    case key
    /// 429.
    case rateLimited
    /// 5xx.
    case server
    case timeout
    case offline
    case cancelled

    /// Retried by the painter (3.2): timeout, offline mid-flight, 5xx, 429.
    public var isTransient: Bool { [.timeout, .offline, .server, .rateLimited].contains(self) }
}

/// The image service's request and response, pure (no I/O). OpenAI-compatible `POST {base}/v1/images/generations`.
/// The key is passed in by the caller (`CardPainterSession`) and only ever lands in the `Authorization` header.
public struct GravitexClient: Sendable, Equatable {
    public static let defaultModel = "gpt-image-2.6-sunburst"
    public static let size = "1024x1024"

    /// The service root with any trailing `/` and `/v1` removed.
    public let base: URL
    public let model: String

    /// nil when `baseURL` is empty, an unexpanded `$(…)` build variable, or not an http(s) URL.
    public init?(baseURL: String, model: String?) {
        guard let b = Self.normalizedBase(baseURL) else { return nil }
        base = b
        let m = (model ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = m.isEmpty || m.hasPrefix("$(") ? Self.defaultModel : m
    }

    public static func normalizedBase(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.hasPrefix("$(") else { return nil }
        while s.hasSuffix("/") { s.removeLast() }
        if s.hasSuffix("/v1") { s.removeLast(3) }
        while s.hasSuffix("/") { s.removeLast() }
        guard let u = URL(string: s), let scheme = u.scheme?.lowercased(), scheme == "https" || scheme == "http", u.host != nil else { return nil }
        return u
    }

    public var endpoint: URL { base.appendingPathComponent("v1").appendingPathComponent("images").appendingPathComponent("generations") }

    // MARK: request

    /// The JSON body (sorted keys, so a body rebuilt from the DB row is byte-identical). The title never goes in.
    public func body(scene: String, palette: CardPalette) -> Data {
        let obj: [String: Any] = ["model": model, "prompt": CardStyle.prompt(scene: scene, palette: palette), "size": Self.size, "n": 1]
        return (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }

    /// The generation request without its body (an upload task sends the body from a file). Never logged.
    public func request(key: String) -> URLRequest {
        var r = URLRequest(url: endpoint)
        r.httpMethod = "POST"
        r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        return r
    }

    /// The second GET for a `url` response. Authorization only when the host is the service's own host.
    public func downloadRequest(_ url: URL, key: String) -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = "GET"
        if url.host?.lowercased() == base.host?.lowercased() { r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        return r
    }

    // MARK: Responses API (web search for the local agent, round 5)

    /// `POST {base}/v1/responses` (OpenAI Responses API; the account's built-in `web_search` tool). Same service, same key as the cards.
    public var responsesEndpoint: URL { base.appendingPathComponent("v1").appendingPathComponent("responses") }

    /// A Responses request with its JSON body. Never logged. The key only lands in the `Authorization` header.
    public func responsesRequest(key: String, body: Data, timeout: TimeInterval) -> URLRequest {
        var r = URLRequest(url: responsesEndpoint)
        r.httpMethod = "POST"
        r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.timeoutInterval = timeout
        r.httpBody = body
        return r
    }

    // MARK: response

    public enum Parsed: Sendable, Equatable {
        /// PNG (or other image) bytes from `data[0].b64_json`.
        case image(Data)
        /// `data[0].url`: fetch it with `downloadRequest`.
        case url(URL)
        case failure(CardFailure, retryAfter: TimeInterval?)
    }

    public static func parse(status: Int, headers: [String: String] = [:], body: Data) -> Parsed {
        switch status {
        case 200...299:
            guard let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                  let first = (root["data"] as? [[String: Any]])?.first else { return .failure(.decode, retryAfter: nil) }
            if let b64 = first["b64_json"] as? String, !b64.isEmpty {
                guard let d = Data(base64Encoded: b64, options: .ignoreUnknownCharacters), !d.isEmpty else { return .failure(.decode, retryAfter: nil) }
                return .image(d)
            }
            if let s = first["url"] as? String, let u = URL(string: s), u.scheme?.hasPrefix("http") == true { return .url(u) }
            return .failure(.decode, retryAfter: nil)
        case 400: return .failure(.refused, retryAfter: nil)
        case 401, 403: return .failure(.key, retryAfter: nil)
        case 429: return .failure(.rateLimited, retryAfter: retryAfter(headers))
        case 500...599: return .failure(.server, retryAfter: nil)
        default: return .failure(.refused, retryAfter: nil)
        }
    }

    /// `Retry-After` in seconds (delta or HTTP date), at least 30 s.
    public static func retryAfter(_ headers: [String: String], now: Date = Date()) -> TimeInterval {
        let v = headers.first { $0.key.lowercased() == "retry-after" }?.value.trimmingCharacters(in: .whitespaces) ?? ""
        if let n = Double(v) { return max(n, 30) }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let d = f.date(from: v) { return max(d.timeIntervalSince(now), 30) }
        return 30
    }

    public static func failure(for error: any Error) -> CardFailure {
        guard let u = error as? URLError else { return (error as NSError).code == NSURLErrorCancelled ? .cancelled : .offline }
        switch u.code {
        case .cancelled: return .cancelled
        case .timedOut: return .timeout
        default: return .offline
        }
    }

    // MARK: retry policy (pure)

    public static let maxRetries = 2
    public static let retryDelays: [TimeInterval] = [20, 90]

    /// The delay before the next attempt, or nil when the failure is final. `retriesDone` = the row's `retries`.
    public static func nextDelay(after failure: CardFailure, retriesDone: Int, retryAfter: TimeInterval? = nil) -> TimeInterval? {
        guard failure.isTransient, retriesDone < maxRetries, retriesDone >= 0 else { return nil }
        let base = retryDelays[retriesDone]
        if failure == .rateLimited { return max(retryAfter ?? 30, 30) }
        return base
    }
}
