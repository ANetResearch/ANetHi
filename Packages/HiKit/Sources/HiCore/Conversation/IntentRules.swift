import Foundation

/// UX v3 §5.2：意图预测（纯函数，可测）。`?` / 疑问词 -> Ask；命令动词且有代理 -> Hand over；否则 Keep。
public enum IntentRules {
    public enum Kind: String, Sendable { case keep, ask, handOver }

    static let enQuestionWords: Set<String> = ["what", "when", "why", "how", "who", "where", "which", "did", "do", "does", "is", "are", "can", "could", "should"]
    static let zhQuestionWords = ["什么", "怎么", "为什么", "谁", "哪", "有没有"]
    static let zhQuestionEnders = ["吗", "呢"]

    public static func looksLikeQuestion(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        if t.hasSuffix("?") || t.hasSuffix("？") { return true }
        let first = t.lowercased().split(whereSeparator: { !$0.isLetter }).first.map(String.init) ?? ""
        if enQuestionWords.contains(first) { return true }
        if zhQuestionWords.contains(where: { t.contains($0) }) { return true }
        return zhQuestionEnders.contains { t.hasSuffix($0) }
    }

    public static func predict(_ text: String, hasAgent: Bool, looksLikeCommand: (String) -> Bool) -> Kind {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return .keep }
        if looksLikeQuestion(t) { return .ask }
        if hasAgent, looksLikeCommand(t) { return .handOver }
        return .keep
    }
}
