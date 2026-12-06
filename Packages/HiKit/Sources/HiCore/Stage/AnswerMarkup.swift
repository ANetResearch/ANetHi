import Foundation

/// Ask 答案里的引用标记与断词（规格 6.2）。纯函数、可测；`HiFlowText` 吃它的 token。
/// - `[n]`（n 从 1 起，指向 `citationIDs[n-1]`；也认 `[1,2]` / `[1][2]`）-> 标记；超出范围的方括号当普通文字。
/// - 编号按**首次出现顺序**；同一来源重复出现复用同一编号。
/// - 模型没放任何标记但有来源时：所有来源的标记放在最后一段的末尾（「没有逐句映射」，规格 6.1）。
public enum AnswerToken: Equatable, Sendable {
    /// 拉丁词；`space` = 前面原本有空白。
    case word(String, space: Bool)
    /// 一个 CJK 字（任意处可断行）。
    case char(String, space: Bool)
    /// 紧贴前一个单元、不可断（CJK 后的收尾标点）。
    case glue(String)
    /// `display` = 显示编号（1 起）；`source` = `citationIDs` 里的下标。
    case marker(display: Int, source: Int)
    case paragraph
}

/// Inline Markdown on a token (round 7, doc 36 "markdown"): the Stage sets strong, emphasis, code, strikethrough and links on the words.
public struct AnswerSpan: Equatable, Hashable, Sendable {
    public var strong = false
    public var emphasis = false
    public var code = false
    public var strike = false
    public var link: URL?
    public init(strong: Bool = false, emphasis: Bool = false, code: Bool = false, strike: Bool = false, link: URL? = nil) {
        self.strong = strong; self.emphasis = emphasis; self.code = code; self.strike = strike; self.link = link
    }
    public var isPlain: Bool { !strong && !emphasis && !code && !strike && link == nil }
}

public struct AnswerMarkup: Equatable, Sendable {
    public var tokens: [AnswerToken]
    /// `sources[display - 1]` = `citationIDs` 下标。
    public var sources: [Int]
    /// 去掉标记后的纯文字（朗读 / 复制 / 字数）。
    public var plain: String
    /// Token index -> its inline style (only styled tokens; plain answers have none).
    public var spans: [Int: AnswerSpan] = [:]

    public init(tokens: [AnswerToken], sources: [Int], plain: String, spans: [Int: AnswerSpan] = [:]) {
        self.tokens = tokens; self.sources = sources; self.plain = plain; self.spans = spans
    }

    public static func parse(_ text: String, citationCount: Int) -> AnswerMarkup {
        tokenize([(text, nil)], citationCount: citationCount)
    }

    /// The answer's Markdown, when it is only paragraphs (the Stage's flowing text): markers gone, styles on the tokens. nil when the
    /// answer has structure (headings, lists, tables, code, quotes, media): the Stage shows it with the document renderer instead.
    public static func parse(markdown text: String, citationCount: Int, streaming: Bool = false) -> AnswerMarkup? {
        guard MarkdownPlain.hasMarkup(text) else { return parse(text, citationCount: citationCount) }
        let doc = MarkdownCache.shared.document(text, streaming: streaming)
        var segments: [(String, AnswerSpan?)] = []
        for (i, b) in doc.blocks.enumerated() {
            guard case .paragraph(let p) = b else { return nil }
            if i > 0 { segments.append(("\n\n", nil)) }
            let a = MarkdownInline.attributed(p, streaming: streaming)
            for run in a.runs {
                let intent = run.inlinePresentationIntent ?? []
                let span = AnswerSpan(strong: intent.contains(.stronglyEmphasized), emphasis: intent.contains(.emphasized), code: intent.contains(.code),
                                      strike: intent.contains(.strikethrough), link: run.link)
                segments.append((String(a[run.range].characters), span.isPlain ? nil : span))
            }
        }
        return tokenize(segments, citationCount: citationCount)
    }

    /// Whether an answer needs the document renderer on the Stage (it has more than paragraphs).
    public static func isStructured(markdown text: String, streaming: Bool = false) -> Bool {
        guard MarkdownPlain.hasMarkup(text) else { return false }
        return MarkdownCache.shared.document(text, streaming: streaming).blocks.contains { if case .paragraph = $0 { false } else { true } }
    }

    static func tokenize(_ segments: [(String, AnswerSpan?)], citationCount: Int) -> AnswerMarkup {
        var tokens: [AnswerToken] = []
        var spans: [Int: AnswerSpan] = [:]
        var span: AnswerSpan?
        var sources: [Int] = []
        var plain = ""
        var pendingSpace = false
        var word = ""
        var wordSpace = false
        var sawMarker = false
        var wordStartsSegment = false

        func displayNumber(_ source: Int) -> Int {
            if let i = sources.firstIndex(of: source) { return i + 1 }
            sources.append(source); return sources.count
        }
        func flushWord() {
            guard !word.isEmpty else { return }
            // A word that continues across a style change ("**bold**ness") sticks to the part before it.
            let continues = !wordSpace && tokens.last.map { t in if case .word = t { true } else if case .glue = t { true } else { false } } == true
                && wordStartsSegment
            if let span { spans[tokens.count] = span }
            tokens.append(continues ? .glue(word) : .word(word, space: wordSpace)); plain += (wordSpace ? " " : "") + word
            word = ""
        }
        func append(_ t: AnswerToken) {
            if let span { spans[tokens.count] = span }
            tokens.append(t)
        }

        for (segment, segSpan) in segments {
        if !word.isEmpty, segSpan != span { flushWord() }
        span = segSpan
        let chars = Array(segment)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "\n" {
                flushWord()
                // 连续换行 = 段落；单个换行当空白
                var j = i; var n = 0
                while j < chars.count, chars[j] == "\n" || chars[j] == "\r" { if chars[j] == "\n" { n += 1 }; j += 1 }
                if n >= 2, !tokens.isEmpty, tokens.last != .paragraph { tokens.append(.paragraph); plain += "\n\n" }
                else if n < 2 { pendingSpace = true }
                i = j; continue
            }
            if c == " " || c == "\t" || c == "\u{3000}" { flushWord(); pendingSpace = true; i += 1; continue }
            if c == "[", let (nums, end) = parseMarker(chars, from: i, limit: citationCount) {
                flushWord()
                for n in nums { tokens.append(.marker(display: displayNumber(n - 1), source: n - 1)); sawMarker = true }
                pendingSpace = false
                i = end; continue
            }
            if isCJK(c) {
                flushWord()
                append(.char(String(c), space: pendingSpace)); plain += (pendingSpace ? " " : "") + String(c)
                pendingSpace = false
            } else if isClosingPunct(c), word.isEmpty, !pendingSpace, tokens.last.map({ t in switch t { case .char, .glue, .marker: true; default: false } }) == true {
                append(.glue(String(c))); plain += String(c)
            } else {
                if word.isEmpty { wordSpace = pendingSpace; wordStartsSegment = i == 0 }
                word.append(c); pendingSpace = false
            }
            i += 1
        }
        }
        flushWord()
        while tokens.last == .paragraph { tokens.removeLast(); spans[tokens.count] = nil }

        if !sawMarker, citationCount > 0, !tokens.isEmpty {
            for n in 0..<citationCount { tokens.append(.marker(display: displayNumber(n), source: n)) }
        }
        return AnswerMarkup(tokens: tokens, sources: sources, plain: plain.trimmingCharacters(in: .whitespacesAndNewlines), spans: spans)
    }

    /// `[1]` / `[1,2]` / `[1, 2]`；返回编号（1 起，均在 1...limit）与结束下标。
    static func parseMarker(_ chars: [Character], from start: Int, limit: Int) -> (nums: [Int], end: Int)? {
        var j = start + 1
        var nums: [Int] = []
        var cur = ""
        while j < chars.count {
            let c = chars[j]
            if c.isASCII, c.isNumber { cur.append(c) }
            else if c == "," || c == "，" || c == " " {
                if !cur.isEmpty { guard let n = Int(cur) else { return nil }; nums.append(n); cur = "" }
            } else if c == "]" {
                if !cur.isEmpty { guard let n = Int(cur) else { return nil }; nums.append(n) }
                guard !nums.isEmpty, nums.allSatisfy({ $0 >= 1 && $0 <= limit }) else { return nil }
                return (nums, j + 1)
            } else { return nil }
            j += 1
            if j - start > 12 { return nil }
        }
        return nil
    }

    static func isCJK(_ c: Character) -> Bool {
        guard let u = c.unicodeScalars.first, !isClosingPunct(c) else { return false }
        switch u.value {
        case 0x2E80...0x9FFF, 0x3000...0x30FF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0xFF00...0xFF60, 0x20000...0x2FFFF: return true
        default: return false
        }
    }

    static func isClosingPunct(_ c: Character) -> Bool { "，。！？；：、）」』》】”’,.!?;:)".contains(c) || c == "…" }
    static func isOpeningCJKPunct(_ c: Character) -> Bool { "（「『《【“‘(".contains(c) }
}
