import XCTest

/// Rich text (docs/design/ux-v4/36-round7.md "markdown"): a report with an image, a video and a link card from bundled fixtures (no
/// network), Stage answers with Markdown (short, structured, streaming) that never show raw markers.
/// Fixtures: `App/Sources/Debug/MarkdownScenes.swift`. Run: `KB_LANG=en|zh-Hans KB_TAG=md KB_ONLY=MarkdownUITests scripts/mac.sh test ui`.
/// Screenshots: `/tmp/anethi-kb-shots/<tag>/md-<name>.<en|zh>.<width>.png` (light and dark).
@MainActor
final class MarkdownUITests: XCTestCase {
    var app: XCUIApplication!
    let lang = ProcessInfo.processInfo.environment["KB_LANG"] ?? "en"
    let tag = ProcessInfo.processInfo.environment["KB_TAG"] ?? "md"
    var zh: Bool { lang.hasPrefix("zh") }

    override func setUp() { continueAfterFailure = false }

    private func launch(_ scene: String, fixture: String, appearance: String = "light") {
        app = XCUIApplication()
        app.launchArguments = ["-HiFixture", fixture, "-HiScene", scene, "-HiLang", lang, "-HiAppearance", appearance]
        app.launch()
    }

    private func shot(_ name: String) {
        let dir = "/tmp/anethi-kb-shots/\(tag)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = "\(dir)/md-\(name).\(zh ? "zh" : "en").\(Int(app.frame.width)).png"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: path))
    }

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id] }
    private func text(containing s: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", s, s)).firstMatch
    }

    /// No element on screen shows a raw Markdown marker.
    private func assertNoRawMarkup(_ context: String, file: StaticString = #filePath, line: UInt = #line) {
        for bad in ["**", "~~", "](", "![", "| ---", "## "] {
            let hits = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", bad))
            XCTAssertEqual(hits.count, 0, "\(context): raw \(bad) on screen: \(hits.firstMatch.label)", file: file, line: line)
        }
    }

    private func scrollUntil(_ e: XCUIElement, max: Int = 8) -> Bool {
        for _ in 0..<max where !(e.exists && e.isHittable) { app.swipeUp(velocity: .slow) }
        return e.exists && e.isHittable
    }

    // MARK: report with media

    func testReportWithImageVideoAndLinkCard() {
        for appearance in ["light", "dark"] {
            launch("doc-rich-full", fixture: "empty", appearance: appearance)
            XCTAssertTrue(app.buttons["doc.close"].waitForExistence(timeout: 20), "the viewer is up")
            XCTAssertTrue(any("md.image").waitForExistence(timeout: 8), "the local image loaded (not the placeholder)")
            sleep(1)
            shot("report-top-\(appearance)")
            assertNoRawMarkup("report")
            if appearance == "dark" { app.terminate(); continue }

            // The image opens full screen and closes.
            any("md.image").tap()
            XCTAssertTrue(any("media.viewer").waitForExistence(timeout: 5), "image full screen")
            sleep(1)
            shot("image-full-light")
            app.buttons["media.close"].tap()
            XCTAssertTrue(any("media.viewer").waitForNonExistence(timeout: 5))

            // The table, the video poster, the link card.
            XCTAssertTrue(text(containing: zh ? "境外收入占比" : "Overseas share").waitForExistence(timeout: 5), "table")
            let video = any("md.video")
            XCTAssertTrue(scrollUntil(video), "the video poster")
            sleep(1)
            shot("report-video-light")
            let card = any("md.linkcard")
            XCTAssertTrue(scrollUntil(card), "the link card")
            XCTAssertTrue(card.label.contains("ir.example.com"), "the card names the domain (nothing fetched): \(card.label)")
            sleep(1)
            shot("report-card-light")
            assertNoRawMarkup("report, lower half")

            // The video plays full screen.
            app.swipeDown(velocity: .slow)
            XCTAssertTrue(scrollUntil(video))
            video.tap()
            XCTAssertTrue(any("media.player").waitForExistence(timeout: 8) || app.otherElements["AVPlayerView"].waitForExistence(timeout: 2), "the player is up")
            sleep(2)
            shot("video-player-light")
            app.terminate()
        }
    }

    // MARK: Stage answers

    func testShortAnswerWithEmphasis() {
        for appearance in ["light", "dark"] {
            launch("md-answer-short", fixture: "ask-3-sources", appearance: appearance)
            XCTAssertTrue(text(containing: zh ? "周一的邮件笔记" : "email note from Monday").waitForExistence(timeout: 15), "the answer is on the Stage")
            sleep(1)
            assertNoRawMarkup("short answer")
            XCTAssertFalse(text(containing: "`").exists, "no raw backticks")
            shot("answer-short-\(appearance)")
            app.terminate()
        }
    }

    func testStructuredAnswerRendersAsADocument() {
        for appearance in ["light", "dark"] {
            launch("md-answer-rich", fixture: "ask-3-sources", appearance: appearance)
            XCTAssertTrue(any("stage.answer.document").waitForExistence(timeout: 15), "a structured answer uses the document renderer")
            XCTAssertTrue(text(containing: zh ? "续约" : "Renewal").waitForExistence(timeout: 5), "its table")
            sleep(1)
            assertNoRawMarkup("structured answer")
            shot("answer-rich-\(appearance)")
            app.terminate()
        }
    }

    func testStreamingMidStateShowsNoMarkers() {
        launch("md-answer-streaming", fixture: "ask-3-sources")
        XCTAssertTrue(text(containing: zh ? "期限" : "Term").waitForExistence(timeout: 15), "the stable prefix is on screen")
        sleep(1)
        assertNoRawMarkup("streaming")
        XCTAssertFalse(text(containing: zh ? "**截止" : "**Deadl").exists)
        shot("answer-streaming-light")
    }
}
