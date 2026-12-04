import Foundation
#if canImport(PDFKit)
import PDFKit
#endif

/// Page bytes -> readable text for `web_fetch` (pure, no WebKit: it runs in the kernel, off the main thread, in the background).
/// Good enough for articles, filings and news pages: scripts, styles, navigation and markup go; paragraphs, headings, list items
/// and table rows stay one per line.
enum HTMLText {
    struct Page: Equatable { var title: String?; var text: String }

    /// nil when the content is not text (images, PDFs, archives).
    static func page(_ body: Data, contentType: String) -> Page? {
        let type = contentType.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
        // Filings and annual reports are mostly PDFs (the live run's first source was one).
        if type.contains("pdf") || body.starts(with: Data("%PDF".utf8)) { return pdf(body) }
        let isHTML = type.isEmpty || type.contains("html") || type.contains("xml")
        let isText = type.hasPrefix("text/") || type.contains("json")
        guard isHTML || isText else { return nil }
        guard let s = decode(body, contentType: contentType) else { return nil }
        if !isHTML || (type.isEmpty && !looksLikeHTML(s)) { return Page(title: nil, text: tidy(s)) }
        return extract(s)
    }

    /// The text of a PDF (PDFKit, on the phone). Pages are read until there is plenty for the tool's cap. nil when it cannot be read (cut short).
    static func pdf(_ data: Data, maxChars: Int = 40_000) -> Page? {
        #if canImport(PDFKit)
        guard let doc = PDFDocument(data: data), doc.pageCount > 0 else { return nil }
        var out = ""
        for i in 0..<doc.pageCount {
            if let t = doc.page(at: i)?.string { out += t + "\n" }
            if out.count > maxChars { break }
        }
        let title = (doc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Page(title: title?.isEmpty == false ? title : nil, text: tidy(out))
        #else
        return nil
        #endif
    }

    static func looksLikeHTML(_ s: String) -> Bool {
        let head = s.prefix(2048).lowercased()
        return head.contains("<html") || head.contains("<!doctype html") || head.contains("<body") || head.contains("<div") || head.contains("<p>")
    }

    // MARK: charset

    static func decode(_ data: Data, contentType: String) -> String? {
        if let cs = charset(in: contentType) ?? metaCharset(data), let enc = encoding(cs), let s = String(data: data, encoding: enc) { return s }
        if let s = String(data: data, encoding: .utf8) { return s }
        // Chinese pages without a declared charset are usually GBK / GB18030.
        if let enc = encoding("gb18030"), let s = String(data: data, encoding: enc) { return s }
        return String(data: data, encoding: .isoLatin1)
    }

    static func charset(in contentType: String) -> String? {
        guard let r = contentType.range(of: "charset=", options: .caseInsensitive) else { return nil }
        let v = contentType[r.upperBound...].split(separator: ";").first.map(String.init) ?? ""
        let t = v.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
        return t.isEmpty ? nil : t
    }

    static func metaCharset(_ data: Data) -> String? {
        let head = String(decoding: data.prefix(4096), as: UTF8.self)
        let re = try! NSRegularExpression(pattern: #"<meta[^>]+charset\s*=\s*["']?([A-Za-z0-9_\-]+)"#, options: .caseInsensitive)
        guard let m = re.firstMatch(in: head, range: NSRange(head.startIndex..., in: head)), let r = Range(m.range(at: 1), in: head) else { return nil }
        return String(head[r])
    }

    static func encoding(_ name: String) -> String.Encoding? {
        var n = name.lowercased()
        if n == "gb2312" || n == "gbk" { n = "gb18030" }
        let cf = CFStringConvertIANACharSetNameToEncoding(n as CFString)
        guard cf != kCFStringEncodingInvalidId else { return nil }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }

    // MARK: extraction

    private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive, .dotMatchesLineSeparators]) }
    private static let title = re(#"<title[^>]*>(.*?)</title>"#)
    private static let dropBlocks = re(#"<(script|style|noscript|svg|template|iframe|nav|footer|form|select|button)\b[^>]*>.*?</\1\s*>"#)
    private static let comments = re(#"<!--.*?-->"#)
    private static let headBlock = re(#"<head\b[^>]*>.*?</head\s*>"#)
    private static let lineBreaks = re(#"<(br|hr)\b[^>]*>|</(p|div|section|article|header|h[1-6]|tr|table|ul|ol|blockquote|pre|dd|dt|figcaption)\s*>"#)
    private static let listItem = re(#"<li\b[^>]*>"#)
    private static let cell = re(#"</t[dh]\s*>"#)
    private static let tags = re(#"<[^>]+>"#)

    private static func replace(_ r: NSRegularExpression, in s: String, with t: String) -> String {
        r.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: t)
    }

    static func extract(_ html: String) -> Page {
        var t: String?
        if let m = title.firstMatch(in: html, range: NSRange(location: 0, length: (html as NSString).length)) {
            t = tidy(entities((html as NSString).substring(with: m.range(at: 1)))).replacingOccurrences(of: "\n", with: " ")
        }
        var s = replace(comments, in: html, with: " ")
        s = replace(headBlock, in: s, with: " ")
        s = replace(dropBlocks, in: s, with: " ")
        s = replace(lineBreaks, in: s, with: "\n")
        s = replace(listItem, in: s, with: "\n- ")
        s = replace(cell, in: s, with: " | ")
        s = replace(tags, in: s, with: " ")
        return Page(title: t.flatMap { $0.isEmpty ? nil : String($0.prefix(200)) }, text: tidy(entities(s)))
    }

    static func entities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        let named: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "#39": "'", "nbsp": " ", "mdash": "-", "ndash": "-",
                                       "hellip": "...", "rsquo": "'", "lsquo": "'", "rdquo": "\"", "ldquo": "\"", "middot": "·", "copy": "(c)", "yen": "¥"]
        let r = try! NSRegularExpression(pattern: "&(#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6}|[a-zA-Z]{2,8});")
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in r.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let name = ns.substring(with: m.range(at: 1))
            var rep: String?
            if name.hasPrefix("#x") || name.hasPrefix("#X") { rep = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) } }
            else if name.hasPrefix("#") { rep = named[name] ?? UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) } }
            else { rep = named[name.lowercased()] }
            out += rep ?? ns.substring(with: m.range)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    /// One space between words, no blank-line runs, no empty list markers.
    static func tidy(_ s: String) -> String {
        var lines: [String] = []
        for raw in s.components(separatedBy: .newlines) {
            let l = raw.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\u{00A0}" || $0 == "\u{3000}" }).joined(separator: " ")
            let trimmed = l.trimmingCharacters(in: CharacterSet(charactersIn: " |"))
            if trimmed.isEmpty || trimmed == "-" { if lines.last != "" { lines.append("") }; continue }
            lines.append(trimmed)
        }
        while lines.first == "" { lines.removeFirst() }
        while lines.last == "" { lines.removeLast() }
        return lines.joined(separator: "\n")
    }
}
