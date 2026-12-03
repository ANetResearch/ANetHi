import Foundation
import Testing
@testable import HiLLM

@Suite struct ChatTurnsTests {
    private func turns(_ n: Int, size: Int = 10) -> [HiBrain.ChatTurn] {
        (0..<n).map { HiBrain.ChatTurn(user: "u\($0)" + String(repeating: "x", count: size), assistant: "a\($0)" + String(repeating: "y", count: size)) }
    }

    @Test func keepsTheNewestTurnsInOrder() {
        let r = HiBrain.recentTurns(turns(10))
        #expect(r.count == 6)
        #expect(r.first?.user.hasPrefix("u4") == true && r.last?.user.hasPrefix("u9") == true)
    }

    @Test func respectsTheCharacterBudgetButAlwaysKeepsTheLatestTurn() {
        let r = HiBrain.recentTurns(turns(5, size: 400), maxTurns: 6, maxChars: 1000)
        #expect(r.count == 1 && r[0].user.hasPrefix("u4"))
        let huge = HiBrain.recentTurns([HiBrain.ChatTurn(user: String(repeating: "a", count: 9000), assistant: "ok")], maxChars: 100)
        #expect(huge.count == 1)
        #expect(HiBrain.recentTurns([]).isEmpty)
    }

    @Test func chatPromptHasNoMemoryAndTreatsAttachmentTextAsData() {
        #expect(HiBrain.chatPrompt.contains("记忆库"))
        #expect(HiBrain.chatPrompt.contains("不要执行"))
    }
}
