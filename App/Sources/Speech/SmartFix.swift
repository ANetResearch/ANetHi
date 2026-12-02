import Foundation
import HiCore
import HiLLM

/// UX v3 §11.5 层 3：只改专有名词的 LLM 纠错（Settings > Smart fix，**默认关**）。
/// 不发全文：每个可疑片段 ±20 字上下文，经 `PrivacyEngine` 脱敏；词表只发与片段相近的 <= 20 项。回复是 JSON 替换表，
/// 本地逐条精确替换；任何失败静默放弃（原文已可用）。规则见 `SmartFixPolicy`（HiCore，已单测）。
enum SmartFix {
    /// 返回要应用的替换。调用方负责触发条件（`SmartFixPolicy.shouldRun`）与保留原文。
    static func fixes(text: String, suspects: [Range<String.Index>], vocabulary: [String], brain: HiBrain) async -> [FuzzyFix.Fix] {
        guard !suspects.isEmpty else { return [] }
        // 上下文：每个可疑片段 ±20 字（去重合并成不超过 8 段）。
        var snippets: [String] = []
        for r in suspects.prefix(8) {
            let lo = text.index(r.lowerBound, offsetBy: -20, limitedBy: text.startIndex) ?? text.startIndex
            let hi = text.index(r.upperBound, offsetBy: 20, limitedBy: text.endIndex) ?? text.endIndex
            snippets.append(String(text[lo..<hi]))
        }
        // 相近词表项（首字母相同或编辑距离小）<= 20。
        let near = Array(vocabulary.filter { v in
            suspects.contains { r in
                let w = String(text[r])
                return v.lowercased().first == w.lowercased().first || FuzzyFix.distance(Array(FuzzyFix.norm(w)), Array(FuzzyFix.norm(v))) <= 3
            }
        }.prefix(20))
        do {
            let session = brain.makeSession()
            let red = try await session.redact(snippets.joined(separator: "\n---\n"))
            try session.verifyOutbound([red.text])
            let prompt = "Snippets (separated by ---):\n\(red.text)\n\nKnown terms: \(near.joined(separator: ", "))"
            let reply = try await brain.client.complete([.system(SmartFixPolicy.systemPrompt), .user(prompt)], temperature: 0, json: true)
            let ok = SmartFixPolicy.validate(reply, in: red.text)
            // 回到原文：`from` 必须在原文里逐字出现（脱敏占位符覆盖的片段不参与替换）。
            return ok.filter { text.contains($0.from) }
        } catch {
            log.info("smart fix skipped: \(error)")
            return []
        }
    }
}
