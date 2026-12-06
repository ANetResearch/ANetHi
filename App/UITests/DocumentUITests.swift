import XCTest

/// Note documents (docs/design/ux-v4/34-documents.md): a Markdown report and an HTML report, from the Peek to full screen.
/// Fixtures: `App/Sources/Debug/DocumentScenes.swift` (`doc-md`, `doc-html`, `doc-md-full`, `doc-html-full`; fixture vault).
/// Run: `KB_LANG=en|zh-Hans KB_TAG=docs KB_ONLY=DocumentUITests scripts/mac.sh test ui`. Screenshots:
/// `/tmp/anethi-kb-shots/<tag>/doc-<name>.<en|zh>.<width>.png` (light and dark).
@MainActor
final class DocumentUITests: XCTestCase {
    var app: XCUIApplication!
    let lang = ProcessInfo.processInfo.environment["KB_LANG"] ?? "en"
    let tag = ProcessInfo.processInfo.environment["KB_TAG"] ?? "docs"
    var zh: Bool { lang.hasPrefix("zh") }

    override func setUp() { continueAfterFailure = false }

    private func launch(_ scene: String, appearance: String = "light") {
        app = XCUIApplication()
        app.launchArguments = ["-HiFixture", "empty", "-HiScene", scene, "-HiLang", lang, "-HiAppearance", appearance]
        app.launch()
    }

    private func shot(_ name: String) {
        let dir = "/tmp/anethi-kb-shots/\(tag)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = "\(dir)/doc-\(name).\(zh ? "zh" : "en").\(Int(app.frame.width)).png"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: path))
    }

    private func waitFor(_ timeout: TimeInterval = 6, _ cond: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if cond() { return true }; usleep(200_000) }
        return cond()
    }

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id] }
    private func text(containing s: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", s, s)).firstMatch
    }

    /// The system share sheet (UIActivityViewController) is up.
    private var shareSheet: Bool {
        app.otherElements["ActivityListView"].exists || app.navigationBars["UIActivityContentView"].exists
            || app.buttons[zh ? "存储到“文件”" : "Save to Files"].exists || app.cells[zh ? "存储到“文件”" : "Save to Files"].exists
            || app.staticTexts[zh ? "存储到“文件”" : "Save to Files"].exists
    }

    private func closeShareSheet() {
        if app.buttons["Close"].exists { app.buttons["Close"].tap() }
        else if app.buttons["关闭"].exists { app.buttons["关闭"].tap() }
        else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap() }
        _ = waitFor(4) { !self.shareSheet }
    }

    // MARK: Markdown

    func testMarkdownReportPeekInlineFullScreenAndShare() {
        launch("doc-md")
        XCTAssertTrue(any("doc.peek.title").waitForExistence(timeout: 20), "the Peek shows the document")
        XCTAssertTrue(any("doc.peek.preview").waitForExistence(timeout: 5), "first lines")
        sleep(1)
        shot("md-peek-light")

        // Read inline in the Peek: the table is there.
        let read = app.buttons["doc.peek.read"]
        XCTAssertTrue(read.waitForExistence(timeout: 5))
        read.tap()
        XCTAssertTrue(text(containing: zh ? "境外收入占比" : "Overseas share").waitForExistence(timeout: 5), "the inline reader renders the table")
        sleep(1)
        shot("md-peek-read-light")

        // Full screen.
        app.buttons["doc.peek.open"].tap()
        let close = app.buttons["doc.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 8), "the full-screen viewer is up")
        XCTAssertTrue(text(containing: zh ? "毛利率" : "Gross margin").waitForExistence(timeout: 5), "table rows")
        sleep(1)
        shot("md-full-light")

        // Reading down hides the bar; coming back up shows it.
        app.swipeUp(velocity: .slow)
        XCTAssertTrue(waitFor(3) { !close.isHittable }, "the bar hides while reading down")
        shot("md-full-scrolled-light")
        XCTAssertTrue(text(containing: "ir.example.com").waitForExistence(timeout: 3), "numbered sources at the end")
        app.swipeDown(velocity: .slow)
        XCTAssertTrue(waitFor(3) { close.isHittable }, "the bar comes back on the way up")

        // Share: the system share sheet with the .md file.
        // (No more swiping down here: a pull past the top closes the viewer.)
        XCTAssertTrue(app.buttons["doc.share"].waitForExistence(timeout: 3))
        app.buttons["doc.share"].tap()
        XCTAssertTrue(waitFor(8) { self.shareSheet }, "the share sheet appears\n\(app.debugDescription.prefix(3000))")
        sleep(1)
        shot("md-share-light")
        closeShareSheet()

        // Close returns to the Peek.
        if app.buttons["doc.close"].exists { app.buttons["doc.close"].tap() }
        XCTAssertTrue(waitFor(4) { !self.app.buttons["doc.close"].exists }, "closed")
        XCTAssertTrue(app.buttons["doc.peek.open"].exists, "the Peek is still there")
    }

    // MARK: HTML

    func testHTMLReportRunsItsScriptBlocksTheNetworkAndShares() {
        launch("doc-html-full")
        let close = app.buttons["doc.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 20), "the HTML report opens full screen")
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 8))
        XCTAssertTrue(web.staticTexts["Remote: blocked"].waitForExistence(timeout: 12),
                      "fetch, XHR, WebSocket, an image, a CSS url() and an iframe all failed\n\(web.debugDescription.prefix(3000))")
        XCTAssertFalse(text(containing: "Remote: loaded").exists)
        XCTAssertTrue(web.staticTexts[zh ? "营业收入（亿元）" : "Revenue (CNY bn)"].exists, "the table")

        // A small interaction: the page's own script runs.
        let clicks = zh ? "点击" : "Clicks"
        web.buttons[zh ? "加一" : "Add one"].tap()
        XCTAssertTrue(web.staticTexts["\(clicks): 1"].waitForExistence(timeout: 5), "the button's script ran")
        web.buttons[zh ? "加一" : "Add one"].tap()
        XCTAssertTrue(web.staticTexts["\(clicks): 2"].waitForExistence(timeout: 5))
        shot("html-full-light")

        // More: print and the remote-content switch.
        any("doc.more").tap()
        XCTAssertTrue(app.buttons[zh ? "打印或存为 PDF" : "Print or save as PDF"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons[zh ? "允许加载网络内容" : "Allow remote content"].exists)
        shot("html-more-light")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()

        // Share: the system share sheet with the .html file.
        _ = waitFor(2) { close.isHittable }
        app.buttons["doc.share"].tap()
        XCTAssertTrue(waitFor(8) { self.shareSheet }, "the share sheet appears\n\(app.debugDescription.prefix(3000))")
        sleep(1)
        shot("html-share-light")
        closeShareSheet()

        // A drag down on the bar closes the viewer.
        XCTAssertTrue(waitFor(3) { close.isHittable })
        let from = close.coordinate(withNormalizedOffset: CGVector(dx: 2.5, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 360)), withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(waitFor(4) { !close.exists }, "swipe down closes")
    }

    func testHTMLPeekOpensFullScreen() {
        launch("doc-html")
        XCTAssertTrue(any("doc.peek.title").waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["doc.peek.read"].exists, "a web page is not read inline")
        sleep(1)
        shot("html-peek-light")
        app.buttons["doc.peek.open"].tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.webViews.firstMatch.staticTexts["Remote: blocked"].waitForExistence(timeout: 12))
    }

    // MARK: dark

    func testDarkScreens() {
        launch("doc-md", appearance: "dark")
        XCTAssertTrue(any("doc.peek.title").waitForExistence(timeout: 20))
        sleep(1)
        shot("md-peek-dark")
        app.buttons["doc.peek.open"].tap()
        XCTAssertTrue(app.buttons["doc.close"].waitForExistence(timeout: 8))
        sleep(1)
        shot("md-full-dark")
        app.terminate()
        launch("doc-html-full", appearance: "dark")
        XCTAssertTrue(app.webViews.firstMatch.staticTexts["Remote: blocked"].waitForExistence(timeout: 20))
        shot("html-full-dark")
    }
}
