import XCTest

/// Round 6 (owner items 4 and 5, docs/design/ux-v4/33-round6.md "history"): scrolling up on Home shows the past, day by day with sticky
/// date chips, loaded as you go; at rest Home shows only the present. A finished result folds to one row once read: by its control, a
/// swipe down, or scrolling past it into the history.
/// Run: `KB_LANG=en|zh-Hans KB_ONLY=HistoryUITests scripts/mac.sh test ui`.
@MainActor
final class HistoryUITests: XCTestCase {
    var app: XCUIApplication!
    let lang = ProcessInfo.processInfo.environment["KB_LANG"] ?? "en"
    let tag = ProcessInfo.processInfo.environment["KB_TAG"] ?? "after"
    var zh: Bool { lang.hasPrefix("zh") }

    override func setUp() { continueAfterFailure = true }

    /// ia-spec 3.2 (ANet Hi 0.3.0) removes the scroll-up history and the Stage's folded results from Home: Home is the task list, and
    /// Memory and Search cover the past. Only the check that no gesture is needed to reach Memory still applies.
    override func setUpWithError() throws {
        if !name.contains("testTabBarReachesMemoryFromHistory") {
            throw XCTSkip("ia-spec 3.2 removes the scroll-up history from Home (Memory and Search cover it)")
        }
    }

    private func launch(scene: String, fixture: String, extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-HiFixture", fixture, "-HiScene", scene, "-HiLang", lang] + extra
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "composer text view")
        sleep(3)
    }

    private func shot(_ name: String) {
        let dir = "/tmp/anethi-kb-shots/\(tag)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = "\(dir)/history-\(name).\(zh ? "zh" : "en").\(Int(app.frame.width)).png"
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: path))
        let att = XCTAttachment(screenshot: app.screenshot()); att.name = name; att.lifetime = .keepAlways; add(att)
    }

    private var w: CGFloat { app.frame.width }
    private var h: CGFloat { app.frame.height }
    private func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }
    /// Finger down near the top of the Stage, moves down: the content scrolls toward the past.
    private func scrollUp(_ distance: CGFloat = 0.4, velocity: XCUIGestureVelocity = .default) {
        at(w * 0.5, h * 0.22).press(forDuration: 0.05, thenDragTo: at(w * 0.5, h * (0.22 + distance)), withVelocity: velocity, thenHoldForDuration: 0.05)
    }
    private var probe: XCUIElement { app.descendants(matching: .any)["home.history.probe"] }
    private func probeValue() -> String { (probe.value as? String) ?? "" }
    private func probe(_ key: String) -> String? {
        probeValue().split(separator: " ").first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) }
    }
    private func waitFor(_ timeout: TimeInterval, _ cond: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if cond() { return true }; usleep(150_000) }
        return cond()
    }
    private func visibleRows() -> [XCUIElement] {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'history.row.'")).allElementsBoundByIndex
            .filter { $0.exists && $0.frame.minY > 90 && $0.frame.maxY < self.h * 0.8 && $0.isHittable }
    }
    private func chips() -> [XCUIElement] {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'history.day.'")).allElementsBoundByIndex.filter(\.exists)
    }
    private var peekOpen: Bool { app.buttons[zh ? "在记忆中查看" : "Show in Memory"].exists }

    // MARK: History (item 5)

    func testAtRestOnlyThePresent() {
        launch(scene: "history-large", fixture: "large")
        XCTAssertTrue(probe.waitForExistence(timeout: 5), "history probe")
        XCTAssertTrue(waitFor(8) { (Int(self.probe("items") ?? "0") ?? 0) >= 60 }, "first page loaded: \(probeValue())")
        XCTAssertEqual(probe("inView"), "0", "at rest no history is in view")
        XCTAssertEqual(probe("bottom"), "1")
        XCTAssertTrue(visibleRows().isEmpty, "no history row on screen at rest")
        shot("1-rest")
    }

    func testScrollUpShowsThePastWithDayChips() {
        launch(scene: "history-large", fixture: "large")
        XCTAssertTrue(probe.waitForExistence(timeout: 5))
        scrollUp(0.5)
        sleep(1)
        XCTAssertEqual(probe("inView"), "1", "history in view after scrolling up: \(probeValue())")
        XCTAssertFalse(visibleRows().isEmpty, "rows of the past are on screen")
        XCTAssertFalse(chips().isEmpty, "a day chip is on screen")
        XCTAssertTrue(app.buttons["history.now"].waitForExistence(timeout: 3), "back to now")
        shot("2-scrolled")
        // Further up: the chip of the day on screen stays pinned at the top.
        scrollUp(0.6, velocity: .slow)
        sleep(1)
        let top = chips().filter { $0.frame.minY >= 90 && $0.frame.minY < 160 }
        XCTAssertFalse(top.isEmpty, "a sticky chip sits at the top of the Stage")
        shot("3-sticky")
        app.buttons["history.now"].tap()
        XCTAssertTrue(waitFor(4) { self.probe("bottom") == "1" && self.probe("inView") == "0" }, "back to the present: \(probeValue())")
    }

    func testOlderPagesLoadAsYouScroll() {
        launch(scene: "history-large", fixture: "large")
        XCTAssertTrue(probe.waitForExistence(timeout: 5))
        XCTAssertTrue(waitFor(8) { (Int(self.probe("items") ?? "0") ?? 0) >= 60 })
        // Pages keep arriving by themselves until the history is a few screens tall (taller rows in zh load more of them):
        // start counting once that has settled, then flick up until the next page comes (or give up after 40 flicks).
        var settled = -1
        _ = waitFor(10) {
            let n = Int(self.probe("items") ?? "0") ?? 0
            defer { settled = n }
            sleep(1)
            return n == settled
        }
        let first = Int(probe("items") ?? "0") ?? 0
        let oldest0 = probe("oldest")
        for _ in 0..<40 {
            scrollUp(0.6, velocity: .fast)
            if (Int(probe("items") ?? "0") ?? 0) > first { break }
        }
        sleep(2)
        let later = Int(probe("items") ?? "0") ?? 0
        XCTAssertGreaterThan(later, first, "older pages arrived while scrolling: \(probeValue())")
        XCTAssertNotEqual(probe("oldest"), oldest0, "older days are in the history")
        XCTAssertFalse(visibleRows().isEmpty, "still showing rows, no blank paper")
        shot("4-older")
    }

    func testTappingARowOpensIt() {
        launch(scene: "history-large", fixture: "large")
        XCTAssertTrue(probe.waitForExistence(timeout: 5))
        scrollUp(0.5)
        sleep(1)
        guard let row = visibleRows().last else { return XCTFail("no row on screen") }
        row.tap()
        XCTAssertTrue(waitFor(4) { self.peekOpen || self.app.buttons[self.zh ? "复制" : "Copy"].exists }, "the row opens its Peek")
        shot("5-peek")
    }

    /// Since the tab bar (ia-spec 3.1) a right swipe over the history opens nothing; Memory is one tap away.
    func testTabBarReachesMemoryFromHistory() {
        launch(scene: "history-large", fixture: "large")
        scrollUp(0.5)
        sleep(1)
        at(w * 0.2, h * 0.4).press(forDuration: 0.05, thenDragTo: at(w * 0.9, h * 0.42), withVelocity: .default, thenHoldForDuration: 0.05)
        XCTAssertTrue(app.buttons["tab.home"].isSelected, "the swipe leaves Home where it is")
        app.buttons["tab.memory"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["memory.segments"].waitForExistence(timeout: 4), "the Memory tab opens")
    }

    /// Measured on the simulator over the 5000-item fixture: scrolling up through the history (hitches, frame rate).
    func testScrollPerformance() {
        launch(scene: "history-large", fixture: "large")
        XCTAssertTrue(probe.waitForExistence(timeout: 5))
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        options.invocationOptions = [.manuallyStop]
        measure(metrics: [XCTOSSignpostMetric.scrollingAndDecelerationMetric], options: options) {
            for _ in 0..<4 { scrollUp(0.6, velocity: .fast) }
            stopMeasuring()
            app.buttons["history.now"].tap()
            sleep(1)
        }
    }

    /// Frame pacing while flinging up through 5000 items (pages load on the way): the app's own display-link meter (`-HiFrameMeter 1`).
    /// Written to the shots folder; the assertion is loose (a shared simulator), the numbers are the evidence.
    func testScrollFramePacing() {
        launch(scene: "history-large", fixture: "large", extra: ["-HiFrameMeter", "1"])
        XCTAssertTrue(probe.waitForExistence(timeout: 5))
        for _ in 0..<15 { scrollUp(0.6, velocity: .fast) }
        sleep(3)
        let v = probeValue()
        let dir = "/tmp/anethi-kb-shots/\(tag)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? (v + "\n").write(toFile: "\(dir)/history-frames.\(zh ? "zh" : "en").txt", atomically: true, encoding: .utf8)
        let frames = Double(probe("frames") ?? "0") ?? 0
        let hitches = Double(probe("hitches") ?? "0") ?? 0
        XCTAssertGreaterThan(frames, 100, "frames were measured: \(v)")
        XCTAssertLessThan(hitches / max(frames, 1), 0.25, "hitches stay rare: \(v)")
        XCTAssertGreaterThan(Int(probe("items") ?? "0") ?? 0, 300, "many pages loaded on the way: \(v)")
    }

    // MARK: Folding (item 4)

    func testFoldControlFoldsTheReport() {
        launch(scene: "run-report-done", fixture: "typical-day")
        let fold = app.buttons["result.fold"]
        XCTAssertTrue(fold.waitForExistence(timeout: 8), "a large finished report has a Fold control")
        shot("6-report-large")
        fold.tap()
        XCTAssertTrue(app.descendants(matching: .any)["result.folded"].waitForExistence(timeout: 3), "folded to one row")
        XCTAssertEqual(probe("folded"), "1")
        shot("7-report-folded")
        app.buttons["result.open"].tap()
        XCTAssertTrue(waitFor(4) { self.peekOpen }, "Open on the folded row opens the report's Peek")
    }

    func testSwipeDownFoldsTheReport() {
        launch(scene: "run-report-done", fixture: "typical-day")
        XCTAssertTrue(app.buttons["result.fold"].waitForExistence(timeout: 8))
        XCTAssertTrue(waitFor(3) { self.probe("foldable") != "-" }, "\(probeValue())")
        at(w * 0.5, h * 0.45).press(forDuration: 0.05, thenDragTo: at(w * 0.5, h * 0.62), withVelocity: .default, thenHoldForDuration: 0.02)
        XCTAssertTrue(waitFor(3) { self.probe("folded") == "1" }, "a swipe down folds it: \(probeValue())")
        XCTAssertEqual(probe("inView"), "0", "the swipe folded, it did not scroll")
        // The next swipe down scrolls into the history.
        scrollUp(0.4)
        XCTAssertTrue(waitFor(3) { self.probe("inView") == "1" }, "then the past: \(probeValue())")
    }

    func testOpeningTheReportFoldsItOnReturn() {
        launch(scene: "run-report-done", fixture: "typical-day")
        let open = app.buttons["run.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 8))
        open.tap()
        XCTAssertTrue(waitFor(4) { self.peekOpen }, "the report's Peek")
        XCTAssertEqual(probe("folded"), "0", "not folded behind the drawer")
        at(w * 0.5, h * 0.15).tap()                                         // dismiss the drawer
        app.swipeDown()
        XCTAssertTrue(waitFor(5) { self.probe("folded") == "1" }, "back on Home it is folded: \(probeValue())")
    }

    func testReadingPastATallResultFoldsItOnReturn() {
        launch(scene: "run-long-done", fixture: "typical-day")
        XCTAssertTrue(waitFor(8) { self.probe("foldable") != "-" }, "\(probeValue())")
        for _ in 0..<4 { scrollUp(0.6) }
        sleep(1)
        XCTAssertTrue(waitFor(3) { self.probe("inView") == "1" }, "scrolled into the history: \(probeValue())")
        XCTAssertEqual(probe("folded"), "0", "a tall result does not fold while it would move the page: \(probeValue())")
        app.buttons["history.now"].tap()
        XCTAssertTrue(waitFor(5) { self.probe("folded") == "1" }, "folds back at the present: \(probeValue())")
        shot("8-tall-folded")
    }
}
