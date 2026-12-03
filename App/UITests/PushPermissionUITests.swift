import XCTest

/// Push end to end on the simulator (scripts/push-e2e.sh perm): grants notification permission to the installed app the way a person
/// does, by tapping Allow on the system prompt, so the alert phase can show a real banner worded by the Notification Service Extension.
/// `simctl privacy` has no notifications service. Not part of the normal UI test run's assertions about the app itself.
@MainActor
final class PushPermissionUITests: XCTestCase {
    func testAllowNotifications() {
        let app = XCUIApplication()
        app.launchArguments = ["-HiAskNotifications", "1", "-HiFixture", "empty"]
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // English or Chinese system language: the button is "Allow" / "允许".
        let allow = springboard.alerts.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "允许"])).firstMatch
        if allow.waitForExistence(timeout: 15) {
            allow.tap()
        }
        // Already granted (a second run): no prompt; either way the app must still be running.
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    }
}
