import HiCore
import HiDesign
import SwiftUI

// Model text outside the document reader (doc ux-v4/36 "markdown" 1): the inline density for rows and short lines, the Stage's answer
// body (flowing words with styles, or the document renderer when the answer has structure), and Stage-size text with inline styles.

/// Inline density: history rows, card lines, record titles. Emphasis, code and links keep their look (links are not live here: the row
/// itself is the button); headings, list markers and table pipes are flattened, never shown raw.
struct MarkdownLineText: View {
    let markdown: String
    var style: MDStyle
    var lineLimit: Int?
    var streaming = false

    init(_ markdown: String, style: MDStyle, lineLimit: Int? = nil, streaming: Bool = false) {
        self.markdown = markdown; self.style = style; self.lineLimit = lineLimit; self.streaming = streaming
    }

    var body: some View {
        Text(MarkdownStyle.styled(CompactCache.get(markdown, streaming: streaming), base: style, links: false))
            .font(style.font)
            .lineSpacing(style.lineSpacing)
            .foregroundStyle(style.ink)
            .lineLimit(lineLimit)
            .multilineTextAlignment(.leading)
    }
}

/// `MarkdownPlain.compact` results by text (rows re-render while scrolling).
enum CompactCache {
    private final class Box { let value: AttributedString; init(_ v: AttributedString) { value = v } }
    nonisolated(unsafe) private static let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 400; return c }()

    static func get(_ text: String, streaming: Bool = false) -> AttributedString {
        guard MarkdownPlain.hasMarkup(text) else { return AttributedString(text) }
        let key = ((streaming ? "s" : "d") + text) as NSString
        if let b = cache.object(forKey: key) { return b.value }
        let v = MarkdownPlain.compact(text, streaming: streaming)
        cache.setObject(Box(v), forKey: key)
        return v
    }
}

/// Stage-size text with inline Markdown (a run's question, a short result, an approval line): the Stage's face and line box, emphasis /
/// code / links styled, block markers flattened.
struct StageMarkdownText: View {
    let markdown: String
    var size: StageSize = .stage
    var muted = false
    var streaming = false

    var body: some View {
        let base = MDStyle(size: size.points, textStyle: size.textStyle, medium: size.weightFace.contains("Medium"), muted: muted)
        Text(MarkdownStyle.styled(CompactCache.get(markdown, streaming: streaming), base: base))
            .font(HiStageFont.font(size))
            .tracking(size.points * size.trackingEm)
            .lineSpacing(size.leading - size.points * 1.2)
            .foregroundStyle(muted ? Color.sh.mutedForeground : Color.sh.foreground)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .tint(Color.sh.foreground)
            .environment(\.openURL, OpenURLAction { url in DocumentActions.open(url); return .handled })
    }
}

/// Model text that may be a short line or a structured result: the document renderer when it has structure (lists, tables, headings,
/// code, media), else Stage-size text. Used for a run's result.
struct StageResultText: View {
    let markdown: String
    var size: StageSize
    var streaming = false

    var body: some View {
        if AnswerMarkup.isStructured(markdown: markdown, streaming: streaming) {
            MarkdownTextBlocks(text: markdown, streaming: streaming, hardBreaks: true)
                .textSelection(.enabled)
        } else {
            StageMarkdownText(markdown: markdown, size: size, streaming: streaming)
                .textSelection(.enabled)
        }
    }
}

/// The Stage answer's body (doc 36 "markdown" 1 and 3): paragraphs flow word by word with their styles and citation markers
/// (`HiFlowText`); an answer with structure is rendered as a document, its `[n]` citations tappable. While streaming, both paths parse
/// the settled prefix (open constructs held), so no raw marker flashes.
struct AnswerBody: View {
    let text: String
    let markup: AnswerMarkup
    let structured: Bool
    let size: StageSize
    let streaming: Bool
    let citationCount: Int
    var selected: Int?
    var markerLabel: (Int) -> String = { "\($0)" }
    var onMarker: (_ occurrence: Int, _ display: Int) -> Void = { _, _ in }
    /// A tapped `[n]` in a structured answer (n counts from 1, as written).
    var onCitation: (Int) -> Void = { _ in }

    var body: some View {
        if structured {
            MarkdownTextBlocks(text: text, streaming: streaming, hardBreaks: false, citationCount: citationCount)
                .environment(\.markdownCitation, onCitation)
                .accessibilityIdentifier("stage.answer.document")
        } else {
            HiFlowText(markup: markup, size: size, selected: selected, markerLabel: markerLabel, onMarker: onMarker, animatesArrival: streaming)
        }
    }

    /// The answer's markup: its Markdown when it is only paragraphs, else the plain text (for markers, copy and VoiceOver).
    static func markup(_ text: String, citationCount: Int, streaming: Bool) -> (AnswerMarkup, structured: Bool) {
        if let m = AnswerMarkup.parse(markdown: text, citationCount: citationCount, streaming: streaming) { return (m, false) }
        return (AnswerMarkup.parse(MarkdownPlain.text(text), citationCount: citationCount), true)
    }
}

/// Inline Markdown on one word of the Stage's flowing answer (`HiFlowText`): strong = Medium (SemiBold on the Medium Stage sizes),
/// emphasis = italic, code = Geist Mono a step down on a muted ground, links = Medium and tappable (Safari view).
struct StageSpanStyle: ViewModifier {
    let span: AnswerSpan?

    static func font(_ s: AnswerSpan, _ size: StageSize) -> Font {
        let pts = CGFloat(size.points)
        if s.code { return .custom("GeistMono-Regular", size: MarkdownStyle.stepDown(pts), relativeTo: size.textStyle) }
        let baseMedium = size.weightFace.contains("Medium")
        let face = s.strong || s.link != nil ? (baseMedium ? "Geist-SemiBold" : "Geist-Medium") : size.weightFace
        return s.emphasis ? MarkdownStyle.oblique(face: face, size: pts, textStyle: size.textStyle) : .custom(face, size: pts, relativeTo: size.textStyle)
    }

    func body(content: Content) -> some View {
        if let span, span.code {
            content.padding(.horizontal, 2).background(Color.sh.muted, in: .rect(cornerRadius: 4))
        } else if let url = span?.link {
            Button { DocumentActions.open(url) } label: { content.contentShape(.rect) }.buttonStyle(.plain).accessibilityAddTraits(.isLink)
        } else {
            content
        }
    }
}
