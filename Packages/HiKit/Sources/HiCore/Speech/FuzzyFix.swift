import Foundation

/// UX v3 §11.5 层 2：本地模糊纠错（常开、无网络）。把 CJK 上下文里「不是词典词」的拉丁串，
/// 替换成词表里编辑距离最近的术语（`KVcash` -> `KV Cache`，`egent` -> `Agent`）。
public enum FuzzyFix {
    public struct Fix: Sendable, Equatable { public var from: String; public var to: String }
    public struct Result: Sendable, Equatable { public var text: String; public var fixes: [Fix] }

    /// 比较用归一化：小写、只留字母数字。
    public static func norm(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    public static func distance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var cur = [i + 1]
            for (j, y) in b.enumerated() { cur.append(min(prev[j + 1] + 1, cur[j] + 1, prev[j] + (x == y ? 0 : 1))) }
            prev = cur
        }
        return prev[b.count]
    }

    /// 允许的最大编辑距离：术语归一化长度的 30%（向下取整），至少 1。
    /// （规格写 25%，但它自己的例子 `KVcash` -> `KV Cache` 距离 2、长度 7，要 >= 2，所以取 30%。）
    public static func threshold(forLength n: Int) -> Int { max(1, Int(Double(n) * 0.3)) }

    private struct Token { var text: String; var range: Range<String.Index> }

    /// - Parameters:
    ///   - isDictionaryWord: 平台词典（iOS 的 `UITextChecker`）；是词就不改（除非是大小写规整且术语是技术写法）。
    ///   - lowConfidence: 某段原文的转写置信度是否 < 0.6；默认只看词典。
    public static func apply(_ text: String, vocabulary: [String], isDictionaryWord: (String) -> Bool = { _ in false },
                             lowConfidence: ((Range<String.Index>) -> Bool)? = nil) -> Result {
        guard !vocabulary.isEmpty, let re = try? NSRegularExpression(pattern: #"[A-Za-z][A-Za-z0-9._+#-]*"#) else { return Result(text: text, fixes: []) }
        let ns = text as NSString
        var tokens: [Token] = []
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard let r = Range(m.range, in: text) else { continue }
            tokens.append(Token(text: String(text[r]), range: r))
        }
        guard !tokens.isEmpty else { return Result(text: text, fixes: []) }
        let vocab = vocabulary.map { (term: $0, norm: norm($0)) }.filter { !$0.norm.isEmpty }

        var edits: [(Range<String.Index>, Fix)] = []
        var i = 0
        while i < tokens.count {
            var best: (end: Int, term: String, dist: Int)?
            // 窗口 1...4 个相邻 token（中间只隔一个空格）。
            var j = i
            while j < tokens.count, j - i < 4 {
                if j > i, text[tokens[j - 1].range.upperBound..<tokens[j].range.lowerBound] != " " { break }
                let window = text[tokens[i].range.lowerBound..<tokens[j].range.upperBound]
                let n = norm(String(window))
                if n.count >= 3 {
                    for v in vocab {
                        let d = distance(Array(n), Array(v.norm))
                        guard d <= threshold(forLength: v.norm.count) else { continue }
                        if best == nil || d < best!.dist || (d == best!.dist && j > best!.end) { best = (j, v.term, d) }
                    }
                }
                j += 1
            }
            if let b = best {
                let range = tokens[i].range.lowerBound..<tokens[b.end].range.upperBound
                let original = String(text[range])
                var accept = false
                if original == b.term {
                    accept = false
                } else if b.dist == 0 {
                    // 只差大小写 / 空格：只在术语本身是技术写法时规整（不把普通词 "agent" 改成 "Agent"）。
                    accept = Lexicon.looksTechnical(b.term) || b.term.contains(" ")
                } else {
                    accept = !isDictionaryWord(original) || (lowConfidence?(range) ?? false)
                }
                if accept {
                    edits.append((range, Fix(from: original, to: b.term)))
                    i = b.end + 1
                    continue
                }
            }
            i += 1
        }
        guard !edits.isEmpty else { return Result(text: text, fixes: []) }
        var out = text
        for (r, f) in edits.reversed() { out.replaceSubrange(r, with: f.to) }
        return Result(text: out, fixes: edits.map(\.1))
    }
}

/// UX v3 §11.5 层 3 的规则（纯函数；网络请求在 App 侧 `SmartFix`）。
public enum SmartFixPolicy {
    public struct Reply: Decodable, Sendable {
        public var fixes: [Item]
        public struct Item: Decodable, Sendable { public var from: String; public var to: String }
    }

    public static let systemPrompt = """
    You correct mis-transcribed proper nouns and technical terms in speech-recognition output.
    Never rewrite, reorder, add or delete other words. Reply with JSON only:
    {"fixes":[{"from":"<exact substring>","to":"<corrected>"}]}  (max 8; "from" must occur verbatim)
    """

    /// 触发条件（§11.5）：开启、联网、不在低电量、>= 30 字、有可疑片段、没有手改过的 userText。
    public static func shouldRun(enabled: Bool, online: Bool, lowPower: Bool, text: String, suspectCount: Int, hasUserEdit: Bool) -> Bool {
        enabled && online && !lowPower && text.count >= 30 && suspectCount >= 1 && !hasUserEdit
    }

    /// 解析并校验模型回复：`from` 必须逐字出现；`|to| <= 2|from| + 4`；`to` 不含脱敏占位符；最多 8 条。
    public static func validate(_ json: String, in text: String) -> [FuzzyFix.Fix] {
        guard let data = json.data(using: .utf8), let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return [] }
        var out: [FuzzyFix.Fix] = []
        for f in reply.fixes.prefix(8) {
            guard !f.from.isEmpty, !f.to.isEmpty, f.from != f.to, text.contains(f.from),
                  f.to.count <= 2 * f.from.count + 4, !f.to.contains("⟦"), !f.from.contains("⟦") else { continue }
            out.append(.init(from: f.from, to: f.to))
        }
        return out
    }

    /// 逐条精确替换（每条只替换首次出现，其余不动）。
    public static func apply(_ fixes: [FuzzyFix.Fix], to text: String) -> String {
        var out = text
        for f in fixes { if let r = out.range(of: f.from) { out.replaceSubrange(r, with: f.to) } }
        return out
    }

    /// 可疑片段：拉丁串既不是词典词也不在词表里。
    public static func suspects(in text: String, vocabulary: [String], isDictionaryWord: (String) -> Bool) -> [Range<String.Index>] {
        guard let re = try? NSRegularExpression(pattern: #"[A-Za-z][A-Za-z0-9._+#-]{2,}"#) else { return [] }
        let known = Set(vocabulary.map { FuzzyFix.norm($0) })
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard let r = Range(m.range, in: text) else { return nil }
            let w = String(text[r])
            return (isDictionaryWord(w) || known.contains(FuzzyFix.norm(w))) ? nil : r
        }
    }
}
