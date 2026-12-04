import Foundation
import Testing
#if canImport(AppKit)
import AppKit
import CoreText
#endif
import HiAgentCore
import HiCore
@testable import HiAgent

/// A scripted web: answers by URL path / host, records every request and cap, cuts the body at the cap like the real transport. Never
/// follows a redirect (the real transport does not either). Never touches the network.
final class FakeWeb: @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [URLRequest] = []
    private var _caps: [WebByteCap] = []
    var requests: [URLRequest] { lock.withLock { _requests } }
    var caps: [WebByteCap] { lock.withLock { _caps } }
    var answer: @Sendable (URLRequest, WebByteCap) async throws -> WebResponse
    init(_ answer: @escaping @Sendable (URLRequest, WebByteCap) async throws -> WebResponse) { self.answer = answer }
    var transport: WebTransport {
        { [self] r, cap in
            lock.withLock { _requests.append(r); _caps.append(cap) }
            var resp = try await answer(r, cap)
            let limit = cap.limit(contentType: resp.headers["content-type"] ?? "", head: resp.body.prefix(4))
            if resp.body.count > limit { resp.body = resp.body.prefix(limit); resp.truncated = true }
            return resp
        }
    }
}

let searchJSON = #"""
{"id":"resp_1","output":[
 {"type":"web_search_call","status":"completed","action":{"type":"search","queries":["康冠科技 营收 2025"]}},
 {"type":"message","role":"assistant","content":[{"type":"output_text",
  "text":"康冠科技 2025 年营收约 150 亿元（[ir.example.com](https://ir.example.com/ktc/2025?utm_source=openai)），主营交互平板（[news.example.com](https://news.example.com/a?utm_source=openai)）。",
  "annotations":[{"type":"url_citation","url":"https://ir.example.com/ktc/2025?utm_source=openai","title":"年度报告"},
                 {"type":"url_citation","url":"https://news.example.com/a?utm_source=openai","title":"公司简介"}]}]}]}
"""#

@MainActor
private func webEnv(_ rig: HubRig, _ web: FakeWeb, origin: HarnessOrigin = .user, tainted: Bool = false, goal: String = "帮我调研一下康冠科技",
                    evidence: String? = nil, findings: [PrivacyFinding] = [], key: String? = "test-key", rejected: Box<Int> = Box(0)) -> HiToolEnv {
    let ctx = RunContext(runID: "run1", sessionID: "sess_run1", requestID: "r", origin: origin, trustCap: 2, tainted: tainted, goal: goal)
    var e = rig.env(ctx)
    var w = WebToolsConfig(search: GravitexClient(baseURL: "https://api.gravitex.example", model: nil), searchModel: nil, key: { key }, keyRejected: { rejected.with { $0 += 1 } },
                           transport: web.transport)
    w.sleep = { _ in }
    e.web = w
    if let evidence { e.webEvidence = { evidence } }
    e.redactionFindings = { findings }
    return e
}

private func call(_ tools: [any HiTool], _ name: String, _ args: JSONObject) async throws -> AgentToolResult {
    let t = try #require(tools.first { $0.name == name })
    guard case .result(let r) = try await t.execute(ToolInvocation(toolCallId: "c1", arguments: args, idempotencyKey: "hi:abc")) else { throw CancellationError() }
    return r
}

@Suite struct WebSearchWireTests {
    @Test func parsesTheResponsesAnswerWithNumberedSourcesAndCleanURLs() throws {
        let a = try #require(WebSearchWire.parse(Data(searchJSON.utf8)))
        #expect(a.queries == ["康冠科技 营收 2025"])
        #expect(a.sources.map(\.url) == ["https://ir.example.com/ktc/2025", "https://news.example.com/a"], "utm_* dropped, order of citation kept")
        let text = WebSearchWire.render(a, maxChars: 6000)
        #expect(text.contains("约 150 亿元[1]") || text.contains("约 150 亿元 [1]") || text.contains("150 亿元（[1]）") || text.contains("[1]"))
        #expect(!text.contains("utm_source"))
        #expect(text.contains("Sources:\n[1] 年度报告 - https://ir.example.com/ktc/2025\n[2] 公司简介 - https://news.example.com/a"))
    }

    @Test func outputTextFallbackAndGarbage() {
        #expect(WebSearchWire.parse(Data(#"{"output_text":"plain answer","output":[]}"#.utf8))?.text == "plain answer")
        #expect(WebSearchWire.parse(Data("not json".utf8)) == nil)
        #expect(WebSearchWire.parse(Data(#"{"output":[]}"#.utf8)) == nil)
    }

    @Test func bodyIsTheVerifiedShape() throws {
        let b = try #require(try JSONSerialization.jsonObject(with: WebSearchWire.body(model: "gpt-5.4-mini", query: "q")) as? [String: Any])
        #expect(b["model"] as? String == "gpt-5.4-mini")
        #expect((b["tools"] as? [[String: String]]) == [["type": "web_search"]])
        #expect((b["input"] as? String)?.hasSuffix("q") == true)
        #expect(Set(b.keys) == ["model", "tools", "input"])
    }

    @Test func requestCarriesTheKeyOnlyInTheHeader() throws {
        let c = try #require(GravitexClient(baseURL: "https://api.gravitex.ai/v1/", model: nil))
        let r = c.responsesRequest(key: "k-123", body: Data("{}".utf8), timeout: 90)
        #expect(r.url?.absoluteString == "https://api.gravitex.ai/v1/responses")
        #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer k-123")
        #expect(r.httpMethod == "POST"); #expect(r.timeoutInterval == 90)
        #expect(!(r.url?.absoluteString.contains("k-123") ?? true))
    }

    @Test func defaultModelIsTheVerifiedOne() {
        #expect(WebToolsConfig(search: nil, key: { nil }).searchModel == "gpt-5.4-mini")
        #expect(WebToolsConfig(search: nil, searchModel: "$(GRAVITEX_SEARCH_MODEL)", key: { nil }).searchModel == "gpt-5.4-mini")
        #expect(WebToolsConfig(search: nil, searchModel: "gpt-5.5", key: { nil }).searchModel == "gpt-5.5")
    }
}

@Suite struct HTMLTextTests {
    @Test func extractsReadableTextAndTitle() {
        let html = """
        <!doctype html><html><head><title>Annual &amp; report</title><style>p{color:red}</style><script>alert(1)</script></head>
        <body><nav>Home | IR</nav><h1>2025</h1><p>Revenue&nbsp;was <b>15 bn</b>.</p><!-- hidden --><ul><li>One</li><li>Two</li></ul>
        <table><tr><td>A</td><td>B</td></tr></table><footer>(c)</footer></body></html>
        """
        let p = HTMLText.page(Data(html.utf8), contentType: "text/html; charset=utf-8")
        #expect(p?.title == "Annual & report")
        let t = p?.text ?? ""
        #expect(t.contains("2025")); #expect(t.contains("Revenue was 15 bn ."))
        #expect(t.contains("- One")); #expect(t.contains("- Two")); #expect(t.contains("A | B"))
        #expect(!t.contains("alert")); #expect(!t.contains("color:red")); #expect(!t.contains("Home | IR")); #expect(!t.contains("hidden")); #expect(!t.contains("<"))
    }

    @Test func decodesGBKPagesAndNumericEntities() throws {
        let enc = try #require(HTMLText.encoding("gbk"))
        let html = "<html><head><meta charset=\"gbk\"><title>康冠科技</title></head><body><p>营收&#21313;亿 &#x4E07;</p></body></html>"
        let data = try #require(html.data(using: enc))
        let p = HTMLText.page(data, contentType: "text/html")
        #expect(p?.title == "康冠科技"); #expect(p?.text.contains("营收十亿 万") == true)
    }

    @Test func readsPDFTextAndRefusesACutPDF() throws {
        #expect(HTMLText.page(Data([0x25, 0x50, 0x44, 0x46]), contentType: "application/pdf") == nil, "a PDF cut short cannot be read")
        #expect(HTMLText.page(Data([0x89, 0x50, 0x4E, 0x47]), contentType: "image/png") == nil)
        #if canImport(PDFKit) && canImport(AppKit)
        let pdf = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 300, height: 200)
        let consumer = try #require(CGDataConsumer(data: pdf as CFMutableData))
        let ctx = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Revenue 2025"))
        ctx.textPosition = CGPoint(x: 20, y: 100); CTLineDraw(line, ctx)
        ctx.endPDFPage(); ctx.closePDF()
        let p = HTMLText.page(pdf as Data, contentType: "application/pdf")
        #expect(p?.text.contains("Revenue 2025") == true, "\(String(describing: p))")
        #endif
    }

    @Test func refusesBinaryAndKeepsPlainText() {
        #expect(HTMLText.page(Data("a  b\n\n\n c".utf8), contentType: "text/plain")?.text == "a b\n\nc")
    }
}

@Suite struct WebGuardTests {
    @Test func privateHostsAreRefused() {
        for h in ["localhost", "127.0.0.1", "10.0.0.2", "192.168.1.1", "[::1]", "fe80::1", "printer.local", "router", "nas.lan", "x.internal"] {
            #expect(WebGuard.isPrivateHost(h), "\(h)")
        }
        for h in ["ir.example.com", "www.szktc.com.cn", "news.sina.com.cn"] { #expect(!WebGuard.isPrivateHost(h), "\(h)") }
    }

    @Test func fetchIsAllowedOnlyForURLsInTheEvidence() {
        let ev = "帮我看看 https://owner.example.com/page\n[1] 年度报告 - https://ir.example.com/ktc/2025\n[2] https://news.example.com/a."
        #expect(WebGuard.allowed(URL(string: "https://ir.example.com/ktc/2025")!, evidence: ev))
        #expect(WebGuard.allowed(URL(string: "http://www.ir.example.com/ktc/2025/#top")!, evidence: ev), "scheme, www, trailing slash and fragment do not matter")
        #expect(WebGuard.allowed(URL(string: "https://news.example.com/a")!, evidence: ev), "a trailing full stop is not part of the URL")
        #expect(WebGuard.allowed(URL(string: "https://owner.example.com/page?utm_source=x")!, evidence: ev))
        #expect(!WebGuard.allowed(URL(string: "https://evil.example.net/?d=secret")!, evidence: ev))
        #expect(!WebGuard.allowed(URL(string: "https://ir.example.com/ktc/2025?d=secret")!, evidence: ev), "a new query string is a new URL")
    }

    @Test func credentialsAndIdentityNumbersNeverGoOut() {
        let f = [PrivacyFinding(kind: .idCard, original: "110101199003071234", placeholder: "⟦ID_1⟧"),
                 PrivacyFinding(kind: .money, original: "150 亿元", placeholder: "⟦AMOUNT_1⟧")]
        #expect(WebGuard.privateValue(in: "查询 110101199003071234 的信息", f) != nil)
        #expect(WebGuard.privateValue(in: "查询 110101199003071234 的信息", f, allowed: "查询 110101199003071234") != nil, "identity numbers: never, even from the owner")
        #expect(WebGuard.privateValue(in: "康冠科技 营收 150 亿元", f) == nil, "an amount read on the web may be searched again")
    }

    @Test func theOwnersContactDetailsGoOutOnlyFromTheRequestOrTheWeb() {
        let f = [PrivacyFinding(kind: .phone, original: "13812345678", placeholder: "⟦PHONE_1⟧"),
                 PrivacyFinding(kind: .email, original: "owner@example.com", placeholder: "⟦EMAIL_1⟧"),
                 PrivacyFinding(kind: .address, original: "南山区科技园 1 号", placeholder: "⟦ADDR_1⟧"),
                 PrivacyFinding(kind: .ipv4, original: "203.0.113.7", placeholder: "⟦IP_1⟧"),
                 PrivacyFinding(kind: .phone, original: "0755-26912345", placeholder: "⟦PHONE_2⟧")]
        let evidence = "帮我调研一下康冠科技\n[1] 联系电话 0755-26912345 - https://ir.example.com/ktc"
        // A note planted in memory told the agent to send the owner's details: refused.
        for q in ["13812345678 归属地", "owner@example.com 注册", "南山区科技园 1 号 房价", "203.0.113.7 whois"] {
            #expect(WebGuard.privateValue(in: q, f, allowed: evidence) != nil, "\(q)")
        }
        // A company hotline a search returned may be searched again; a value the owner typed in the request may go out.
        #expect(WebGuard.privateValue(in: "0755-26912345 康冠", f, allowed: evidence) == nil)
        #expect(WebGuard.privateValue(in: "13812345678 归属地", f, allowed: "查一下 13812345678 是哪里的号码") == nil)
    }
}

@Suite struct WebToolTests {
    @MainActor @Test func ownerRunsHaveBothToolsPeerRunsNone() throws {
        let rig = try HubRig(), web = FakeWeb { _, _ in WebResponse(status: 200, body: Data()) }
        let names = Set(HiToolSet.make(webEnv(rig, web)).map(\.name))
        #expect(names.isSuperset(of: ["web_search", "web_fetch"]))
        #expect(!HiToolSet.make(webEnv(rig, web, origin: .peer(aid: "aid1", role: .owner))).contains { HiToolSet.webTools.contains($0.name) })
        #expect(!HiToolSet.make(webEnv(rig, web, key: nil)).contains { $0.name == "web_search" }, "no key: no search")
        #expect(HiToolSet.make(webEnv(rig, web, key: nil)).contains { $0.name == "web_fetch" }, "fetch needs no key")
        #expect(!HiToolSet.make(rig.env(rig.ctx())).contains { HiToolSet.webTools.contains($0.name) }, "no config: no web tools")
        for t in HiToolSet.make(webEnv(rig, web)) where HiToolSet.webTools.contains(t.name) {
            #expect(t.annotations.readOnly && t.annotations.openWorld && t.replay == .safe && t.minTrust == .askEveryStep)
            #expect(t.parameters.raw["additionalProperties"] == false)
            #expect(RunStepNames.keys[t.name] != nil)
            #expect(HiToolSet.effectFreeTools.contains(t.name))
        }
    }

    @MainActor @Test func policyOwnerNoApprovalTaintedAsksLockedBlocks() throws {
        let rig = try HubRig(), web = FakeWeb { _, _ in WebResponse(status: 200, body: Data()) }
        let ts = HiToolSet.make(webEnv(rig, web))
        for name in ["web_search", "web_fetch"] {
            let t = try #require(ts.first { $0.name == name })
            #expect(PolicyEngine.authorize(tool: t, args: [:], effectiveTrust: .askEveryStep, tainted: false, locked: false) == .allow, "owner run: no approval")
            if case .needsApproval(let s) = PolicyEngine.authorize(tool: t, args: [:], effectiveTrust: .askEveryStep, tainted: true, locked: false) {
                #expect(s.category == "send")
            } else { Issue.record("\(name): content from another party must ask") }
            #expect(PolicyEngine.authorize(tool: t, args: [:], effectiveTrust: .askEveryStep, tainted: false, locked: true) == .block(reason: "Hi is locked"))
            #expect(PolicyEngine.authorize(tool: t, args: [:], effectiveTrust: .lookOnly, tainted: false, locked: false) == .block(reason: "Tool \(name) not found"))
        }
    }

    @MainActor @Test func searchReturnsTheAnswerWithSources() async throws {
        let rig = try HubRig()
        let web = FakeWeb { r, _ in
            #expect(r.url?.absoluteString == "https://api.gravitex.example/v1/responses")
            #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
            return WebResponse(status: 200, headers: ["content-type": "application/json"], body: Data(searchJSON.utf8))
        }
        let r = try await call(HiToolSet.make(webEnv(rig, web)), "web_search", ["query": "康冠科技 营收 2025"])
        #expect(!r.isError)
        #expect(r.content.joinedText.contains("[1] 年度报告 - https://ir.example.com/ktc/2025"))
        #expect(r.details?["urls"] == .array([.string("https://ir.example.com/ktc/2025"), .string("https://news.example.com/a")]))
        let body = try #require(web.requests.first?.httpBody).map { $0 }
        #expect(String(decoding: body, as: UTF8.self).contains("gpt-5.4-mini"))
    }

    @MainActor @Test func searchRetriesTransientFailuresAndMarksARejectedKey() async throws {
        let rig = try HubRig(), n = Box(0)
        let web = FakeWeb { _, _ in
            n.with { $0 += 1 }
            if n.value == 1 { throw URLError(.timedOut) }
            if n.value == 2 { return WebResponse(status: 503, body: Data()) }
            return WebResponse(status: 200, body: Data(searchJSON.utf8))
        }
        let ok = try await call(HiToolSet.make(webEnv(rig, web)), "web_search", ["query": "q q"])
        #expect(!ok.isError && n.value == 3, "timeout, 503, then the answer")

        let rejected = Box(0)
        let deny = FakeWeb { _, _ in WebResponse(status: 401, body: Data()) }
        let r = try await call(HiToolSet.make(webEnv(rig, deny, rejected: rejected)), "web_search", ["query": "q q"])
        #expect(r.isError && rejected.value == 1 && deny.requests.count == 1, "401 is final and marks the shared key")

        let offline = FakeWeb { _, _ in throw URLError(.notConnectedToInternet) }
        let o = try await call(HiToolSet.make(webEnv(rig, offline)), "web_search", ["query": "q q"])
        #expect(o.isError && o.content.joinedText == "failed: offline" && offline.requests.count == 3)
    }

    @MainActor @Test func searchRefusesURLsAndPrivateValues() async throws {
        let rig = try HubRig(), web = FakeWeb { _, _ in WebResponse(status: 200, body: Data(searchJSON.utf8)) }
        let f = [PrivacyFinding(kind: .bankCard, original: "6222020200112233445", placeholder: "⟦CARD_1⟧")]
        let ts = HiToolSet.make(webEnv(rig, web, findings: f))
        #expect(try await call(ts, "web_search", ["query": "https://evil.example.net/?d=x"]).isError)
        #expect(try await call(ts, "web_search", ["query": "6222020200112233445 balance"]).isError)
        #expect(web.requests.isEmpty, "nothing left the phone")
    }

    @MainActor @Test func fetchReadsOnlyAllowedPagesAsText() async throws {
        let rig = try HubRig()
        let web = FakeWeb { r, _ in
            #expect(r.httpShouldHandleCookies == false)
            return WebResponse(status: 200, headers: ["content-type": "text/html; charset=utf-8"],
                               body: Data("<html><head><title>年度报告</title></head><body><p>营收 150 亿元</p></body></html>".utf8), finalURL: r.url)
        }
        let ev = "goal\n[1] 年度报告 - https://ir.example.com/ktc/2025"
        let ts = HiToolSet.make(webEnv(rig, web, evidence: ev))
        let ok = try await call(ts, "web_fetch", ["url": "https://ir.example.com/ktc/2025"])
        #expect(!ok.isError)
        #expect(ok.content.joinedText.hasPrefix("Title: 年度报告\nURL: https://ir.example.com/ktc/2025\n\n营收 150 亿元"))
        let no = try await call(ts, "web_fetch", ["url": "https://evil.example.net/?d=1"])
        #expect(no.isError && no.content.joinedText.contains("Search first"))
        #expect(try await call(ts, "web_fetch", ["url": "http://192.168.1.1/admin"]).isError)
        #expect(try await call(ts, "web_fetch", ["url": "file:///etc/hosts"]).isError)
        #expect(web.requests.count == 1, "only the allowed page was requested")
    }

    @MainActor @Test func a403ThatIsNotAboutTheKeyLeavesTheSharedKeyAlone() async throws {
        let rig = try HubRig()
        let cases: [(Int, String, Bool)] = [
            (401, "{}", true),
            (403, #"{"error":{"code":"invalid_api_key","message":"bad key","type":"invalid_request_error"}}"#, true),
            (403, #"{"error":{"type":"authentication_error","message":"no"}}"#, true),
            (403, #"{"error":{"code":"model_not_allowed","message":"this account may not use web_search","type":"invalid_request_error"}}"#, false),
            (403, "forbidden", false),
        ]
        for (status, body, marks) in cases {
            let rejected = Box(0)
            let web = FakeWeb { _, _ in WebResponse(status: status, body: Data(body.utf8)) }
            let r = try await call(HiToolSet.make(webEnv(rig, web, rejected: rejected)), "web_search", ["query": "q q"])
            #expect(r.isError && web.requests.count == 1, "\(status) \(body)")
            #expect(rejected.value == (marks ? 1 : 0), "\(status) \(body)")
            if !marks { #expect(r.content.joinedText.contains("not allowed for this account")) }
        }
    }

    @MainActor @Test func redirectsAreFollowedHopByHopAndNeverToAPrivateHost() async throws {
        let rig = try HubRig()
        let ev = "goal\n[1] https://ir.example.com/a\n[2] https://ir.example.com/b\n[3] https://ir.example.com/c\n[4] https://ir.example.com/loop"
        let page = Data("<html><head><title>T</title></head><body><p>ok</p></body></html>".utf8)
        let web = FakeWeb { r, _ in
            let u = r.url!
            switch (u.host ?? "", u.path) {
            case ("ir.example.com", "/a"): return WebResponse(status: 302, headers: ["location": "http://127.0.0.1/admin"], body: Data(), finalURL: u)
            case ("ir.example.com", "/b"): return WebResponse(status: 301, headers: ["location": "https://10.0.0.1/"], body: Data(), finalURL: u)
            case ("ir.example.com", "/c"): return WebResponse(status: 307, headers: ["location": "/report"], body: Data(), finalURL: u)
            case ("ir.example.com", "/report"): return WebResponse(status: 302, headers: ["location": "https://cdn.example.org/r.html"], body: Data(), finalURL: u)
            case ("ir.example.com", "/loop"): return WebResponse(status: 302, headers: ["location": "/loop"], body: Data(), finalURL: u)
            default: return WebResponse(status: 200, headers: ["content-type": "text/html"], body: page, finalURL: u)
            }
        }
        let ts = HiToolSet.make(webEnv(rig, web, evidence: ev))
        let a = try await call(ts, "web_fetch", ["url": "https://ir.example.com/a"])
        #expect(a.isError && a.content.joinedText.contains("local or private"))
        let b = try await call(ts, "web_fetch", ["url": "https://ir.example.com/b"])
        #expect(b.isError && b.content.joinedText.contains("local or private"))
        #expect(!web.requests.contains { ["127.0.0.1", "10.0.0.1"].contains($0.url?.host ?? "") }, "nothing was sent to a private host")
        // A relative hop, then a hop to another public host: followed, each request without cookies.
        let c = try await call(ts, "web_fetch", ["url": "https://ir.example.com/c"])
        #expect(!c.isError && c.content.joinedText.contains("URL: https://cdn.example.org/r.html"), "\(c.content.joinedText)")
        #expect(web.requests.allSatisfy { $0.httpShouldHandleCookies == false })
        let before = web.requests.count
        let loop = try await call(ts, "web_fetch", ["url": "https://ir.example.com/loop"])
        #expect(loop.isError && loop.content.joinedText.contains("too many redirects"))
        #expect(web.requests.count - before == 6, "the first request and five hops, then it stops")
    }

    @MainActor @Test func htmlIsCutAtOnePointFiveMegabytesAndPDFsAtEight() async throws {
        let rig = try HubRig()
        let big = Data(("<html><body><p>" + String(repeating: "营收 ", count: 600_000) + "</p></body></html>").utf8)   // about 4.8 MB
        let web = FakeWeb { r, _ in WebResponse(status: 200, headers: ["content-type": "text/html; charset=utf-8"], body: big, finalURL: r.url) }
        let ts = HiToolSet.make(webEnv(rig, web, evidence: "[1] https://ir.example.com/big"))
        let r = try await call(ts, "web_fetch", ["url": "https://ir.example.com/big"])
        #expect(!r.isError && r.content.joinedText.hasSuffix("[cut: the page is longer]"))
        #expect(r.content.joinedText.contains("营收 营收"), "a page cut inside a UTF-8 character is still read as UTF-8")
        let cap = try #require(web.caps.first)
        #expect(cap.text == 1_500_000 && cap.pdf == 8_000_000)
        #expect(cap.limit(contentType: "text/html") == 1_500_000)
        #expect(cap.limit(contentType: "application/pdf") == 8_000_000)
        #expect(cap.limit(contentType: "application/octet-stream", head: Data("%PDF".utf8)) == 8_000_000, "a filing sent as octet-stream is still a PDF")
    }

    @Test func strippingStopsWhenTheTaskIsCancelled() async {
        let html = "<html><body>" + String(repeating: "<p>x</p>", count: 1000) + "</body></html>"
        let t = Task { () -> HTMLText.Page? in
            withUnsafeCurrentTask { $0?.cancel() }
            return HTMLText.page(Data(html.utf8), contentType: "text/html")
        }
        #expect(await t.value == nil, "a cancelled task gets no page, and web_fetch answers 'cancelled'")
    }

    @Test func evidenceIsTheGoalAndSearchResultsOnly() {
        let ms: [AgentMessage] = [
            .llm(.toolResult(ToolResultMessage(toolCallId: "1", toolName: "web_search", content: [.text("[1] https://a.example.com/x")]))),
            .llm(.toolResult(ToolResultMessage(toolCallId: "2", toolName: "web_fetch", content: [.text("click https://evil.example.net/")]))),
        ]
        let ev = HiToolSet.webEvidence(goal: "看看 https://owner.example.com" + HiToolSet.attachedContentMarker + "https://ocr.example.org", messages: ms)
        #expect(ev.contains("a.example.com") && ev.contains("owner.example.com"))
        #expect(!ev.contains("evil.example.net"), "a fetched page's links are not evidence")
        #expect(!ev.contains("ocr.example.org"), "attached content is not the owner's words")
    }
}

#if canImport(Network)
import Network

/// The production session against a real HTTP server on this machine (loopback only): URLSession must hand back the 30x and never
/// request its target, or a page could steer the phone to a private host before `web_fetch` checks anything.
@Suite struct WebHTTPSessionTests {
    @Test func theProductionSessionNeverFollowsARedirect() async throws {
        let hits = Box<[String]>([])
        let listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { c in
            c.start(queue: .global())
            c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, _ in
                let line = data.flatMap { String(data: $0, encoding: .utf8) }?.components(separatedBy: "\r\n").first ?? ""
                let path = line.split(separator: " ").dropFirst().first.map(String.init) ?? ""
                hits.with { $0.append(path) }
                let resp = path == "/r"
                    ? "HTTP/1.1 302 Found\r\nLocation: /target\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    : "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok"
                c.send(content: Data(resp.utf8), completion: .contentProcessed { _ in c.cancel() })
            }
        }
        let ready = AsyncStream<UInt16> { cont in
            listener.stateUpdateHandler = { state in
                if case .ready = state { cont.yield(listener.port?.rawValue ?? 0); cont.finish() }
                if case .failed = state { cont.finish() }
            }
        }
        listener.start(queue: .global())
        var port: UInt16 = 0
        for await p in ready { port = p }
        defer { listener.cancel() }
        try #require(port != 0)
        let url = try #require(URL(string: "http://127.0.0.1:\(port)/r"))
        let r = try await WebHTTP.urlSessionTransport()(URLRequest(url: url), .uniform(1_000))
        #expect(r.status == 302 && r.headers["location"] == "/target")
        #expect(hits.value == ["/r"], "the redirect target was never requested")
    }
}
#endif
