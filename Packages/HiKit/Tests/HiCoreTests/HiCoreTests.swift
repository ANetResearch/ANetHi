import Foundation
import Testing
@testable import HiCore
@testable import HiLLM

@Suite struct VaultTests {
    func tempVault() throws -> Vault {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vault-\(UUID().uuidString)")
        return try Vault(directory: dir)
    }

    @Test func upsertAndSearchChinese() throws {
        let v = try tempVault()
        try v.upsert(MemoryItem(kind: .text, entry: .hiInput, title: "KV Cache", userText: "明天跟 AutoDL 讨论抢占式推理的 KV Cache 共享方案"))
        try v.upsert(MemoryItem(kind: .link, entry: .shareExtension, title: "vLLM", url: "https://github.com/vllm-project/vllm"))
        #expect(try v.count() == 2)
        #expect(try v.search("共享方案").count == 1)
        #expect(try v.search("推理").count == 1)          // 2 字词走 LIKE
        #expect(try v.search("github").first?.title == "vLLM")
        #expect(try v.recent().count == 2)
    }

    @Test func spoolDrainIsAtomicAndIdempotent() throws {
        let v = try tempVault()
        let spool = Spool(root: v.directory.appendingPathComponent("spool"))
        try spool.write(.init(kind: .link, entry: .shareExtension, url: "https://example.com/a"))
        try spool.write(.init(kind: .text, entry: .shareExtension, contentText: "hello world")) { dir in
            try Data("x".utf8).write(to: dir.appendingPathComponent("note.txt"))
            return [.init(name: "note.txt", mime: "text/plain")]
        }
        let ing = Ingestor(vault: v, spool: spool)
        #expect(ing.drain().count == 2)
        #expect(ing.drain().isEmpty)
        let withFile = try v.recent().first { !$0.assets.isEmpty }
        #expect(withFile != nil)
        #expect(FileManager.default.fileExists(atPath: v.url(for: withFile!.assets[0]).path))
    }

    @Test func redactAndRehydrate() {
        let r = Redactor().redact("张总电话 13812345678，邮箱 zhang@example.com，预算480万元，key sk-abcdefghijklmnopqrstu")
        #expect(!r.text.contains("13812345678"))
        #expect(!r.text.contains("zhang@example.com"))
        #expect(!r.text.contains("480万元"))
        #expect(!r.text.contains("sk-abcdefghijklmnopqrstu"))
        #expect(r.rehydrate(r.text).contains("13812345678"))
    }

    @Test func heuristicIntent() {
        #expect(HiBrain.heuristicIntent("帮我把这个项目部署到服务器").intent == .execute)
        #expect(HiBrain.heuristicIntent("我之前是不是记过 KV Cache 的方案？").intent == .ask)
        #expect(HiBrain.heuristicIntent("明天跟 AutoDL 聊共享方案").intent == .remember)
    }
}

@Suite struct ChatClientWireTests {
    @Test func endpoints() {
        #expect(ChatClient.endpoint(URL(string: "https://api.deepseek.com")!, "chat/completions").absoluteString == "https://api.deepseek.com/chat/completions")
        #expect(ChatClient.endpoint(URL(string: "https://api.openai.com/v1/")!, "chat/completions").absoluteString == "https://api.openai.com/v1/chat/completions")
        let a = ChatClient(config: LLMConfig(flavor: .anthropic, baseURL: URL(string: "https://api.anthropic.com")!, apiKey: "k", fastModel: "m", strongModel: "m"))
        let r = try! a.makeRequest([.system("s"), .user("u")], model: "m", temperature: 0, stream: false, json: true)
        #expect(r.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(r.value(forHTTPHeaderField: "x-api-key") == "k")
        let body = try! JSONSerialization.jsonObject(with: r.httpBody!) as! [String: Any]
        #expect((body["messages"] as! [[String: String]]).count == 1)
        #expect((body["system"] as! String).hasPrefix("s"))
    }

    @Test func streamDeltas() {
        #expect(ChatClient.delta(#"{"choices":[{"delta":{"content":"你好"}}]}"#, flavor: .openAI) == "你好")
        #expect(ChatClient.delta(#"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hi"}}"#, flavor: .anthropic) == "Hi")
        #expect(ChatClient.delta(#"{"type":"message_start","message":{}}"#, flavor: .anthropic) == nil)
    }

    @Test func extractJSON() {
        #expect(ChatClient.extractJSONObject("好的：\n```json\n{\"a\":\"}\",\"b\":{\"c\":1}}\n```") == #"{"a":"}","b":{"c":1}}"#)
    }

    @Test func sensitiveToggleSkipsFinance() throws {
        let v = try Vault(directory: FileManager.default.temporaryDirectory.appendingPathComponent("s-\(UUID())"))
        try v.upsert(MemoryItem(kind: .text, entry: .hiInput, title: "工资", userText: "这个月工资到账 ¥32,000"))
        let brain = HiBrain(client: ChatClient(config: .deepSeek(apiKey: "x")), allowSensitive: false)
        #expect(try brain.retrieve("工资", vault: v, limit: 5).count == 1)   // 本地检索不受影响
    }
}

@Suite struct PrivacyCoreTests {
    @Test func checksums() {
        #expect(RegexDetector.luhn("4111111111111111"))
        #expect(!RegexDetector.luhn("4111111111111112"))
        #expect(RegexDetector.validCNID("11010519491231002X"))
        #expect(!RegexDetector.validCNID("110105194912310021"))
    }

    @Test func randomDigitsAreNotCards() {
        let r = Redactor().redact("订单号 1234567890123456 已发货")
        #expect(!r.findings.contains { $0.kind == .bankCard })
        let c = Redactor().redact("卡号 6222 0202 0000 0000 006，身份证 11010519491231002X")
        #expect(c.findings.contains { $0.kind == .idCard })
    }

    @Test func sessionPlaceholdersAreStable() async throws {
        let s = RedactionSession()
        let a = try await s.redact("联系 138-1234-5678")
        let b = try await s.redact("再打 13812345678 一次")
        #expect(a.findings.first?.placeholder == b.findings.first?.placeholder)
        #expect(s.rehydrate("号码是 ⟦PHONE_1⟧") == "号码是 138-1234-5678")
    }

    @Test func overlapPriority() {
        let r = Redactor().redact("密码：sk-abcdefghijklmnopqrstuv")
        #expect(r.findings.count == 1)
        #expect(r.findings[0].kind == .apiKey)
    }

    @Test func streamRehydratorAcrossDeltas() async throws {
        let s = RedactionSession()
        _ = try await s.redact("电话 13812345678 预算 480万元")
        var rh = s.makeStreamRehydrator()
        var out = ""
        for d in ["他的电话是 ⟦PH", "ONE_1", "⟧，预算⟦AMO", "UNT_1⟧。", "⟦未闭合"] { out += rh.feed(d) }
        out += rh.finish()
        #expect(out == "他的电话是 13812345678，预算480万元。⟦未闭合")
    }

    @Test func outboundCheckBlocksLeaks() async throws {
        let s = RedactionSession()
        _ = try await s.redact("身份证 11010519491231002X")
        #expect(throws: OutboundViolation.self) { try s.verifyOutbound(["请查 11010519491231002X 的信息"]) }
        #expect(throws: OutboundViolation.self) { try s.verifyOutbound(["key sk-zzzzzzzzzzzzzzzzzzzzzzzz"]) }
        try s.verifyOutbound(["请查 ⟦ID_1⟧ 的信息"])
    }
}
