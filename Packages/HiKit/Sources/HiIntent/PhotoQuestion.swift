import Foundation

// Public API (intent spec §7.1, round 6 owner item 3: "a photo just kept it without understanding"):
//   PhotoQuestion.asks(text:kinds:)   a photo or screenshot with no words is never routed (never silently kept): Hi asks first.
//   PhotoFindings                     what was understood on the device (OCR, scenes, barcode link / code, document, face count).
//   PhotoQuestion.suggestions(for:)   the 2-3 answers offered under the question, derived from the findings.
//   PhotoQuestion.seen(_:)            the one short thing Hi says it saw (a link's host, "a receipt", the first line of text, ...).
// Pure and tested (`PhotoQuestionTests`); Vision runs in the app (`MediaAnalyzer`).

/// One answer offered under the question. The app turns each into an action through the router (`NoteSession+PhotoQuestion`).
public enum PhotoSuggestion: String, Sendable, CaseIterable, Hashable {
    /// Open the http(s) link from a QR code (or a lone link in the text); the photo is kept with the link.
    case openLink
    /// Keep a receipt or a photographed document, marked as one.
    case keepDocument
    /// Keep the recognised text as the note, with the photo.
    case keepText
    /// Keep the photo as it is.
    case keep
    /// Ask about it: the composer opens with Chat chosen; the question goes with the photo's text and scene.
    case ask
    /// Remind me: the composer opens with "Remind me" written, for the owner to say when.
    case remind
}

/// What Hi says it saw, at most one thing (Fukasawa: little text).
public enum PhotoSeen: Sendable, Equatable {
    case link(host: String)
    case receipt
    case document
    /// The first line of the recognised text, shortened.
    case text(String)
    case people(Int)
    case scene(SceneKind)
}

/// What was understood in one image, on the device.
public struct PhotoFindings: Sendable, Equatable {
    public var text: String
    public var scenes: [SceneKind]
    /// An http(s) link: from a QR / barcode, or the only thing the text says.
    public var link: URL?
    public var faces: Int
    public var document: Bool
    public var isScreenshot: Bool

    public init(text: String = "", scenes: [SceneKind] = [], link: URL? = nil, faces: Int = 0, document: Bool = false, isScreenshot: Bool = false) {
        self.text = text; self.scenes = scenes; self.link = link; self.faces = faces; self.document = document; self.isScreenshot = isScreenshot
    }

    /// From the signals cached on the attachment. A barcode that is not a link counts as text (a code worth keeping).
    public init(signals: MediaSignals, isScreenshot: Bool) {
        let links = signals.codes.compactMap(PhotoQuestion.webURL)
        let others = signals.codes.filter { PhotoQuestion.webURL($0) == nil }
        let text = MediaOCR.join([signals.ocr] + others)
        self.init(text: text, scenes: signals.scene, link: links.first ?? PhotoQuestion.loneLink(in: signals.ocr),
                  faces: signals.faces, document: signals.document, isScreenshot: isScreenshot)
    }

    var lines: [String] { MediaOCR.lines(text) }

    /// Enough text to be worth keeping as text. A screenshot: any line. A photo: a sign's single word or a logo on a mug is not
    /// "text"; two lines, or one line of at least 12 letters, is.
    public var hasText: Bool {
        let ls = lines
        guard !ls.isEmpty else { return false }
        if isScreenshot { return true }
        let letters = ls.joined().filter { !$0.isWhitespace && !$0.isPunctuation }.count
        return (ls.count >= 2 && letters >= 8) || letters >= 12
    }

    public var isReceipt: Bool { scenes.contains(.receipt) }

    /// A photographed document: Vision found its outline and there is text on it, or the classifier says document and there is text.
    /// A screenshot is never "a document" (its whole frame is a page); a receipt screenshot still is a receipt.
    public var isDocument: Bool {
        guard !isScreenshot, hasText else { return false }
        return document || scenes.contains(.document)
    }
}

public enum PhotoQuestion {
    /// The question is asked instead of routing: no words, and at least one photo or screenshot. A hand-picked mode is a decision
    /// and is not asked about (the caller checks that). Video, audio, files and links without words keep their old rule (note).
    public static func asks(text: String, kinds: [AttachmentKind]) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && kinds.contains { $0 == .image || $0 == .screenshot }
    }

    /// 2-3 answers, most likely first. Every set has one way to keep.
    public static func suggestions(for f: PhotoFindings) -> [PhotoSuggestion] {
        if f.link != nil { return [.openLink, .keep, .ask] }
        if f.isReceipt || f.isDocument { return [.keepDocument, .ask, .remind] }
        if f.hasText { return [.keepText, .ask, .remind] }
        return [.keep, .ask]
    }

    /// Several photos at once: the first one with something to say decides (links before receipts before text before nothing).
    public static func suggestions(for all: [PhotoFindings]) -> [PhotoSuggestion] {
        guard let f = lead(all) else { return [.keep, .ask] }
        return suggestions(for: f)
    }

    static func lead(_ all: [PhotoFindings]) -> PhotoFindings? {
        all.first { $0.link != nil } ?? all.first { $0.isReceipt || $0.isDocument } ?? all.first { $0.hasText } ?? all.first
    }

    /// The one thing Hi says it saw; nil when nothing was found (the question stands alone).
    public static func seen(_ all: [PhotoFindings]) -> PhotoSeen? {
        guard let f = lead(all) else { return nil }
        if let l = f.link { return .link(host: AttachmentMapping.linkLabel(url: l)) }
        if f.isReceipt { return .receipt }
        if f.isDocument { return .document }
        if f.hasText, let first = headline(f.lines) { return .text(shorten(first, to: 28)) }
        if f.faces > 0 { return .people(f.faces) }
        for s in f.scenes where [.food, .place, .product].contains(s) { return .scene(s) }
        return nil
    }

    /// The text that "Keep the text" keeps: all lines, in order.
    public static func keptText(_ all: [PhotoFindings]) -> String {
        MediaOCR.join(all.map(\.text))
    }

    /// The link that "Open the link" opens.
    public static func link(_ all: [PhotoFindings]) -> URL? { all.compactMap(\.link).first }

    // MARK: helpers

    /// Only http and https: a QR code can carry any scheme (tel:, a custom app scheme); those are kept as text, never opened.
    public static func webURL(_ s: String) -> URL? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: t), let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https", let host = u.host, host.contains(".") else { return nil }
        return u
    }

    /// The text is one short line that is a link ("example.com/menu" under a QR code, a URL screenshot).
    static func loneLink(in ocr: String) -> URL? {
        let ls = MediaOCR.lines(ocr)
        guard ls.count == 1, let l = ls.first, !l.contains(" ") else { return nil }
        if let u = webURL(l) { return u }
        let looksLikeDomain = l.range(of: #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}(/\S*)?$"#, options: .regularExpression) != nil
        return looksLikeDomain ? webURL("https://" + l) : nil
    }

    /// The line that says what the text is about: the first with a few letters (a screenshot starts with the status bar's "9:41").
    static func headline(_ lines: [String]) -> String? {
        lines.first { $0.filter(\.isLetter).count >= 4 } ?? lines.first
    }

    static func shorten(_ s: String, to n: Int) -> String {
        s.count <= n ? s : String(s.prefix(n - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }
}
