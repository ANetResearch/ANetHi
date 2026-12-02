import Foundation

/// 从来源全文里挑出和答案那一句最贴的一句（引用预览卡 / 来源行的描述，规格 6.2 / 6.3）。纯函数、可测。
/// 没有相关度分数可用（规格 6.1），所以只用词重叠：拉丁按词（>= 3 字母），CJK 按相邻二字组。
public enum ExcerptPicker {
    public struct Pick: Equatable, Sendable {
        public var excerpt: String
        /// 与答案句重叠的最长片段（来源抽屉里用 600 字重显示；没有重叠则为 nil）。
        public var matched: String?
    }

    public static func best(for query: String, in text: String, limit: Int = 120) -> Pick {
        let sentences = split(text)
        guard !sentences.isEmpty else { return Pick(excerpt: "", matched: nil) }
        let q = grams(query)
        var best = (idx: 0, score: 0, matched: "")
        for (i, s) in sentences.enumerated() {
            let g = grams(s)
            let common = q.intersection(g)
            let score = common.count
            if score > best.score { best = (i, score, common.max(by: { $0.count < $1.count }) ?? "") }
        }
        let s = sentences[best.idx]
        let clipped: String
        if s.count > limit {
            // 尽量把命中词留在窗口里
            var start = s.startIndex
            if !best.matched.isEmpty, let r = s.range(of: best.matched, options: .caseInsensitive) {
                let back = s.distance(from: s.startIndex, to: r.lowerBound) - limit / 3
                if back > 0 { start = s.index(s.startIndex, offsetBy: back) }
            }
            let end = s.index(start, offsetBy: min(limit, s.distance(from: start, to: s.endIndex)))
            clipped = (start > s.startIndex ? "…" : "") + s[start..<end].trimmingCharacters(in: .whitespaces) + (end < s.endIndex ? "…" : "")
        } else { clipped = s }
        let matched: String? = best.score > 0 ? expand(best.matched, in: clipped) : nil
        return Pick(excerpt: clipped, matched: matched)
    }

    static func split(_ text: String) -> [String] {
        var out: [String] = []
        var cur = ""
        for c in text {
            if "\n。！？!?".contains(c) || (c == "." ) {
                cur.append(c)
                let t = cur.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { out.append(t) }
                cur = ""
            } else { cur.append(c) }
        }
        let t = cur.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { out.append(t) }
        return out
    }

    /// 小写词（>= 3）与 CJK 二字组。
    static func grams(_ s: String) -> Set<String> {
        var out = Set<String>()
        var word = ""
        var prevCJK: Character?
        func flush() { if word.count >= 3 { out.insert(word.lowercased()) }; word = "" }
        for c in s {
            if AnswerMarkup.isCJK(c) {
                flush()
                if let p = prevCJK { out.insert(String([p, c])) }
                prevCJK = c
            } else {
                prevCJK = nil
                if c.isLetter || c.isNumber { word.append(c) } else { flush() }
            }
        }
        flush()
        return out
    }

    /// 把二字组向两侧扩展到连续的 CJK 命中（让「截止日期」而不是「截止」），拉丁词原样。
    static func expand(_ g: String, in s: String) -> String {
        guard g.count == 2, g.allSatisfy(AnswerMarkup.isCJK), let r = s.range(of: g) else { return g }
        return String(s[r])
    }
}
