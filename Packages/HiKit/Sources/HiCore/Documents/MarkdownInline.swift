import Foundation

/// Inline Markdown -> `AttributedString` (doc ux-v4/34 section 2). Foundation's parser does emphasis, strong, code spans, links,
/// autolinks in angle brackets and strikethrough; this type adds what reports need on top: bare URLs become links, `[n]` citations
/// and `[text][label]` references link to their sources, and `<br>` is a line break. Runs carry `inlinePresentationIntent` and `link`;
/// the app maps them to its own fonts.
public enum MarkdownInline {
    public static func attributed(_ raw: String, references: [String: URL] = [:]) -> AttributedString {
        let prepared = prepare(raw, references: references)
        let opts = AttributedString.MarkdownParsingOptions(allowsExtendedAttributes: false, interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                           failurePolicy: .returnPartiallyParsedIfPossible)
        var a = (try? AttributedString(markdown: prepared, options: opts)) ?? AttributedString(raw)
        // Only web and mail links are live: a document cannot link to app URLs, files or JavaScript.
        for run in a.runs where run.link != nil {
            if let u = run.link, !isAllowedLink(u) { a[run.range].link = nil }
        }
        return a
    }

    /// The visible text (no syntax).
    public static func plain(_ raw: String) -> String { String(attributed(raw).characters) }

    public static func isAllowedLink(_ u: URL) -> Bool { ["http", "https", "mailto"].contains(u.scheme?.lowercased() ?? "") }

    // MARK: preprocessing (outside code spans only)

    private static func re(_ p: String, _ o: NSRegularExpression.Options = []) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: o) }
    private static let codeSpan = re(#"(`+)(?:.+?)\1"#, [.dotMatchesLineSeparators])
    private static let br = re(#"<br\s*/?>"#, [.caseInsensitive])
    private static let bareURL = re(#"(?<![<(\[\]"'=/\w])https?://[^\s<>()\[\]"'`]*[^\s<>()\[\]"'`.,;:!?，。；：！？、）」』]"#)
    private static let fullRef = re(#"\[([^\[\]]+)\]\[([^\[\]]*)\]"#)
    /// `[label]` not followed by `(` (an inline link) or `:` (a definition); not an image (`![`) or an escaped bracket. Runs of citations
    /// (`[2][3]`) are two references, not a full reference.
    private static let shortRef = re(#"(?<![\\!])\[([^\[\]]{1,100})\](?![(:])"#)

    static func prepare(_ raw: String, references: [String: URL]) -> String {
        let ns = raw as NSString
        var out = ""
        var last = 0
        for m in codeSpan.matches(in: raw, range: NSRange(location: 0, length: ns.length)) {
            out += text(ns.substring(with: NSRange(location: last, length: m.range.location - last)), references)
            out += ns.substring(with: m.range)
            last = m.range.location + m.range.length
        }
        out += text(ns.substring(from: last), references)
        return out
    }

    private static func text(_ s: String, _ refs: [String: URL]) -> String {
        guard !s.isEmpty else { return s }
        var t = replace(br, in: s) { _, _ in "\n" }
        t = replace(bareURL, in: t) { m, ns in "<" + ns.substring(with: m.range) + ">" }
        guard !refs.isEmpty else { return t }
        t = replace(fullRef, in: t) { m, ns in
            let text = ns.substring(with: m.range(at: 1)), second = ns.substring(with: m.range(at: 2))
            if Int(text) != nil, Int(second) != nil { return ns.substring(with: m.range) }     // `[2][3]`: two citations
            let label = second.isEmpty ? text : second
            guard let u = refs[label.lowercased()] else { return ns.substring(with: m.range) }
            return "[" + ns.substring(with: m.range(at: 1)) + "](<" + u.absoluteString + ">)"
        }
        t = replace(shortRef, in: t) { m, ns in
            let label = ns.substring(with: m.range(at: 1))
            guard let u = refs[label.lowercased()] else { return ns.substring(with: m.range) }
            // A numeric citation keeps its brackets: "[3]" stays visible as the link text.
            let shown = Int(label) != nil ? "\\[" + label + "\\]" : label
            return "[" + shown + "](<" + u.absoluteString + ">)"
        }
        return t
    }

    private static func replace(_ r: NSRegularExpression, in s: String, _ f: (NSTextCheckingResult, NSString) -> String) -> String {
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in r.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += f(m, ns)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }
}

/// Markdown -> a self-contained HTML page: printing a Markdown report (the print system lays out HTML) and its share preview.
public enum MarkdownHTML {
    public static func page(_ doc: MarkdownDocument, title: String) -> String {
        """
        <!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(title))</title><style>\(css)</style></head><body>
        \(body(doc.blocks, doc.references))
        </body></html>
        """
    }

    static let css = """
    body{font:16px/1.55 -apple-system,"PingFang SC",sans-serif;color:#0a0a0a;margin:0;padding:0 4px}
    h1{font-size:26px}h2{font-size:21px}h3{font-size:18px}h4,h5,h6{font-size:16px}h1,h2,h3,h4,h5,h6{margin:1.2em 0 .4em;line-height:1.25}
    p,ul,ol,blockquote,pre,table{margin:0 0 .8em}
    pre{background:#f5f5f5;padding:10px;border-radius:8px;white-space:pre-wrap;font:13px/1.45 ui-monospace,Menlo,monospace}
    code{font:0.9em ui-monospace,Menlo,monospace;background:#f5f5f5;padding:0 3px;border-radius:4px}pre code{background:none;padding:0}
    blockquote{border-left:2px solid #e5e5e5;padding-left:12px;color:#525252}
    table{border-collapse:collapse}th,td{border:0.5pt solid #d4d4d4;padding:6px 8px;vertical-align:top}th{background:#fafafa;text-align:left}
    a{color:inherit}hr{border:none;border-top:0.5pt solid #d4d4d4}.src{font-size:13px;color:#525252}.task{list-style:none;margin-left:-1.2em}
    """

    static func body(_ blocks: [MDBlock], _ refs: [String: URL]) -> String {
        blocks.map { block($0, refs) }.joined(separator: "\n")
    }

    static func block(_ b: MDBlock, _ refs: [String: URL]) -> String {
        switch b {
        case .heading(let l, let t): return "<h\(l)>\(inline(t, refs))</h\(l)>"
        case .paragraph(let t): return "<p>\(inline(t, refs))</p>"
        case .code(_, let t): return "<pre><code>\(escape(t))</code></pre>"
        case .quote(let inner): return "<blockquote>\(body(inner, refs))</blockquote>"
        case .list(let ordered, let start, let items):
            let tag = ordered ? "ol" : "ul"
            let open = ordered && start != 1 ? "<ol start=\"\(start)\">" : "<\(tag)>"
            let lis = items.map { it -> String in
                let box = it.task.map { $0 ? "&#9745; " : "&#9744; " } ?? ""
                // A tight item is one paragraph: no <p> margin inside the <li>.
                if it.blocks.count == 1, case .paragraph(let t) = it.blocks[0] { return "<li\(it.task != nil ? " class=\"task\"" : "")>\(box)\(inline(t, refs))</li>" }
                return "<li\(it.task != nil ? " class=\"task\"" : "")>\(box)\(body(it.blocks, refs))</li>"
            }.joined()
            return open + lis + "</\(tag)>"
        case .table(let t):
            func align(_ i: Int) -> String {
                switch i < t.align.count ? t.align[i] : .none { case .center: " style=\"text-align:center\""; case .right: " style=\"text-align:right\""; default: "" }
            }
            let head = "<tr>" + t.header.enumerated().map { "<th\(align($0.offset))>\(inline($0.element, refs))</th>" }.joined() + "</tr>"
            let rows = t.rows.map { r in "<tr>" + r.enumerated().map { "<td\(align($0.offset))>\(inline($0.element, refs))</td>" }.joined() + "</tr>" }.joined()
            return "<table><thead>\(head)</thead><tbody>\(rows)</tbody></table>"
        case .rule: return "<hr>"
        case .sources(let s):
            return "<div class=\"src\">" + s.map { "<div>[\($0.number)] \(inline($0.text, refs))</div>" }.joined() + "</div>"
        }
    }

    /// Inline Markdown -> HTML, from the same attributed runs the app renders.
    public static func inline(_ raw: String, _ refs: [String: URL]) -> String {
        let a = MarkdownInline.attributed(raw, references: refs)
        var out = ""
        for run in a.runs {
            var s = escape(String(a[run.range].characters)).replacingOccurrences(of: "\n", with: "<br>")
            let i = run.inlinePresentationIntent ?? []
            if i.contains(.code) { s = "<code>\(s)</code>" }
            if i.contains(.stronglyEmphasized) { s = "<strong>\(s)</strong>" }
            if i.contains(.emphasized) { s = "<em>\(s)</em>" }
            if i.contains(.strikethrough) { s = "<del>\(s)</del>" }
            if let u = run.link { s = "<a href=\"\(escape(u.absoluteString))\">\(s)</a>" }
            out += s
        }
        return out
    }

    public static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
