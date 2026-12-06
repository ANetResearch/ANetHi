import Foundation

/// Lifts images and videos out of a paragraph's inline text (doc 36 "markdown"): `![alt](src "title")`, `<img src alt>`,
/// `<video src poster>` (or its first `<source src>`). A Markdown image that points at a video file is a video. Code spans are left alone.
/// What is left between them stays text, trimmed; empty pieces are dropped.
public enum MediaSplit {
    public enum Segment: Equatable, Sendable { case text(String), media(MDMedia) }

    private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive, .dotMatchesLineSeparators]) }
    private static let codeSpan = re(#"(`+).+?\1"#)
    private static let any = re(
        #"!\[((?:[^\[\]\\]|\\.){0,500})\]\(\s*(<[^>\n]*>|[^\s()]+(?:\([^\s()]*\)[^\s()]*)*)(?:\s+(?:"([^"]*)"|'([^']*)'))?\s*\)"#
        + #"|<img\b[^>]*>"#
        + #"|<video\b[^>]*>(?:(.*?)</video\s*>)?"#)
    private static let source = re(#"<source\b[^>]*>"#)

    public static func split(_ text: String) -> [Segment] {
        guard text.contains("![") || text.range(of: "<img", options: .caseInsensitive) != nil || text.range(of: "<video", options: .caseInsensitive) != nil else {
            return text.isEmpty ? [] : [.text(text)]
        }
        let ns = text as NSString
        let all = NSRange(location: 0, length: ns.length)
        let code = codeSpan.matches(in: text, range: all).map(\.range)
        var out: [Segment] = []
        var last = 0
        func addText(_ r: NSRange) {
            let t = ns.substring(with: r).trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { out.append(.text(t)) }
        }
        for m in any.matches(in: text, range: all) {
            if code.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) { continue }
            guard let media = media(m, ns) else { continue }
            addText(NSRange(location: last, length: m.range.location - last))
            out.append(.media(media))
            last = m.range.location + m.range.length
        }
        guard !out.isEmpty else { return [.text(text)] }
        addText(NSRange(location: last, length: ns.length - last))
        return out
    }

    static func url(_ raw: String) -> URL? {
        var t = raw.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("<"), t.hasSuffix(">") { t = String(t.dropFirst().dropLast()) }
        guard !t.isEmpty else { return nil }
        return URL(string: t) ?? t.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed).flatMap(URL.init(string:))
    }

    private static func media(_ m: NSTextCheckingResult, _ ns: NSString) -> MDMedia? {
        func g(_ i: Int) -> String? { let r = m.range(at: i); return r.location == NSNotFound ? nil : ns.substring(with: r) }
        let whole = ns.substring(with: m.range)
        if whole.hasPrefix("!") {
            let alt = MarkdownInline.plain(g(1) ?? "")
            let u = url(g(2) ?? "")
            let title = g(3) ?? g(4)
            return MDMedia(kind: MDMedia.isVideo(u) ? .video : .image, url: u, alt: alt, title: title)
        }
        let tagEnd = whole.firstIndex(of: ">").map { whole[...$0] } ?? Substring(whole)
        let a = HTMLAttributes.parse(String(tagEnd))
        if whole.lowercased().hasPrefix("<img") {
            let u = a["src"].flatMap(url)
            return MDMedia(kind: MDMedia.isVideo(u) ? .video : .image, url: u, alt: a["alt"] ?? "", title: a["title"])
        }
        var src = a["src"]
        if src == nil, let inner = g(5) {
            let ins = inner as NSString
            if let s = source.firstMatch(in: inner, range: NSRange(location: 0, length: ins.length)) {
                src = HTMLAttributes.parse(ins.substring(with: s.range))["src"]
            }
        }
        let title = a["title"] ?? a["aria-label"]
        return MDMedia(kind: .video, url: src.flatMap(url), alt: title ?? "", title: title, poster: a["poster"].flatMap(url))
    }
}

/// Settles a Markdown text that is still streaming in (doc 36 "markdown" 3): the last, unfinished line is held when it could still turn
/// into syntax (`#`, `-`, `1.`, `>`, a fence, `**`, `|`, `<video`, a bare URL that is still growing), and a table is held until its
/// delimiter row has arrived, so raw markers never flash and then jump. Inline constructs are held by `MarkdownInline(streaming:)`.
public enum MarkdownStreaming {
    private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p) }
    private static let marker = re(#"^ {0,3}(#{1,6}|>+( ?>)*|[-*+]|\d{1,9}[.)]?|[-=_*]+|`+|~+|!|\|)\s*$"#)
    private static let partialURL = re(#"^ {0,3}<?(h|ht|htt|https?|https?:\S*)$"#)
    private static let partialTag = re(#"^ {0,3}<[^>]*$"#)

    private static func matches(_ r: NSRegularExpression, _ s: String) -> Bool {
        r.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }

    public static func settle(_ text: String) -> String {
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard !lines.isEmpty else { return text }
        let complete = text.hasSuffix("\n")
        if complete { lines.removeLast() }       // the empty piece after the final newline

        // Fences: is the end inside an open code block, and where did it open?
        var fence: Line.Fence?
        var fenceLine = -1
        for (n, l) in lines.enumerated() where !(n == lines.count - 1 && !complete) {
            if let f = fence { if Line.closesFence(l, f) { fence = nil } }
            else if let f = Line.fence(l) { fence = f; fenceLine = n }
        }
        if fence != nil {
            // Inside code: shown as code as it arrives (no markers to flash). An open fence with nothing in it yet waits.
            if !complete, let last = lines.last, matches(marker, last) { lines.removeLast() }
            if lines.count - 1 == fenceLine { lines.removeLast() }
            return lines.joined(separator: "\n")
        }
        if !complete, let last = lines.last {
            if matches(marker, last) || matches(partialURL, last) || matches(partialTag, last) { lines.removeLast() }
        }
        // A table whose header has arrived but not its delimiter row: hold the trailing pipe lines.
        var k = lines.count
        while k > 0, !Line.isBlank(lines[k - 1]), lines[k - 1].contains("|") { k -= 1 }
        if k < lines.count, lines[k].drop(while: { $0 == " " }).first == "|" {
            let run = Array(lines[k...])
            let isTable = run.count >= 2 && Line.tableStart(run[0], run[1]) != nil
            if !isTable { lines.removeSubrange(k...) }
        }
        return lines.joined(separator: "\n")
    }
}
