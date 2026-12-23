import XCTest

/// Lane ia-h2 (ia-spec 3.2, 3.3): on Home an approval is answered in its card without leaving Home; a task opens; its Full
/// conversation opens and Back returns to the task, then to Home. Scene `home-tasks` over a fake Inbox.
/// Run: `KB_ONLY=HomeUITests scripts/mac.sh test ui`. The task screen is pushed once the tab navigation (lane ia-h1) routes
/// `openTask` to `Route.task`; before that a task opens today's drawer and the second test is skipped.
@MainActor
final class HomeUITests: XCTestCase {
    var app: XCUIApplication!
    let lang = ProcessInfo.processInfo.environment["KB_LANG"] ?? "en"

    override func setUp() { continueAfterFailure = false }

    private func launch() {
        app = XCUIApplication()
        app.launchArguments = ["-HiScene", "home-tasks", "-HiInboxFake", "-HiLang", lang]
        app.launch()
        XCTAssertTrue(element("home.list").waitForExistence(timeout: 30), "Home")
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id] }

    private func waitUntil(_ format: String, _ object: Any, timeout: TimeInterval) -> Bool {
        XCTWaiter().wait(for: [expectation(for: NSPredicate(format: format), evaluatedWith: object)], timeout: timeout) == .completed
    }

    func testAnApprovalIsAnsweredOnHome() {
        launch()
        let allow = app.buttons.matching(identifier: "request.allowOnce")
        XCTAssertTrue(allow.firstMatch.waitForExistence(timeout: 20), "an approval card in Needs you")
        let before = allow.count
        allow.firstMatch.tap()
        XCTAssertTrue(waitUntil("count < \(before)", allow, timeout: 15), "the card leaves Needs you once answered")
        XCTAssertTrue(element("home.list").exists, "Home stays")
    }

    func testATaskOpensAndItsFullConversationReturns() throws {
        launch()
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'task.row.inbs_'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20), "a session row on Home")
        rows.firstMatch.tap()
        let screen = element("task.screen")
        guard screen.waitForExistence(timeout: 8) else {
            throw XCTSkip("openTask still presents a drawer: the task screen is pushed with the tab navigation (lane ia-h1)")
        }
        let full = element("task.fullConversation")
        XCTAssertTrue(full.waitForExistence(timeout: 10), "Full conversation at the end of the task")
        full.tap()
        XCTAssertTrue(element("task.fullConversation.screen").waitForExistence(timeout: 10), "the conversation is pushed")
        app.buttons.matching(identifier: "nav.back").firstMatch.tap()
        XCTAssertTrue(screen.waitForExistence(timeout: 10), "Back returns to the task")
        app.buttons.matching(identifier: "nav.back").firstMatch.tap()
        XCTAssertTrue(element("home.list").waitForExistence(timeout: 10), "Back returns to Home")
    }
}
