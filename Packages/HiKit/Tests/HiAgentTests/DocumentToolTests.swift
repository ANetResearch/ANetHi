import Foundation
import Testing
import HiAgentCore
import HiCore
@testable import HiAgent

/// `capture_note` with a document format (doc ux-v4/34): Markdown and HTML reports are saved as the note's document, rewrites replace.
@Suite struct DocumentToolTests {
    @MainActor func tool(_ rig: HubRig) -> any HiTool { rig.tools(rig.ctx()).first { $0.name == "capture_note" }! }
    func run(_ t: any HiTool, _ args: JSONObject, key: String = "hi:" + String(repeating: "d", count: 64)) async throws -> String {
        let o = try await t.execute(ToolInvocation(toolCallId: "call1", arguments: args, idempotencyKey: key, wake: nil))
        if case .result(let r) = o { return r.content.joinedText }
        return "<park>"
    }

    @MainActor @Test func aMarkdownReportIsSavedAsTheNotesDocument() async throws {
        let rig = try HubRig(); let t = tool(rig)
        let md = "# Report\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n## Sources\n[1] https://a.example.com"
        let r = try await run(t, ["text": .string(md), "title": "Report", "format": "markdown"])
        #expect(r.hasPrefix("saved: mem_"))
        let id = String(r.dropFirst("saved: ".count))
        let m = try #require(try rig.vault.get(id: id))
        #expect(m.entry == .agent); #expect(m.userText == nil); #expect(m.contentText == "Report\na | b\n1 | 2\nSources\n[1] https://a.example.com", "plain text: rows, search, memory_read")
        let doc = try #require(m.document)
        #expect(doc.format == .markdown)
        #expect(DocumentStore.read(doc, in: rig.vault) == md)
        // Replayed under the same key: nothing new.
        #expect(try await run(t, ["text": .string(md), "format": "markdown"]) == r)
        #expect(try rig.vault.recent().count == 1)
    }

    @MainActor @Test func anHTMLReportKeepsItsPageAndIndexesItsText() async throws {
        let rig = try HubRig(); let t = tool(rig)
        let html = "<!DOCTYPE html><html><head><title>Chart page</title><style>b{}</style></head><body><h1>Sales</h1><script>draw()</script><p>Up 9%</p></body></html>"
        let r = try await run(t, ["text": .string(html), "format": "html"])
        let id = String(r.dropFirst("saved: ".count))
        let m = try #require(try rig.vault.get(id: id))
        #expect(m.title == "Chart page", "an HTML document without a title takes the page's <title>")
        #expect(m.contentText?.contains("Up 9%") == true); #expect(m.contentText?.contains("draw()") == false)
        #expect(m.document?.format == .html)
        #expect(DocumentStore.read(try #require(m.document), in: rig.vault) == html, "the page is kept byte for byte")
    }

    @MainActor @Test func aRewriteReplacesTheDocumentAndNeverTouchesTheOwnersNotes() async throws {
        let rig = try HubRig(); let t = tool(rig)
        let r = try await run(t, ["text": "# First", "title": "R", "format": "markdown"])
        let id = String(r.dropFirst("saved: ".count))
        let r2 = try await run(t, ["text": "<p>Second</p>", "format": "html", "replace_id": .string(id)], key: "hi:" + String(repeating: "e", count: 64))
        #expect(r2 == "rewritten: " + id)
        let m = try #require(try rig.vault.get(id: id))
        #expect(m.document?.format == .html); #expect(m.assets.count == 1); #expect(m.title == "R")
        #expect(try rig.vault.recent().count == 1, "replaced, not duplicated")
        #expect(!FileManager.default.fileExists(atPath: rig.vault.filesDirectory.appendingPathComponent("docs/\(id).md").path))
        // The owner's own note, or an agent text note without a document, is never rewritten.
        try rig.vault.upsert(MemoryItem(id: "mem_owner", kind: .text, entry: .hiInput, title: "mine", userText: "my words"))
        let r3 = try await run(t, ["text": "# x", "format": "markdown", "replace_id": "mem_owner"], key: "hi:" + String(repeating: "f", count: 64))
        #expect(r3.hasPrefix("failed:"))
        #expect(try rig.vault.get(id: "mem_owner")?.userText == "my words")
        let r4 = try await run(t, ["text": "plain", "replace_id": .string(id)], key: "hi:" + String(repeating: "g", count: 64))
        #expect(r4.hasPrefix("failed:"), "a rewrite needs a document format")
    }

    @MainActor @Test func aDocumentOverTheCapIsRefusedAndNothingIsSaved() async throws {
        let rig = try HubRig(); let t = tool(rig)
        let big = String(repeating: "x", count: DocumentStore.maxBytes + 10)
        let r = try await run(t, ["text": .string(big), "format": "markdown"])
        #expect(r.hasPrefix("failed:"))
        #expect(try rig.vault.recent().isEmpty)
    }

    @MainActor @Test func plainNotesAreUnchanged() async throws {
        let rig = try HubRig(); let t = tool(rig)
        let r = try await run(t, ["text": "buy milk"])
        let m = try #require(try rig.vault.get(id: String(r.dropFirst("saved: ".count))))
        #expect(m.document == nil); #expect(m.assets.isEmpty); #expect(m.title == "buy milk")
    }

    @MainActor @Test func theSchemaOffersTheFormats() throws {
        let rig = try HubRig(); let t = tool(rig)
        #expect(t.parameters.raw["additionalProperties"] == false)
        let props = t.parameters.raw["properties"]?.objectValue
        #expect(props?["format"]?.objectValue?["enum"] == .array(["text", "markdown", "html"]))
        #expect(props?["replace_id"] != nil)
    }

    @Test func thePromptAsksForMarkdownAndHTMLOnlyOnRequest() {
        let p = KernelPrompt.system
        #expect(p.contains("format \"markdown\""))
        #expect(p.contains("format \"html\""))
        #expect(p.contains("self-contained"))
        #expect(p.contains("replace_id"))
    }
}
