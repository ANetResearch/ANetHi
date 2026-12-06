import Foundation
import Testing
@testable import HiCore

/// Round 7 (doc ux-v4/36 "markdown"): the in-repo inline parser (CJK emphasis, links, images, footnotes), mixed media blocks,
/// streaming prefixes that never show raw markers, the inline / plain densities, the cache and the Stage's styled tokens.
@Suite struct MarkdownRenderTests {
    func blocks(_ s: String) -> [MDBlock] { MarkdownParser.parse(s) }
    func runs(_ a: AttributedString) -> [(String, InlinePresentationIntent)] {
        a.runs.map { (String(a[$0.range].characters), $0.inlinePresentationIntent ?? []) }
    }
    func strong(_ a: AttributedString) -> [String] { runs(a).filter { $0.1.contains(.stronglyEmphasized) }.map(\.0) }

    // MARK: inline: CommonMark-ish fixtures

    @Test func cjkEmphasisNextToPunctuationAndLetters() {
        // Naive CommonMark parsers leave these raw: the closing ** sits between CJK punctuation and a CJK letter.
        let cases: [(String, String, String)] = [
            ("**康冠科技**的营收", "康冠科技", "康冠科技的营收"),
            ("**康冠科技（001308）**的营收", "康冠科技（001308）", "康冠科技（001308）的营收"),
            ("主营**「智能交互平板」**业务", "「智能交互平板」", "主营「智能交互平板」业务"),
            ("毛利率为**16.4%**，同比下降", "16.4%", "毛利率为16.4%，同比下降"),
            ("见**附表 2**。", "附表 2", "见附表 2。"),
            ("**Revenue** grew", "Revenue", "Revenue grew"),
        ]
        for (src, bold, plain) in cases {
            let a = MarkdownInline.attributed(src)
            #expect(strong(a) == [bold], "\(src)")
            #expect(String(a.characters) == plain, "\(src)")
        }
        let em = MarkdownInline.attributed("这是*重点*内容")
        #expect(runs(em).first { $0.1.contains(.emphasized) }?.0 == "重点")
    }

    @Test func emphasisRulesThatMustStayLiteral() {
        #expect(MarkdownInline.plain("5 * 3 * 2") == "5 * 3 * 2", "spaces on both sides: not emphasis")
        #expect(MarkdownInline.plain("snake_case_name") == "snake_case_name", "intraword underscores stay")
        #expect(MarkdownInline.plain("价格10~20元，30~40元") == "价格10~20元，30~40元", "a single tilde is a range, not strikethrough")
        #expect(MarkdownInline.plain("a ** b") == "a ** b")
        #expect(MarkdownInline.plain("\\*not\\*") == "*not*", "escapes")
        let nested = MarkdownInline.attributed("***both*** and **bold *inner* bold**")
        #expect(runs(nested).first { $0.0 == "both" }?.1 == [.stronglyEmphasized, .emphasized])
        #expect(runs(nested).first { $0.0 == "inner" }?.1 == [.stronglyEmphasized, .emphasized])
        #expect(MarkdownInline.plain("~~gone~~ kept") == "gone kept")
    }

    @Test func codeSpansLinksAutolinksAndEntities() {
        let a = MarkdownInline.attributed("`a **b**` [t **x**](https://e.example.com/p_(1)) <https://auto.example.com> &amp; &#x4E2D; see https://w.example.com/x).")
        #expect(runs(a).first { $0.1.contains(.code) }?.0 == "a **b**")
        let links = a.runs.compactMap { r in r.link.map { (String(a[r.range].characters), $0.absoluteString) } }
        #expect(links.map(\.1) == ["https://e.example.com/p_(1)", "https://e.example.com/p_(1)", "https://auto.example.com", "https://w.example.com/x"])
        #expect(String(a.characters).contains("& 中 see"))
        #expect(String(a.characters).hasSuffix("https://w.example.com/x)."), "an unbalanced ) after a bare URL is text")
        let cjk = MarkdownInline.attributed("详见https://a.example.com/r的报告")
        #expect(cjk.runs.compactMap(\.link).map(\.absoluteString) == ["https://a.example.com/r"], "a bare URL stops at CJK text")
    }

    @Test func inlineHTMLAndBreaks() {
        #expect(MarkdownInline.plain("a<br>b<br/>c") == "a\nb\nc")
        #expect(MarkdownInline.plain("<b>bold</b> <sup>2</sup> x < y > z") == "bold 2 x < y > z")
    }

    @Test func imagesInlineCarryTheirURLAndAltText() {
        let a = MarkdownInline.attributed("chart: ![营收 *2025*](charts/rev.png)")
        #expect(String(a.characters) == "chart: 营收 2025")
        #expect(a.runs.compactMap(\.imageURL).map(\.relativeString) == ["charts/rev.png"])
    }

    @Test func footnotesAreSourcesAndReferencesLinkToThem() {
        let doc = MarkdownDocument(parsing: "Growth was strong[^1] and margins held[^note].\n\n[^1]: Annual report, https://ir.example.com/a\n[^note]: Analyst call")
        guard case .sources(let s) = doc.blocks.last else { Issue.record("\(doc.blocks)"); return }
        #expect(s.map(\.number) == [1, 2])
        #expect(s[0].url?.absoluteString == "https://ir.example.com/a")
        guard case .paragraph(let p) = doc.blocks.first else { Issue.record("\(doc.blocks)"); return }
        let a = MarkdownInline.attributed(p, references: doc.references)
        #expect(String(a.characters) == "Growth was strong[1] and margins held[note].")
        #expect(a.runs.compactMap(\.link).map(\.absoluteString) == ["https://ir.example.com/a"])
    }

    // MARK: blocks: lists, tables, media, cards

    @Test func nestedListsThreeLevelsAndTasks() {
        let b = blocks("- a\n  - b\n    - c\n- [x] **done**\n1. one\n   1. one.one")
        guard case .list(false, _, let items) = b.first else { Issue.record("\(b)"); return }
        #expect(items.count == 2)
        guard case .list(false, _, let l2) = items[0].blocks.last, case .list(false, _, let l3) = l2[0].blocks.last else { Issue.record("\(items)"); return }
        #expect(l3[0].blocks == [.paragraph("c")])
        #expect(items[1].task == true)
        guard case .list(true, 1, let o) = b.last, case .list(true, 1, _) = o[0].blocks.last else { Issue.record("\(b)"); return }
    }

    @Test func tablesKeepInlineMarkupInCells() {
        let b = blocks("| 公司 | 营收 |\n|---|---:|\n| **康冠科技** | 150 |")
        guard case .table(let t) = b.first else { Issue.record("\(b)"); return }
        #expect(t.rows == [["**康冠科技**", "150"]])
        #expect(strong(MarkdownInline.attributed(t.rows[0][0])) == ["康冠科技"])
    }

    @Test func imagesAndVideosBecomeMediaBlocksInPlace() {
        let b = blocks("Before ![Revenue chart](https://cdn.example.com/rev.png \"FY25\") after.\n\n![clip](files/docs/demo.mp4)\n\n<video src=\"https://v.example.com/a.mov\" poster=\"https://v.example.com/a.jpg\" title=\"Demo\"></video>")
        #expect(b.count == 5)
        #expect(b[0] == .paragraph("Before"))
        #expect(b[1] == .media(MDMedia(kind: .image, url: URL(string: "https://cdn.example.com/rev.png"), alt: "Revenue chart", title: "FY25")))
        #expect(b[2] == .paragraph("after."))
        #expect(b[3] == .media(MDMedia(kind: .video, url: URL(string: "files/docs/demo.mp4"), alt: "clip")))
        #expect(b[4] == .media(MDMedia(kind: .video, url: URL(string: "https://v.example.com/a.mov"), alt: "Demo", title: "Demo", poster: URL(string: "https://v.example.com/a.jpg"))))
        let html = blocks("<figure>\n<img src=\"https://c.example.com/x.jpg\" alt=\"X\">\n<figcaption>Caption</figcaption>\n</figure>")
        #expect(html == [.media(MDMedia(kind: .image, url: URL(string: "https://c.example.com/x.jpg"), alt: "X")), .paragraph("Caption")])
        #expect(blocks("`![not](an.png)`") == [.paragraph("`![not](an.png)`")], "code spans are left alone")
    }

    @Test func aBareURLOnItsOwnLineIsALinkCardOrMedia() {
        let b = blocks("Read this:\nhttps://news.example.com/story?id=1\nand this.\n\n<https://a.example.com>\n\nhttps://v.example.com/clip.mp4\n\n[Launch video](https://v.example.com/launch.m3u8)")
        #expect(b == [.paragraph("Read this:"), .linkCard(MDLinkCard(url: URL(string: "https://news.example.com/story?id=1")!)), .paragraph("and this."),
                      .linkCard(MDLinkCard(url: URL(string: "https://a.example.com")!)),
                      .media(MDMedia(kind: .video, url: URL(string: "https://v.example.com/clip.mp4"))),
                      .media(MDMedia(kind: .video, url: URL(string: "https://v.example.com/launch.m3u8"), alt: "Launch video", title: "Launch video"))])
        // Under a Sources heading and inside list items a bare URL stays a source line.
        let s = MarkdownDocument(parsing: "## Sources\n\nhttps://a.example.com/1\n\n1. https://b.example.com/2")
        #expect(!s.blocks.contains { if case .linkCard = $0 { true } else { false } })
        #expect(s.references["1"]?.absoluteString == "https://b.example.com/2")
    }

    // MARK: streaming

    static let streamFixture = """
    ## 结论

    **康冠科技（001308）**的营收增长 *9.5%*，详见[年报](https://ir.example.com/a)与 `表 1` [1]。

    | 指标 | 2024 | 2025 |
    | :--- | ---: | ---: |
    | 营收 | 137 | 150 |

    - 面板价格 ~~上涨~~ 回落
      - 已对冲 **40%**
    1. 汇率

    > 引用 **重点**

    ```
    growth = 0.095
    ```

    ![图](https://cdn.example.com/a.png)

    https://news.example.com/x
    """

    /// Everything a reader would see (code blocks excluded), parsed as a streaming prefix.
    func visible(_ doc: MarkdownDocument) -> [String] {
        var out: [String] = []
        func t(_ s: String) -> String { String(MarkdownInline.attributed(s, references: doc.references, streaming: doc.streaming).characters) }
        func walk(_ bs: [MDBlock]) {
            for b in bs {
                switch b {
                case .heading(_, let s), .paragraph(let s): out.append(t(s))
                case .quote(let inner): walk(inner)
                case .list(_, _, let items): for i in items { walk(i.blocks) }
                case .table(let tb): out += (tb.header + tb.rows.flatMap { $0 }).map(t)
                case .sources(let s): out += s.map { t($0.text) }
                case .code, .rule, .media, .linkCard: break
                }
            }
        }
        walk(doc.blocks)
        return out
    }

    @Test func everyStreamingPrefixShowsNoRawMarkers() {
        let full = Self.streamFixture
        var prefix = ""
        for c in full {
            prefix.append(c)
            let doc = MarkdownDocument(parsing: prefix, streaming: true)
            for line in visible(doc) {
                for bad in ["**", "~~", "](", "![", "`", "[年", "<", " *", " ~"] {
                    #expect(!line.contains(bad), "prefix \(prefix.count): \"\(line)\" shows \(bad)")
                }
                for start in ["#", "|", "- ", "> ", "1."] {
                    #expect(!line.hasPrefix(start), "prefix \(prefix.count): \"\(line)\" starts with \(start)")
                }
                #expect(line != "*" && line != "-" && line != "--", "prefix \(prefix.count): a lone marker")
            }
            // A table appears only once its delimiter row is there, never as a paragraph of pipes.
            for case .paragraph(let p) in doc.blocks { #expect(!p.hasPrefix("|"), "prefix \(prefix.count)") }
        }
        // The finished text renders everything.
        let done = MarkdownDocument(parsing: full)
        #expect(done.blocks.contains { if case .table = $0 { true } else { false } })
        #expect(done.blocks.contains { if case .media = $0 { true } else { false } })
        #expect(done.blocks.last == .linkCard(MDLinkCard(url: URL(string: "https://news.example.com/x")!)))
    }

    @Test func streamingHoldsOpenConstructsAndShowsTheirTextWithoutMarkers() {
        #expect(MarkdownInline.plain("营收 **康冠", streaming: true) == "营收 康冠")
        #expect(MarkdownInline.plain("see [the annual report](https://ir.exa", streaming: true) == "see the annual report")
        #expect(MarkdownInline.plain("chart ![rev](https://cdn.exa", streaming: true) == "chart ")
        #expect(MarkdownInline.plain("cites [1", streaming: true) == "cites ")
        #expect(MarkdownInline.plain("run `swift te", streaming: true) == "run swift te")
        #expect(MarkdownInline.plain("a <https://x.exa", streaming: true) == "a ")
        // Closed, the same text is styled, and the visible characters only grew.
        #expect(MarkdownInline.plain("营收 **康冠科技**", streaming: true) == "营收 康冠科技")
        // Not streaming: an unclosed opener is literal (CommonMark).
        #expect(MarkdownInline.plain("营收 **康冠") == "营收 **康冠")
        // Block level: a heading marker, a list marker and a table header wait for the rest of their line.
        #expect(MarkdownDocument(parsing: "Intro\n\n##", streaming: true).blocks == [.paragraph("Intro")])
        #expect(MarkdownDocument(parsing: "Intro\n\n| a | b |\n| --", streaming: true).blocks == [.paragraph("Intro")])
        #expect(MarkdownDocument(parsing: "Intro\n\n```swift\n", streaming: true).blocks == [.paragraph("Intro")])
        if case .code(_, let t)? = MarkdownDocument(parsing: "```swift\nlet a = 1\nlet b", streaming: true).blocks.first { #expect(t == "let a = 1\nlet b") }
        else { Issue.record("an open fence shows its code as it arrives") }
    }

    // MARK: densities

    @Test func plainLineAndCompact() {
        let md = "# 康冠科技\n\n**营收** 增长 9.5% [年报](https://a.example.com)。\n\n- 面板\n- 汇率\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n![chart](x.png)"
        #expect(MarkdownPlain.text(md) == "康冠科技\n营收 增长 9.5% 年报。\n- 面板\n- 汇率\na | b\n1 | 2\nchart")
        #expect(MarkdownPlain.line(md, limit: 12) == "康冠科技 营收 增长…")
        #expect(MarkdownPlain.line("Done.\n\n**Saved** the report to *Notes*.") == "Done. Saved the report to Notes.")
        let c = MarkdownPlain.compact(md)
        #expect(String(c.characters) == "康冠科技\n营收 增长 9.5% 年报。\n• 面板\n• 汇率\na · b\n1 · 2\nchart")
        #expect(strong(c).contains("康冠科技") && strong(c).contains("营收"))
        #expect(!MarkdownPlain.hasMarkup("Just a plain answer, nothing else."))
    }

    @Test func documentsAreCachedByContent() {
        let text = "# Cached \(UUID().uuidString)\n\nBody"
        let a = MarkdownCache.shared.document(text)
        let b = MarkdownCache.shared.document(text)
        #expect(a == b)
        #expect(MarkdownCache.shared.document(text + " more") != a)
        #expect(MarkdownCache.shared.document(text, streaming: true).streaming)
    }

    // MARK: Stage tokens

    @Test func stageTokensCarryStylesAndCitationMarkers() throws {
        let m = try #require(AnswerMarkup.parse(markdown: "**康冠科技**的营收增长 *9.5%* [1]，详见[年报](https://a.example.com)。", citationCount: 1))
        #expect(m.plain == "康冠科技的营收增长 9.5%，详见年报。")
        #expect(m.tokens.contains(.marker(display: 1, source: 0)))
        let styled = m.spans.sorted { $0.key < $1.key }.map { (m.tokens[$0.key], $0.value) }
        #expect(styled.filter { $0.1.strong }.count == 4, "康 冠 科 技")
        #expect(styled.contains { if case .word("9.5%", _) = $0.0 { $0.1.emphasis } else { false } })
        #expect(styled.filter { $0.1.link != nil }.count == 2, "年 报")
        // A word split by a style change stays one unit.
        let w = try #require(AnswerMarkup.parse(markdown: "the **bold**ness test", citationCount: 0))
        #expect(w.tokens == [.word("the", space: false), .word("bold", space: true), .glue("ness"), .word("test", space: true)])
        #expect(w.plain == "the boldness test")
        // Structure goes to the document renderer.
        #expect(AnswerMarkup.parse(markdown: "Intro\n\n- a\n- b", citationCount: 0) == nil)
        #expect(AnswerMarkup.isStructured(markdown: "Intro\n\n- a\n- b"))
        #expect(!AnswerMarkup.isStructured(markdown: "Just **one** paragraph."))
        // Plain answers are unchanged.
        #expect(AnswerMarkup.parse(markdown: "Plain answer [1].", citationCount: 1) == AnswerMarkup.parse("Plain answer [1].", citationCount: 1))
    }
}
