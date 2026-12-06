#if DEBUG
import Foundation
import HiAgent
import HiCore
import HiDesign
import SwiftUI

// DEBUG-only support for the end-to-end presence run in the simulator (doc 17 s9.1, s14; `App/UITests/PresenceE2EUITests.swift`).
//
//   -HiHarnessScript e2e     the shared kernel talks to a scripted model instead of DeepSeek: 1st request -> `capture_note`,
//                            2nd request -> `memory_search` after a slow 8 s (room to pause or cut the network mid-request), 3rd -> the answer.
//                            The script is stateless (it reads how many tool results the request carries), so it survives a kill and relaunch.
//   -HiPresenceMirror        draws what the bridge last sent to the Live Activity (the real `PresenceLockView`) as a strip at the top of the
//                            screen: the headless simulator does not draw the Lock Screen or the island in `simctl io screenshot`.
//   hi://debug/offline       (`xcrun simctl openurl <sim> hi://debug/offline`) cuts the network for the app: NWPath reports
//   hi://debug/online        no path and every model request fails as offline, until `online`.
//   -HiNetFault <on>:<off>   the same switch on a schedule, in the running process: on <on> s after the scripted 2nd request starts,
//                            off again <off> s later (a UI test's `open(url)` relaunches the app, which would test a cold start instead).
//   Trace file               `Library/Caches/presence-trace.log` (PRESENCE / MODEL / NET lines), also printed.

/// One line per thing that matters for the E2E proof, with a monotonic time. Thread-safe.
nonisolated enum PresenceTrace {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handle: FileHandle?
    static let start = Date()

    static var url: URL? {
        try? FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("presence-trace.log")
    }

    static func note(_ s: String) {
        let line = String(format: "%@ +%.2f %@\n", ISO8601DateFormatter().string(from: Date()), Date().timeIntervalSince(start), s)
        print(line, terminator: "")
        lock.withLock {
            if handle == nil, let u = url {
                if !FileManager.default.fileExists(atPath: u.path) { FileManager.default.createFile(atPath: u.path, contents: nil) }
                handle = try? FileHandle(forWritingTo: u)
                _ = try? handle?.seekToEnd()
            }
            try? handle?.write(contentsOf: Data(line.utf8))
        }
    }

    static func describe(_ s: AgentPresenceAttributes.ContentState) -> String { PresenceBridge.describe(s) }
}

/// A switch that makes this app believe the network is gone (the simulator has no airplane mode).
nonisolated enum DebugNetFault {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _on = false
    nonisolated(unsafe) private static var listeners: [UUID: (Bool) -> Void] = [:]

    static var isOn: Bool { lock.withLock { _on } }

    static func set(_ on: Bool) {
        let ls: [(Bool) -> Void] = lock.withLock { _on = on; return Array(listeners.values) }
        PresenceTrace.note("NET \(on ? "offline" : "online") (debug fault)")
        for l in ls { l(on) }
    }

    /// `hi://debug/offline` / `hi://debug/online`. Returns true when the URL was one of these.
    static func handle(_ url: URL) -> Bool {
        guard url.scheme == "hi", url.host == "debug" else { return false }
        switch url.lastPathComponent {
        case "offline": set(true)
        case "online": set(false)
        default: return false
        }
        return true
    }

    nonisolated(unsafe) private static var scheduled = false
    /// `-HiNetFault <on>:<off>`: once per process.
    static func scheduleOnce() {
        guard let spec = HarnessSettings.launchArgument("-HiNetFault") else { return }
        let first: Bool = lock.withLock { defer { scheduled = true }; return !scheduled }
        guard first else { return }
        let parts = spec.split(separator: ":").compactMap { Double($0) }
        guard parts.count == 2 else { return }
        Task.detached {
            try? await Task.sleep(for: .seconds(parts[0])); set(true)
            try? await Task.sleep(for: .seconds(parts[1])); set(false)
        }
    }

    /// The system's path, AND not cut by the switch.
    struct Connectivity: ConnectivityProviding {
        let base: any ConnectivityProviding
        func updates() -> AsyncStream<Bool> {
            AsyncStream(bufferingPolicy: .bufferingNewest(8)) { c in
                let state = Box()
                let id = UUID()
                DebugNetFault.lock.withLock {
                    DebugNetFault.listeners[id] = { on in state.lock.withLock { state.cut = on; c.yield(state.path && !on) } }
                    state.cut = DebugNetFault._on
                }
                let t = Task {
                    for await ok in base.updates() { state.lock.withLock { state.path = ok; c.yield(ok && !state.cut) } }
                }
                c.onTermination = { _ in t.cancel(); _ = DebugNetFault.lock.withLock { DebugNetFault.listeners.removeValue(forKey: id) } }
            }
        }
        private final class Box: @unchecked Sendable { let lock = NSLock(); var path = true; var cut = false }
    }

    /// The web tools' requests fail as offline while the switch is on.
    static func wrapWeb(_ inner: @escaping WebTransport) -> WebTransport {
        { req, max in
            if DebugNetFault.isOn { throw URLError(.notConnectedToInternet) }
            return try await inner(req, max)
        }
    }

    /// Model requests fail as offline while the switch is on (before and during the request, like a real loss).
    static func wrap(_ inner: @escaping HTTPTransport) -> HTTPTransport {
        { req in
            if DebugNetFault.isOn { throw URLError(.notConnectedToInternet) }
            let ex = try await inner(req)
            let lines = AsyncThrowingStream<String, any Error> { c in
                let t = Task {
                    do {
                        for try await l in ex.lines {
                            if DebugNetFault.isOn { throw URLError(.networkConnectionLost) }
                            c.yield(l)
                        }
                        c.finish()
                    } catch { c.finish(throwing: error) }
                }
                c.onTermination = { _ in t.cancel() }
            }
            return HTTPExchange(status: ex.status, retryAfter: ex.retryAfter, lines: lines)
        }
    }
}

/// The scripted model for `-HiHarnessScript e2e` (and `research`, `ResearchScript`).
nonisolated enum ScriptedModelTransport {
    static let noteText = "E2E check: the weekly plan is ready"
    static let answer = "Saved the note and found it in your notes."

    static func make(_ name: String) -> HTTPTransport {
        if name == "research" { return ResearchScript.model() }
        return { req in
            let body = req.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let results = body.components(separatedBy: "\"role\":\"tool\"").count - 1
            let steered = body.contains("The owner changed your instructions")
            PresenceTrace.note("MODEL request toolResults=\(results) steered=\(steered)")
            if results == 1 { DebugNetFault.scheduleOnce() }
            let (delay, lines): (Double, [String]) = {
                switch results {
                case 0: return (1.5, toolCall(id: "call_e2e_note", name: "capture_note", args: #"{"text":"\#(noteText)","title":"Weekly plan"}"#))
                case 1: return (8, toolCall(id: "call_e2e_search", name: "memory_search", args: #"{"query":"weekly plan"}"#))
                default: return (1.5, text(steered ? answer + " (with your change)" : answer))
                }
            }()
            try await Task.sleep(for: .seconds(delay))          // cancellation (pause, quiesce) throws here: nothing is returned
            PresenceTrace.note("MODEL reply toolResults=\(results) -> \(results == 0 ? "capture_note" : results == 1 ? "memory_search" : "answer")")
            return HTTPExchange(status: 200, lines: AsyncThrowingStream { c in
                for l in lines { c.yield(l); c.yield("") }
                c.yield("data: [DONE]"); c.yield("")
                c.finish()
            })
        }
    }

    static func chunk(_ delta: String, finish: String?) -> String {
        let f = finish.map { "\"\($0)\"" } ?? "null"
        return #"data: {"id":"e2e","object":"chat.completion.chunk","created":1,"model":"deepseek-flash","choices":[{"index":0,"delta":\#(delta),"finish_reason":\#(f)}],"usage":null}"#
    }

    static func toolCall(id: String, name: String, args: String) -> [String] {
        let escaped = args.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return [chunk(#"{"role":"assistant","content":null,"tool_calls":[{"index":0,"id":"\#(id)","type":"function","function":{"name":"\#(name)","arguments":"\#(escaped)"}}]}"#, finish: nil),
                chunk("{}", finish: "tool_calls")]
    }

    static func text(_ s: String) -> [String] {
        [chunk(#"{"role":"assistant","content":"\#(s)"}"#, finish: nil), chunk("{}", finish: "stop")]
    }
}

/// `-HiHarnessScript research` (round 5): the owner's research request, scripted end to end with no network.
///   model request 1 -> `web_search` · 2 -> `web_fetch` of a source the search returned · 3 -> `capture_note` with the report, streamed slowly
///   (the card says "Writing the report") · 4 -> the short answer. Stateless (counts tool results), so it survives a kill and relaunch.
///   The web is `ScriptedWeb`: the search answers in 7 s, the page in 8 s (room to pause mid-call: the pause cancels it, resume repeats it);
///   the report streams for 8 s. Each step outlasts the card's 5 s step budget, so the Live Activity shows every step line.
nonisolated enum ResearchScript {
    static let request = "帮我调研一下康冠科技，形成一份报告"
    static let pageURL = "https://ir.example.com/ktc/annual-2025"
    static let reportTitle = "康冠科技调研报告"
    static let report = """
    # 康冠科技调研报告

    ## 公司概况
    康冠科技是一家智能显示产品制造商，主营**智能交互平板**与智能电视 [1]。

    ## 经营情况
    2025 年营业收入约 150 亿元，境外收入占比超过一半 [2]。

    | 指标 | 2024 | 2025 |
    | --- | ---: | ---: |
    | 营业收入（亿元） | 137 | 150 |
    | 境外收入占比 | 48% | 53% |

    ## 看点与风险
    - 交互平板出货稳居行业前列 [2]
    - 面板价格与汇率波动是主要风险

    ## Sources
    [1] 公司简介, https://news.example.com/ktc-profile
    [2] 2025 年年报, https://ir.example.com/ktc/annual-2025
    """
    static let answer = "报告已写好并保存为一条笔记：康冠科技调研报告（营收、业务、风险，附 2 个来源）。"

    static func model() -> HTTPTransport {
        { req in
            let body = req.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let results = body.components(separatedBy: "\"role\":\"tool\"").count - 1
            typealias T = ScriptedModelTransport
            // Another kind of request (the cards' light "consider" run has no web tools): a plain short answer, not the research script.
            guard body.contains("web_search") else { PresenceTrace.note("MODEL other request -> text"); return lines(T.text("No card this time.")) }
            PresenceTrace.note("MODEL request toolResults=\(results)")
            func esc(_ s: String) -> String {
                s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
            }
            switch results {
            case 0:
                try await Task.sleep(for: .seconds(1.5))
                PresenceTrace.note("MODEL reply toolResults=0 -> web_search")
                return lines(T.toolCall(id: "call_r5_search", name: "web_search", args: #"{"query":"康冠科技 主营业务 2025年 营收"}"#))
            case 1:
                try await Task.sleep(for: .seconds(1.5))
                PresenceTrace.note("MODEL reply toolResults=1 -> web_fetch")
                return lines(T.toolCall(id: "call_r5_fetch", name: "web_fetch", args: #"{"url":"\#(pageURL)"}"#))
            case 2:
                try await Task.sleep(for: .seconds(1))
                PresenceTrace.note("MODEL reply toolResults=2 -> capture_note (streamed)")
                // The call's name first, then the long report after a pause: the card says "Writing the report" while it streams.
                let args = "{\"title\":\"\(reportTitle)\",\"format\":\"markdown\",\"text\":\"\(esc(report))\",\"url\":\"\(pageURL)\"}"
                let start = T.chunk(#"{"role":"assistant","content":null,"tool_calls":[{"index":0,"id":"call_r5_report","type":"function","function":{"name":"capture_note","arguments":""}}]}"#, finish: nil)
                let rest = T.chunk("{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"\(esc(args))\"}}]}", finish: nil)
                let end = T.chunk("{}", finish: "tool_calls")
                return HTTPExchange(status: 200, lines: AsyncThrowingStream { c in
                    let t = Task {
                        c.yield(start); c.yield("")
                        do { try await Task.sleep(for: .seconds(8)) } catch { c.finish(throwing: error); return }
                        for l in [rest, "", end, "", "data: [DONE]", ""] { c.yield(l) }
                        c.finish()
                    }
                    c.onTermination = { _ in t.cancel() }
                })
            default:
                try await Task.sleep(for: .seconds(1))
                PresenceTrace.note("MODEL reply toolResults=\(results) -> answer")
                return lines(T.text(answer))
            }
        }
    }

    private static func lines(_ ls: [String]) -> HTTPExchange {
        HTTPExchange(status: 200, lines: AsyncThrowingStream { c in
            for l in ls { c.yield(l); c.yield("") }
            c.yield("data: [DONE]"); c.yield("")
            c.finish()
        })
    }
}

/// The web for `-HiHarnessScript research`: a Gravitex Responses answer with citations, and one HTML page. Every call is traced (`WEB …`),
/// so the evidence shows how many times each ran.
nonisolated enum ScriptedWeb {
    static func config() -> WebToolsConfig {
        WebToolsConfig(search: GravitexClient(baseURL: "https://gravitex.example", model: nil), searchModel: nil, key: { "e2e-fixture" }, transport: transport)
    }

    static let searchJSON = #"""
    {"output":[{"type":"web_search_call","status":"completed","action":{"type":"search","queries":["康冠科技 主营业务 2025年 营收"]}},
    {"type":"message","role":"assistant","content":[{"type":"output_text","text":"康冠科技主营智能交互平板和智能电视（[news.example.com](https://news.example.com/ktc-profile?utm_source=openai)）。2025 年营业收入约 150 亿元，境外收入过半（[ir.example.com](https://ir.example.com/ktc/annual-2025?utm_source=openai)）。",
    "annotations":[{"type":"url_citation","url":"https://news.example.com/ktc-profile?utm_source=openai","title":"康冠科技公司简介"},
    {"type":"url_citation","url":"https://ir.example.com/ktc/annual-2025?utm_source=openai","title":"康冠科技 2025 年年度报告摘要"}]}]}]}
    """#

    static let pageHTML = """
    <!doctype html><html><head><title>康冠科技 2025 年年度报告摘要</title><style>body{}</style><script>var x=1;</script></head>
    <body><nav>首页 | 投资者关系</nav><h1>2025 年年度报告摘要</h1><p>营业收入约 150 亿元，境外收入占比超过一半。</p>
    <ul><li>智能交互平板出货居行业前列</li><li>智能电视以 ODM 为主</li></ul><p>风险：面板价格、汇率波动。</p><footer>版权所有</footer></body></html>
    """

    static let transport: WebTransport = { req, _ in
        if req.url?.path.hasSuffix("/v1/responses") == true {
            PresenceTrace.note("WEB search start")
            try await Task.sleep(for: .seconds(7))          // long enough for the card's 5 s step budget (PresenceCoalescer.stepInterval)
            PresenceTrace.note("WEB search done")
            return WebResponse(status: 200, headers: ["content-type": "application/json"], body: Data(searchJSON.utf8), finalURL: req.url)
        }
        PresenceTrace.note("WEB fetch start \(req.url?.host ?? "")")
        do { try await Task.sleep(for: .seconds(8)) } catch { PresenceTrace.note("WEB fetch cancelled"); throw error }
        PresenceTrace.note("WEB fetch done")
        return WebResponse(status: 200, headers: ["content-type": "text/html; charset=utf-8"], body: Data(pageHTML.utf8), finalURL: req.url)
    }
}

/// `-HiPresenceMirror`: what the one Live Activity shows right now, drawn with the shipping view, so a simulator screenshot can prove it.
struct PresenceMirror: View {
    static var requested: Bool { ProcessInfo.processInfo.arguments.contains("-HiPresenceMirror") }
    @State private var tick = 0

    var body: some View {
        let _ = tick
        Group {
            if let s = PresenceBridge.shared.lastSent {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "Live Activity · sent \(PresenceBridge.shared.sentCount)").font(.shMono(.xs)).foregroundStyle(Color.sh.mutedForeground)
                    PresenceLockView(attrs: AgentPresenceAttributes(), state: s)
                        .background(Color.anet.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .environment(\.colorScheme, .light)
                }
                .padding(.horizontal, 12)
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("presence.mirror")
                .accessibilityValue(Text(verbatim: PresenceTrace.describe(s)))
            } else {
                Text(verbatim: "Live Activity · none").font(.shMono(.xs)).foregroundStyle(Color.sh.mutedForeground)
                    .accessibilityIdentifier("presence.mirror")
                    .accessibilityValue(Text(verbatim: "none"))
            }
        }
        .allowsHitTesting(false)
        .task { while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(300)); tick &+= 1 } }
    }
}
#endif
