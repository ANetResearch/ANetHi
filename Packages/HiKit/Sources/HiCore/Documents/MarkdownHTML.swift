import Foundation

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
        // Print never fetches: media are their caption and address, not an <img> that would load.
        case .media(let m):
            let label = [m.alt, m.title ?? ""].first { !$0.isEmpty } ?? ""
            let addr = m.url.map { MarkdownInline.isAllowedLink($0) ? "<a href=\"\(escape($0.absoluteString))\">\(escape($0.absoluteString))</a>" : "" } ?? ""
            return "<p class=\"src\">\(escape(label))\(label.isEmpty || addr.isEmpty ? "" : " ")\(addr)</p>"
        case .linkCard(let c):
            return "<p><a href=\"\(escape(c.url.absoluteString))\">\(escape(c.title ?? c.url.absoluteString))</a></p>"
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
