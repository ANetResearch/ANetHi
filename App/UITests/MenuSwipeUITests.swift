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

    func testSwipeOverCardsOpensMenuWithoutTappingACard() throws {
        launch(scene: "cards-home", fixture: "typical-day", extra: ["-HiCards", "fixture"])
        let card = app.buttons["home.card.1"]
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        let f = card.frame
        drag((f.midX, f.midY), (w * 0.95, f.midY + 4))
        XCTAssertTrue(menuOpens(), "a swipe that starts on a card opens the menu (the shelf does not scroll sideways)")
        let probe = app.descendants(matching: .any)["home.cards.probe"]
        XCTAssertTrue(probe.waitForExistence(timeout: 4), "card probe")
        let v = try XCTUnwrap(probe.value as? String, "card probe value")
        XCTAssertTrue(v.contains("drawer=-"), "the card must not have been tapped: \(v)")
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
        sleep(1)
        let page = app.descendants(matching: .any)["page.destination"]
        XCTAssertTrue(page.waitForExistence(timeout: 4), "page probe")
        XCTAssertEqual(page.value as? String, "home", "still on Home: the row did not fire")
    }

    /// Round 5 review: UIKit asks the begin check once, on the first event after its own ~10 pt hysteresis, with the translation since
    /// that point (logged: t = 2-3 pt), so finger jitter at that moment decides the direction. A vertical scroll whose finger wiggles
    /// sideways just there begins the recognizer. Undecided until 10 pt more, it must then cancel itself with no effect: the keyboard
    /// stays, no panel row ever mounts.
    func testVerticalDragWithInitialRightDriftKeepsKeyboardAndMenuClosed() throws {
        launch()
        focusField()
        app.typeText(zh ? "你好" : "hello")
        let x = w * 0.5, y = h * 0.35
        // Finger: up 8 pt, a sideways wiggle across the point where UIKit's hysteresis ends (10 pt from touch down), then straight up
        // (scrolls the answer; it never moves toward the keyboard, so interactive dismissal is not involved).
        let ok = TouchPath.drag([(CGPoint(x: x, y: y), 0), (CGPoint(x: x, y: y - 9), 0.15), (CGPoint(x: x + 8, y: y - 9), 0.17),
                                 (CGPoint(x: x + 14, y: y - 9), 0.19), (CGPoint(x: x + 14, y: y - 30), 0.30),
                                 (CGPoint(x: x + 14, y: y - 160), 0.60)])
        guard ok else { throw XCTSkip("event synthesis classes unavailable in this Xcode") }
        XCTAssertFalse(menuRow.exists, "no menu row mounted during the drag")
        sleep(1)
        XCTAssertFalse(menuRow.exists, "the menu stays closed")
        XCTAssertTrue(keyboard.exists, "the keyboard stays")
        let field = app.textViews.firstMatch
        XCTAssertTrue(((field.value as? String) ?? "").contains(zh ? "你好" : "hello"), "the draft is untouched")
    }

    /// The same drift, then a real right swipe: still opens (the commit happens at 10 pt in the right direction).
    func testDriftThenRightSwipeStillOpens() throws {
        launch()
        let x = w * 0.35, y = h * 0.4
        let ok = TouchPath.drag([(CGPoint(x: x, y: y), 0), (CGPoint(x: x + 2, y: y + 1), 0.03), (CGPoint(x: x + 30, y: y + 4), 0.15),
                                 (CGPoint(x: x + 200, y: y + 8), 0.4)])
        guard ok else { throw XCTSkip("event synthesis classes unavailable in this Xcode") }
        XCTAssertTrue(menuOpens(), "a right swipe opens the menu")
        close()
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

/// A touch path with corners. XCUITest's public drag is a straight line, so a drift-then-scroll needs XCUIAutomation's own event
/// synthesis (`XCPointerEventPath`, `XCSynthesizedEventRecord`), reached through the Objective-C runtime; test target only.
/// Points are in screen coordinates (portrait), times in seconds from touch down.
enum TouchPath {
    static func drag(_ points: [(CGPoint, Double)]) -> Bool {
        guard points.count >= 2, let pathClass = NSClassFromString("XCPointerEventPath"),
              let recordClass = NSClassFromString("XCSynthesizedEventRecord") else { return false }
        typealias Alloc = @convention(c) (AnyClass, Selector) -> AnyObject
        typealias InitTouch = @convention(c) (AnyObject, Selector, CGPoint, Double) -> AnyObject
        typealias Move = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Void
        typealias Lift = @convention(c) (AnyObject, Selector, Double) -> Void
        typealias InitRecord = @convention(c) (AnyObject, Selector, NSString, Int) -> AnyObject
        typealias Add = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        typealias Synthesize = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> Bool
        func imp(_ o: AnyObject, _ sel: Selector) -> IMP? {
            guard let o = o as? NSObject, o.responds(to: sel) else { return nil }
            return o.method(for: sel)
        }
        // `+alloc` returns +1 and `-init…` consumes it; the bridged signatures below treat both as +0, which only leaks (fine in a test).
        func alloc(_ c: AnyClass) -> AnyObject? {
            let sel = NSSelectorFromString("alloc")
            guard let meta = object_getClass(c), let f = class_getMethodImplementation(meta, sel) else { return nil }
            return unsafeBitCast(f, to: Alloc.self)(c, sel)
        }
        let sInitTouch = NSSelectorFromString("initForTouchAtPoint:offset:"), sMove = NSSelectorFromString("moveToPoint:atOffset:")
        let sLift = NSSelectorFromString("liftUpAtOffset:"), sInitRecord = NSSelectorFromString("initWithName:interfaceOrientation:")
        let sAdd = NSSelectorFromString("addPointerEventPath:"), sSynth = NSSelectorFromString("synthesizeWithError:")
        guard let rawPath = alloc(pathClass), let fInitTouch = imp(rawPath, sInitTouch) else { return false }
        let path = unsafeBitCast(fInitTouch, to: InitTouch.self)(rawPath, sInitTouch, points[0].0, points[0].1)
        guard let fMove = imp(path, sMove), let fLift = imp(path, sLift) else { return false }
        for (p, t) in points.dropFirst() { unsafeBitCast(fMove, to: Move.self)(path, sMove, p, t) }
        unsafeBitCast(fLift, to: Lift.self)(path, sLift, (points.last?.1 ?? 0) + 0.02)
        guard let rawRecord = alloc(recordClass), let fInitRecord = imp(rawRecord, sInitRecord) else { return false }
        let record = unsafeBitCast(fInitRecord, to: InitRecord.self)(rawRecord, sInitRecord, "drift" as NSString, 1)
        guard let fAdd = imp(record, sAdd), let fSynth = imp(record, sSynth) else { return false }
        unsafeBitCast(fAdd, to: Add.self)(record, sAdd, path)
        var error: NSError?
        return unsafeBitCast(fSynth, to: Synthesize.self)(record, sSynth, &error)
    }
}
