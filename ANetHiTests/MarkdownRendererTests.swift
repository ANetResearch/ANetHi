import Foundation
import SwiftUI
import Testing
import HiCore
@testable import ANetHi

/// The rich-text renderer (doc ux-v4/36 "markdown"): the one style table stays on the type scale, inline runs map to fonts, media
/// resolve only where they may, the remote session shares nothing, and real layouts of answers, streaming prefixes and a report.
@MainActor
@Suite struct MarkdownRendererTests {
    // MARK: style table

    @Test func everyStyleIsOnTheScaleWithTwoWeights() {
        for r in MDRole.allCases {
            let s = MarkdownStyle.style(r)
            #expect(MarkdownStyle.scale.contains(s.size), "\(r) = \(s.size)")
            #expect(["Geist-Regular", "Geist-Medium", "GeistMono-Regular", "GeistMono-Medium"].contains(s.face), "\(r)")
        }
        #expect(MarkdownStyle.heading(1).size == 22 && MarkdownStyle.heading(2).size == 17 && MarkdownStyle.heading(3).size == 15)
        #expect(MarkdownStyle.style(.body).size == 17 && MarkdownStyle.style(.code).size == 12 && MarkdownStyle.style(.table).size == 13)
        #expect(MarkdownStyle.stepDown(.body) == .callout && MarkdownStyle.stepDown(.display) == .title && MarkdownStyle.stepDown(.meta) == .meta)
        // Rows are HiType roles (doc 35): the table names no size of its own.
        #expect(MarkdownStyle.heading(1).role == .title && MarkdownStyle.style(.code).role == .meta && MarkdownStyle.style(.code).lineBox == 18)
        #expect(MarkdownStyle.style(.body).code.role == .callout && MarkdownStyle.style(.body).code.mono)
    }

    @Test func inlineRunsMapToFontsAndCitationsLinkToTheStage() {
        let refs = MarkdownCitation.references(count: 2)
        let a = MarkdownInline.attributed("**b** *i* `c` [t](https://x.example.com) [2]", references: refs)
        let styled = MarkdownStyle.styled(a, base: MarkdownStyle.style(.body))
        #expect(styled.runs.filter { $0.font != nil }.count >= 4, "strong, emphasis, code, link and citation get their own font")
        #expect(styled.runs.contains { $0.backgroundColor != nil }, "code sits on the muted ground")
        let cite = a.runs.compactMap(\.link).last
        #expect(cite.flatMap(MarkdownCitation.number) == 2)
        let rows = MarkdownStyle.styled(a, base: MarkdownStyle.style(.body), links: false)
        #expect(rows.runs.allSatisfy { $0.link == nil }, "inline density inside a row: links are not live")
    }

    // MARK: media

    @Test func mediaResolveOnlyWhereTheyMay() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("md-media-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("docs"), withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: root.appendingPathComponent("docs/a.png"))
        let agent = MarkdownMediaContext(origin: .agent, filesRoot: root)
        let owner = MarkdownMediaContext(origin: .owner, filesRoot: root)
        func r(_ s: String, _ c: MarkdownMediaContext = agent) -> MediaSource { MediaSource.resolve(URL(string: s), c) }

        #expect(r("https://cdn.example.com/a.png") == .remote(URL(string: "https://cdn.example.com/a.png")!))
        #expect(r("https://cdn.example.com/a.png", owner) == .blocked, "the owner's own text never fetches")
        #expect(r("http://cdn.example.com/a.png") == .blocked, "https only")
        #expect(r("javascript:alert(1)") == .blocked)
        #expect(r("anethi://open") == .blocked)
        if case .local(let u) = r("docs/a.png") { #expect(u.lastPathComponent == "a.png") } else { Issue.record("a vault path loads") }
        if case .local = r("vault:docs/a.png") {} else { Issue.record("vault: URLs load") }
        if case .local = r("docs/a.png", owner) {} else { Issue.record("local files are fine for the owner too") }
        #expect(r("../../etc/hosts") == .blocked, "no escape from the files area")
        #expect(r("docs/../../x.png") == .blocked)
        #expect(r("file:///etc/hosts") == .blocked)
        #expect(r("docs/missing.png") == .blocked)
        #expect(MediaSource.resolve(URL(string: "docs/a.png"), MarkdownMediaContext(origin: .agent, filesRoot: nil)) == .blocked)
        if case .data(let d) = r("data:image/png;base64,AQID") { #expect(d == Data([1, 2, 3])) } else { Issue.record("data: images decode") }
        #expect(r("data:text/html;base64,AQID") == .blocked)
    }

    @Test func theRemoteSessionSharesNothing() {
        let c = MediaLoader.configuration()
        #expect(c.httpCookieStorage == nil)
        #expect(c.httpShouldSetCookies == false)
        #expect(c.httpCookieAcceptPolicy == .never)
        #expect(c.urlCache == nil)
        #expect(c.urlCredentialStorage == nil)
        #expect(c.requestCachePolicy == .reloadIgnoringLocalCacheData)
        let headers = (c.httpAdditionalHeaders as? [String: String]) ?? [:]
        #expect(headers["Referer"] == nil && headers["Cookie"] == nil && headers["User-Agent"] == nil)
    }

    // MARK: layout

    private func height(_ v: some View, width: CGFloat = 390) -> CGFloat {
        let r = ImageRenderer(content: v.frame(width: width).environment(\.markdownMedia, MarkdownMediaContext(origin: .owner, filesRoot: nil)))
        r.scale = 1
        return r.uiImage?.size.height ?? 0
    }

    @Test func aReportLaysOutAllItsBlocks() {
        let doc = MarkdownDocument(parsing: MarkdownScenes.reportEN)
        let kinds = Set(doc.blocks.map { b -> String in
            switch b { case .media(let m): m.kind.rawValue; case .linkCard: "card"; case .table: "table"; case .code: "code"; default: "text" }
        })
        #expect(kinds == ["image", "video", "card", "table", "code", "text"])
        let h = height(MarkdownBlocksView(doc: doc, inline: InlineCache(references: doc.references), lazy: false))
        #expect(h > 900, "a report with an image, a video, a table and code is long: \(h)")
    }

    @Test func streamingPrefixesGrowWithoutJumpingBack() {
        let full = MarkdownScenes.rich
        var last: CGFloat = 0
        var drops = 0
        for n in stride(from: 8, through: full.count, by: 12) {
            let h = height(MarkdownTextBlocks(text: String(full.prefix(n)), streaming: true, hardBreaks: false, citationCount: 2))
            if h + 30 < last { drops += 1 }
            last = max(last, h)
        }
        #expect(drops == 0, "a streaming answer only grows (no block appears and then vanishes)")
    }

    @Test func aShortAnswerIsOneFlowingParagraphWithStyles() throws {
        let (m, structured) = AnswerBody.markup(MarkdownScenes.short, citationCount: 2, streaming: false)
        #expect(!structured)
        #expect(!m.plain.contains("*") && !m.plain.contains("`"))
        #expect(m.spans.values.contains { $0.strong } && m.spans.values.contains { $0.emphasis } && m.spans.values.contains { $0.code })
        let (r, rich) = AnswerBody.markup(MarkdownScenes.rich, citationCount: 2, streaming: false)
        #expect(rich)
        #expect(!r.plain.contains("**") && !r.plain.contains("| ---"), "copy / VoiceOver text of a structured answer is plain")
    }
}
