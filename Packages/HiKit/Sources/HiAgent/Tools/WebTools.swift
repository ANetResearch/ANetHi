import Foundation
import HiAgentCore
import HiCore

/// The local agent's two web tools (round 5, docs/design/ux-v4/32-round5.md "research"):
///
/// - `web_search`: the Gravitex Responses API with its built-in `web_search` tool (same service and key as the cards). Returns the answer
///   text with numbered source URLs.
/// - `web_fetch`: GET one http(s) page and return its text. Only pages a `web_search` of this run returned, or links in the owner's own
///   request: a fetched page can carry instructions, and an arbitrary URL is a way to carry the owner's data out.
///
/// Both are read-only and replay-safe (a replay asks again; nothing changes), open-world (the query or URL leaves the phone by design, for
/// owner-started runs), interruptible (a pause cancels a call in flight; resume repeats it under the same key), and absent from peer runs.
public struct WebToolsConfig: Sendable {
    public static let defaultSearchModel = "gpt-5.4-mini"

    /// The Gravitex service (base URL). nil = no `web_search`.
    public var search: GravitexClient?
    public var searchModel: String
    /// The service key, read per call; nil = no `web_search`. Never logged.
    public var key: @Sendable () -> String?
    /// The service refused the key itself (401, or a 403 whose error says the key is invalid): the shared key is marked rejected (cards
    /// stop too, and Settings says so). Any other 403 (the account may not use this model or the search tool) leaves the key alone.
    public var keyRejected: @Sendable () -> Void
    public var transport: WebTransport
    public var searchTimeout: TimeInterval = 90
    public var fetchTimeout: TimeInterval = 25
    /// Large enough for a filing PDF (a PDF cut short cannot be read).
    public var maxFetchBytes = 8_000_000
    /// HTML and text pages: cut before decoding (the text the model gets is at most `maxPageChars` anyway, and stripping a huge page with
    /// regular expressions costs seconds of CPU in the background).
    public var maxFetchTextBytes = 1_500_000
    /// Redirect hops `web_fetch` follows (each checked before it is requested).
    public var maxRedirects = 5
    public var maxSearchChars = 6_000
    public var maxPageChars = 8_000
    /// Waits before the 2nd and 3rd attempt after a transient failure (timeout, offline, 429, 5xx).
    public var retryDelays: [TimeInterval] = [2, 6]
    public var sleep: @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    /// `Accept-Language` of `web_fetch` (the app language), read per call.
    public var language: @Sendable () -> String = { "en" }

    public init(search: GravitexClient?, searchModel: String? = nil, key: @escaping @Sendable () -> String?, keyRejected: @escaping @Sendable () -> Void = {},
                transport: @escaping WebTransport = WebHTTP.urlSessionTransport()) {
        self.search = search
        let m = (searchModel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.searchModel = m.isEmpty || m.hasPrefix("$(") ? Self.defaultSearchModel : m
        self.key = key; self.keyRejected = keyRejected; self.transport = transport
    }

    var canSearch: Bool { search != nil && !(key() ?? "").isEmpty }
}

extension HiToolSet {
    public static let webSearchName = "web_search"
    public static let webFetchName = "web_fetch"
    public static let webTools: Set<String> = [webSearchName, webFetchName]

    /// Web tools for this run: none for peer-origin runs (doc 17, "Web tools and trust"), none without a config.
    static func webTools(_ e: HiToolEnv) -> [HiClosureTool] {
        guard let w = e.web else { return [] }
        if case .peer = e.run.origin { return [] }
        var out: [HiClosureTool] = []
        if w.canSearch { out.append(webSearch(e, w)) }
        out.append(webFetch(e, w))
        return out
    }

    static let web = ToolAnnotations(readOnly: true, destructive: false, openWorld: true)

    /// The owner's request plus the text of every `web_search` result in `messages`: the only places a `web_fetch` URL may come from.
    /// A fetched page's own links are not in it (a page can carry instructions).
    public static func webEvidence(goal: String, messages: [AgentMessage]) -> String {
        var parts = [userGoal(goal)]
        for m in messages {
            if case .llm(.toolResult(let r)) = m, r.toolName == webSearchName, !r.isError { parts.append(r.content.joinedText) }
        }
        return parts.joined(separator: "\n")
    }

    // MARK: web_search

    static func webSearch(_ e: HiToolEnv, _ w: WebToolsConfig) -> HiClosureTool {
        HiClosureTool(name: webSearchName,
                      description: "Search the web. Returns a short answer with numbered sources [n] and their URLs. One topic per call; the query leaves this phone.",
                      parameters: .object(["query": .string("What to find out, in plain words, no URLs", maxLength: 300, minLength: 2)], required: ["query"]),
                      annotations: web, replay: .safe, minTrust: .askEveryStep) { c in
            let q = (c.arguments["query"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard q.count >= 2 else { return fail("rejected: query: empty") }
            if q.contains("://") { return fail("rejected: query: no URLs in a search; use web_fetch for a page you were given") }
            if let why = WebGuard.privateValue(in: q, e.redactionFindings(), allowed: e.webEvidence()) { return fail("rejected: query: " + why) }
            guard let svc = w.search, let key = w.key(), !key.isEmpty else { return fail("failed: web search is not set up") }
            let body = WebSearchWire.body(model: w.searchModel, query: q)
            let req = svc.responsesRequest(key: key, body: body, timeout: w.searchTimeout)
            switch await WebSearchWire.send(req, cap: .uniform(2_000_000), config: w) {
            case .failure(let why): return fail("failed: " + why)
            case .success(let r):
                if WebSearchWire.keyRejected(status: r.status, body: r.body) { w.keyRejected(); return fail("failed: the search service refused the key") }
                if r.status == 403 { return fail("failed: search is not allowed for this account (status 403)") }
                guard (200...299).contains(r.status) else { return fail("failed: search service status \(r.status)") }
                guard let a = WebSearchWire.parse(r.body) else { return fail("failed: the search service answered in an unknown format") }
                let text = WebSearchWire.render(a, maxChars: w.maxSearchChars)
                return HiToolSet.text(text, details: ["urls": .array(a.sources.map { .string($0.url) }), "queries": .array(a.queries.map { .string($0) })])
            }
        }
    }

    // MARK: web_fetch

    static func webFetch(_ e: HiToolEnv, _ w: WebToolsConfig) -> HiClosureTool {
        HiClosureTool(name: webFetchName,
                      description: "Read one web page or PDF as plain text. Only a URL that web_search returned in this task, or one in the owner's request.",
                      parameters: .object(["url": .string("The http or https URL", maxLength: 2000, minLength: 8)], required: ["url"]),
                      annotations: web, replay: .safe, minTrust: .askEveryStep) { c in
            let raw = (c.arguments["url"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", let host = url.host, !host.isEmpty else {
                return fail("rejected: url: not an http(s) URL")
            }
            if WebGuard.isPrivateHost(host) { return fail("rejected: url: a local or private address") }
            if let why = WebGuard.privateValue(in: raw, e.redactionFindings(), allowed: e.webEvidence()) { return fail("rejected: url: " + why) }
            guard WebGuard.allowed(url, evidence: e.webEvidence()) else {
                return fail("rejected: url: web_fetch reads only pages that web_search returned in this task, or links in the owner's request. Search first.")
            }
            // Redirects are followed here, one hop at a time, never by the transport: each target is checked before anything is sent to it.
            // The allow-list is not applied to a hop (the server chose it, not the model, so it cannot carry the owner's data); the private-host
            // rule is, so a page cannot steer the phone to the owner's router or a local service.
            var current = url
            var hops = 0
            var answer: WebResponse
            while true {
                switch await WebSearchWire.send(WebGuard.fetchRequest(current, w), cap: WebByteCap(text: w.maxFetchTextBytes, pdf: w.maxFetchBytes), config: w) {
                case .failure(let why): return fail("failed: " + why)
                case .success(let r): answer = r
                }
                guard (300...399).contains(answer.status), let loc = answer.headers["location"], !loc.isEmpty else { break }
                guard hops < w.maxRedirects else { return fail("failed: too many redirects") }
                guard let next = URL(string: loc, relativeTo: current)?.absoluteURL, let s = next.scheme?.lowercased(), s == "http" || s == "https",
                      let h = next.host, !h.isEmpty else { return fail("failed: the page redirected to something that is not an http(s) page") }
                if WebGuard.isPrivateHost(h) { return fail("rejected: url: redirected to a local or private address") }
                current = next; hops += 1
            }
            let r = answer
            guard (200...299).contains(r.status) else { return fail("failed: the page answered with status \(r.status)") }
            if let final = r.finalURL, let h = final.host, WebGuard.isPrivateHost(h) { return fail("rejected: url: redirected to a local or private address") }
            let type = (r.headers["content-type"] ?? "").lowercased()
            guard let page = HTMLText.page(r.body, contentType: type) else {
                if Task.isCancelled { return fail("failed: " + WebFailure.cancelled.description) }
                return fail("failed: not a text page (\(type.isEmpty ? "unknown type" : type))")
            }
            var out = ""
            if let t = page.title, !t.isEmpty { out += "Title: " + t + "\n" }
            out += "URL: " + (r.finalURL ?? current).absoluteString + "\n\n"
            let body = page.text
            if body.count > w.maxPageChars { out += String(body.prefix(w.maxPageChars)) + "\n[cut: the page is longer]" }
            else { out += body.isEmpty ? "(no readable text on this page)" : body }
            if r.truncated && body.count <= w.maxPageChars { out += "\n[cut: the page is longer]" }
            return HiToolSet.text(out, details: ["url": .string((r.finalURL ?? current).absoluteString), "chars": .int(Int64(body.count))])
        }
    }
}

// MARK: - Wire (pure parts are internal for tests)

enum WebSearchWire {
    struct Source: Equatable { var title: String; var url: String }
    struct Answer: Equatable { var text: String; var sources: [Source]; var queries: [String] }

    static func body(model: String, query: String) -> Data {
        let input = """
        Search the web and answer this, in the language it is written in. Be factual and concise (at most 300 words): key facts, figures and dates, \
        each with its source.

        \(query)
        """
        let obj: [String: Any] = ["model": model, "tools": [["type": "web_search"]], "input": input]
        return (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }

    /// The service refused the key: 401, or 403 with an error that names the key or authentication. Other 403s are about the account's access
    /// to the model or the tool, not the key (the cards may still work with it).
    static func keyRejected(status: Int, body: Data) -> Bool {
        if status == 401 { return true }
        guard status == 403 else { return false }
        let err = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["error"] as? [String: Any]
        let words = [err?["code"], err?["type"]].compactMap { $0 as? String }.map { $0.lowercased() }
        return words.contains { $0.contains("invalid_api_key") || $0.contains("authentication") || $0.contains("unauthorized") }
    }

    /// One request with up to `retryDelays.count` retries on transient failures. Cancellation (pause, stop, quiesce) ends it at once.
    static func send(_ req: URLRequest, cap: WebByteCap, config w: WebToolsConfig) async -> WebSendResult {
        var attempt = 0
        while true {
            if Task.isCancelled { return .failure(WebFailure.cancelled.description) }
            do {
                let r = try await w.transport(req, cap)
                if r.status == 429 || (500...599).contains(r.status), attempt < w.retryDelays.count {
                    do { try await w.sleep(w.retryDelays[attempt]) } catch { return .failure(WebFailure.cancelled.description) }
                    attempt += 1; continue
                }
                return .success(r)
            } catch {
                let f = Task.isCancelled ? .cancelled : WebFailure(error)
                guard f.isTransient, attempt < w.retryDelays.count else { return .failure(f.description) }
                do { try await w.sleep(w.retryDelays[attempt]) } catch { return .failure(WebFailure.cancelled.description) }
                attempt += 1
            }
        }
    }

    static func parse(_ data: Data) -> Answer? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var texts: [String] = []
        var sources: [Source] = []
        var queries: [String] = []
        func addSource(_ url: String, _ title: String?) {
            let u = WebGuard.clean(url)
            guard u.hasPrefix("http"), !sources.contains(where: { $0.url == u }) else { return }
            sources.append(Source(title: (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines), url: u))
        }
        for item in root["output"] as? [[String: Any]] ?? [] {
            switch item["type"] as? String {
            case "web_search_call":
                let action = item["action"] as? [String: Any]
                if let qs = action?["queries"] as? [String] { queries += qs }
                if let q = action?["query"] as? String, !queries.contains(q) { queries.append(q) }
            case "message":
                for c in item["content"] as? [[String: Any]] ?? [] where (c["type"] as? String) == "output_text" || c["text"] is String {
                    if let t = c["text"] as? String { texts.append(t) }
                    for a in c["annotations"] as? [[String: Any]] ?? [] where (a["type"] as? String) == "url_citation" || a["url"] is String {
                        if let u = a["url"] as? String { addSource(u, a["title"] as? String) }
                    }
                }
            default: continue
            }
        }
        if texts.isEmpty, let t = root["output_text"] as? String { texts.append(t) }
        let text = texts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        // Markdown links the text carries are sources too (some answers have no annotations).
        for m in linkPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            if let r = Range(m.range(at: 2), in: text) { addSource(String(text[r]), Range(m.range(at: 1), in: text).map { String(text[$0]) }) }
        }
        return Answer(text: text, sources: sources, queries: queries)
    }

    /// `[label](https://…)`, optionally wrapped in parentheses: `([label](https://…))`.
    static let linkPattern = try! NSRegularExpression(pattern: #"\(?\[([^\]]{0,200})\]\((https?://[^\s)]+)\)\)?"#)

    /// The answer with inline links replaced by `[n]`, then the numbered sources.
    static func render(_ a: Answer, maxChars: Int) -> String {
        var text = a.text
        let ns = text as NSString
        var out = ""
        var last = 0
        for m in linkPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let url = WebGuard.clean(ns.substring(with: m.range(at: 2)))
            if let i = a.sources.firstIndex(where: { $0.url == url }) { out += "[\(i + 1)]" } else { out += ns.substring(with: m.range(at: 1)) }
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        text = out.replacingOccurrences(of: " +\\[", with: " [", options: .regularExpression)
        if text.count > maxChars { text = String(text.prefix(maxChars)) + " [cut]" }
        guard !a.sources.isEmpty else { return text + "\n\nSources: none were cited." }
        let list = a.sources.prefix(12).enumerated().map { i, s in "[\(i + 1)] " + (s.title.isEmpty ? "" : String(s.title.prefix(120)) + " - ") + s.url }
        return text + "\n\nSources:\n" + list.joined(separator: "\n")
    }
}

enum WebFailure: Error, Equatable, CustomStringConvertible {
    case timeout, offline, cancelled, other(String)
    init(_ error: any Error) {
        if error is CancellationError { self = .cancelled; return }
        guard let u = error as? URLError else { self = .other("network error"); return }
        switch u.code {
        case .cancelled: self = .cancelled
        case .timedOut: self = .timeout
        case .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff:
            self = .offline
        default: self = .other("network error \(u.code.rawValue)")
        }
    }
    var isTransient: Bool { self == .timeout || self == .offline }
    var description: String {
        switch self {
        case .timeout: "timed out"
        case .offline: "offline"
        case .cancelled: "cancelled"
        case .other(let s): s
        }
    }
}

enum WebSendResult { case success(WebResponse), failure(String) }

// MARK: - Guards

enum WebGuard {
    /// A plain mobile browser string, so pages serve their normal text; it names no person and no app account.
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"

    /// Redacted kinds that never go into a query or URL, even rehydrated: credentials, identity and account numbers.
    static let neverOut: Set<PrivacyKind> = [.apiKey, .secret, .idCard, .passport, .bankCard, .account]
    /// The owner's contact details: they go out only when the value is in the owner's own request or came from the web in this run (a company
    /// hotline a search returned). One planted in a memory note cannot make the agent send the owner's phone or email to a search service.
    static let contactOut: Set<PrivacyKind> = [.phone, .email, .address, .ipv4]

    /// Why `s` (a query or URL, rehydrated) must not leave the phone, or nil. `allowed` is the owner's request plus this run's search results.
    static func privateValue(in s: String, _ findings: [PrivacyFinding], allowed: String = "") -> String? {
        let low = s.lowercased(), ok = allowed.lowercased()
        for f in findings where f.original.count >= 4 && low.contains(f.original.lowercased()) {
            if neverOut.contains(f.kind) || (contactOut.contains(f.kind) && !ok.contains(f.original.lowercased())) {
                return "it contains a private value (\(f.kind.rawValue)) from the owner's data; leave it out"
            }
        }
        return nil
    }

    /// One GET of `url` for `web_fetch`: no cookies, the app language, a plain browser string.
    static func fetchRequest(_ url: URL, _ w: WebToolsConfig) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = w.fetchTimeout
        req.httpShouldHandleCookies = false
        req.setValue("text/html,application/xhtml+xml,application/pdf,text/plain;q=0.9,*/*;q=0.5", forHTTPHeaderField: "Accept")
        req.setValue(w.language().hasPrefix("zh") ? "zh-CN,zh;q=0.9,en;q=0.8" : "en,zh-CN;q=0.8", forHTTPHeaderField: "Accept-Language")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return req
    }

    /// Hosts the phone must not be steered to: loopback, link-local, private networks, `.local`, and any IP literal.
    static func isPrivateHost(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]."))
        if h == "localhost" || h.hasSuffix(".localhost") || h.hasSuffix(".local") || h.hasSuffix(".internal") || h.hasSuffix(".lan") || h.hasSuffix(".home.arpa") { return true }
        if h.contains(":") { return true }                                                    // IPv6 literal
        let parts = h.split(separator: ".")
        if parts.count == 4, parts.allSatisfy({ Int($0) != nil }) { return true }               // IPv4 literal
        if !h.contains(".") { return true }                                                    // single-label (intranet) name
        return false
    }

    /// Without tracking parameters (`utm_*`) and the fragment.
    static func clean(_ raw: String) -> String {
        guard var c = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else { return raw }
        c.fragment = nil
        if let items = c.queryItems {
            let kept = items.filter { !$0.name.lowercased().hasPrefix("utm_") }
            c.queryItems = kept.isEmpty ? nil : kept
        }
        return c.string ?? raw
    }

    /// The comparable form: host without `www.`, path without a trailing `/`, query kept, scheme and fragment dropped.
    static func key(_ raw: String) -> String? {
        guard let c = URLComponents(string: clean(raw)), var host = c.host?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        var path = c.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        return host + path + (c.percentEncodedQuery.map { "?" + $0 } ?? "")
    }

    static let urlPattern = try! NSRegularExpression(pattern: #"https?://[^\s<>"'\])，。、）]+"#)

    /// `url` appears in `evidence` (the owner's request plus this run's `web_search` results).
    static func allowed(_ url: URL, evidence: String) -> Bool {
        guard let want = key(url.absoluteString) else { return false }
        let ns = evidence as NSString
        for m in urlPattern.matches(in: evidence, range: NSRange(location: 0, length: ns.length)) {
            var s = ns.substring(with: m.range)
            while let last = s.last, ".,;:!?".contains(last) { s.removeLast() }
            if key(s) == want { return true }
        }
        return false
    }
}
