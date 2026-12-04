import UIKit
import XCTest

/// Doc 31 3.5, the image key drawer in Settings (review fix: the check is committed, not a temporary test).
/// The key is a dummy (`CARD_KEY_UI_VALUE` may override it; never a real key): requests made with it would simply be refused.
/// Asserts: the pasted key appears in no element, the pasteboard is empty after Save and after a dismiss without Save, the status
/// reads "Your own key", and "Use built-in key" goes back. Environment (`TEST_RUNNER_` prefix through xcodebuild): `KB_LANG`, `KB_TAG`.
/// Screenshots of the own-key state go to `/tmp/anethi-kb-shots/<tag>/<name>.<lang>.<width>.png` (default size and xxxL).
@MainActor
final class CardKeyDrawerUITests: XCTestCase {
    var app: XCUIApplication!
    let lang = ProcessInfo.processInfo.environment["KB_LANG"] ?? "en"
    let tag = ProcessInfo.processInfo.environment["KB_TAG"] ?? "cards-key"
    let dummy = ProcessInfo.processInfo.environment["CARD_KEY_UI_VALUE"] ?? "test-own-key-ui-0000"
    var zh: Bool { lang.hasPrefix("zh") }

    private var ownText: String { zh ? "你自己的密钥" : "Your own key" }
    private var builtInText: String { zh ? "内置密钥" : "Built-in key" }

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-HiScene", "page-settings", "-HiLang", lang, "-HiScrollTo", "settings-cards"] + extra
        app.launch()
        // 60 s: the first launch on a cold simulator also compiles the intent model (two zh runs missed 20 s).
        XCTAssertTrue(replace.waitForExistence(timeout: 60), "the image key row")
        sleep(1)
    }

    private func shot(_ name: String) {
        let dir = "/tmp/anethi-kb-shots/\(tag)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = "\(dir)/\(name).\(zh ? "zh" : "en").\(Int(app.frame.width)).png"
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: path))
        let att = XCTAttachment(screenshot: app.screenshot()); att.name = name; att.lifetime = .keepAlways; add(att)
    }

    private var replace: XCUIElement { app.buttons["settings.imageKey.replace"] }
    private var reset: XCUIElement { app.buttons["settings.imageKey.reset"] }
    private var field: XCUIElement { app.descendants(matching: .any)["settings.imageKey.field"] }
    private var save: XCUIElement { app.buttons["settings.imageKey.save"] }
    private func status(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Opens the drawer and pastes the dummy key through the edit menu (the way a person does; the app never reads the pasteboard).
    private func pasteKey() {
        replace.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 8), "the key field")
        UIPasteboard.general.string = dummy
        field.tap()
        sleep(1)
        let paste = app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", ["Paste", "粘贴"])).firstMatch
        if !paste.waitForExistence(timeout: 2) { field.press(forDuration: 1.2) }
        XCTAssertTrue(paste.waitForExistence(timeout: 5), "the edit menu's Paste")
        paste.tap()
        sleep(1)
    }

    private func assertKeyNowhere(_ file: StaticString = #filePath, _ line: UInt = #line) {
        XCTAssertFalse(app.debugDescription.contains(dummy), "the key appears in an element", file: file, line: line)
    }

    func testSavedKeyIsNeverShownAndThePasteboardIsCleared() {
        launch()
        if reset.exists { reset.tap(); sleep(1) }    // a previous run left the own key
        XCTAssertTrue(status(builtInText).waitForExistence(timeout: 5))
        pasteKey()
        assertKeyNowhere()
        XCTAssertTrue(save.isEnabled, "the paste reached the field")
        save.tap()
        XCTAssertTrue(status(ownText).waitForExistence(timeout: 5), "status: own key")
        XCTAssertFalse(UIPasteboard.general.hasStrings, "the pasteboard is cleared after Save")
        assertKeyNowhere()
        XCTAssertTrue(reset.exists)
        shot("settings-cards-own")

        // The own-key row (two outline buttons beside the label) at the largest text size.
        app.terminate()
        launch(["-HiDynamicType", "xxxl"])
        XCTAssertTrue(status(ownText).waitForExistence(timeout: 5))
        XCTAssertTrue(reset.exists)
        assertKeyNowhere()
        shot("settings-cards-own.xxxl")

        // Use built-in key goes back; the drawer opens empty (nothing pre-fills it).
        reset.tap()
        XCTAssertTrue(status(builtInText).waitForExistence(timeout: 5), "status: built-in key")
        XCTAssertFalse(reset.exists)
        replace.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertFalse(save.isEnabled, "the field is empty")
        assertKeyNowhere()
    }

    func testDismissWithoutSaveClearsTheDraftAndThePasteboard() {
        launch()
        if reset.exists { reset.tap(); sleep(1) }
        pasteKey()
        XCTAssertTrue(save.isEnabled)
        // Closed by a swipe, not Save.
        app.swipeDown(velocity: .fast)
        if field.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap() }
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "the drawer closed")
        XCTAssertFalse(UIPasteboard.general.hasStrings, "the pasteboard is cleared on dismiss")
        XCTAssertTrue(status(builtInText).exists, "nothing was saved")
        replace.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertFalse(save.isEnabled, "the field is empty on the next open")
        assertKeyNowhere()
    }
}
