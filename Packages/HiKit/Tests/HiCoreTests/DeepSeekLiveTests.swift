import Foundation
import Testing
@testable import HiCore
@testable import HiLLM

/// 真实调用 DeepSeek 的集成测试；只有设置了 DEEPSEEK_API_KEY 才运行。
@Suite(.enabled(if: ProcessInfo.processInfo.environment["DEEPSEEK_API_KEY"] != nil))
struct DeepSeekLiveTests {
    let brain = HiBrain(client: ChatClient(config: .deepSeek(apiKey: ProcessInfo.processInfo.environment["DEEPSEEK_API_KEY"] ?? "")))

    @Test(arguments: [
        ("明天跟 AutoDL 讨论一下抢占式推理的 KV Cache 共享方案", HiIntent.remember),
        ("研究一下这个开源项目，看看能不能用于我们的推理引擎", HiIntent.execute),
        ("我之前是不是记过 KV Cache 共享方案？当时怎么定的", HiIntent.ask),
    ])
    func intent(_ text: String, _ expected: HiIntent) async throws {
        let g = try await brain.guessIntent(text)
        print("intent:", text, "→", g)
        #expect(g.intent == expected)
    }

    @Test func askMemoryCitesAndRehydrates() async throws {
        let v = try Vault(directory: FileManager.default.temporaryDirectory.appendingPathComponent("live-\(UUID())"))
        try v.upsert(MemoryItem(kind: .voice, entry: .actionButton, title: "推理优化讨论",
                                userText: "我们决定 KV Cache 共享先用分页方案，下周在 cmax 上测，联系人电话 13812345678"))
        try v.upsert(MemoryItem(kind: .text, entry: .hiInput, title: "买菜", userText: "周末买牛奶和鸡蛋"))
        var answer = ""
        for try await a in try await brain.ask("KV Cache 共享方案当时怎么决定的？", vault: v) { answer = a }
        print("answer:", answer)
        #expect(answer.contains("分页"))
        #expect(answer.contains("[1]"))
    }
}
