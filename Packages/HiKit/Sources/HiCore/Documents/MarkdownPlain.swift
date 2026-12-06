import Foundation

/// Model text for places that are not a document reader (doc 36 "markdown" 1). Never raw markup:
/// - `text`: plain, line by line (copy, share, VoiceOver, Siri);
/// - `line`: one line, whitespace collapsed, clipped (notifications, Live Activity, island, folded titles, card titles);
/// - `compact`: the inline density, an `AttributedString` with emphasis, code and links kept as runs and the block structure flattened to
///   lines ("• " for list items, " · " between table cells); for history rows, card lines, short answers.
public enum MarkdownPlain {
    public static func text(_ markdown: String) -> String {
        MarkdownParser.plainText(MarkdownCache.shared.document(markdown).blocks)
    }

    public static func line(_ markdown: String, limit: Int? = nil) -> String {
        let t = text(markdown).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard let limit, t.count > limit else { return t }
        return String(t.prefix(max(1, limit - 1))).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Whether a text uses any Markdown at all (a cheap check before parsing a short plain answer).
    public static func hasMarkup(_ s: String) -> Bool {
        s.contains { "*_`#[]|<>~!&\\".contains($0) } || s.contains("\n-") || s.contains("\n1.") || s.hasPrefix("-") || s.hasPrefix("1.")
            || s.contains("://")
    }

    public static func compact(_ markdown: String, streaming: Bool = false) -> AttributedString {
        let doc = MarkdownCache.shared.document(markdown, streaming: streaming, hardBreaks: true)
        var lines: [AttributedString] = []
        func inline(_ s: String) -> AttributedString { MarkdownInline.attributed(s, references: doc.references, streaming: streaming) }
        func walk(_ bs: [MDBlock], _ indent: String) {
            for b in bs {
                switch b {
                case .heading(_, let t):
                    let src = inline(t)
                    var a = src
                    for r in src.runs { a[r.range].inlinePresentationIntent = (r.inlinePresentationIntent ?? []).union(.stronglyEmphasized) }
                    lines.append(AttributedString(indent) + a)
                case .paragraph(let t): lines.append(AttributedString(indent) + inline(t))
                case .code(_, let t):
                    var a = AttributedString(t.split(separator: "\n", omittingEmptySubsequences: false).prefix(6).joined(separator: "\n"))
                    a.inlinePresentationIntent = .code
                    lines.append(a)
                case .quote(let inner): walk(inner, indent)
                case .list(let ordered, let start, let items):
                    for (i, it) in items.enumerated() {
                        let before = lines.count
                        walk(it.blocks, indent + "  ")
                        let mark = ordered ? "\(start + i). " : "• "
                        if lines.count > before {
                            var first = lines[before]
                            let drop = first.characters.prefix { $0 == " " }.count
                            if drop > 0 { first.removeSubrange(first.startIndex..<first.index(first.startIndex, offsetByCharacters: drop)) }
                            lines[before] = AttributedString(indent + mark) + first
                        }
                    }
                case .table(let t):
                    func row(_ cells: [String]) -> AttributedString {
                        var out = AttributedString()
                        for (i, c) in cells.enumerated() where !c.isEmpty {
                            if i > 0, !out.characters.isEmpty { out += AttributedString(" · ") }
                            out += inline(c)
                        }
                        return out
                    }
                    lines.append(row(t.header))
                    for r in t.rows { lines.append(row(r)) }
                case .rule: break
                case .sources(let s): for x in s { lines.append(AttributedString("[\(x.number)] ") + inline(x.text)) }
                case .media(let m):
                    let t = [m.alt, m.title ?? ""].first { !$0.isEmpty }
                    if let t { lines.append(AttributedString(indent + t)) }
                case .linkCard(let c):
                    var a = AttributedString(indent + (c.title ?? c.url.host() ?? c.url.absoluteString))
                    a.link = c.url
                    lines.append(a)
                }
            }
        }
        walk(doc.blocks, "")
        var out = AttributedString()
        for (i, l) in lines.enumerated() {
            if i > 0 { out += AttributedString("\n") }
            out += l
        }
        return out
    }
}

/// Parsed documents, cached by content (doc 36 "markdown" 5): a scroll, a re-render or the same answer shown in two places parses once.
/// `NSCache` hashes and compares the text itself, so two texts never share an entry; it drops entries under memory pressure.
public final class MarkdownCache: @unchecked Sendable {
    public static let shared = MarkdownCache()

    private final class Box { let doc: MarkdownDocument; init(_ d: MarkdownDocument) { doc = d } }
    private let docs = NSCache<NSString, Box>()

    init() { docs.countLimit = 256; docs.totalCostLimit = 32 << 20 }

    public func document(_ text: String, streaming: Bool = false, hardBreaks: Bool = false) -> MarkdownDocument {
        let key = ((streaming ? "s" : "d") + (hardBreaks ? "h" : "c") + text) as NSString
        if let b = docs.object(forKey: key) { return b.doc }
        let d = MarkdownDocument(parsing: text, streaming: streaming, hardBreaks: hardBreaks)
        docs.setObject(Box(d), forKey: key, cost: text.utf8.count * 4)
        return d
    }
}
