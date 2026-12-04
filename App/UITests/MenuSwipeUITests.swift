import XCTest

/// Round 5 (owner, docs/design/ux-v4/32-round5.md motion b): a right swipe anywhere on Home opens the menu, slow or fast, also while the
/// keyboard is up; the left edge still works; vertical drags, a drag inside the text being edited, a live text selection and the
/// composer do not open it; cards on the shelf do not swallow it (the shelf does not scroll sideways).
/// Run: `KB_LANG=en|zh-Hans KB_ONLY=MenuSwipeUITests scripts/mac.sh test ui` (software keyboard: the simulator without a hardware keyboard).
@MainActor
final class MenuSwipeUITests: XCTestCase {
    var app: XCUIApplication!
    let lang = ProcessInfo.processInfo.environment["KB_LANG"] ?? "en"
    let tag = ProcessInfo.processInfo.environment["KB_TAG"] ?? "after"
    var zh: Bool { lang.hasPrefix("zh") }

    override func setUp() { continueAfterFailure = true }

    private func launch(scene: String = "kb-answer", fixture: String = "ask-3-sources", extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-HiFixture", fixture, "-HiScene", scene, "-HiLang", lang] + extra
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 20), "composer text view")
        sleep(2)
    }

    private func shot(_ name: String) {
        let dir = "/tmp/anethi-kb-shots/\(tag)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = "\(dir)/swipe-\(name).\(zh ? "zh" : "en").\(Int(app.frame.width)).png"
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: path))
    }

    private var w: CGFloat { app.frame.width }
    private var h: CGFloat { app.frame.height }
    private var keyboard: XCUIElement { app.keyboards.firstMatch }
    /// A menu row: the panel is not in the tree at all while closed (`V4Root` mounts it only when progress > 0).
    private var menuRow: XCUIElement { app.buttons["menu.memory"] }

    private func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }
    private func drag(_ from: (CGFloat, CGFloat), _ to: (CGFloat, CGFloat), velocity: XCUIGestureVelocity = .default) {
        at(from.0, from.1).press(forDuration: 0.05, thenDragTo: at(to.0, to.1), withVelocity: velocity, thenHoldForDuration: 0.05)
    }
    private func menuOpens(_ timeout: TimeInterval = 3) -> Bool {
        menuRow.waitForExistence(timeout: timeout) && waitFor(2) { self.menuRow.isHittable && self.menuRow.frame.minX >= 0 }
    }
    private func menuStaysClosed() -> Bool {
        sleep(1)
        return !menuRow.exists || menuRow.frame.maxX <= 0
    }
    private func waitFor(_ timeout: TimeInterval, _ cond: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if cond() { return true }; usleep(150_000) }
        return cond()
    }
    /// Swipe left on the panel closes it (the rows leave the screen; the panel unmounts once the spring has settled).
    private func close() {
        drag((w * 0.6, h * 0.5), (w * 0.02, h * 0.52))
        XCTAssertTrue(waitFor(3) { !self.menuRow.exists || self.menuRow.frame.maxX <= 1 || !self.menuRow.isHittable }, "swipe left closes the menu")
        shot("closed")
    }
    private func focusField() {
        app.textViews.firstMatch.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 8), "software keyboard did not appear (hardware keyboard connected?)")
        sleep(1)
    }

    // MARK: Opens

    func testSwipeRightMidStageOpensMenu() {
        launch()
        drag((w * 0.45, h * 0.35), (w * 0.95, h * 0.37))
        XCTAssertTrue(menuOpens(), "a right swipe in the middle of the Stage must open the menu")
        shot("stage-open")
        close()
    }

    /// The case that failed on the device: a slow, slightly diagonal swipe (UIKit asks once, early, with less than 10 pt in x).
    func testSlowDiagonalSwipeOpensMenu() {
        launch()
        drag((w * 0.35, h * 0.45), (w * 0.85, h * 0.40), velocity: XCUIGestureVelocity(250))
        XCTAssertTrue(menuOpens(), "a slow, slightly upward right swipe must open the menu")
        close()
    }

    func testSwipeOnTopBarOpensMenu() {
        launch()
        drag((w * 0.5, 70), (w * 0.95, 72))
        XCTAssertTrue(menuOpens(), "the top bar is part of Home")
        close()
    }

    func testLeftEdgeStillOpensMenu() {
        launch()
        drag((4, h * 0.5), (w * 0.7, h * 0.5))
        XCTAssertTrue(menuOpens(), "the left edge must still open the menu")
        close()
    }

    func testSwipeWhileKeyboardUpOpensMenuAndDropsKeyboard() {
        launch()
        focusField()
        app.typeText(zh ? "你好" : "hello")
        drag((w * 0.4, 160), (w * 0.95, 165))
        XCTAssertTrue(menuOpens(), "a right swipe on the Stage while writing must open the menu")
        XCTAssertTrue(waitFor(3) { !self.keyboard.exists }, "opening the menu puts the keyboard away")
        shot("keyboard-open")
        close()
        let field = app.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "composer back after the menu closed")
        XCTAssertTrue(((field.value as? String) ?? "").contains(zh ? "你好" : "hello"), "the draft survives: \(String(describing: field.value))")
    }

    func testSwipeOverCardsOpensMenuWithoutTappingACard() {
        launch(scene: "cards-home", fixture: "typical-day", extra: ["-HiCards", "fixture"])
        let card = app.buttons["home.card.1"]
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        let f = card.frame
        drag((f.midX, f.midY), (w * 0.95, f.midY + 4))
        XCTAssertTrue(menuOpens(), "a swipe that starts on a card opens the menu (the shelf does not scroll sideways)")
        let probe = app.descendants(matching: .any)["home.cards.probe"]
        if let v = probe.value as? String { XCTAssertTrue(v.contains("drawer=-"), "the card must not have been tapped: \(v)") }
        close()
    }

    /// The drag owns the finger: a left swipe that starts and ends on a menu row closes the menu and does not open that row's page.
    func testSwipeLeftAlongAMenuRowClosesWithoutNavigating() {
        launch()
        drag((w * 0.45, h * 0.35), (w * 0.95, h * 0.37))
        XCTAssertTrue(menuOpens())
        let row = app.buttons["menu.moments"]
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        let f = row.frame
        drag((f.maxX - 20, f.midY), (f.minX + 6, f.midY))
        XCTAssertTrue(waitFor(3) { !self.menuRow.exists || !self.menuRow.isHittable }, "the menu closed")
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 4), "still on Home (the row did not fire)")
    }

    /// A right swipe that starts and ends on the full-width Trace row opens the menu and not the Trace's Peek.
    func testSwipeAlongTheTraceRowOpensMenuOnly() {
        launch(scene: "cards-home", fixture: "typical-day", extra: ["-HiCards", "fixture"])
        let field = app.textViews.firstMatch.frame
        let y = field.minY - 26
        drag((w * 0.15, y), (w * 0.85, y + 2))
        XCTAssertTrue(menuOpens(), "a right swipe along the Trace row opens the menu")
        close()
        let probe = app.descendants(matching: .any)["home.cards.probe"]
        XCTAssertTrue(probe.waitForExistence(timeout: 4))
        XCTAssertTrue(((probe.value as? String) ?? "").contains("drawer=-"), "the Trace row must not have fired: \(String(describing: probe.value))")
    }

    // MARK: Does not open

    func testVerticalDragDoesNotOpenMenu() {
        launch()
        drag((w * 0.5, h * 0.3), (w * 0.6, h * 0.6))
        XCTAssertTrue(menuStaysClosed(), "a vertical drag must not open the menu")
    }

    func testDragInsideTheTextBeingEditedDoesNotOpenMenu() {
        launch()
        focusField()
        app.typeText(zh ? "合同在哪里，周五评审" : "where is the contract for friday")
        let field = app.textViews.firstMatch.frame
        drag((field.minX + 40, field.midY), (field.maxX - 10, field.midY + 2))
        XCTAssertTrue(menuStaysClosed(), "dragging inside the text being edited is a text gesture")
        XCTAssertTrue(keyboard.exists, "the keyboard stays")
    }

    func testRightSwipeOnComposerDoesNotOpenMenu() {
        launch()
        let plus = app.buttons["home.plus"].frame
        drag((plus.maxX + 60, plus.midY), (w * 0.95, plus.midY))
        XCTAssertTrue(menuStaysClosed(), "the composer is not part of the swipe area (only the 28 pt edge is)")
    }

    func testLiveSelectionBlocksTheSwipe() {
        launch()
        focusField()
        app.typeText("contract review")
        app.textViews.firstMatch.doubleTap()      // selects a word
        sleep(1)
        drag((w * 0.4, 160), (w * 0.95, 165))
        XCTAssertTrue(menuStaysClosed(), "a live text selection keeps the swipe")
    }
}
