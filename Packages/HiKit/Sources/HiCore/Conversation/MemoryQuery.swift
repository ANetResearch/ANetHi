import Foundation

/// Memory 页输入框的解析（§6.4）：把一行字拆成「关键词 + 日期范围 + 类型词 + 是否问句」。
/// 输入侧的中英文触发词恒为双语，与界面语言无关（§10.3-6）。
public struct MemoryQuery: Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable { case voice, shot, link }

    /// 去掉日期短语和类型词后剩下的搜索词。
    public var terms: String
    public var range: ClosedRange<Date>?
    public var kinds: [Kind]
    public var isQuestion: Bool
    /// 原文（去首尾空白）。
    public var raw: String

    public init(terms: String, range: ClosedRange<Date>?, kinds: [Kind], isQuestion: Bool, raw: String) {
        self.terms = terms; self.range = range; self.kinds = kinds; self.isQuestion = isQuestion; self.raw = raw
    }

    public var isEmpty: Bool { raw.isEmpty }
    /// 有内容可查：有关键词、日期范围或类型词。
    public var isSearch: Bool { !terms.isEmpty || range != nil || !kinds.isEmpty }

    /// 只去掉类型词（voice / screenshot / link / 语音…），保留日期短语和关键词（`Clear` 用）。
    public var rawWithoutKinds: String {
        var rest = raw
        for words in [["voice", "voices", "语音"], ["screenshots", "screenshot", "shots", "截图"], ["links", "link", "链接"]] {
            for w in words {
                let isCJK = w.unicodeScalars.contains { $0.value > 0x2E80 }
                let esc = NSRegularExpression.escapedPattern(for: w)
                let pat = isCJK ? esc : #"\b"# + esc + #"\b"#
                if let re = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]),
                   let m = re.firstMatch(in: rest, range: NSRange(location: 0, length: (rest as NSString).length)) {
                    rest = (rest as NSString).replacingCharacters(in: m.range, with: " ")
                }
            }
        }
        return rest.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    public static func parse(_ text: String, now: Date, calendar cal: Calendar) -> MemoryQuery {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var rest = raw
        let isQ = raw.hasSuffix("?") || raw.hasSuffix("？")
        var range: ClosedRange<Date>?

        func endOf(_ d: Date, _ c: Calendar.Component) -> Date {
            (cal.date(byAdding: c, value: 1, to: d) ?? d).addingTimeInterval(-1)
        }
        func dayRange(_ y: Int?, _ m: Int, _ d: Int) -> ClosedRange<Date>? {
            var comps = DateComponents(); comps.month = m; comps.day = d
            comps.year = y ?? cal.component(.year, from: now)
            guard var date = cal.date(from: comps), cal.component(.month, from: date) == m else { return nil }
            if y == nil, date > now, let prev = cal.date(byAdding: .year, value: -1, to: date) { date = prev }   // 没写年份的未来日期 = 去年的
            let s = cal.startOfDay(for: date)
            return s...endOf(s, .day)
        }
        func monthRange(_ y: Int?, _ m: Int) -> ClosedRange<Date>? {
            guard (1...12).contains(m) else { return nil }
            var comps = DateComponents(); comps.month = m; comps.day = 1
            comps.year = y ?? cal.component(.year, from: now)
            guard var date = cal.date(from: comps) else { return nil }
            if y == nil, date > now, let prev = cal.date(byAdding: .year, value: -1, to: date) { date = prev }
            return date...endOf(date, .month)
        }

        let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        func monthIndex(_ s: String) -> Int? { months.firstIndex(of: String(s.lowercased().prefix(3))).map { $0 + 1 } }
        let mpat = "(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)"

        /// 用第一个命中的正则；命中则把匹配片段从 `rest` 里删掉。
        func take(_ pattern: String, _ body: (NSTextCheckingResult, String) -> ClosedRange<Date>?) {
            guard range == nil, let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return }
            let ns = rest as NSString
            guard let m = re.firstMatch(in: rest, range: NSRange(location: 0, length: ns.length)), let r = body(m, rest) else { return }
            range = r
            rest = ns.replacingCharacters(in: m.range, with: " ")
        }
        func g(_ m: NSTextCheckingResult, _ i: Int, _ s: String) -> String? {
            let r = m.range(at: i); return r.location == NSNotFound ? nil : (s as NSString).substring(with: r)
        }

        // 1. 明确日期（先于相对词）
        take(#"(\d{4})-(\d{1,2})-(\d{1,2})"#) { m, s in dayRange(Int(g(m, 1, s)!), Int(g(m, 2, s)!)!, Int(g(m, 3, s)!)!) }
        take(#"(?:(\d{4})\s*年\s*)?(\d{1,2})\s*月\s*(\d{1,2})\s*[日号號]?"#) { m, s in dayRange(g(m, 1, s).flatMap(Int.init), Int(g(m, 2, s)!)!, Int(g(m, 3, s)!)!) }
        take(#"(?:\bon\s+)?\b(\d{1,2})(?:st|nd|rd|th)?\s+"# + mpat + #"\b(?:,?\s+(\d{4}))?"#) { m, s in
            guard let mi = monthIndex(g(m, 2, s)!) else { return nil }
            return dayRange(g(m, 3, s).flatMap(Int.init), mi, Int(g(m, 1, s)!)!)
        }
        take(#"(?:\bon\s+)?\b"# + mpat + #"\s+(\d{1,2})(?:st|nd|rd|th)?\b(?:,?\s+(\d{4}))?"#) { m, s in
            guard let mi = monthIndex(g(m, 1, s)!) else { return nil }
            return dayRange(g(m, 3, s).flatMap(Int.init), mi, Int(g(m, 2, s)!)!)
        }
        // 2. 月（"11月"、"in November"）
        take(#"(?:(\d{4})\s*年\s*)?(\d{1,2})\s*月(?!\s*\d)"#) { m, s in monthRange(g(m, 1, s).flatMap(Int.init), Int(g(m, 2, s)!)!) }
        take(#"\bin\s+"# + mpat + #"\b(?:\s+(\d{4}))?"#) { m, s in      // 必须带 "in"：避免把 "may" 当月份
            guard let mi = monthIndex(g(m, 1, s)!) else { return nil }
            return monthRange(g(m, 2, s).flatMap(Int.init), mi)
        }
        // 3. 相对词（口径与 `NoteFormat.parseRange` 一致，另加 this month / 年）
        let today = cal.startOfDay(for: now)
        func rel(_ words: [String], _ r: () -> ClosedRange<Date>) {
            guard range == nil else { return }
            for w in words {
                if let f = rest.range(of: w, options: [.caseInsensitive]) { range = r(); rest.replaceSubrange(f, with: " "); return }
            }
        }
        rel(["last week", "上周", "上星期"]) {
            let iv = cal.dateInterval(of: .weekOfYear, for: now)!
            return cal.date(byAdding: .day, value: -7, to: iv.start)!...iv.start.addingTimeInterval(-1)
        }
        rel(["this week", "本周", "这周", "这一周"]) { let iv = cal.dateInterval(of: .weekOfYear, for: now)!; return iv.start...iv.end.addingTimeInterval(-1) }
        rel(["last month", "上个月", "上月"]) { let iv = cal.dateInterval(of: .month, for: cal.date(byAdding: .month, value: -1, to: now)!)!; return iv.start...iv.end.addingTimeInterval(-1) }
        rel(["this month", "本月", "这个月"]) { let iv = cal.dateInterval(of: .month, for: now)!; return iv.start...iv.end.addingTimeInterval(-1) }
        rel(["last year", "去年"]) { let iv = cal.dateInterval(of: .year, for: cal.date(byAdding: .year, value: -1, to: now)!)!; return iv.start...iv.end.addingTimeInterval(-1) }
        rel(["this year", "今年"]) { let iv = cal.dateInterval(of: .year, for: now)!; return iv.start...iv.end.addingTimeInterval(-1) }
        rel(["yesterday", "昨天"]) { let y = cal.date(byAdding: .day, value: -1, to: today)!; return y...endOf(y, .day) }
        rel(["today", "今天"]) { today...endOf(today, .day) }

        // 4. 类型词（整词）
        var kinds: [Kind] = []
        let kindWords: [(Kind, [String])] = [(.voice, ["voice", "voices", "语音"]), (.shot, ["screenshots", "screenshot", "shots", "截图"]), (.link, ["links", "link", "链接"])]
        for (k, words) in kindWords {
            for w in words {
                let isCJK = w.unicodeScalars.contains { $0.value > 0x2E80 }
                let esc = NSRegularExpression.escapedPattern(for: w)
                let pat = isCJK ? esc : #"\b"# + esc + #"\b"#
                if let re = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]),
                   let m = re.firstMatch(in: rest, range: NSRange(location: 0, length: (rest as NSString).length)) {
                    if !kinds.contains(k) { kinds.append(k) }
                    rest = (rest as NSString).replacingCharacters(in: m.range, with: " ")
                }
            }
        }

        // 5. 清理：连接词、问号、空白
        var terms = rest.replacingOccurrences(of: "?", with: " ").replacingOccurrences(of: "？", with: " ")
        let stop: Set<String> = ["on", "in", "from", "during", "of", "at", "the"]
        terms = terms.split(whereSeparator: \.isWhitespace).map(String.init).filter { !stop.contains($0.lowercased()) }.joined(separator: " ")
        terms = terms.trimmingCharacters(in: CharacterSet(charactersIn: " 的,，.。"))   // 中文去掉日期后常留下「的」
        return MemoryQuery(terms: terms, range: range, kinds: kinds, isQuestion: isQ, raw: raw)
    }
}
