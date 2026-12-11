import Foundation
import Testing
@testable import HiCore

/// The in-repo Markdown parser, inline rendering, the print HTML and note documents (doc ux-v4/34).
@Suite struct MarkdownTests {
    func blocks(_ s: String) -> [MDBlock] { MarkdownParser.parse(s) }

    // MARK: blocks

    @Test func headingsParagraphsAndRules() {
        let b = blocks("# Title #\n\nFirst line\nsecond line\n\nSetext\n===\n\nTwo\n---\n\n***\n###### six")
        #expect(b == [.heading(level: 1, text: "Title"), .paragraph("First line second line"), .heading(level: 1, text: "Setext"),
                      .heading(level: 2, text: "Two"), .rule, .heading(level: 6, text: "six")])
        #expect(blocks("#NoSpace") == [.paragraph("#NoSpace")], "an ATX heading needs a space")
    }

    @Test func softBreaksJoinChineseWithoutSpacesAndHardBreaksStay() {
        #expect(blocks("康冠科技是一家\n智能显示公司") == [.paragraph("康冠科技是一家智能显示公司")])
        #expect(blocks("line one  \nline two\\\nline three") == [.paragraph("line one\nline two\nline three")])
        #expect(blocks("Mixed 中文\nand English") == [.paragraph("Mixed 中文 and English")])
    }

    @Test func fencedAndIndentedCode() {
        let b = blocks("```swift\nlet a = 1\n\n  let b = 2\n```\n\n    indented\n    code\n\n~~~\nunclosed")
        #expect(b == [.code(language: "swift", text: "let a = 1\n\n  let b = 2"), .code(language: nil, text: "indented\ncode"), .code(language: nil, text: "unclosed")])
        #expect(blocks("``` not ` a fence") == [.paragraph("``` not ` a fence")])
    }

    @Test func blockQuotesNestAndContinueLazily() {
        let b = blocks("> quoted\nlazy line\n> > inner\n\nafter")
        #expect(b == [.quote([.paragraph("quoted lazy line"), .quote([.paragraph("inner")])]), .paragraph("after")])
    }

    @Test func listsOrderedNestedAndTasks() {
        let b = blocks("3. three\n4. four\n   - child a\n   - child b\n\n- [x] done\n- [ ] open\n* plain")
        guard b.count == 2, case .list(true, 3, let items) = b[0], case .list(false, 1, let bullets) = b[1] else { Issue.record("\(b)"); return }
        #expect(items.count == 2)
        #expect(items[1].blocks == [.paragraph("four"), .list(ordered: false, start: 1, items: [MDListItem(blocks: [.paragraph("child a")]), MDListItem(blocks: [.paragraph("child b")])])])
        #expect(bullets.map(\.task) == [true, false, nil])
        #expect(bullets[0].blocks == [.paragraph("done")])
    }

    @Test func aChildMarkerIndentedLessThanTheContentStillNests() {
        let b = blocks("1. parent\n  - child")
        guard case .list(true, 1, let items) = b.first else { Issue.record("\(b)"); return }
        #expect(items.count == 1)
        #expect(items[0].blocks.count == 2)
    }

    @Test func aListInterruptsAParagraphOnlyFromOne() {
        #expect(blocks("Text\n2. not a list") == [.paragraph("Text 2. not a list")])
        if case .list = blocks("Text\n- a list").last {} else { Issue.record("a bullet interrupts") }
    }

    @Test func tablesWithAlignmentEscapesAndRaggedRows() {
        let b = blocks("| A | B | C |\n| :--- | :-: | ---: |\n| 1 | a \\| b | `x|y` |\n| only |\n\nafter")
        guard case .table(let t) = b.first else { Issue.record("\(b)"); return }
        #expect(t.header == ["A", "B", "C"])
        #expect(t.align == [.left, .center, .right])
        #expect(t.rows == [["1", "a | b", "`x|y`"], ["only", "", ""]])
        #expect(b.last == .paragraph("after"))
        // A table right under a paragraph line starts a table; a delimiter of another width does not.
        if case .table = blocks("Intro\n| a | b |\n|---|---|\n| 1 | 2 |").last {} else { Issue.record("table after paragraph") }
    }

    @Test func numberedSourcesInEveryForm() {
        let doc = MarkdownDocument(parsing: """
        Revenue grew [1] and margins fell [2][3].

        ## Sources
        [1] Annual report, https://ir.example.com/a.pdf
        [2] https://news.example.com/b.

        [3]: https://example.org/c "Third"
        """)
        guard case .sources(let s) = doc.blocks[2] else { Issue.record("\(doc.blocks)"); return }
        #expect(s.map(\.number) == [1, 2])
        #expect(s[1].url?.absoluteString == "https://news.example.com/b", "trailing punctuation is not part of the URL")
        #expect(doc.references["1"]?.absoluteString == "https://ir.example.com/a.pdf")
        #expect(doc.references["3"]?.absoluteString == "https://example.org/c")
        let a = MarkdownInline.attributed("Revenue grew [1] and margins fell [2][3].", references: doc.references)
        let links = a.runs.compactMap { r in r.link.map { (String(a[r.range].characters), $0.absoluteString) } }
        #expect(links.map(\.0) == ["[1]", "[2]", "[3]"])
        #expect(links.map(\.1) == ["https://ir.example.com/a.pdf", "https://news.example.com/b", "https://example.org/c"])
    }

    @Test func sourcesUnderAHeadingAsAnOrderedListAndALabelLine() {
        let doc = MarkdownDocument(parsing: "Text [2].\n\n## 来源\n1. [年报](https://a.example.com/1)\n2. https://b.example.com/2\n")
        #expect(doc.references["2"]?.absoluteString == "https://b.example.com/2")
        let d2 = MarkdownDocument(parsing: "Sources:\n[1] https://a.example.com\n[2] https://b.example.com")
        #expect(d2.blocks.count == 2)
        if case .sources(let s) = d2.blocks.last { #expect(s.count == 2) } else { Issue.record("\(d2.blocks)") }
    }

    @Test func htmlBlocksBecomeText() {
        #expect(blocks("<div>\n<b>bold</b> text\n</div>\n\nafter") == [.paragraph("bold text"), .paragraph("after")])
    }

    @Test func hostileNestingDoesNotOverflow() {
        let deep = String(repeating: "> ", count: 5000) + "x"
        #expect(!blocks(deep).isEmpty)
        let list = (0..<300).map { String(repeating: "  ", count: $0) + "- x" }.joined(separator: "\n")
        #expect(!blocks(list).isEmpty)
    }

    @Test func plainTextForPreviews() {
        let p = MarkdownParser.plainText(blocks("# Title\n\nSome **bold** and `code` [link](https://a.example.com).\n\n- [x] done\n- two\n\n| a | b |\n|---|---|\n| 1 | 2 |"))
        #expect(p == "Title\nSome bold and code link.\n[x] done\n- two\na | b\n1 | 2")
    }

    // MARK: inline

    @Test func inlineEmphasisCodeStrikeAndLinks() {
        let a = MarkdownInline.attributed("**b** *i* `c` ~~s~~ [t](https://x.example.com) https://bare.example.com/p.")
        func intent(_ text: String) -> InlinePresentationIntent? {
            a.runs.first { String(a[$0.range].characters) == text }?.inlinePresentationIntent
        }
        #expect(intent("b")?.contains(.stronglyEmphasized) == true)
        #expect(intent("i")?.contains(.emphasized) == true)
        #expect(intent("c")?.contains(.code) == true)
        #expect(intent("s")?.contains(.strikethrough) == true)
        let links = a.runs.compactMap { $0.link?.absoluteString }
        #expect(links == ["https://x.example.com", "https://bare.example.com/p"])
        #expect(String(a.characters).hasSuffix("https://bare.example.com/p."))
    }

    @Test func onlyWebAndMailLinksAreLive() {
        let a = MarkdownInline.attributed("[x](javascript:alert(1)) [f](file:///etc/hosts) [h](anethi://open) [m](mailto:a@example.com)")
        #expect(a.runs.compactMap { $0.link?.scheme } == ["mailto"])
    }

    @Test func codeSpansAreNotRewritten() {
        let a = MarkdownInline.attributed("`https://x.example.com [1]`", references: ["1": URL(string: "https://y.example.com")!])
        #expect(a.runs.compactMap(\.link).isEmpty)
        #expect(String(a.characters) == "https://x.example.com [1]")
    }

    @Test func printHTMLEscapesAndKeepsStructure() {
        let doc = MarkdownDocument(parsing: "# T & x\n\n| a |\n|---|\n| <script> |\n\n- [ ] task\n\n[1] https://a.example.com")
        let html = MarkdownHTML.page(doc, title: "R&D \"q\"")
        #expect(html.contains("<title>R&amp;D &quot;q&quot;</title>"))
        #expect(html.contains("<h1>T &amp; x</h1>"))
        #expect(!html.contains("<script>"))
        #expect(html.contains("&#9744; task"))
        #expect(html.contains("<a href=\"https://a.example.com\">"))
    }

    /// Doc 36 open item: printed reports use the app's six sizes and two weights, and the Han line boxes when the text is Chinese.
    @Test func printHTMLUsesTheTypeScale() {
        let css = MarkdownHTML.css
        for px in css.matches(of: /(\d+(?:\.\d+)?)px/).map({ Int(Double($0.output.1)!) }) {
            #expect([28, 22, 17, 15, 13, 12, 34, 40, 32, 26, 24, 18, 20, 16, 14, 10, 8, 6, 4, 3, 2].contains(px), "stray size \(px)px")
        }
        #expect(!css.contains("em;") && !css.contains("font-weight:6") && !css.contains("font-weight:7") && !css.contains("bold"))
        #expect(css.contains("--hi-body:17px") && css.contains("--hi-body-box:26px") && css.contains(":root:lang(zh){"))
        let en = MarkdownHTML.page(MarkdownDocument(parsing: "# Report\n\nPlain text."), title: "Report")
        let zh = MarkdownHTML.page(MarkdownDocument(parsing: "# 报告\n\n正文。"), title: "报告")
        #expect(en.contains("<html><head>") && zh.contains("<html lang=\"zh-Hans\"><head>"))
    }

    // MARK: documents

    @Test func documentIsWrittenProtectedReplacedAndDeletedWithTheNote() throws {
        let vault = try Vault(directory: FileManager.default.temporaryDirectory.appendingPathComponent("doc-\(UUID())"))
        let a1 = try DocumentStore.write("# One", format: .markdown, memoryID: "mem_x", in: vault)
        #expect(a1.path == "docs/mem_x.md"); #expect(a1.role == .document); #expect(a1.mime == "text/markdown"); #expect(a1.bytes == 5)
        try vault.upsert(MemoryItem(id: "mem_x", kind: .text, entry: .agent, title: "One", contentText: "# One", assets: [a1], status: .ready))
        let doc = try #require(try vault.get(id: "mem_x")?.document)
        #expect(DocumentStore.read(doc, in: vault) == "# One")
        // Rewritten as HTML: the Markdown file goes, one document stays.
        let a2 = try DocumentStore.write("<p>Two</p>", format: .html, memoryID: "mem_x", in: vault, previous: a1)
        let m2 = DocumentStore.attach(a2, to: try #require(try vault.get(id: "mem_x")))
        try vault.upsert(m2)
        #expect(m2.assets.filter { $0.role == .document }.count == 1)
        #expect(!FileManager.default.fileExists(atPath: vault.filesDirectory.appendingPathComponent("docs/mem_x.md").path))
        #expect(try vault.get(id: "mem_x")?.document?.format == .html)
        // Same path again: replaced in place.
        _ = try DocumentStore.write("<p>Three</p>", format: .html, memoryID: "mem_x", in: vault, previous: a2)
        #expect(DocumentStore.read(try #require(try vault.get(id: "mem_x")?.document), in: vault) == "<p>Three</p>")
        try vault.delete(id: "mem_x")
        #expect(!FileManager.default.fileExists(atPath: vault.filesDirectory.appendingPathComponent("docs/mem_x.html").path))
    }

    @Test func documentLimits() throws {
        let vault = try Vault(directory: FileManager.default.temporaryDirectory.appendingPathComponent("doc-\(UUID())"))
        #expect(throws: DocumentStore.Failure.empty) { try DocumentStore.write("  \n", format: .markdown, memoryID: "mem_e", in: vault) }
        let big = String(repeating: "a", count: DocumentStore.maxBytes + 1)
        #expect(throws: DocumentStore.Failure.tooLarge(bytes: DocumentStore.maxBytes + 1)) { try DocumentStore.write(big, format: .html, memoryID: "mem_b", in: vault) }
        #expect(DocumentStore.relativePath(memoryID: "../../etc/x", format: .markdown) == "docs/______etc_x.md")
        #expect(MemoryItem(id: "m", kind: .text, entry: .agent, assets: [.init(role: .original, path: "a.md", mime: "text/markdown", bytes: 1)]).document == nil,
                "only a .document asset is a document")
    }

    @Test func remoteContentChoiceIsPerDocument() throws {
        let vault = try Vault(directory: FileManager.default.temporaryDirectory.appendingPathComponent("doc-\(UUID())"))
        #expect(!DocumentStore.allowsRemoteContent(memoryID: "mem_a", in: vault))
        DocumentStore.setAllowsRemoteContent(true, memoryID: "mem_a", in: vault)
        #expect(DocumentStore.allowsRemoteContent(memoryID: "mem_a", in: vault))
        #expect(!DocumentStore.allowsRemoteContent(memoryID: "mem_b", in: vault))
    }

    @Test func previews() {
        #expect(DocumentStore.preview("# Report\n\nFirst **finding**.\n\n| a | b |\n|---|---|\n| 1 | 2 |", format: .markdown, maxLines: 2) == "Report\nFirst finding.")
        #expect(DocumentStore.preview("<html><head><title>T</title><style>p{}</style></head><body><h1>Hi</h1><script>x()</script><p>One &amp; two</p></body></html>", format: .html)
                == "Hi\nOne & two")
        #expect(HTMLPlain.title("<title> A  page </title>") == "A page")
    }
}
