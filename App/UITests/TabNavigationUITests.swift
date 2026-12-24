import XCTest

/// Lane ia-h1 (ia-spec 3.1): the tab bar replaces the sidebar and the swipe menu. Each tab opens; a pushed screen shows a visible Back
/// and returns; the left-edge swipe returns; the aliases of the old menu land on the right tab; no gesture is the only path to a screen.
/// Run: `KB_LANG=en KB_ONLY=TabNavigationUITests scripts/mac.sh test ui` (Debug build: the `route.screen` probe of `RouteHost`).
@MainActor
final class TabNavigationUITests: XCTestCase {
    var app: XCUIApplication!
    let lang = ProcessInfo.processInfo.environment["KB_LANG"] ?? "en"

    override func setUp() { continueAfterFailure = true }

    private func launch(fixture: String = "typical-day", extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-HiFixture", fixture, "-HiLang", lang] + extra
        app.launch()
        XCTAssertTrue(tab("home").waitForExistence(timeout: 20), "the tab bar shows Home")
        sleep(1)
    }

    private func tab(_ name: String) -> XCUIElement { app.buttons["tab." + name] }
    private var back: XCUIElement { app.buttons["nav.back"] }
    /// A header button of the selected tab. The three tab stacks stay mounted (each tab keeps its own path, ia-spec 3.1), so the headers
    /// of the other tabs remain in the element tree, invisible and not hittable; the first match may be one of them (Memory's Search
    /// sits where Home's Settings is).
    private func headerButton(_ id: String) -> XCUIElement {
        app.buttons.matching(identifier: id).allElementsBoundByIndex.first(where: { $0.isHittable }) ?? app.buttons[id].firstMatch
    }
    /// The probe of the pushed screen on top (absent at a tab root).
    private var screen: XCUIElement { app.otherElements["route.screen"] }

    private func waitFor(_ timeout: TimeInterval, _ cond: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if cond() { return true }; usleep(150_000) }
        return cond()
    }

    private func atRoot() -> Bool { waitFor(4) { !self.back.exists || !self.back.isHittable } }

    // MARK: Tabs

    func testEachTabOpens() {
        launch()
        tab("memory").tap()
        XCTAssertTrue(app.otherElements["memory.segments"].waitForExistence(timeout: 5) || app.buttons["nav.calendar"].waitForExistence(timeout: 2),
                      "Memory shows its segments and Calendar")
        XCTAssertTrue(tab("memory").isSelected)
        tab("anet").tap()
        XCTAssertTrue(app.buttons["anet.thisPhone"].waitForExistence(timeout: 5), "ANet lists This phone")
        XCTAssertTrue(app.buttons["anet.pair"].exists, "Pair a computer is always visible")
        XCTAssertTrue(tab("anet").isSelected)
        tab("home").tap()
        XCTAssertTrue(waitFor(3) { self.tab("home").isSelected })
    }

    // MARK: Push and Back

    func testPushedScreenShowsBackAndReturns() {
        launch()
        headerButton("nav.settings").tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5), "a pushed screen shows a visible Back")
        XCTAssertEqual(screen.value as? String, "settings")
        back.tap()
        XCTAssertTrue(atRoot(), "Back returns to the tab root")

        tab("anet").tap()
        XCTAssertTrue(app.buttons["anet.thisPhone"].waitForExistence(timeout: 5))
        app.buttons["anet.thisPhone"].tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertEqual(screen.value as? String, "thisPhone")
        back.tap()
        XCTAssertTrue(atRoot())
    }

    /// Pushes screens that do not take focus: Search raises the keyboard, which hides the tab bar (see the next test).
    func testSelectingTheTabAgainReturnsToItsRoot() {
        launch()
        headerButton("nav.settings").tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertEqual(screen.value as? String, "settings")
        XCTAssertTrue(tab("home").isHittable, "the tab bar shows on Settings")
        tab("home").tap()
        XCTAssertTrue(atRoot(), "the selected tab again pops to its root")

        tab("anet").tap()
        XCTAssertTrue(app.buttons["anet.thisPhone"].waitForExistence(timeout: 5))
        app.buttons["anet.thisPhone"].tap()
        XCTAssertTrue(waitFor(5) { (self.screen.value as? String) == "thisPhone" })
        tab("anet").tap()
        XCTAssertTrue(atRoot(), "the ANet tab again pops This phone")
        XCTAssertTrue(app.buttons["anet.thisPhone"].waitForExistence(timeout: 3))
    }

    /// Search takes focus at once; while the software keyboard is up the tab bar leaves, and Back is the way out. Skipped when the
    /// simulator types on a hardware keyboard (no software keyboard shows).
    func testTabBarHidesWhileSearchHasFocus() throws {
        launch()
        headerButton("nav.search").tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertEqual(screen.value as? String, "search")
        guard app.keyboards.firstMatch.waitForExistence(timeout: 4) else { throw XCTSkip("no software keyboard") }
        XCTAssertTrue(waitFor(3) { !self.tab("home").exists }, "the tab bar leaves while the keyboard is up")
        back.tap()
        XCTAssertTrue(atRoot(), "Back returns to Home")
        XCTAssertTrue(tab("home").waitForExistence(timeout: 4), "the tab bar returns with the keyboard down")
    }

    func testLeftEdgeSwipeReturns() {
        launch()
        headerButton("nav.settings").tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertTrue(atRoot(), "the left-edge swipe returns to the tab root")
    }

    func testEachTabKeepsItsOwnPath() {
        launch()
        headerButton("nav.settings").tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        tab("anet").tap()
        XCTAssertTrue(app.buttons["anet.thisPhone"].waitForExistence(timeout: 5), "ANet opens at its root")
        tab("home").tap()
        XCTAssertTrue(waitFor(4) { (self.screen.value as? String) == "settings" }, "Home keeps the screen pushed on it")
    }

    // MARK: Aliases of the old menu (ia-spec 3.1 table)

    func testApprovalsAliasPushesAllRequestsOnHome() {
        launch(fixture: "approvals-history", extra: ["-HiPaired", "1", "-HiPage", "approvals"])
        XCTAssertTrue(waitFor(6) { self.tab("home").isSelected && (self.screen.value as? String) == "requests" })
        XCTAssertTrue(back.exists)
    }

    func testTasksAliasPushesAllTasksOnHome() {
        launch(fixture: "tasks-mixed", extra: ["-HiPage", "tasks"])
        XCTAssertTrue(waitFor(6) { self.tab("home").isSelected && (self.screen.value as? String) == "allTasks" })
    }

    func testMomentsAliasOpensTheMemorySegment() {
        launch(extra: ["-HiPage", "moments"])
        XCTAssertTrue(waitFor(6) { self.tab("memory").isSelected })
        XCTAssertFalse(back.exists && back.isHittable, "a segment is a tab root, not a pushed screen")
    }

    func testAgentsAndANetAliasesOpenTheANetTab() {
        for page in ["agents", "anet"] {
            launch(fixture: "agents-3", extra: ["-HiPaired", "1", "-HiPage", page])
            XCTAssertTrue(waitFor(6) { self.tab("anet").isSelected }, "\(page) lands on the ANet tab")
            app.terminate()
        }
    }

    func testSettingsAliasIsPushedOnTheCurrentTab() {
        launch(fixture: "storage-1_2gb", extra: ["-HiPage", "settings"])
        XCTAssertTrue(waitFor(6) { (self.screen.value as? String) == "settings" })
        XCTAssertTrue(tab("home").isSelected)
    }

    // MARK: No gesture is the only path

    func testLongPressMenusHaveAVisibleMoreButton() {
        launch()
        tab("memory").tap()
        let more = app.buttons[lang.hasPrefix("zh") ? "更多" : "More"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 8), "a memory row offers its menu through a visible More button")
        more.tap()
        XCTAssertTrue(app.buttons[lang.hasPrefix("zh") ? "复制" : "Copy"].firstMatch.waitForExistence(timeout: 3), "More opens the row's menu")
    }
}
