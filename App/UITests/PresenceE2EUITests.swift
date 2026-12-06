import XCTest

/// End to end, in the simulator, with the REAL kernel, journal, presence bridge and Live Activity (doc 17 s9.1, s14):
/// start a task from the composer (long-press send -> "Task · phone"), approve its first write, pause it while the next model request is in
/// flight, kill the app, relaunch, see it paused, resume, and let it finish. The model is the scripted one (`-HiHarnessScript e2e`,
/// `App/Sources/Debug/PresenceE2E.swift`); nothing goes to a network. A second test cuts the network mid-request (`hi://debug/offline`) and
/// brings it back.
///
/// Proof that no completed tool call ran twice is read from the app's journal and trace by `scripts/presence-e2e.sh` after the run
/// (the UI test cannot read the app's container). Screenshots: `/tmp/anethi-presence-e2e/<tag>/<name>.png`.
///
/// Run: `KB_ONLY=PresenceE2EUITests scripts/mac.sh test ui` (or `scripts/presence-e2e.sh`, which also uninstalls the app first and collects
/// the evidence).
@MainActor
final class PresenceE2EUITests: XCTestCase {
    var app: XCUIApplication!
    let tag = ProcessInfo.processInfo.environment["KB_TAG"] ?? "e2e"
    let args = ["-HiLang", "en", "-HiHarnessScript", "e2e", "-HiPresenceMirror"]

    override func setUp() { continueAfterFailure = true }

    private func launch() {
        app = XCUIApplication()
        app.launchArguments = args
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "composer text view")
        sleep(1)
    }

    private func shot(_ name: String) {
        let dir = "/tmp/anethi-presence-e2e/\(tag)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        let att = XCTAttachment(screenshot: app.screenshot()); att.name = name; att.lifetime = .keepAlways; add(att)
    }

    private var mirror: String { (app.descendants(matching: .any)["presence.mirror"].value as? String) ?? "" }

    /// Waits until the Live Activity mirror (what the bridge last sent to ActivityKit) contains `text`.
    @discardableResult
    private func expectCard(_ text: String, timeout: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let p = NSPredicate(format: "value CONTAINS %@", text)
        let ok = XCTWaiter().wait(for: [expectation(for: p, evaluatedWith: app.descendants(matching: .any)["presence.mirror"])], timeout: timeout) == .completed
        XCTAssertTrue(ok, "Live Activity never showed '\(text)'; last: \(mirror)", file: file, line: line)
        return ok
    }

    private func element(containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func startTaskOnPhone(_ text: String) {
        app.textViews.firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8), "software keyboard")
        app.typeText(text)
        let primary = app.descendants(matching: .any)["home.primary"]
        XCTAssertTrue(primary.waitForExistence(timeout: 5))
        primary.press(forDuration: 0.9)
        if !app.buttons["mode.task.phone"].waitForExistence(timeout: 2.5) { primary.press(forDuration: 1.2) }
        XCTAssertTrue(app.buttons["mode.task.phone"].waitForExistence(timeout: 4), "send menu with Task · phone")
        shot("01-send-menu")
        app.buttons["mode.task.phone"].tap()
    }

    /// Until the first tool call has settled (the card's progress moves past the first turn); taps Approve if the Stage asks.
    private func waitForFirstStepApprovingIfAsked() {
        let approve = app.buttons["Approve"]
        let end = Date().addingTimeInterval(20)
        while Date() < end {
            if approve.exists {
                XCTAssertTrue(mirror.contains("state=needsAttention"), "an approval on the Stage is Needs attention on the card: \(mirror)")
                shot("03-approval")
                approve.tap()
            }
            if mirror.contains("progress=2/") { return }
            usleep(200_000)
        }
        XCTFail("the first tool call never settled; card: \(mirror)")
    }

    func testPauseKillRelaunchResumeFinishesWithoutRepeatingAStep() {
        launch()
        startTaskOnPhone("Save a note that the weekly plan is ready, then check it is in my notes")
        XCTAssertTrue(app.buttons["run.pause"].waitForExistence(timeout: 10), "the run card with Pause")
        expectCard("run=")
        shot("02-run-started")

        // First model turn: capture_note. It writes, so depending on this phone's default trust the owner may be asked first
        // (needs attention on the card, Approve on the Stage).
        waitForFirstStepApprovingIfAsked()

        // The note is saved; the second model request is slow (8 s). Pause while it is in flight.
        sleep(1)
        XCTAssertTrue(app.buttons["run.pause"].waitForExistence(timeout: 5))
        app.buttons["run.pause"].tap()
        XCTAssertTrue(app.buttons["run.resume"].waitForExistence(timeout: 8), "the card says Paused with Resume")
        expectCard("state=paused")
        shot("04-paused")

        // Kill the app (like a force quit) and come back.
        app.terminate()
        sleep(2)
        launch()
        XCTAssertTrue(app.buttons["run.resume"].waitForExistence(timeout: 15), "after a relaunch the run is still paused, with Resume")
        expectCard("state=paused")
        shot("05-relaunched-paused")

        app.buttons["run.resume"].tap()
        expectCard("state=thinking", timeout: 10)
        shot("06-resumed")
        // The repeated request (8 s), then the answer.
        XCTAssertTrue(element(containing: "Saved the note and found it").waitForExistence(timeout: 30), "the run finished with the scripted answer")
        expectCard("state=completed", timeout: 10)
        shot("07-done")
    }

    // MARK: Research (round 5, owner item 1)

    /// The owner's words, the language the app speaks for this run, and the step lines the card must show in it.
    private var lang: String { (ProcessInfo.processInfo.environment["KB_LANG"] ?? "en").hasPrefix("zh") ? "zh-Hans" : "en" }
    private var zh: Bool { lang == "zh-Hans" }
    private let research = "帮我调研一下康冠科技，形成一份报告"
    private var searching: String { zh ? "正在网上搜索" : "Searching the web" }
    /// "Reading page 2" while counting, "Reading a page" after a relaunch (no number then): both contain this.
    private var reading: String { zh ? "网页" : "page" }
    private var writing: String { zh ? "正在写报告" : "Writing the report" }
    private var researchArgs: [String] { ["-HiLang", lang, "-HiHarnessScript", "research", "-HiPresenceMirror"] }

    private func launchResearch(draft: Bool) {
        app = XCUIApplication()
        app.launchArguments = researchArgs + (draft ? ["-HiE2EDraft", research] : [])
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "composer text view")
        sleep(1)
    }

    /// Plain send, no menu: the router must start the task on this phone by itself (no computer is paired on a fresh install).
    private func sendResearch() {
        let primary = app.descendants(matching: .any)["home.primary"]
        XCTAssertTrue(primary.waitForExistence(timeout: 5))
        // Let the router settle on the mode word (Jev loads in the first seconds of a cold launch).
        let mode = app.buttons["home.mode"]
        let task = NSPredicate(format: "label CONTAINS[c] %@", zh ? "任务" : "Task")
        let decided = XCTWaiter().wait(for: [expectation(for: task, evaluatedWith: mode)], timeout: 30) == .completed
        shot("r01-composer-\(lang)")
        XCTAssertTrue(decided, "the mode word says Task once Jev has decided (it said: \(mode.label))")
        primary.tap()
    }

    func testResearchStartsByItselfPausesKillsResumesAndOpensTheReport() {
        launchResearch(draft: true)
        sendResearch()
        XCTAssertTrue(app.buttons["run.pause"].waitForExistence(timeout: 12), "the research task started on this phone without a menu")
        shot("r02-started-\(lang)")
        expectCard("run=")
        expectCard(searching, timeout: 12)
        shot("r03-searching-\(lang)")

        // The page read is slow (8 s): pause while it is in flight. The web call is cancelled at once (interruptible) and not recorded.
        expectCard(reading, timeout: 25)
        shot("r04-reading-\(lang)")
        app.buttons["run.pause"].tap()
        XCTAssertTrue(app.buttons["run.resume"].waitForExistence(timeout: 6), "paused within seconds, mid web call")
        expectCard("state=paused")
        shot("r05-paused-\(lang)")

        // Kill and relaunch (no draft this time): still paused.
        app.terminate()
        sleep(2)
        launchResearch(draft: false)
        XCTAssertTrue(app.buttons["run.resume"].waitForExistence(timeout: 15), "after a relaunch the research run is still paused")
        expectCard("state=paused")
        shot("r06-relaunched-paused-\(lang)")

        app.buttons["run.resume"].tap()
        expectCard(reading, timeout: 10)                  // the interrupted page read is repeated; the search is not
        expectCard(writing, timeout: 20)
        shot("r07-writing-\(lang)")
        XCTAssertTrue(element(containing: "报告已写好").waitForExistence(timeout: 30), "the run finished with its short answer")
        expectCard("state=completed", timeout: 10)
        let open = app.buttons["run.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 8), "the finished research run offers Open (its report)")
        shot("r08-done-\(lang)")
        open.tap()
        XCTAssertTrue(element(containing: "康冠科技调研报告").waitForExistence(timeout: 8), "Open shows the saved report")
        // The report is a Markdown document (doc ux-v4/34): the Peek shows its title and first lines, Open reads it full screen with its sources.
        let full = app.buttons["doc.peek.open"]
        XCTAssertTrue(full.waitForExistence(timeout: 8), "the report note carries a document")
        shot("r09-report-\(lang)")
        full.tap()
        XCTAssertTrue(element(containing: "ir.example.com").waitForExistence(timeout: 8), "the report keeps its sources")
        shot("r10-report-full-\(lang)")
    }

    func testResearchKeepsGoingWhenTheOwnerLeavesAndComesBack() {
        launchResearch(draft: true)
        sendResearch()
        XCTAssertTrue(app.buttons["run.pause"].waitForExistence(timeout: 12), "the research task started")
        expectCard(reading, timeout: 25)
        // Leave the app mid-run (Home). The Live Activity is what the owner sees now.
        XCUIDevice.shared.press(.home)
        sleep(2)
        let springboard = XCUIScreen.main.screenshot()
        let dir = "/tmp/anethi-presence-e2e/\(tag)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? springboard.pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/b01-left-app-\(lang).png"))
        sleep(6)
        app.activate()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 10))
        shot("b02-back-\(lang)")
        XCTAssertTrue(element(containing: "报告已写好").waitForExistence(timeout: 40), "the run went on (in the background or after coming back) and finished")
        expectCard("state=completed", timeout: 10)
        XCTAssertTrue(app.buttons["run.open"].waitForExistence(timeout: 8))
        shot("b03-done-\(lang)")
    }

    /// Opt-in live run (`HI_LIVE=1 KB_ONLY=PresenceE2EUITests/testLiveResearchWithRealModelAndWeb scripts/mac.sh test ui`): the real DeepSeek
    /// and Gravitex keys of the dev build (Secrets.xcconfig, never printed), no script. Leaves the app mid-run once (the island), then waits
    /// for the report and opens it.
    func testLiveResearchWithRealModelAndWeb() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HI_LIVE"] == "1", "live run is opt-in (HI_LIVE=1)")
        app = XCUIApplication()
        app.launchArguments = ["-HiLang", lang, "-HiPresenceMirror", "-HiE2EDraft", research]
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30))
        sleep(1)
        sendResearch()
        XCTAssertTrue(app.buttons["run.pause"].waitForExistence(timeout: 15), "the research task started on this phone")
        shot("l02-started-\(lang)")
        expectCard(searching, timeout: 60)
        shot("l03-searching-\(lang)")
        XCUIDevice.shared.press(.home)
        sleep(3)
        let dir = "/tmp/anethi-presence-e2e/\(tag)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/l04-island-\(lang).png"))
        sleep(5)
        app.activate()
        let open = app.buttons["run.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 300), "the live research run finished with its report")
        shot("l05-done-\(lang)")
        open.tap()
        sleep(2)
        shot("l06-report-\(lang)")
        app.swipeUp()
        shot("l07-report-more-\(lang)")
    }

    func testNetworkLossWaitsThenGoesOnWhenItReturns() {
        // The network goes away 2 s into the slow second request and comes back 7 s later, in the same process (`-HiNetFault 2:7`).
        app = XCUIApplication()
        app.launchArguments = args + ["-HiNetFault", "2:7"]
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "composer text view")
        sleep(1)
        startTaskOnPhone("Save a note that the weekly plan is ready, then check it is in my notes")
        waitForFirstStepApprovingIfAsked()
        expectCard("Waiting for the network", timeout: 10)
        XCTAssertTrue(mirror.contains("state=waiting"), "offline is Waiting, not a failure: \(mirror)")
        shot("net-01-offline")
        expectCard("state=thinking", timeout: 12)
        shot("net-02-back")
        XCTAssertTrue(element(containing: "Saved the note and found it").waitForExistence(timeout: 30), "the run went on and finished")
        expectCard("state=completed", timeout: 10)
        shot("net-03-done")
    }
}
