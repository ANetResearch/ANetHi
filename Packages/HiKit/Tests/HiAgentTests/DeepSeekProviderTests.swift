import Foundation
import Testing
import HiAgentCore
import HiCore
import HiLLM
@testable import HiAgent

private func fixtureLines() throws -> [String] {
    let url = try #require(Bundle.module.url(forResource: "deepseek-toolcalls", withExtension: "sse", subdirectory: "Fixtures"))
    return try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
}

private func exchange(_ lines: [String], status: Int = 200, retryAfter: String? = nil) -> HTTPExchange {
    HTTPExchange(status: status, retryAfter: retryAfter, lines: AsyncThrowingStream { c in for l in lines { c.yield(l) }; c.finish() })
}

private let cfg = LLMConfig.deepSeek(apiKey: "test-key-not-real")
private let model = ModelInfo(id: "deepseek-flash", provider: "deepseek")

private func transcript(_ msgs: [Message] = [.user(UserMessage(text: "hi"))], tools: [ToolDecl] = [], verify: @escaping @Sendable (String) throws -> Void = { _ in }) -> RedactedTranscript {
    RedactedTranscript(messages: msgs, tools: tools, findingCount: 0, verifyBody: verify)
}

private func collect(_ s: AssistantMessageEventStream) async -> [AssistantMessageEvent] { var o: [AssistantMessageEvent] = []; for await e in s { o.append(e) }; return o }

@Suite struct DeepSeekProviderTests {
    @Test func parsesTheRecordedToolCallStream() async throws {
        let lines = try fixtureLines()
        let p = DeepSeekProvider(auth: { cfg }, transport: { _ in exchange(lines) })
        let ev = await collect(await p.stream(model: model, transcript: transcript(), options: StreamOptions()))
        guard case .done(let reason, let m)? = ev.last else { Issue.record("no done: \(ev.last.map { $0.typeName } ?? "-")"); return }
        #expect(reason == .toolUse); #expect(m.stopReason == .toolUse)
        #expect(m.toolCalls.count == 2, "two parallel calls, accumulated by index")
        #expect(m.toolCalls.allSatisfy { $0.argumentsError == nil && !$0.arguments.isEmpty })
        #expect(m.toolCalls[0].name == "memory_search"); #expect(m.toolCalls[0].id.hasPrefix("call_"))
        #expect(m.usage.cacheRead == 128); #expect(m.usage.input == 191); #expect(m.usage.output == 104); #expect(m.usage.reasoning == 36)
        #expect(ev.first.map { $0.typeName } == "start")
        let ends = ev.filter { $0.typeName == "toolcall_end" }; #expect(ends.count == 2)
        // reasoning streams as thinking, and closes before the tool calls begin
        let names = ev.map(\.typeName)
        if let ti = names.firstIndex(of: "thinking_end"), let ci = names.firstIndex(of: "toolcall_start") { #expect(ti < ci) }
        #expect(m.thinkingText.isEmpty == false || names.contains("thinking_start") == false)
    }

    @Test func textStreamAndLengthMapping() throws {
        var p = DeepSeekStreamParser(model: model)
        var ev: [AssistantMessageEvent] = []
        ev += p.feed(#"{"id":"x","choices":[{"index":0,"delta":{"role":"assistant","content":"He"},"finish_reason":null}],"usage":null}"#)
        ev += p.feed(#"{"id":"x","choices":[{"index":0,"delta":{"content":"llo"},"finish_reason":"length"}],"usage":{"prompt_tokens":10,"completion_tokens":2,"total_tokens":12}}"#)
        ev += p.end()
        #expect(ev.map(\.typeName) == ["start", "text_start", "text_delta", "text_delta", "text_end", "done"])
        guard case .done(let r, let m)? = ev.last else { Issue.record("no done"); return }
        #expect(r == .length); #expect(m.text == "Hello"); #expect(m.usage.input == 10)
    }

    @Test func malformedArgumentsAreMarkedNotThrown() {
        var p = DeepSeekStreamParser(model: model)
        _ = p.feed(#"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"t","arguments":"{\"a\":"}}]}}]}"#)
        _ = p.feed(#"{"choices":[{"delta":{},"finish_reason":"tool_calls"}]}"#)
        let ev = p.end()
        guard case .done(_, let m)? = ev.last else { Issue.record("no done"); return }
        #expect(m.toolCalls[0].argumentsError != nil); #expect(m.toolCalls[0].arguments.isEmpty)
    }

    @Test func unknownFinishAndMissingFinishAreErrors() {
        var a = DeepSeekStreamParser(model: model)
        _ = a.feed(#"{"choices":[{"delta":{"content":"x"},"finish_reason":"content_filter"}]}"#)
        guard case .error(_, let m)? = a.end().last else { Issue.record("expected error"); return }
        #expect(m.errorMessage?.contains("content_filter") == true)
        var b = DeepSeekStreamParser(model: model)
        _ = b.feed(#"{"choices":[{"delta":{"content":"x"},"finish_reason":null}]}"#)
        guard case .error(_, let m2)? = b.end().last else { Issue.record("expected error"); return }
        #expect(m2.errorMessage == "Provider stream ended without a result")
    }

    @Test func requestBodyFollowsTheProbe() throws {
        let tools = [ToolDecl(name: "zeta", description: "z", parameters: .object([:], required: [])), ToolDecl(name: "alpha", description: "a", parameters: .object([:], required: []))]
        let asst = AssistantMessage(content: [.toolCall(ToolCall(id: "c1", name: "alpha", arguments: ["q": "x"]))], stopReason: .toolUse)
        let msgs: [Message] = [.system(SystemMessage(content: "SYS")), .user(UserMessage(text: "u1")), .assistant(asst),
                               .toolResult(ToolResultMessage(toolCallId: "c1", toolName: "alpha", content: [.text("r")])),
                               .system(SystemMessage(content: "tools changed")), .user(UserMessage(text: "u2"))]
        let data = try DeepSeekWire.body(model: model, messages: msgs, tools: tools, options: StreamOptions(reasoning: nil, maxTokens: 500))
        let o = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(o["stream"] as? Bool == true)
        #expect((o["stream_options"] as? [String: Any])?["include_usage"] as? Bool == true)
        #expect(o["max_tokens"] as? Int == 500)
        #expect((o["thinking"] as? [String: Any])?["type"] as? String == "disabled")
        let names = ((o["tools"] as? [[String: Any]]) ?? []).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        #expect(names == ["alpha", "zeta"], "tools sorted by name for cache stability")
        let ms = try #require(o["messages"] as? [[String: Any]])
        #expect(ms.map { $0["role"] as? String } == ["system", "user", "assistant", "tool", "user"], "mid-conversation system is folded into the next user message")
        #expect((ms[4]["content"] as? String)?.hasPrefix("[system notice]\ntools changed") == true)
        #expect((ms[4]["content"] as? String)?.hasSuffix("u2") == true)
        #expect(ms[2]["reasoning_content"] as? String == "", "reasoning_content is always sent")
        #expect(ms[2]["content"] is NSNull)
        let call = try #require((ms[2]["tool_calls"] as? [[String: Any]])?.first)
        #expect((call["function"] as? [String: Any])?["arguments"] as? String == #"{"q":"x"}"#)
        #expect(ms[3]["tool_call_id"] as? String == "c1")
        // same input, same bytes
        #expect(data == (try DeepSeekWire.body(model: model, messages: msgs, tools: tools.reversed(), options: StreamOptions(reasoning: nil, maxTokens: 500))))
        // flag switches to a real system message
        var m2 = model; m2.acceptsMidSystem = true
        let d2 = try DeepSeekWire.body(model: m2, messages: msgs, tools: [], options: StreamOptions())
        let o2 = try #require(try JSONSerialization.jsonObject(with: d2) as? [String: Any])
        #expect((o2["messages"] as? [[String: Any]])?.map { $0["role"] as? String }.contains("system") == true)
        #expect(((o2["messages"] as? [[String: Any]])?.filter { $0["role"] as? String == "system" }.count) == 2)
        // thinking on
        let d3 = try DeepSeekWire.body(model: model, messages: msgs, tools: [], options: StreamOptions(reasoning: .high))
        #expect(((try JSONSerialization.jsonObject(with: d3) as? [String: Any])?["thinking"] as? [String: Any])?["type"] as? String == "enabled")
    }

    @Test func thinkingIsReplayedAsReasoningContent() throws {
        let asst = AssistantMessage(content: [.thinking(ThinkingContent("because")), .text(TextContent("answer"))])
        let data = try DeepSeekWire.body(model: model, messages: [.user(UserMessage(text: "q")), .assistant(asst)], tools: [], options: StreamOptions())
        let ms = try #require((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["messages"] as? [[String: Any]])
        #expect(ms[1]["reasoning_content"] as? String == "because"); #expect(ms[1]["content"] as? String == "answer")
    }

    @Test func requestGoesOutWithAuthAndExactVerifiedBody() async throws {
        let seen = Box<URLRequest?>(nil), verified = Box<String?>(nil)
        let p = DeepSeekProvider(auth: { cfg }, transport: { r in seen.value = r; return exchange(try fixtureLines()) })
        _ = await collect(await p.stream(model: model, transcript: transcript(verify: { verified.value = $0 }), options: StreamOptions()))
        let r = try #require(seen.value)
        #expect(r.url?.absoluteString == "https://api.deepseek.com/chat/completions")
        #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer test-key-not-real")
        #expect(verified.value == String(decoding: r.httpBody ?? Data(), as: UTF8.self), "verifyOutbound saw the exact bytes that were sent")
    }

    @Test func blockedBodyNeverReachesTheTransport() async throws {
        let called = Box(0)
        let p = DeepSeekProvider(auth: { cfg }, transport: { _ in called.with { $0 += 1 }; return exchange([]) })
        let ev = await collect(await p.stream(model: model, transcript: transcript(verify: { _ in throw OutboundBlocked.blocked(kind: "CARD") }), options: StreamOptions()))
        guard case .error(_, let m)? = ev.last else { Issue.record("expected error"); return }
        #expect(m.errorMessage == "outbound_blocked"); #expect(called.value == 0)
    }

    @Test func retriesOn429HonouringRetryAfterThenSucceeds() async throws {
        let n = Box(0), sleeps = Box<[TimeInterval]>([])
        let lines = try fixtureLines()
        let p = DeepSeekProvider(auth: { cfg }, transport: { _ in
            let k = n.with { $0 += 1; return $0 }
            return k < 3 ? exchange([], status: k == 1 ? 429 : 503, retryAfter: k == 1 ? "7" : nil) : exchange(lines)
        }, sleep: { s in sleeps.with { $0.append(s) } })
        let ev = await collect(await p.stream(model: model, transcript: transcript(), options: StreamOptions()))
        #expect(ev.last.map { $0.typeName } == "done"); #expect(n.value == 3)
        #expect(sleeps.value == [7, 4], "Retry-After 7 beats 2 s; then 2 s doubled")
    }

    @Test func givesUpAfterThreeTriesAndReportsTheStatus() async throws {
        let n = Box(0)
        let p = DeepSeekProvider(auth: { cfg }, transport: { _ in n.with { $0 += 1 }; return exchange([], status: 503) }, sleep: { _ in })
        let ev = await collect(await p.stream(model: model, transcript: transcript(), options: StreamOptions()))
        guard case .error(_, let m)? = ev.last else { Issue.record("expected error"); return }
        #expect(n.value == 3); #expect(m.errorMessage == "HTTP 503"); #expect(Recovery.isTransient(m.errorMessage))
    }

    @Test func authFailureIsNotRetried() async throws {
        for status in [401, 403] {
            let n = Box(0)
            let p = DeepSeekProvider(auth: { cfg }, transport: { _ in n.with { $0 += 1 }; return exchange([], status: status) }, sleep: { _ in })
            let ev = await collect(await p.stream(model: model, transcript: transcript(), options: StreamOptions()))
            guard case .error(_, let m)? = ev.last else { Issue.record("expected error"); return }
            #expect(n.value == 1); #expect(m.errorMessage == "auth_failed"); #expect(!Recovery.isTransient(m.errorMessage))
        }
    }

    @Test func offlineIsReportedInBandAndIsTransient() async throws {
        let p = DeepSeekProvider(auth: { cfg }, transport: { _ in throw URLError(.notConnectedToInternet) }, sleep: { _ in })
        let ev = await collect(await p.stream(model: model, transcript: transcript(), options: StreamOptions()))
        guard case .error(_, let m)? = ev.last else { Issue.record("expected error"); return }
        #expect(m.errorMessage == "offline"); #expect(Recovery.isTransient(m.errorMessage))
    }

    @Test func retryDelayMath() {
        let r = ProviderRetryPolicy()
        #expect(r.delay(afterAttempt: 1, retryAfter: nil) == 2); #expect(r.delay(afterAttempt: 2, retryAfter: nil) == 4)
        #expect(r.delay(afterAttempt: 9, retryAfter: nil) == 60); #expect(r.delay(afterAttempt: 1, retryAfter: 500) == 60)
    }
}

/// Spec 7.3: nothing in the harness talks to a model server except the provider (and the existing ChatClient).
@Suite struct NoOutboundBypassTests {
    @Test func onlyTheProviderTouchesTheNetwork() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        let fm = FileManager.default
        // NoStoreSession only builds the no-cache session the provider and ChatClient use; it sends nothing itself.
        let allowed = ["HiAgent/Provider/", "HiLLM/ChatClient.swift", "HiCore/Net/NoStoreSession.swift"]
        var offenders: [String] = []
        for case let f as String in fm.enumerator(atPath: root.path)! where f.hasSuffix(".swift") {
            if allowed.contains(where: { f.hasPrefix($0) || f == $0 }) { continue }
            let text = try String(contentsOf: root.appendingPathComponent(f), encoding: .utf8)
            for needle in ["URLSession", ".bytes(for", "URLConnection", "NWConnection", "import ANetKit"] where text.contains(needle) { offenders.append("\(f): \(needle)") }
        }
        #expect(offenders.isEmpty, "\(offenders)")
    }
}
