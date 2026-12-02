import Foundation
import Testing
import HiAgentCore
import HiLLM
@testable import HiAgent

/// Opt-in: runs only when ANETHI_LIVE_DEEPSEEK=1 and DEEPSEEK_API_KEY is set. The key is read from the environment and never printed.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["ANETHI_LIVE_DEEPSEEK"] == "1" && ProcessInfo.processInfo.environment["DEEPSEEK_API_KEY"] != nil))
struct DeepSeekLiveTests {
    @Test func streamsAShortAnswer() async throws {
        let key = ProcessInfo.processInfo.environment["DEEPSEEK_API_KEY"] ?? ""
        let p = DeepSeekProvider(auth: { LLMConfig.deepSeek(apiKey: key) })
        let t = RedactedTranscript(messages: [.user(UserMessage(text: "Reply with the single word: pong"))], tools: [], findingCount: 0, verifyBody: { _ in })
        var last: AssistantMessageEvent?
        for await e in await p.stream(model: ModelInfo(id: "deepseek-flash", provider: "deepseek"), transcript: t, options: StreamOptions(maxTokens: 200)) { last = e }
        guard case .done(_, let m)? = last else { Issue.record("not done"); return }
        #expect(m.text.lowercased().contains("pong"))
    }
}
