import Foundation

/// The two document formats a kept note can carry (doc ux-v4/34 section 1).
public enum DocumentFormat: String, Codable, Sendable, CaseIterable {
    case markdown, html

    public var mime: String { self == .markdown ? "text/markdown" : "text/html" }
    public var fileExtension: String { self == .markdown ? "md" : "html" }

    public init?(mime: String) {
        switch mime.lowercased() {
        case "text/markdown", "text/x-markdown": self = .markdown
        case "text/html": self = .html
        default: return nil
        }
    }
}

/// A document attached to a kept note: the note's one `.document` asset. The file lives in the vault files area
/// (`files/docs/<memory id>.<md|html>`), written with the same protection as card pictures, and is deleted with the note.
public struct NoteDocument: Sendable, Equatable {
    public var memoryID: String
    public var title: String
    public var format: DocumentFormat
    public var asset: MemoryItem.Asset

    public init?(_ item: MemoryItem) {
        guard let a = item.assets.first(where: { $0.role == .document }), let f = DocumentFormat(mime: a.mime) else { return nil }
        memoryID = item.id; title = item.title; format = f; asset = a
    }
}

public extension MemoryItem {
    /// The note's document, if it carries one.
    var document: NoteDocument? { NoteDocument(self) }
}

/// Writes and reads note documents. Synchronous file IO; callers keep it off the main actor for large files.
public enum DocumentStore {
    /// 2 MiB of UTF-8. A long research report is 5 to 40 KB; an HTML report with inline CSS / JS and a chart rarely passes 300 KB.
    public static let maxBytes = 2 * 1024 * 1024
    /// Folder under `Vault.filesDirectory`.
    public static let folder = "docs"

    public enum Failure: Error, Equatable, CustomStringConvertible {
        case empty
        case tooLarge(bytes: Int)
        public var description: String {
            switch self {
            case .empty: "the document is empty"
            case .tooLarge(let b): "the document is \(b) bytes; the limit is \(DocumentStore.maxBytes)"
            }
        }
    }

    /// Relative path of a note's document. One per note and format: writing again replaces the file, never adds a second one.
    public static func relativePath(memoryID: String, format: DocumentFormat) -> String {
        let safe = memoryID.map { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" ? $0 : "_" }
        return folder + "/" + String(safe) + "." + format.fileExtension
    }

    /// Writes `content` as the note's document and returns the asset to put on the note (replacing any earlier `.document` asset).
    /// A document of the other format that the note carried before is deleted, so a note never holds two.
    @discardableResult
    public static func write(_ content: String, format: DocumentFormat, memoryID: String, in vault: Vault, previous: MemoryItem.Asset? = nil) throws -> MemoryItem.Asset {
        let data = Data(content.utf8)
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.empty }
        guard data.count <= maxBytes else { throw Failure.tooLarge(bytes: data.count) }
        let rel = relativePath(memoryID: memoryID, format: format)
        let url = vault.filesDirectory.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        // Same class as the other attachments the app writes (card pictures): readable after the first unlock, so a run that finishes
        // in the background can still save its report.
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
        if let previous, previous.path != rel { try? FileManager.default.removeItem(at: vault.filesDirectory.appendingPathComponent(previous.path)) }
        return MemoryItem.Asset(role: .document, path: rel, mime: format.mime, bytes: Int64(data.count), sha256: nil)
    }

    /// The document's text, or nil when the file is missing, unreadable or over the cap.
    public static func read(_ doc: NoteDocument, in vault: Vault) -> String? {
        let url = vault.filesDirectory.appendingPathComponent(doc.asset.path)
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue, size <= maxBytes,
              let data = try? Data(contentsOf: url) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// The note with `asset` as its only document asset (other assets kept).
    public static func attach(_ asset: MemoryItem.Asset, to item: MemoryItem) -> MemoryItem {
        var m = item
        m.assets.removeAll { $0.role == .document }
        m.assets.append(asset)
        return m
    }

    /// The key under which the owner's "allow remote content" choice for one HTML document is kept (vault `kv`).
    public static func remoteContentKey(memoryID: String) -> String { "doc.remote." + memoryID }

    public static func allowsRemoteContent(memoryID: String, in vault: Vault) -> Bool {
        ((try? vault.value(for: remoteContentKey(memoryID: memoryID))) ?? nil) == "1"
    }

    public static func setAllowsRemoteContent(_ on: Bool, memoryID: String, in vault: Vault) {
        try? vault.setValue(on ? "1" : "0", for: remoteContentKey(memoryID: memoryID))
    }

    /// The first lines a Peek shows: Markdown without its syntax, or the page text of an HTML document.
    public static func preview(_ content: String, format: DocumentFormat, maxLines: Int = 4, maxChars: Int = 280) -> String {
        let text: String
        switch format {
        case .markdown: text = MarkdownParser.plainText(MarkdownParser.parse(String(content.prefix(16_000))))
        case .html: text = HTMLPlain.text(String(content.prefix(64_000)))
        }
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return String(lines.prefix(maxLines).joined(separator: "\n").prefix(maxChars))
    }
}

/// Minimal HTML to text for previews and search (scripts, styles and tags removed, common entities decoded). The agent's own
/// `HTMLText` (HiAgent) is richer; HiCore cannot depend on it.
public enum HTMLPlain {
    private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive, .dotMatchesLineSeparators]) }
    private static let drop = re(#"<(script|style|noscript|template|head)\b[^>]*>.*?</\1\s*>|<!--.*?-->"#)
    private static let breaks = re(#"<(br|hr)\b[^>]*>|</(p|div|section|article|header|h[1-6]|tr|li|table|ul|ol|blockquote|pre)\s*>"#)
    private static let tags = re(#"<[^>]+>"#)
    private static let spaces = re(#"[ \t\x{00A0}]+"#)

    public static func text(_ html: String) -> String {
        var s = html
        for (r, t) in [(drop, " "), (breaks, "\n"), (tags, " ")] {
            s = r.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: t)
        }
        for (k, v) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] { s = s.replacingOccurrences(of: k, with: v) }
        s = spaces.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: " ")
        return s.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// The `<title>` of a page, if it has one.
    public static func title(_ html: String) -> String? {
        let r = re(#"<title[^>]*>(.*?)</title>"#)
        guard let m = r.firstMatch(in: html, range: NSRange(location: 0, length: (html as NSString).length)) else { return nil }
        let t = text((html as NSString).substring(with: m.range(at: 1))).replacingOccurrences(of: "\n", with: " ")
        return t.isEmpty ? nil : t
    }
}
