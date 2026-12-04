import Foundation
import Testing
import HiAgentCore
import HiCore
import HiLLM
@testable import HiAgent

/// Opt-in only (round 5): `HI_LIVE_WEB=1` with `GRAVITEX_API_KEY` and `GRAVITEX_URL` in the environment (optionally `GRAVITEX_SEARCH_MODEL`).
/// 1. one real `web_search` and one `web_fetch` of a source it returned, through the shipping tools and transport;
/// 2. with `DEEPSEEK_API_KEY` too: the whole research task on the real kernel (DeepSeek + Gravitex), ending in a saved report.
/// Prints durations, sizes and the first lines of text; never a key or a header.
@Suite(.serialized) struct ResearchLiveTests {
    static var env: [String: String] { ProcessInfo.processInfo.environment }
    static var enabled: Bool { env["HI_LIVE_WEB"] == "1" && !(env["GRAVITEX_API_KEY"] ?? "").isEmpty && !(env["GRAVITEX_URL"] ?? "").isEmpty }
    static var fullRun: Bool { enabled && !(env["DEEPSEEK_API_KEY"] ?? "").isEmpty }

    static func web() -> WebToolsConfig {
        let key = env["GRAVITEX_API_KEY"]
        return WebToolsConfig(search: GravitexClient(baseURL: env["GRAVITEX_URL"] ?? "", model: nil), searchModel: env["GRAVITEX_SEARCH_MODEL"], key: { key })
    }

    @MainActor @Test(.enabled(if: ResearchLiveTests.enabled), .timeLimit(.minutes(3)))
    func liveSearchThenFetch() async throws {
        let rig = try HubRig()
        let ctx = RunContext(runID: "live", sessionID: "sess_live", requestID: "live", origin: .user, trustCap: 2, tainted: false, goal: "康冠科技")
        var e = rig.env(ctx)
        e.web = Self.web()
        let evidence = Box("康冠科技")
        e.webEvidence = { evidence.value }
        let tools = HiToolSet.make(e)
        let search = try #require(tools.first { $0.name == "web_search" })
        var t0 = Date()
        guard case .result(let r) = try await search.execute(ToolInvocation(toolCallId: "s", arguments: ["query": "康冠科技 2025年 营业收入 主营业务"], idempotencyKey: "hi:s")) else { Issue.record("parked"); return }
        print("LIVE web_search \(String(format: "%.1f", Date().timeIntervalSince(t0))) s, error=\(r.isError), chars=\(r.content.joinedText.count)")
        print(String(r.content.joinedText.prefix(900)))
        #expect(!r.isError)
        guard case .array(let urls)? = r.details?["urls"], case .string(let first)? = urls.first else { Issue.record("no sources"); return }
        evidence.value += "\n" + r.content.joinedText
        let fetch = try #require(tools.first { $0.name == "web_fetch" })
        t0 = Date()
        guard case .result(let p) = try await fetch.execute(ToolInvocation(toolCallId: "f", arguments: ["url": .string(first)], idempotencyKey: "hi:f")) else { return }
        print("LIVE web_fetch \(String(format: "%.1f", Date().timeIntervalSince(t0))) s, error=\(p.isError), chars=\(p.content.joinedText.count)")
        print(String(p.content.joinedText.prefix(400)))
    }

    @MainActor @Test(.enabled(if: ResearchLiveTests.fullRun), .timeLimit(.minutes(8)))
    func liveResearchTaskEndsInASavedReport() async throws {
        let rig = try HubRig()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("live-research-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let key = Self.env["DEEPSEEK_API_KEY"] ?? ""
        var cfg = HiKernelFactory.Configuration()
        cfg.promptEnvironment = { PromptEnvironment(timeZone: TimeZone(identifier: "Asia/Shanghai")!, languageTag: "zh-Hans") }
        let kernel = try HiKernelFactory.make(directory: dir, vault: rig.vault, host: rig.host, auth: { LLMConfig.deepSeek(apiKey: key) }, configuration: cfg, web: Self.web())
        let steps = Box<[String]>([])
        let watcher = Task { for await s in kernel.statusUpdates(for: nil) { if case .tool(let n) = s.step, steps.value.last != n { steps.with { $0.append(n) } } } }
        let t0 = Date()
        let id = try await kernel.submit(HarnessInput(requestID: "live-r", origin: .user, text: "帮我调研一下康冠科技，形成一份报告", trustCap: 2, tainted: false))
        var outcome: HarnessOutcome?
        for _ in 0..<480 {
            outcome = await kernel.outcome(for: "live-r")
            if outcome != nil { break }
            try await Task.sleep(for: .seconds(1))
        }
        watcher.cancel()
        print("LIVE research \(String(format: "%.0f", Date().timeIntervalSince(t0))) s, steps: \(steps.value.joined(separator: " > "))")
        guard case .done(let answer)? = outcome else { Issue.record("not done: \(String(describing: outcome))"); return }
        print("LIVE answer: \(answer.prefix(400))")
        let notes = kernel.savedNotes(run: id)
        let report = try #require(notes.last.flatMap { (try? rig.vault.get(id: $0)) ?? nil })
        let text = report.contentText ?? ""
        print("LIVE report \(report.title) chars=\(text.count)\n\(text.prefix(1500))")
        #expect(steps.value.contains("web_search"))
        #expect(text.contains("http"), "the report lists its sources")
        let calls = try kernel.journal.toolCalls(run: id.raw)
        print("LIVE calls: " + calls.map { "\($0.name):\($0.phase.rawValue)" }.joined(separator: ", "))
    }
}
