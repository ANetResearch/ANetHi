import HiCore
import HiDesign
import SwiftUI

/// Native Markdown rendering, document density (doc ux-v4/34 section 2, doc 36 "markdown"): headings, paragraphs, lists (nested, task
/// lists), quotes, code and tables that scroll sideways, rules, numbered sources and footnotes, images, videos and link cards.
/// Every text run is selectable; sizes come from the one style table (`MarkdownStyle`) and follow Dynamic Type; colours are `Color.sh`
/// tokens (light and dark). Top-level blocks are lazy under a ScrollView: a long report builds only what is on screen.
/// Links open in an in-app Safari view (`DocumentActions.open`); `[n]` citations of a Stage answer go to `markdownCitation`.
struct MarkdownBlocksView: View {
    let doc: MarkdownDocument
    let inline: InlineCache
    /// false inside a container that measures every child (a short preview, the Stage); true under a ScrollView.
    var lazy = true
    /// The container's side padding: a wide table scrolls out to the screen edge instead of being cut at the text margin.
    var bleed: CGFloat = 0

    @Environment(\.markdownCitation) private var onCitation

    var body: some View {
        Group {
            if lazy {
                LazyVStack(alignment: .leading, spacing: MarkdownStyle.blockGap) { blocks }
            } else {
                VStack(alignment: .leading, spacing: MarkdownStyle.blockGap) { blocks }
            }
        }
        .tint(Color.sh.foreground)
        .environment(\.openURL, OpenURLAction { url in
            if let n = MarkdownCitation.number(url) { onCitation?(n); return .handled }
            DocumentActions.open(url)
            return .handled
        })
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .environment(\.markdownBleed, bleed)
    }

    private var blocks: some View {
        ForEach(Array(doc.blocks.enumerated()), id: \.offset) { i, b in
            MDBlockView(block: b, inline: inline, first: i == 0)
        }
    }
}

extension EnvironmentValues {
    /// `MarkdownBlocksView.bleed`.
    @Entry var markdownBleed: CGFloat = 0
    /// Tapped `[n]` citation (a Stage answer's `hi-cite://n` links).
    @Entry var markdownCitation: ((Int) -> Void)? = nil
}

/// Inline Markdown parsed once per string (a scroll re-evaluates bodies). Warmed off the main actor before a document is shown.
nonisolated final class InlineCache: @unchecked Sendable {
    let references: [String: URL]
    let streaming: Bool
    private var map: [String: AttributedString] = [:]
    private let lock = NSLock()
    init(references: [String: URL], streaming: Bool = false) { self.references = references; self.streaming = streaming }

    func get(_ raw: String) -> AttributedString {
        if let a = lock.withLock({ map[raw] }) { return a }
        let a = MarkdownInline.attributed(raw, references: references, streaming: streaming)
        lock.withLock { map[raw] = a }
        return a
    }

    /// Parses every inline string of the first `limit` blocks (what the first screens show).
    func warm(_ blocks: [MDBlock], limit: Int = 60) {
        func walk(_ bs: ArraySlice<MDBlock>) {
            for b in bs {
                switch b {
                case .heading(_, let t), .paragraph(let t): _ = get(t)
                case .quote(let inner): walk(inner[...])
                case .list(_, _, let items): for it in items { walk(it.blocks[...]) }
                case .table(let t): for c in t.header + t.rows.flatMap({ $0 }) { _ = get(c) }
                case .sources(let s): for x in s { _ = get(x.text) }
                case .code, .rule, .media, .linkCard: break
                }
            }
        }
        walk(blocks.prefix(limit))
    }

    nonisolated(unsafe) private static let shared = NSCache<NSString, InlineCache>()

    /// One cache per text (and its extra references): the same answer rendered again, or a streaming answer's next frame for the
    /// same text, reuses its parsed lines.
    static func cached(for text: String, doc: MarkdownDocument, extra: [String: URL] = [:]) -> InlineCache {
        let key = "\(doc.streaming ? "s" : "d")\(extra.count)|\(text)" as NSString
        if let c = shared.object(forKey: key) { return c }
        let c = InlineCache(references: doc.references.merging(extra) { _, new in new }, streaming: doc.streaming)
        shared.setObject(c, forKey: key)
        return c
    }
}

/// A parsed document and its warm inline cache, built off the main actor.
nonisolated struct RenderedMarkdown: Sendable {
    let doc: MarkdownDocument
    let inline: InlineCache

    static func make(_ text: String) async -> RenderedMarkdown {
        await Task.detached(priority: .userInitiated) {
            let doc = MarkdownCache.shared.document(text)
            let cache = InlineCache(references: doc.references)
            cache.warm(doc.blocks)
            return RenderedMarkdown(doc: doc, inline: cache)
        }.value
    }
}

/// Model text with structure, rendered in place (not lazily): a structured Stage answer, a run's result, a record drawer, a task result.
/// Parsed once per text through `MarkdownCache`.
struct MarkdownTextBlocks: View {
    let text: String
    var streaming = false
    /// Chat-style text: a single newline is a line break.
    var hardBreaks = true
    var citationCount = 0

    var body: some View {
        let doc = MarkdownCache.shared.document(text, streaming: streaming, hardBreaks: hardBreaks)
        MarkdownBlocksView(doc: doc, inline: InlineCache.cached(for: (hardBreaks ? "h" : "c") + text, doc: doc, extra: MarkdownCitation.references(count: citationCount)),
                           lazy: false)
    }
}

// MARK: - Blocks

private struct MDBlockView: View {
    let block: MDBlock
    let inline: InlineCache
    var first = false
    var muted = false

    var body: some View {
        switch block {
        case .heading(let level, let t):
            MDText(inline.get(t), style: MarkdownStyle.heading(level))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, first ? 0 : MarkdownStyle.headingTop(level))
        case .paragraph(let t):
            MDText(inline.get(t), style: MarkdownStyle.style(muted ? .quote : .body))
        case .code(let lang, let t):
            MDCodeBlock(language: lang, text: t)
        case .quote(let inner):
            HStack(alignment: .top, spacing: 12) {
                Rectangle().fill(Color.sh.border).frame(width: MarkdownStyle.quoteRule)
                VStack(alignment: .leading, spacing: MarkdownStyle.blockGap - 4) {
                    ForEach(Array(inner.enumerated()), id: \.offset) { i, b in MDBlockView(block: b, inline: inline, first: i == 0, muted: true) }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        case .list(let ordered, let start, let items):
            MDList(ordered: ordered, start: start, items: items, inline: inline, muted: muted)
        case .table(let t):
            MDTableView(table: t, inline: inline)
        case .rule:
            ShSeparator().padding(.vertical, 4)
        case .sources(let s):
            MDSources(sources: s, inline: inline)
        case .media(let m):
            if m.kind == .video { MDVideoView(media: m) } else { MDImageView(media: m) }
        case .linkCard(let c):
            MDLinkCardView(card: c)
        }
    }
}

/// One run of inline text in a row of the style table (`MarkdownStyle`).
struct MDText: View {
    let text: AttributedString
    let style: MDStyle
    @Environment(\.dynamicTypeSize) private var dts

    init(_ text: AttributedString, style: MDStyle) { self.text = text; self.style = style }

    var body: some View {
        let script = HiScript.of(String(text.characters))
        return Text(MarkdownStyle.styled(text, base: style, size: dts, script: script))
            .mdStyle(style, script: script)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }
}

private struct MDCodeBlock: View {
    let language: String?
    let text: String
    var body: some View {
        let st = MarkdownStyle.style(.code)
        ScrollView(.horizontal) {
            Text(verbatim: text)
                .mdStyle(st, script: .latin)
                .fixedSize(horizontal: true, vertical: true)
                .textSelection(.enabled)
                .padding(MarkdownStyle.codePadding)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.sh.muted, in: .rect(cornerRadius: ShRadius.md))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(V4.docs("a11y.code") + (language.map { ", " + $0 } ?? ""))
        .accessibilityValue(text)
    }
}

private struct MDList: View {
    let ordered: Bool
    let start: Int
    let items: [MDListItem]
    let inline: InlineCache
    var muted = false
    @ScaledMetric(relativeTo: .body) private var numberWidth: CGFloat = 20

    var body: some View {
        let st = MarkdownStyle.style(muted ? .quote : .body)
        VStack(alignment: .leading, spacing: MarkdownStyle.listGap) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    marker(i, item, st)
                    VStack(alignment: .leading, spacing: MarkdownStyle.listGap) {
                        ForEach(Array(item.blocks.enumerated()), id: \.offset) { k, b in MDBlockView(block: b, inline: inline, first: k == 0, muted: muted) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func marker(_ i: Int, _ item: MDListItem, _ st: MDStyle) -> some View {
        if let done = item.task {
            ZStack {
                Icon(.stop, size: 16)
                if done { Icon(.check, size: 12) }
            }
            .foregroundStyle(done ? Color.sh.foreground : Color.sh.mutedForeground)
            .alignmentGuide(.firstTextBaseline) { d in d[.bottom] - 3 }
            .accessibilityLabel(V4.docs(done ? "a11y.task.done" : "a11y.task.open"))
        } else if ordered {
            Text(verbatim: "\(start + i).")
                .mdStyle(st).monospacedDigit()
                .foregroundStyle(Color.sh.mutedForeground)
                .frame(minWidth: numberWidth, alignment: .trailing)
        } else {
            Text(verbatim: "•").mdStyle(st).foregroundStyle(Color.sh.mutedForeground).frame(minWidth: 8)
        }
    }
}

/// A GFM table: header in Medium, hairline rules, columns sized from their text (max 240 pt, wrapping inside), scrolling sideways when
/// wider than the screen.
private struct MDTableView: View {
    let table: MDTable
    let inline: InlineCache
    @ScaledMetric(relativeTo: .footnote) private var unit: CGFloat = 1
    @Environment(\.markdownBleed) private var bleed
    @Environment(\.dynamicTypeSize) private var dts

    var body: some View {
        let widths = Self.columnWidths(table).map { $0 * unit }
        ScrollView(.horizontal) {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(table.header.enumerated()), id: \.offset) { c, h in cell(h, c, widths, header: true) }
                }
                rule(strong: true)
                ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { c, v in cell(v, c, widths, header: false) }
                    }
                    rule(strong: false)
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, bleed, for: .scrollContent)
        .padding(.horizontal, -bleed)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(V4.docs("a11y.table", table.rows.count))
    }

    private func cell(_ raw: String, _ c: Int, _ widths: [CGFloat], header: Bool) -> some View {
        let align: Alignment = switch c < table.align.count ? table.align[c] : .none { case .right: .trailing; case .center: .center; default: .leading }
        let st = MarkdownStyle.style(header ? .tableHeader : .table)
        return Text(MarkdownStyle.styled(inline.get(raw), base: st, size: dts, script: .of(raw)))
            .mdStyle(st, script: .of(raw))
            .multilineTextAlignment(align == .trailing ? .trailing : (align == .center ? .center : .leading))
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .frame(width: widths[min(c, widths.count - 1)], alignment: align)
            .padding(.vertical, 8)
            .padding(.trailing, c == table.header.count - 1 ? 0 : 16)
            .monospacedDigit()
    }

    private func rule(strong: Bool) -> some View {
        Rectangle().fill(Color.sh.border).frame(height: strong ? 1 : 0.5)   // outside a GridRow: spans every column
    }

    /// Width per column from the longest cell (CJK counts double), 56 to 240 pt at the default size.
    static func columnWidths(_ t: MDTable) -> [CGFloat] {
        (0..<t.header.count).map { c in
            let cells = [t.header[c]] + t.rows.map { c < $0.count ? $0[c] : "" }
            let longest = cells.map { s in MarkdownInline.plain(s).reduce(0) { $0 + (Glyph.isWide($1) ? 2 : 1) } }.max() ?? 0
            return min(240, max(56, CGFloat(longest) * 7.2 + 4))
        }
    }
}

private struct MDSources: View {
    let sources: [MDSource]
    let inline: InlineCache
    var body: some View {
        let fig = MarkdownStyle.style(.figure)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(sources.enumerated()), id: \.offset) { _, s in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: "[\(s.number)]").mdStyle(fig, script: .latin)
                    MDText(inline.get(s.text), style: MarkdownStyle.style(.caption))
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(V4.docs("a11y.sources"))
    }
}

private enum Glyph {
    static func isWide(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return v >= 0x1100 && ((0x2E80...0xA4CF).contains(v) || (0xAC00...0xD7A3).contains(v) || (0xF900...0xFAFF).contains(v) || (0xFF00...0xFF60).contains(v))
    }
}
