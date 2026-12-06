import Foundation

// In-repo Markdown block parser (doc ux-v4/34 section 2; round 7 doc 36 "markdown"). CommonMark block structure plus the GFM pieces a
// report needs: tables, task lists, fenced code, block quotes, nested lists, link reference definitions, numbered sources and footnotes.
// Mixed media: images and videos (Markdown images, `<img>`, `<video>`, a video URL on its own line) become `.media` blocks, a bare URL on
// its own line a `.linkCard`. Inline syntax is parsed by `MarkdownInline` (our own, CJK-friendly). Streaming text is settled first
// (`MarkdownStreaming`) so an open construct is held, not flashed. No third-party code.

public enum MDAlign: String, Sendable, Equatable { case none, left, center, right }

public struct MDTable: Sendable, Equatable {
    public var align: [MDAlign]
    public var header: [String]
    public var rows: [[String]]
    public init(align: [MDAlign], header: [String], rows: [[String]]) { self.align = align; self.header = header; self.rows = rows }
}

public struct MDListItem: Sendable, Equatable {
    /// nil = not a task item; false = `[ ]`; true = `[x]`.
    public var task: Bool?
    public var blocks: [MDBlock]
    public init(task: Bool? = nil, blocks: [MDBlock]) { self.task = task; self.blocks = blocks }
}

/// One numbered source: `[3] Title, https://...` or a reference definition `[3]: https://...`.
public struct MDSource: Sendable, Equatable {
    public var number: Int
    /// Inline Markdown (the line after the number).
    public var text: String
    public var url: URL?
    public init(number: Int, text: String, url: URL?) { self.number = number; self.text = text; self.url = url }
}

/// An image or a video in the text. `url` is what was written: https, a path in the vault's files area, or nothing usable; the app
/// decides what may load (doc 36: remote only over https, only for agent output).
public struct MDMedia: Sendable, Equatable, Hashable {
    public enum Kind: String, Sendable, Hashable { case image, video }
    public var kind: Kind
    public var url: URL?
    public var alt: String
    public var title: String?
    /// A video's poster image (`<video poster>`).
    public var poster: URL?
    public init(kind: Kind, url: URL?, alt: String = "", title: String? = nil, poster: URL? = nil) {
        self.kind = kind; self.url = url; self.alt = alt; self.title = title; self.poster = poster
    }

    static let videoExtensions: Set<String> = ["mp4", "m4v", "mov", "m3u8"]
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif"]
    static func isVideo(_ u: URL?) -> Bool { u.map { videoExtensions.contains($0.pathExtension.lowercased()) } ?? false }
    static func isImage(_ u: URL?) -> Bool { u.map { imageExtensions.contains($0.pathExtension.lowercased()) } ?? false }
}

/// A bare URL on its own line: a small card (title when the text gave one, else the domain). Nothing is fetched for it.
public struct MDLinkCard: Sendable, Equatable, Hashable {
    public var url: URL
    public var title: String?
    public init(url: URL, title: String? = nil) { self.url = url; self.title = title }
}

public indirect enum MDBlock: Sendable, Equatable {
    case heading(level: Int, text: String)
    /// Inline Markdown; hard line breaks are `\n`.
    case paragraph(String)
    case code(language: String?, text: String)
    case quote([MDBlock])
    case list(ordered: Bool, start: Int, items: [MDListItem])
    case table(MDTable)
    case rule
    case sources([MDSource])
    case media(MDMedia)
    case linkCard(MDLinkCard)
}

/// A parsed document: its blocks and the link targets that inline references (`[n]`, `[text][label]`) resolve to.
public struct MarkdownDocument: Sendable, Equatable {
    public var blocks: [MDBlock]
    /// Lower-cased label -> URL. Numbered sources are here as "1", "2", ...; footnotes as "^label".
    public var references: [String: URL]
    /// Parsed from a text that is still arriving: inline strings are parsed with `streaming` (open constructs held).
    public var streaming = false
    public init(blocks: [MDBlock], references: [String: URL], streaming: Bool = false) {
        self.blocks = blocks; self.references = references; self.streaming = streaming
    }

    /// `hardBreaks`: a single newline inside a paragraph is a line break (chat-style model text: answers and run results), not a space.
    public init(parsing text: String, streaming: Bool = false, hardBreaks: Bool = false) {
        self = MarkdownParser.document(streaming ? MarkdownStreaming.settle(text) : text, hardBreaks: hardBreaks)
        self.streaming = streaming
    }
}

public enum MarkdownParser {
    /// Blocks only (references are dropped).
    public static func parse(_ text: String) -> [MDBlock] { document(text).blocks }

    public static func document(_ text: String, hardBreaks: Bool = false) -> MarkdownDocument {
        let lines = normalize(text)
        var p = BlockParser()
        p.hardBreaks = hardBreaks
        let blocks = p.blocks(lines[...])
        var refs = p.references
        collectSources(blocks, into: &refs, afterSourcesHeading: false)
        return MarkdownDocument(blocks: blocks, references: refs)
    }

    /// Text without Markdown syntax (previews, search, VoiceOver).
    public static func plainText(_ blocks: [MDBlock]) -> String {
        var out: [String] = []
        func walk(_ bs: [MDBlock], _ prefix: String) {
            for b in bs {
                switch b {
                case .heading(_, let t): out.append(prefix + MarkdownInline.plain(t))
                case .paragraph(let t): out.append(prefix + MarkdownInline.plain(t))
                case .code(_, let t): out.append(t)
                case .quote(let inner): walk(inner, prefix)
                case .list(let ordered, let start, let items):
                    for (i, it) in items.enumerated() {
                        let mark = it.task.map { $0 ? "[x] " : "[ ] " } ?? (ordered ? "\(start + i). " : "- ")
                        let before = out.count
                        walk(it.blocks, prefix + "  ")
                        if out.count > before { out[before] = prefix + mark + out[before].drop(while: { $0 == " " }) }
                    }
                case .table(let t):
                    out.append(t.header.map { MarkdownInline.plain($0) }.joined(separator: " | "))
                    for r in t.rows { out.append(r.map { MarkdownInline.plain($0) }.joined(separator: " | ")) }
                case .rule: break
                case .sources(let s): for x in s { out.append("[\(x.number)] " + MarkdownInline.plain(x.text)) }
                case .media(let m): if let t = [m.alt, m.title ?? ""].first(where: { !$0.isEmpty }) { out.append(prefix + t) }
                case .linkCard(let c): out.append(prefix + (c.title ?? c.url.absoluteString))
                }
            }
        }
        walk(blocks, "")
        return out.joined(separator: "\n")
    }

    /// Headings that introduce a list of sources (en / zh).
    static let sourcesHeadings: Set<String> = ["sources", "source", "references", "reference", "citations", "bibliography", "links",
                                               "来源", "参考", "参考资料", "参考来源", "资料来源", "信息来源", "引用", "参考文献", "数据来源", "引用来源"]

    static func isSourcesHeading(_ t: String) -> Bool {
        let s = MarkdownInline.plain(t).trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)).lowercased()
        return sourcesHeadings.contains(s)
    }

    /// Numbers -> URLs from `.sources` blocks and from ordered lists right under a Sources heading.
    static func collectSources(_ blocks: [MDBlock], into refs: inout [String: URL], afterSourcesHeading: Bool) {
        var underSources = afterSourcesHeading
        for b in blocks {
            switch b {
            case .heading(_, let t): underSources = isSourcesHeading(t)
            case .sources(let s): for x in s { if let u = x.url, refs[String(x.number)] == nil { refs[String(x.number)] = u } }
            case .list(true, let start, let items) where underSources:
                for (i, it) in items.enumerated() {
                    if case .paragraph(let t)? = it.blocks.first, let u = firstURL(in: t), refs[String(start + i)] == nil { refs[String(start + i)] = u }
                }
            case .quote(let inner): collectSources(inner, into: &refs, afterSourcesHeading: underSources)
            default: break
            }
        }
    }

    private static let urlRegex = try! NSRegularExpression(pattern: #"https?://[^\s<>()\[\]"]+"#)

    /// The first http(s) URL in a line: a Markdown link target, an autolink or a bare URL.
    public static func firstURL(in s: String) -> URL? {
        let ns = s as NSString
        guard let m = urlRegex.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        var raw = ns.substring(with: m.range)
        while let last = raw.last, ".,;:!?'\"，。；：！？、）".contains(last) { raw.removeLast() }
        return URL(string: raw) ?? raw.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:))
    }

    /// Tabs to 4 spaces, CRLF to LF, NUL removed.
    static func normalize(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\u{0}", with: "\u{FFFD}")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.contains("\t") ? expandTabs(String($0)) : String($0) }
    }

    static func expandTabs(_ s: String) -> String {
        var out = ""; var col = 0
        for c in s {
            if c == "\t" { let n = 4 - col % 4; out += String(repeating: " ", count: n); col += n } else { out.append(c); col += 1 }
        }
        return out
    }
}

// MARK: - Block parser

struct BlockParser {
    var references: [String: URL] = [:]
    /// Top level: the last heading introduced a Sources section (its bare URLs are sources, not link cards).
    var underSources = false
    var footnoteCount = 0
    var hardBreaks = false
    /// Nesting guard: a hostile document of 10 000 `>` must not overflow the stack.
    var depth = 0
    static let maxDepth = 24

    mutating func blocks(_ lines: ArraySlice<String>) -> [MDBlock] {
        guard depth < Self.maxDepth else { return [.paragraph(lines.joined(separator: "\n"))] }
        depth += 1; defer { depth -= 1 }
        var out: [MDBlock] = []
        var i = lines.startIndex
        let end = lines.endIndex
        while i < end {
            let line = lines[i]
            if Line.isBlank(line) { i += 1; continue }
            if let f = Line.fence(line) {
                var body: [String] = []
                var j = i + 1
                while j < end {
                    if Line.closesFence(lines[j], f) { j += 1; break }
                    body.append(Line.dropIndent(lines[j], f.indent)); j += 1
                }
                out.append(.code(language: f.info.isEmpty ? nil : f.info, text: body.joined(separator: "\n")))
                i = j; continue
            }
            if Line.indent(line) >= 4 {
                var body: [String] = []
                var j = i
                while j < end, Line.isBlank(lines[j]) || Line.indent(lines[j]) >= 4 { body.append(Line.dropIndent(lines[j], 4)); j += 1 }
                while body.last.map(Line.isBlank) == true { body.removeLast() }
                out.append(.code(language: nil, text: body.joined(separator: "\n")))
                i = j; continue
            }
            if let h = Line.atx(line) {
                out.append(.heading(level: h.level, text: h.text))
                if depth == 1 { underSources = MarkdownParser.isSourcesHeading(h.text) }
                i += 1; continue
            }
            if Line.isRule(line) { out.append(.rule); i += 1; continue }
            if Line.quoteContent(line) != nil {
                var inner: [String] = []
                var j = i
                var lastWasText = false
                while j < end {
                    if let c = Line.quoteContent(lines[j]) { inner.append(c); lastWasText = !Line.isBlank(c); j += 1; continue }
                    // Lazy continuation: a paragraph line inside the quote may drop its `>`.
                    if lastWasText, !Line.isBlank(lines[j]), !Line.startsBlock(lines[j]) { inner.append(lines[j]); j += 1; continue }
                    break
                }
                out.append(.quote(blocks(inner[...])))
                i = j; continue
            }
            if let m = Line.listMarker(line) {
                let (block, next) = list(lines, from: i, first: m)
                out.append(block); i = next; continue
            }
            if i + 1 < end, let t = Line.tableStart(line, lines[i + 1]) {
                var rows: [[String]] = []
                var j = i + 2
                while j < end, !Line.isBlank(lines[j]), lines[j].contains("|"), !Line.startsBlockOtherThanTable(lines[j]) {
                    rows.append(Line.normalizedRow(Line.cells(lines[j]), count: t.header.count)); j += 1
                }
                out.append(.table(MDTable(align: t.align, header: t.header, rows: rows)))
                i = j; continue
            }
            if Line.htmlBlockStart(line) {
                var j = i
                var raw: [String] = []
                while j < end, !Line.isBlank(lines[j]) { raw.append(lines[j]); j += 1 }
                // Images and videos in the HTML keep their place; the rest is reduced to text.
                for seg in MediaSplit.split(raw.joined(separator: "\n")) {
                    switch seg {
                    case .media(let m): out.append(.media(m))
                    case .text(let t):
                        let text = HTMLPlain.text(t)
                        if !text.isEmpty { out.append(.paragraph(text)) }
                    }
                }
                i = j; continue
            }
            // Footnote definitions `[^1]: text`: shown with the sources, linked from `[^1]`.
            if Line.footnote(line) != nil {
                var j = i
                var notes: [MDSource] = []
                while j < end, let f = Line.footnote(lines[j]) {
                    footnoteCount += 1
                    let n = Int(f.label) ?? footnoteCount
                    let u = MarkdownParser.firstURL(in: f.text)
                    if let u, references["^" + f.label.lowercased()] == nil { references["^" + f.label.lowercased()] = u }
                    notes.append(MDSource(number: n, text: f.text, url: u))
                    j += 1
                }
                out.append(.sources(notes))
                i = j; continue
            }
            // Link reference definitions (`[label]: url "title"`). Numbered ones are the report's sources and stay visible.
            if Line.definition(line) != nil {
                var j = i
                var numbered: [MDSource] = []
                while j < end, let d = Line.definition(lines[j]) {
                    if references[d.label.lowercased()] == nil, let u = d.url { references[d.label.lowercased()] = u }
                    if let n = Int(d.label), n > 0, n < 1000 { numbered.append(MDSource(number: n, text: d.title ?? d.raw, url: d.url)) }
                    j += 1
                }
                if !numbered.isEmpty { out.append(.sources(numbered)) }
                i = j; continue
            }
            // Paragraph (with setext headings and tables that start under it).
            var para: [String] = [line]
            var j = i + 1
            var heading: Int?
            while j < end {
                let l = lines[j]
                if Line.isBlank(l) { break }
                if Line.setext(l, level: 1) { heading = 1; j += 1; break }
                if Line.setext(l, level: 2) { heading = 2; j += 1; break }
                if j + 1 < end, Line.tableStart(l, lines[j + 1]) != nil { break }
                if Line.interruptsParagraph(l) || Line.footnote(l) != nil { break }
                para.append(l); j += 1
            }
            if let level = heading {
                out.append(.heading(level: level, text: join(para)))
                if depth == 1 { underSources = MarkdownParser.isSourcesHeading(join(para)) }
            } else if let s = Line.sources(para) {
                out.append(.sources(s))
                for x in s where x.url != nil && references[String(x.number)] == nil { references[String(x.number)] = x.url }
            } else if para.count > 1, MarkdownParser.isSourcesHeading(para[0].trimmingCharacters(in: .init(charactersIn: " *_:："))), let s = Line.sources(Array(para.dropFirst())) {
                // "Sources:" on its own line, then the numbered lines, in one paragraph.
                out.append(.paragraph(para[0].trimmingCharacters(in: .whitespaces)))
                out.append(.sources(s))
                for x in s where x.url != nil && references[String(x.number)] == nil { references[String(x.number)] = x.url }
            } else {
                paragraph(para, into: &out)
            }
            i = j
        }
        return out
    }

    /// A paragraph, with its media lifted out: a bare URL alone on a line (top level, outside a Sources section) is a link card, or a
    /// video / image when it points at one; images and videos inside the text become their own blocks in place.
    func join(_ lines: [String]) -> String { Line.join(lines, hard: hardBreaks) }

    mutating func paragraph(_ para: [String], into out: inout [MDBlock]) {
        guard depth == 1, !underSources else { inline(join(para), into: &out); return }
        var chunk: [String] = []
        for l in para {
            if let b = Line.loneURL(l) {
                if !chunk.isEmpty { inline(join(chunk), into: &out); chunk = [] }
                out.append(b)
            } else {
                chunk.append(l)
            }
        }
        if !chunk.isEmpty { inline(join(chunk), into: &out) }
    }

    func inline(_ text: String, into out: inout [MDBlock]) {
        for seg in MediaSplit.split(text) {
            switch seg {
            case .text(let t): out.append(.paragraph(t))
            case .media(let m): out.append(.media(m))
            }
        }
    }

    mutating func list(_ lines: ArraySlice<String>, from start: Int, first: Line.Marker) -> (MDBlock, Int) {
        var items: [MDListItem] = []
        var cur: [String] = [first.rest]
        var marker = first
        var j = start + 1
        var lastBlank = false
        let end = lines.endIndex
        func finish(_ cur: [String], _ m: Line.Marker, _ p: inout BlockParser) -> MDListItem {
            var body = cur
            while body.last.map(Line.isBlank) == true { body.removeLast() }
            var task: Bool?
            if let first = body.first, let t = Line.taskPrefix(first) { task = t.checked; body[0] = t.rest }
            return MDListItem(task: task, blocks: p.blocks(body[...]))
        }
        while j < end {
            let l = lines[j]
            if Line.isBlank(l) { cur.append(""); lastBlank = true; j += 1; continue }
            let ind = Line.indent(l)
            if ind < marker.contentIndent && Line.isRule(l) { break }
            if ind >= marker.contentIndent { cur.append(Line.dropIndent(l, marker.contentIndent)); lastBlank = false; j += 1; continue }
            if let m = Line.listMarker(l) {
                if ind > marker.indent {
                    // A deeper marker that is not indented far enough (`1. x` then `  - y`): still a child of this item.
                    cur.append(Line.dropIndent(l, min(ind, marker.contentIndent))); lastBlank = false; j += 1; continue
                }
                if m.ordered == first.ordered {
                    items.append(finish(cur, marker, &self))
                    cur = [m.rest]; marker = m; lastBlank = false; j += 1; continue
                }
                break
            }
            if !lastBlank, !Line.startsBlock(l) { cur.append(l.trimmingCharacters(in: .whitespaces)); j += 1; continue }
            break
        }
        items.append(finish(cur, marker, &self))
        return (.list(ordered: first.ordered, start: first.start, items: items), j)
    }
}

// MARK: - Line predicates

enum Line {
    static func isBlank(_ s: String) -> Bool { s.allSatisfy { $0 == " " } }

    static func indent(_ s: String) -> Int { s.prefix { $0 == " " }.count }

    static func dropIndent(_ s: String, _ n: Int) -> String { String(s.dropFirst(min(n, indent(s)))) }

    private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p) }
    private static func match(_ r: NSRegularExpression, _ s: String) -> NSTextCheckingResult? {
        r.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length))
    }
    private static func group(_ m: NSTextCheckingResult, _ i: Int, _ s: String) -> String? {
        let r = m.range(at: i); return r.location == NSNotFound ? nil : (s as NSString).substring(with: r)
    }

    // ATX heading
    private static let atxRE = re(#"^ {0,3}(#{1,6})(?:[ ]+(.*?))?(?:[ ]+#+)?[ ]*$"#)
    static func atx(_ s: String) -> (level: Int, text: String)? {
        guard s.drop(while: { $0 == " " }).hasPrefix("#"), let m = match(atxRE, s), let hashes = group(m, 1, s) else { return nil }
        var t = group(m, 2, s) ?? ""
        if t.allSatisfy({ $0 == "#" }) { t = "" }
        return (hashes.count, t)
    }

    static func setext(_ s: String, level: Int) -> Bool {
        guard indent(s) <= 3 else { return false }
        let t = s.trimmingCharacters(in: .whitespaces)
        return !t.isEmpty && t.allSatisfy { $0 == (level == 1 ? "=" : "-") }
    }

    static func isRule(_ s: String) -> Bool {
        guard indent(s) <= 3 else { return false }
        let t = s.filter { $0 != " " }
        guard t.count >= 3, let c = t.first, "-*_".contains(c) else { return false }
        return t.allSatisfy { $0 == c }
    }

    // Fences
    struct Fence { var char: Character; var count: Int; var indent: Int; var info: String }
    private static let fenceRE = re(#"^( {0,3})(`{3,}|~{3,})[ ]*(.*?)[ ]*$"#)
    static func fence(_ s: String) -> Fence? {
        guard let m = match(fenceRE, s), let ind = group(m, 1, s), let marks = group(m, 2, s) else { return nil }
        let info = group(m, 3, s) ?? ""
        if marks.first == "`" && info.contains("`") { return nil }
        let lang = info.split(separator: " ").first.map(String.init) ?? ""
        return Fence(char: marks.first!, count: marks.count, indent: ind.count, info: lang)
    }
    static func closesFence(_ s: String, _ f: Fence) -> Bool {
        guard indent(s) <= 3 else { return false }
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.count >= f.count && t.allSatisfy { $0 == f.char }
    }

    static func quoteContent(_ s: String) -> String? {
        guard indent(s) <= 3 else { return nil }
        let t = s.drop { $0 == " " }
        guard t.first == ">" else { return nil }
        let rest = t.dropFirst()
        return String(rest.first == " " ? rest.dropFirst() : rest)
    }

    // Lists
    struct Marker { var ordered: Bool; var start: Int; var indent: Int; var contentIndent: Int; var rest: String }
    private static let markerRE = re(#"^( {0,3})([-+*]|(\d{1,9})[.)])( +|$)(.*)$"#)
    static func listMarker(_ s: String) -> Marker? {
        guard let m = match(markerRE, s), let ind = group(m, 1, s), let mk = group(m, 2, s) else { return nil }
        let spaces = group(m, 4, s) ?? ""
        let rest = group(m, 5, s) ?? ""
        let ordered = group(m, 3, s) != nil
        let start = Int(group(m, 3, s) ?? "1") ?? 1
        // 1 to 4 spaces after the marker belong to it; more means the content is indented code, which CommonMark counts as one space.
        let pad = rest.isEmpty ? 1 : (spaces.count > 4 ? 1 : spaces.count)
        let content = spaces.count > 4 ? String(repeating: " ", count: spaces.count - 1) + rest : rest
        return Marker(ordered: ordered, start: start, indent: ind.count, contentIndent: ind.count + mk.count + pad, rest: content)
    }
    private static let taskRE = re(#"^\[([ xX])\][ ]+(.*)$"#)
    static func taskPrefix(_ s: String) -> (checked: Bool, rest: String)? {
        guard let m = match(taskRE, s), let c = group(m, 1, s) else { return nil }
        return (c != " ", group(m, 2, s) ?? "")
    }

    // Tables
    private static let delimCellRE = re(#"^:?-+:?$"#)
    static func cells(_ s: String) -> [String] {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") && !t.hasSuffix("\\|") { t.removeLast() }
        var out: [String] = []
        var cur = ""
        var escaped = false
        var inCode = false
        for c in t {
            if escaped { if c != "|" { cur.append("\\") }; cur.append(c); escaped = false; continue }
            if c == "\\" { escaped = true; continue }
            if c == "`" { inCode.toggle() }
            if c == "|" && !inCode { out.append(cur.trimmingCharacters(in: .whitespaces)); cur = ""; continue }
            cur.append(c)
        }
        if escaped { cur.append("\\") }
        out.append(cur.trimmingCharacters(in: .whitespaces))
        return out
    }
    static func delimiter(_ s: String) -> [MDAlign]? {
        guard s.contains("-"), indent(s) <= 3 else { return nil }
        let cs = cells(s)
        guard !cs.isEmpty, cs.allSatisfy({ match(delimCellRE, $0) != nil }) else { return nil }
        guard s.contains("|") || cs.count > 1 else { return nil }
        return cs.map { c in
            switch (c.hasPrefix(":"), c.hasSuffix(":")) { case (true, true): .center; case (true, false): .left; case (false, true): .right; default: .none }
        }
    }
    static func tableStart(_ header: String, _ delim: String) -> (header: [String], align: [MDAlign])? {
        guard header.contains("|"), indent(header) <= 3, let a = delimiter(delim) else { return nil }
        let h = cells(header)
        guard h.count == a.count else { return nil }
        return (h, a)
    }
    static func normalizedRow(_ r: [String], count: Int) -> [String] {
        r.count >= count ? Array(r.prefix(count)) : r + Array(repeating: "", count: count - r.count)
    }

    private static let htmlRE = re(#"^ {0,3}(?:<!--|<(?:/?)(?:address|article|aside|blockquote|body|center|details|dialog|div|dl|figure|footer|form|h[1-6]|header|hr|html|iframe|main|nav|ol|p|picture|pre|script|section|style|summary|table|ul|video)\b)"#)
    static func htmlBlockStart(_ s: String) -> Bool { match(htmlRE, s) != nil }

    // `[label]: url "title"`
    struct Definition { var label: String; var url: URL?; var title: String?; var raw: String }
    private static let defRE = re(#"^ {0,3}\[([^\]]{1,100})\]:[ ]*<?([^\s>]+)>?(?:[ ]+["'(](.*)["')])?[ ]*$"#)
    static func definition(_ s: String) -> Definition? {
        guard let m = match(defRE, s), let label = group(m, 1, s), let url = group(m, 2, s) else { return nil }
        let u = URL(string: url).flatMap { ["http", "https", "mailto"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
        let title = group(m, 3, s).flatMap { $0.isEmpty ? nil : $0 }
        return Definition(label: label, url: u, title: title.map { "\($0), \(url)" }, raw: url)
    }

    // `[n] text` on every line of a paragraph = numbered sources.
    private static let sourceRE = re(#"^ {0,3}\[(\d{1,3})\][:.]?[ ]+(.+)$"#)
    static func sources(_ para: [String]) -> [MDSource]? {
        var out: [MDSource] = []
        for l in para {
            guard let m = match(sourceRE, l), let n = group(m, 1, l).flatMap(Int.init), let t = group(m, 2, l) else { return nil }
            out.append(MDSource(number: n, text: t.trimmingCharacters(in: .whitespaces), url: MarkdownParser.firstURL(in: t)))
        }
        return out.isEmpty ? nil : out
    }

    // `[^label]: text`
    private static let footnoteRE = re(#"^ {0,3}\[\^([^\]\s]{1,40})\]:[ ]*(.*)$"#)
    static func footnote(_ s: String) -> (label: String, text: String)? {
        guard s.contains("[^"), let m = match(footnoteRE, s), let l = group(m, 1, s) else { return nil }
        return (l, (group(m, 2, s) ?? "").trimmingCharacters(in: .whitespaces))
    }

    /// A line that is only a URL (`https://…` or `<https://…>`), or only a link to a video file: a link card, a video or an image.
    private static let loneURLRE = re(#"^ {0,3}<?(https?://[^\s<>]+?)>?[.,;:。，；：]?[ ]*$"#)
    private static let loneLinkRE = re(#"^ {0,3}\[([^\[\]]{1,200})\]\(<?([^\s()<>]+)>?\)[ ]*$"#)
    static func loneURL(_ s: String) -> MDBlock? {
        guard s.contains("://") else { return nil }
        if let m = match(loneURLRE, s), let raw = group(m, 1, s), let u = URL(string: raw), u.host() != nil {
            if MDMedia.isVideo(u) { return .media(MDMedia(kind: .video, url: u)) }
            if MDMedia.isImage(u) { return .media(MDMedia(kind: .image, url: u)) }
            return .linkCard(MDLinkCard(url: u))
        }
        if let m = match(loneLinkRE, s), let t = group(m, 1, s), let raw = group(m, 2, s), let u = URL(string: raw), MDMedia.isVideo(u) {
            return .media(MDMedia(kind: .video, url: u, alt: MarkdownInline.plain(t), title: MarkdownInline.plain(t)))
        }
        return nil
    }

    static func startsBlock(_ s: String) -> Bool { startsBlockOtherThanTable(s) || listMarker(s) != nil }

    static func startsBlockOtherThanTable(_ s: String) -> Bool {
        atx(s) != nil || fence(s) != nil || isRule(s) || quoteContent(s) != nil || htmlBlockStart(s)
    }

    /// CommonMark: a list can interrupt a paragraph only with a non-empty first line, and an ordered one only when it starts at 1.
    static func interruptsParagraph(_ s: String) -> Bool {
        if startsBlockOtherThanTable(s) { return true }
        if let m = listMarker(s), !m.rest.trimmingCharacters(in: .whitespaces).isEmpty, !m.ordered || m.start == 1 { return true }
        return false
    }

    /// Paragraph lines -> one inline string. Hard breaks (two trailing spaces, a backslash, `<br>`) become `\n`; a soft break is a space,
    /// or nothing between two CJK characters (Chinese text broken across lines must not gain spaces).
    static func join(_ lines: [String], hard all: Bool = false) -> String {
        var out = ""
        for (k, raw) in lines.enumerated() {
            var l = String(raw.drop { $0 == " " })
            let last = k == lines.count - 1
            var hard = false
            if !last {
                if l.hasSuffix("  ") { hard = true }
                else if l.hasSuffix("\\") { hard = true; l.removeLast() }
            }
            while l.hasSuffix(" ") { l.removeLast() }
            out += l
            if last { break }
            if hard || all { out += "\n"; continue }
            let next = lines[k + 1].drop { $0 == " " }
            if let a = l.last, let b = next.first, isCJK(a) && isCJK(b) { continue }
            out += " "
        }
        return out
    }

    static func isCJK(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x3000...0x303F).contains(v) || (0x3400...0x4DBF).contains(v) || (0x4E00...0x9FFF).contains(v) || (0xF900...0xFAFF).contains(v)
            || (0xFF00...0xFFEF).contains(v) || (0x3040...0x30FF).contains(v) || (0xAC00...0xD7AF).contains(v)
    }
}
