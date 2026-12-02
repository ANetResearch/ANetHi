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

public struct AnswerMarkup: Equatable, Sendable {
    public var tokens: [AnswerToken]
    /// `sources[display - 1]` = `citationIDs` 下标。
    public var sources: [Int]
    /// 去掉标记后的纯文字（朗读 / 复制 / 字数）。
    public var plain: String

    public static func parse(_ text: String, citationCount: Int) -> AnswerMarkup {
        var tokens: [AnswerToken] = []
        var sources: [Int] = []
        var plain = ""
        var pendingSpace = false
        var word = ""
        var wordSpace = false
        var sawMarker = false

        func displayNumber(_ source: Int) -> Int {
            if let i = sources.firstIndex(of: source) { return i + 1 }
            sources.append(source); return sources.count
        }
        func flushWord() {
            guard !word.isEmpty else { return }
            tokens.append(.word(word, space: wordSpace)); plain += (wordSpace ? " " : "") + word
            word = ""
        }

        let chars = Array(text)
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
                tokens.append(.char(String(c), space: pendingSpace)); plain += (pendingSpace ? " " : "") + String(c)
                pendingSpace = false
            } else if isClosingPunct(c), word.isEmpty, !pendingSpace, tokens.last.map({ t in switch t { case .char, .glue, .marker: true; default: false } }) == true {
                tokens.append(.glue(String(c))); plain += String(c)
            } else {
                if word.isEmpty { wordSpace = pendingSpace }
                word.append(c); pendingSpace = false
            }
            i += 1
        }
        flushWord()
        while tokens.last == .paragraph { tokens.removeLast() }

        if !sawMarker, citationCount > 0, !tokens.isEmpty {
            for n in 0..<citationCount { tokens.append(.marker(display: displayNumber(n), source: n)) }
        }
        return AnswerMarkup(tokens: tokens, sources: sources, plain: plain.trimmingCharacters(in: .whitespacesAndNewlines))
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
