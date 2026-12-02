import Foundation

/// UX v3 §11.3：从记忆里提取「说话时会用到的拉丁术语」，喂给 `AnalysisContext.contextualStrings`。
/// 只在本机使用，永不外发。按文档频次 × 新近度（60 天半衰）打分；用户固定的词永远在榜。
public enum Lexicon {
    public struct Doc: Sendable {
        public var text: String
        public var date: Date
        public init(text: String, date: Date) { self.text = text; self.date = date }
    }

    /// - Parameters:
    ///   - docs: 最近 ~500 条记忆的 title / contentText / userText 拼接。
    ///   - pinned: 用户固定的词（在榜首）。
    ///   - limit: 词表上限（起步 100，实验 E1 再定）。
    public static func terms(from docs: [Doc], pinned: [String] = [], limit: Int = 100, now: Date = Date()) -> [String] {
        // 中文为主的文本里，相邻拉丁词是一个术语（"KV Cache"，最多 4 词）；英文为主时只取单个 token，否则整句都会被当成术语。
        guard let multi = try? NSRegularExpression(pattern: #"[A-Za-z][A-Za-z0-9._+#-]*(?: [A-Za-z][A-Za-z0-9._+#-]*){0,3}"#),
              let single = try? NSRegularExpression(pattern: #"[A-Za-z][A-Za-z0-9._+#-]*"#) else { return pinned }
        var score: [String: Double] = [:]
        var casing: [String: [String: Int]] = [:]
        for d in docs {
            let ns = d.text as NSString
            let cjk = d.text.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
            let mostlyCJK = Double(cjk) / Double(max(d.text.count, 1)) > 0.2
            let age = max(0, now.timeIntervalSince(d.date) / 86_400)
            let w = exp(-age / 60) + 0.2
            var seen = Set<String>()
            for m in (mostlyCJK ? multi : single).matches(in: d.text, range: NSRange(location: 0, length: ns.length)) {
                let raw = ns.substring(with: m.range).trimmingCharacters(in: .whitespaces)
                guard raw.count >= 2, raw.count <= 30 else { continue }
                // 中文为主：任何拉丁串都算术语；英文为主：只收「长得像术语」的。
                guard mostlyCJK || looksTechnical(raw) else { continue }
                let key = raw.lowercased()
                guard seen.insert(key).inserted else { continue }
                score[key, default: 0] += w
                casing[key, default: [:]][raw, default: 0] += 1
            }
        }
        let ranked = score.filter { $0.value >= 0.9 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .compactMap { casing[$0.key]?.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key })?.key }
        var out: [String] = []
        for t in pinned + ranked where !t.isEmpty && !out.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) { out.append(t) }
        return Array(out.prefix(limit))
    }

    public static func looksTechnical(_ s: String) -> Bool {
        s.contains(where: \.isNumber) || s.contains(where: { "._+#-".contains($0) }) || s.dropFirst().contains(where: \.isUppercase)
    }
}
