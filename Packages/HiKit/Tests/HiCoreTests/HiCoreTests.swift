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
