import Foundation
import Testing
import WebKit
import HiCore
@testable import ANetHi

/// The document viewer's sandbox and helpers (doc ux-v4/34 section 3). The full flows are in `DocumentUITests`.
@MainActor
@Suite struct DocumentViewerTests {
    @Test func theCSPIsTheFirstThingInTheHead() {
        let csp = "<meta http-equiv=\"Content-Security-Policy\""
        let a = HTMLSandbox.prepare("<!DOCTYPE html><html><HEAD lang=x><title>t</title></HEAD><body></body></html>", blockRemote: true)
        #expect(a.hasPrefix("<!DOCTYPE html><html><HEAD lang=x>" + csp))
        let b = HTMLSandbox.prepare("<html><body>x</body></html>", blockRemote: true)
        #expect(b.hasPrefix("<html><head>" + csp))
        let c = HTMLSandbox.prepare("<!doctype html>\n<p>x</p>", blockRemote: true)
        #expect(c.hasPrefix("<!doctype html>" + csp))
        #expect(HTMLSandbox.prepare("<p>x</p>", blockRemote: true).hasPrefix(csp))
        #expect(HTMLSandbox.prepare("<p>x</p>", blockRemote: false) == "<p>x</p>", "remote allowed: the page as written")
        #expect(HTMLSandbox.csp.contains("default-src 'none'") && HTMLSandbox.csp.contains("connect-src 'none'") && !HTMLSandbox.csp.contains("http"))
    }

    @Test func onlyTheDocumentItsAnchorsAndInlineFramesLoadInPlace() {
        func ok(_ s: String, main: Bool = true, remote: Bool = false) -> Bool { HTMLSandbox.allowsInPlace(URL(string: s), mainFrame: main, remoteAllowed: remote) }
        #expect(ok("about:blank")); #expect(ok("about:blank#sources"))
        #expect(!ok("https://example.com")); #expect(!ok("https://example.com", remote: true), "never a top-level navigation away")
        #expect(!ok("file:///etc/hosts")); #expect(!ok("anethi://open")); #expect(!ok("javascript:alert(1)"))
        #expect(ok("data:text/html,x", main: false)); #expect(!ok("https://example.com/f", main: false))
        #expect(ok("https://example.com/f", main: false, remote: true))
        #expect(!ok("data:text/html,x"), "a page cannot replace itself with a data: document")
    }

    @Test func theBlockingRuleListCompiles() async {
        #expect(await HTMLRuleList.get() != nil, "if this fails, no HTML document can be shown (fail closed)")
    }

    @Test func exportNamesAreSafe() {
        #expect(DocumentActions.fileName("康冠科技/调研:报告") == "康冠科技-调研-报告")
        #expect(DocumentActions.fileName("  ") == "Hi report")
        #expect(DocumentActions.fileName("../x") == "x")
        let ref = DocumentRef(id: "mem_t", title: "R&D report", format: .markdown, content: "# R")
        let url = try? DocumentActions.exportFile(ref)
        #expect(url?.lastPathComponent == "R&D report.md")
        #expect(url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } == "# R")
    }

    @Test func aNoteWithoutItsFileDoesNotOpen() async throws {
        let vault = try Vault(directory: FileManager.default.temporaryDirectory.appendingPathComponent("dv-\(UUID())"))
        let a = try DocumentStore.write("# Hi", format: .markdown, memoryID: "mem_a", in: vault)
        try vault.upsert(MemoryItem(id: "mem_a", kind: .text, entry: .agent, title: "A", contentText: "# Hi", assets: [a], status: .ready))
        let ref = await DocumentRef.load(memoryID: "mem_a", vault: vault)
        #expect(ref?.content == "# Hi"); #expect(ref?.format == .markdown); #expect(ref?.title == "A")
        try FileManager.default.removeItem(at: vault.filesDirectory.appendingPathComponent(a.path))
        #expect(await DocumentRef.load(memoryID: "mem_a", vault: vault) == nil)
        #expect(await DocumentRef.load(memoryID: "mem_none", vault: vault) == nil)
    }

    /// The fixture page in a real web view with the sandbox on: its script runs, and every probe of the network fails.
    @Test func theSandboxRunsScriptsAndBlocksTheNetwork() async throws {
        let rules = try #require(await HTMLRuleList.get())
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(rules)
        config.userContentController.addUserScript(WKUserScript(source: HTMLSandbox.hardening, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 800), configuration: config)
        web.loadHTMLString(HTMLSandbox.prepare(DocumentScenes.htmlPage(zh: false), blockRemote: true), baseURL: nil)
        var status = ""
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(250))
            status = (try? await web.evaluateJavaScript("document.getElementById('remote').textContent") as? String) ?? ""
            if status != "Remote: checking" && !status.isEmpty { break }
        }
        #expect(status == "Remote: blocked")
        #expect((try? await web.evaluateJavaScript("typeof RTCPeerConnection")) as? String == "undefined")
        _ = try? await web.evaluateJavaScript("document.getElementById('add').click()")
        #expect((try? await web.evaluateJavaScript("document.getElementById('count').textContent")) as? String == "Clicks: 1")
    }
}
