import Foundation

/// Inline Markdown -> `AttributedString` (doc ux-v4/34 section 2, round 7 doc 36 "markdown"). An in-repo parser (no Foundation
/// `AttributedString(markdown:)` any more): emphasis, strong, strikethrough (`~~`), code spans, inline and reference links, autolinks,
/// bare URLs, images (alt text + `imageURL`), footnote references, `<br>` and a few inline HTML tags (dropped), entities.
///
/// Why our own: CommonMark's flanking rules miss emphasis next to CJK punctuation (`**康冠科技（001308）**的` stays raw), and a
/// streaming answer needs an open construct held instead of flashed (`**bol` shows "bol", `[text](htt` shows "text").
/// Emphasis uses the CJK-friendly flanking rules (a CJK character next to a delimiter counts like punctuation/space), the rule of 3
/// and the delimiter-stack algorithm of the CommonMark spec.
///
/// Runs carry `inlinePresentationIntent` (`.emphasized`, `.stronglyEmphasized`, `.code`, `.strikethrough`), `link` and `imageURL`;
/// the app maps them to its own fonts. Only http(s) and mailto links written in the text are live; links that resolve through
/// `references` come from the document or the app and are kept as given.
public enum MarkdownInline {
    public static func attributed(_ raw: String, references: [String: URL] = [:], streaming: Bool = false) -> AttributedString {
        var p = InlineParser(raw, references: references, streaming: streaming)
        return build(p.parse())
    }

    /// The visible text (no syntax).
    public static func plain(_ raw: String, streaming: Bool = false) -> String {
        var p = InlineParser(raw, references: [:], streaming: streaming)
        return p.parse().map(\.text).joined()
    }

    public static func isAllowedLink(_ u: URL) -> Bool { ["http", "https", "mailto"].contains(u.scheme?.lowercased() ?? "") }

    static func build(_ pieces: [InlinePiece]) -> AttributedString {
        var out = AttributedString()
        for p in pieces where !p.text.isEmpty {
            var a = AttributedString(p.text)
            var intent: InlinePresentationIntent = []
            if p.style.contains(.strong) { intent.insert(.stronglyEmphasized) }
            if p.style.contains(.emphasis) { intent.insert(.emphasized) }
            if p.style.contains(.code) { intent.insert(.code) }
            if p.style.contains(.strike) { intent.insert(.strikethrough) }
            if !intent.isEmpty { a.inlinePresentationIntent = intent }
            if let l = p.link { a.link = l }
            if let i = p.image { a.imageURL = i }
            out += a
        }
        return out
    }
}

struct InlineStyle: OptionSet, Hashable, Sendable {
    let rawValue: UInt8
    static let strong = InlineStyle(rawValue: 1)
    static let emphasis = InlineStyle(rawValue: 2)
    static let code = InlineStyle(rawValue: 4)
    static let strike = InlineStyle(rawValue: 8)
}

/// Text with its style, or a delimiter run (`*`, `_`, `~~`) waiting to be matched.
struct InlinePiece {
    var text: String
    var style: InlineStyle = []
    var link: URL?
    var image: URL?
    // Delimiter runs only.
    var delim: Character?
    var count = 0
    var orig = 0
    var canOpen = false
    var canClose = false

    init(text: String, style: InlineStyle = [], link: URL? = nil, image: URL? = nil) {
        self.text = text; self.style = style; self.link = link; self.image = image
    }
}

struct InlineParser {
    private let s: [Character]
    private let refs: [String: URL]
    private let streaming: Bool
    /// Link text nests links and images; a hostile `[[[[…` stops here.
    private static let maxDepth = 6
    /// How far a `[` looks for its `]` (keeps a paragraph of unmatched brackets linear).
    private static let bracketReach = 2_000

    init(_ raw: String, references: [String: URL], streaming: Bool) {
        s = Array(raw); refs = references; self.streaming = streaming
    }

    mutating func parse() -> [InlinePiece] {
        var pieces = scan(0, s.count, depth: 0)
        Self.processEmphasis(&pieces)
        return Self.finish(pieces, streaming: streaming)
    }

    // MARK: character classes

    static func isWS(_ c: Character?) -> Bool { c.map { $0.isWhitespace } ?? true }
    static func isPunct(_ c: Character?) -> Bool { c.map { $0.isPunctuation || $0.isSymbol } ?? false }
    /// Han, kana, Hangul and CJK / full-width punctuation: the CJK-friendly flanking rule treats them like space next to a delimiter.
    static func isCJK(_ c: Character?) -> Bool {
        guard let v = c?.unicodeScalars.first?.value else { return false }
        switch v {
        case 0x1100...0x11FF, 0x2E80...0x2FDF, 0x3000...0x303F, 0x3040...0x30FF, 0x3100...0x312F, 0x3130...0x318F, 0x31A0...0x31FF,
             0x3400...0x4DBF, 0x4E00...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFFEF, 0x20000...0x2FFFF:
            return true
        default: return false
        }
    }

    // MARK: scanning

    private func run(_ i: Int, _ hi: Int, _ c: Character) -> Int {
        var k = i
        while k < hi, s[k] == c { k += 1 }
        return k - i
    }

    /// The start of a backtick run of exactly `n` after `from`, before `hi`.
    private func backtickClose(_ from: Int, _ hi: Int, _ n: Int) -> Int? {
        var k = from
        while k < hi {
            if s[k] == "`" {
                let m = run(k, hi, "`")
                if m == n { return k }
                k += m
            } else { k += 1 }
        }
        return nil
    }

    private func codeText(_ lo: Int, _ hi: Int) -> String {
        var t = String(s[lo..<hi]).replacingOccurrences(of: "\n", with: " ")
        if t.count >= 2, t.first == " ", t.last == " ", !t.allSatisfy({ $0 == " " }) { t.removeFirst(); t.removeLast() }
        return t
    }

    private mutating func scan(_ lo: Int, _ hi: Int, depth: Int) -> [InlinePiece] {
        var out: [InlinePiece] = []
        var buf = ""
        func flush() { if !buf.isEmpty { out.append(InlinePiece(text: buf)); buf = "" } }
        var i = lo
        while i < hi {
            let c = s[i]
            switch c {
            case "\\":
                if i + 1 < hi {
                    let n = s[i + 1]
                    if n == "\n" { buf.append("\n"); i += 2; continue }
                    if n.isASCII, n.isPunctuation || n.isSymbol { buf.append(n); i += 2; continue }
                } else if streaming { i += 1; continue }        // a trailing backslash: an escape on its way
                buf.append(c); i += 1
            case "`":
                let n = run(i, hi, "`")
                if let close = backtickClose(i + n, hi, n) {
                    flush()
                    out.append(InlinePiece(text: codeText(i + n, close), style: .code))
                    i = close + n
                } else if streaming {
                    // An open code span: its text without the backticks until the closing run arrives.
                    i += n
                } else {
                    buf += String(repeating: "`", count: n); i += n
                }
            case "*", "_", "~":
                let n = run(i, hi, c)
                // While streaming, a run at the very end may still grow or become a closer: held until the next character.
                if streaming, i + n == s.count { i += n; continue }
                if c == "~", n != 2 { buf += String(repeating: "~", count: n); i += n; continue }
                let prev: Character? = i > 0 ? s[i - 1] : nil
                let next: Character? = i + n < s.count ? s[i + n] : nil
                let left = !Self.isWS(next) && (!Self.isPunct(next) || Self.isWS(prev) || Self.isPunct(prev) || Self.isCJK(prev) || Self.isCJK(next))
                let right = !Self.isWS(prev) && (!Self.isPunct(prev) || Self.isWS(next) || Self.isPunct(next) || Self.isCJK(next) || Self.isCJK(prev))
                let canOpen: Bool, canClose: Bool
                if c == "_" {
                    canOpen = left && (!right || Self.isPunct(prev))
                    canClose = right && (!left || Self.isPunct(next))
                } else {
                    canOpen = left; canClose = right
                }
                if !canOpen, !canClose { buf += String(repeating: c, count: n); i += n; continue }
                flush()
                var d = InlinePiece(text: "")
                d.delim = c; d.count = n; d.orig = n; d.canOpen = canOpen; d.canClose = canClose
                out.append(d)
                i += n
            case "!":
                if i + 1 < hi, s[i + 1] == "[", let (pieces, end) = linkLike(i + 1, hi, image: true, depth: depth) {
                    flush(); out += pieces; i = end
                } else { buf.append(c); i += 1 }
            case "[":
                if let (pieces, end) = linkLike(i, hi, image: false, depth: depth) {
                    flush(); out += pieces; i = end
                } else if streaming, matchBracket(i, hi) == nil {
                    // `[1` or `[Annual rep` at the end while it streams: held whole when short, else only the bracket goes.
                    if hi - i <= 40 { i = hi } else { i += 1 }
                } else { buf.append(c); i += 1 }
            case "<":
                if let (pieces, end) = angle(i, hi) {
                    flush(); out += pieces; i = end
                } else if streaming, i + 1 >= hi || s[i + 1].isLetter || s[i + 1] == "/", !s[i..<hi].contains(">"), hi - i <= 200 {
                    i = hi       // `<https://…` or `<br` still arriving
                } else { buf.append(c); i += 1 }
            case "&":
                if let (t, end) = entity(i, hi) { buf += t; i = end } else { buf.append(c); i += 1 }
            case "h", "H":
                let prev: Character? = i > lo ? s[i - 1] : nil
                if prev.map({ Self.isCJK($0) || !($0.isLetter || $0.isNumber || $0 == "/" || $0 == "=" || $0 == "\"" || $0 == "'") }) ?? true,
                   let (url, text, end) = bareURL(i, hi) {
                    flush(); out.append(InlinePiece(text: text, link: url)); i = end
                } else { buf.append(c); i += 1 }
            default:
                buf.append(c); i += 1
            }
        }
        flush()
        return out
    }

    // MARK: links and images

    private func matchBracket(_ open: Int, _ hi: Int) -> Int? {
        var d = 0
        var k = open
        let limit = min(hi, open + Self.bracketReach)
        while k < limit {
            let c = s[k]
            if c == "\\" { k += 2; continue }
            if c == "`" {
                let n = run(k, limit, "`")
                if let cl = backtickClose(k + n, limit, n) { k = cl + n } else { k += n }
                continue
            }
            if c == "[" { d += 1 } else if c == "]" { d -= 1; if d == 0 { return k } }
            k += 1
        }
        return nil
    }

    /// `(dest "title")` starting at `open` (the `(`). nil when it is not one; `unterminated` = the text ended inside it.
    private func inlineDest(_ open: Int, _ hi: Int) -> (dest: String, end: Int)?? {
        var k = open + 1
        while k < hi, s[k] == " " || s[k] == "\n" { k += 1 }
        var dest = ""
        if k < hi, s[k] == "<" {
            k += 1
            while k < hi, s[k] != ">", s[k] != "\n" { dest.append(s[k]); k += 1 }
            guard k < hi else { return .some(nil) }
            if s[k] != ">" { return nil }
            k += 1
        } else {
            var depth = 0
            while k < hi {
                let c = s[k]
                if c.isWhitespace { break }
                if c == "\\", k + 1 < hi, s[k + 1].isASCII, s[k + 1].isPunctuation || s[k + 1].isSymbol { dest.append(s[k + 1]); k += 2; continue }
                if c == "(" { depth += 1 }
                if c == ")" { if depth == 0 { break }; depth -= 1 }
                dest.append(c); k += 1
            }
        }
        while k < hi, s[k] == " " || s[k] == "\n" { k += 1 }
        if k < hi, let q = s[k] == "\"" ? "\"" : s[k] == "'" ? "'" : s[k] == "(" ? ")" : nil as Character? {
            k += 1
            while k < hi, s[k] != q { if s[k] == "\\" { k += 1 }; k += 1 }
            guard k < hi else { return .some(nil) }
            k += 1
            while k < hi, s[k] == " " || s[k] == "\n" { k += 1 }
        }
        guard k < hi else { return .some(nil) }
        guard s[k] == ")" else { return nil }
        return (dest, k + 1)
    }

    private static func url(_ raw: String) -> URL? {
        let t = raw.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        return URL(string: t) ?? t.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.union(.init(charactersIn: "#%"))).flatMap(URL.init(string:))
    }

    /// The link text, parsed on its own: emphasis inside a link does not pair with delimiters outside it.
    private mutating func inner(_ lo: Int, _ hi: Int, depth: Int) -> [InlinePiece] {
        var p = scan(lo, hi, depth: depth + 1)
        Self.processEmphasis(&p)
        return Self.finish(p, streaming: streaming)
    }

    private mutating func linkLike(_ open: Int, _ hi: Int, image: Bool, depth: Int) -> ([InlinePiece], Int)? {
        guard depth < Self.maxDepth else { return nil }
        guard let close = matchBracket(open, hi) else {
            if streaming, image, hi - open <= 400 { return ([], hi) }     // an image arrives whole
            return nil
        }
        let lo = open + 1
        // Footnote reference `[^1]`: a small numbered marker, linked when the footnote carries a URL.
        if !image, close > lo + 1, s[lo] == "^" {
            let label = String(s[(lo + 1)..<close])
            guard !label.contains(where: \.isWhitespace) else { return nil }
            let u = refs["^" + label.lowercased()] ?? refs[label.lowercased()]
            return ([InlinePiece(text: "[" + label + "]", link: u)], close + 1)
        }
        let j = close + 1
        if j < hi, s[j] == "(" {
            switch inlineDest(j, hi) {
            case .some(.some(let d)):
                let u = Self.url(d.dest)
                if image { return ([InlinePiece(text: Self.plainText(inner(lo, close, depth: depth)), image: u)], d.end) }
                let live = u.flatMap { MarkdownInline.isAllowedLink($0) ? $0 : nil }
                return (inner(lo, close, depth: depth).map { var p = $0; p.link = p.link ?? live; return p }, d.end)
            case .some(.none):
                // `[text](htt…` still streaming: the text without its target (an image waits whole).
                if streaming { return (image ? [] : inner(lo, close, depth: depth), hi) }
            case .none:
                break
            }
        }
        let text = String(s[lo..<close])
        if j < hi, s[j] == "[", let lclose = matchBracket(j, hi) {
            let label = String(s[(j + 1)..<lclose])
            if !(Int(text) != nil && Int(label) != nil) {      // `[2][3]`: two citations, not a full reference
                if let u = refs[(label.isEmpty ? text : label).lowercased()] {
                    if image { return ([InlinePiece(text: Self.plainText(inner(lo, close, depth: depth)), image: u)], lclose + 1) }
                    return (inner(lo, close, depth: depth).map { var p = $0; p.link = p.link ?? u; return p }, lclose + 1)
                }
            }
        }
        if let u = refs[text.lowercased()] {
            if image { return ([InlinePiece(text: Self.plainText(inner(lo, close, depth: depth)), image: u)], close + 1) }
            // A numeric citation keeps its brackets: "[3]" stays visible as the link text.
            if Int(text) != nil { return ([InlinePiece(text: "[" + text + "]", link: u)], close + 1) }
            return (inner(lo, close, depth: depth).map { var p = $0; p.link = p.link ?? u; return p }, close + 1)
        }
        // `[text]` as the last thing that has arrived may still get its `(url)`: its text without brackets (a `[1]` waits whole).
        if streaming, close + 1 >= s.count { return (Int(text) != nil || image ? [] : inner(lo, close, depth: depth), close + 1) }
        return nil
    }

    private static func plainText(_ p: [InlinePiece]) -> String { p.map(\.text).joined() }

    // MARK: angle brackets: autolinks, <br>, inline tags

    private static let droppedTags: Set<String> = ["b", "i", "em", "strong", "u", "s", "del", "ins", "sup", "sub", "span", "a", "font", "small",
                                                   "big", "mark", "kbd", "abbr", "cite", "q", "code", "video", "source", "audio", "picture", "wbr"]

    private func angle(_ i: Int, _ hi: Int) -> ([InlinePiece], Int)? {
        var k = i + 1
        let limit = min(hi, i + 2_000)
        while k < limit, s[k] != ">", s[k] != "<" { k += 1 }
        guard k < limit, s[k] == ">" else { return nil }
        let body = String(s[(i + 1)..<k])
        let end = k + 1
        // Autolink: <scheme:…> or <a@b.c>.
        if let colon = body.firstIndex(of: ":"), !body.contains(where: \.isWhitespace), body[..<colon].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+.-".contains($0)) }),
           body[..<colon].first?.isLetter == true, body.distance(from: body.startIndex, to: colon) >= 2 {
            let u = Self.url(body)
            return ([InlinePiece(text: body, link: u.flatMap { MarkdownInline.isAllowedLink($0) ? $0 : nil })], end)
        }
        if !body.contains(" "), body.contains("@"), body.contains("."), !body.hasPrefix("/") {
            return ([InlinePiece(text: body, link: URL(string: "mailto:" + body))], end)
        }
        // Tags.
        let name = body.drop { $0 == "/" }.prefix { $0.isLetter || $0.isNumber }.lowercased()
        guard !name.isEmpty, body.first.map({ $0.isLetter || $0 == "/" }) == true else { return nil }
        if name == "br" { return ([InlinePiece(text: "\n")], end) }
        if name == "img" {
            let a = HTMLAttributes.parse(body)
            return ([InlinePiece(text: a["alt"] ?? "", image: a["src"].flatMap(Self.url))], end)
        }
        if Self.droppedTags.contains(name) { return ([], end) }
        return nil
    }

    private static let entities: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
                                                     "mdash": "—", "ndash": "–", "hellip": "…", "middot": "·", "copy": "©", "reg": "®", "times": "×"]

    private func entity(_ i: Int, _ hi: Int) -> (String, Int)? {
        var k = i + 1
        var name = ""
        while k < hi, k - i <= 10, s[k] != ";" { name.append(s[k]); k += 1 }
        guard k < hi, s[k] == ";", !name.isEmpty else { return nil }
        if let t = Self.entities[name] { return (t, k + 1) }
        if name.hasPrefix("#") {
            let n = name.dropFirst()
            let v = n.first == "x" || n.first == "X" ? UInt32(n.dropFirst(), radix: 16) : UInt32(n)
            if let v, v > 0, let sc = Unicode.Scalar(v) { return (String(Character(sc)), k + 1) }
        }
        return nil
    }

    // MARK: bare URLs

    private func bareURL(_ i: Int, _ hi: Int) -> (URL, String, Int)? {
        func has(_ p: String) -> Bool {
            let cs = Array(p)
            guard i + cs.count <= hi else { return false }
            for (n, c) in cs.enumerated() where s[i + n].lowercased() != String(c) { return false }
            return true
        }
        let prefix = has("https://") ? 8 : has("http://") ? 7 : 0
        guard prefix > 0 else { return nil }
        var k = i + prefix
        while k < hi, Self.isURLChar(s[k]) { k += 1 }
        var opens = 0, closes = 0
        for c in s[i..<k] { if c == "(" { opens += 1 } else if c == ")" { closes += 1 } }
        while k > i + prefix {
            let last = s[k - 1]
            if ".,;:!?'\"_~".contains(last) { k -= 1; continue }
            if last == ")", closes > opens { closes -= 1; k -= 1; continue }
            break
        }
        guard k > i + prefix else { return nil }
        let text = String(s[i..<k])
        guard let u = URL(string: text), u.host() != nil else { return nil }
        return (u, text, k)
    }

    private static func isURLChar(_ c: Character) -> Bool {
        guard c.isASCII, !c.isWhitespace else { return false }
        return !"<>\"`[]{}|\\^*".contains(c)
    }

    // MARK: emphasis (CommonMark "process emphasis", with openers_bottom)

    static func processEmphasis(_ p: inout [InlinePiece]) {
        var bottom: [String: Int] = [:]
        var c = 0
        while c < p.count {
            guard let ch = p[c].delim, p[c].canClose, p[c].count > 0 else { c += 1; continue }
            let key = "\(ch)\(p[c].orig % 3)\(p[c].canOpen)"
            let floor = bottom[key] ?? -1
            var o = c - 1
            var found = -1
            while o > floor {
                if p[o].delim == ch, p[o].canOpen, p[o].count > 0 {
                    let odd = ch != "~" && (p[o].canClose || p[c].canOpen) && (p[o].orig + p[c].orig) % 3 == 0
                        && !(p[o].orig % 3 == 0 && p[c].orig % 3 == 0)
                    if !odd { found = o; break }
                }
                o -= 1
            }
            guard found >= 0 else {
                bottom[key] = c - 1
                c += 1
                continue
            }
            let use = ch == "~" ? 2 : (p[found].count >= 2 && p[c].count >= 2 ? 2 : 1)
            let st: InlineStyle = ch == "~" ? .strike : (use == 2 ? .strong : .emphasis)
            for k in (found + 1)..<c {
                p[k].style.insert(st)
                if p[k].delim != nil { p[k].canOpen = false; p[k].canClose = false }   // inner unmatched runs stay literal
            }
            p[found].count -= use
            p[c].count -= use
            if p[c].count == 0 { c += 1 }
        }
    }

    /// Delimiters left over become literal text; while streaming an unmatched opener is held back (not shown) until it closes.
    static func finish(_ p: [InlinePiece], streaming: Bool) -> [InlinePiece] {
        var out: [InlinePiece] = []
        out.reserveCapacity(p.count)
        for var x in p {
            if let ch = x.delim {
                guard x.count > 0 else { continue }
                if streaming, x.canOpen { continue }
                x.text = String(repeating: ch, count: x.count)
                x.delim = nil
            }
            if let last = out.last, last.style == x.style, last.link == x.link, last.image == nil, x.image == nil {
                out[out.count - 1].text += x.text
            } else {
                out.append(x)
            }
        }
        return out
    }
}

/// `name="value"` pairs of one HTML tag (no entities beyond the basics; values only, for src / alt / poster / title).
enum HTMLAttributes {
    private static let re = try! NSRegularExpression(pattern: #"([A-Za-z][A-Za-z0-9_-]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>/]+))"#)
    static func parse(_ tag: String) -> [String: String] {
        var out: [String: String] = [:]
        let ns = tag as NSString
        for m in re.matches(in: tag, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: m.range(at: 1)).lowercased()
            let v = [2, 3, 4].lazy.map { m.range(at: $0) }.first { $0.location != NSNotFound }.map { ns.substring(with: $0) } ?? ""
            if out[name] == nil {
                out[name] = v.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&quot;", with: "\"")
            }
        }
        return out
    }
}

