import XCTest

/// Lane ia-h3 (ia-spec 3.10): the setup guide of the first launch. `-HiSetupGuide` shows it as on a new installation (debug builds
/// suppress it for every other `-Hi…` launch). The steps already settled on this simulator (notifications decided) are left out, so the
/// test walks whatever steps are shown, with the second action of each, and ends with Start.
@MainActor
final class SetupGuideUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() { continueAfterFailure = false }

    /// The launch runs on the main actor, as in the other UI tests: `setUp` overrides a nonisolated method of `XCTestCase`.
    private func launch() {
        app = XCUIApplication()
        app.launchArguments = ["-HiFixture", "empty", "-HiLang", "en", "-HiSetupGuide"]
        app.launch()
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    func testTheGuideWalksToStartAndDoesNotReturn() {
        launch()
        let steps = ["setup.guide.notifications", "setup.guide.pair", "setup.guide.ready"]
        var shown = false
        for _ in 0..<40 {
            if steps.contains(where: { element($0).exists }) { shown = true; break }
            usleep(500_000)
        }
        XCTAssertTrue(shown, "a step of the guide")

        if element("setup.guide.notifications").exists {
            XCTAssertTrue(app.staticTexts["Requests and results arrive as notifications."].exists)
            element("setup.notNow").tap()
        }
        if element("setup.guide.pair").waitForExistence(timeout: 3) {
            XCTAssertTrue(app.staticTexts["In ANet One, open ANet > Pair a device and scan the code."].exists)
            element("setup.pair.later").tap()
        }
        XCTAssertTrue(element("setup.guide.ready").waitForExistence(timeout: 3), "the Ready step is always last")
        element("setup.start").tap()
        XCTAssertTrue(element("setup.guide.ready").waitForNonExistence(timeout: 3), "Start closes the guide")

        // The next launch lets the guide decide as on a real launch (`-HiSetupGuideKeep` neither suppresses it nor forgets that it
        // was finished): a finished guide does not return. A launch without the flag would suppress it and prove nothing.
        app.terminate()
        app.launchArguments = ["-HiFixture", "empty", "-HiLang", "en", "-HiSetupGuideKeep"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        sleep(3)
        XCTAssertFalse(steps.contains { element($0).exists }, "a finished guide is remembered")
    }
}
