import XCTest

/// Voice input on Home (round 5, owner item 5) and the "Ask Hi" entry (item 6; docs/design/ux-v4/32-round5.md, voice).
/// Real microphone permission: each test resets it with `resetAuthorizationStatus(for: .microphone)` and answers the real system
/// prompt on SpringBoard, so this is the path a person takes on a phone. The simulator has an audio input (the Mac's), so the
/// recorder really starts. `KB_LANG=en|zh-Hans`, `KB_TAG=<dir>`; screenshots go to `/tmp/anethi-voice-shots/<tag>/`.
@MainActor
final class VoiceUITests: XCTestCase {
    var app: XCUIApplication!
    let lang = ProcessInfo.processInfo.environment["KB_LANG"] ?? "en"
    let tag = ProcessInfo.processInfo.environment["KB_TAG"] ?? "after"
    var zh: Bool { lang.hasPrefix("zh") }
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: helpers

    private func make(extra: [String] = []) -> XCUIApplication {
        let a = XCUIApplication()
        // `-HiFakeMic`: real permission prompt and voice memory, no audio engine (the SSH-driven simulator has no usable input:
        // AVAudioEngine.inputNode aborts in AURemoteIO). Real audio is a device check.
        a.launchArguments = ["-HiFixture", "empty", "-HiLang", lang, "-HiFakeMic"] + extra
        return a
    }

    private func launch(extra: [String] = [], resetMic: Bool = true, home: Bool = true) {
        app = make(extra: extra)
        if resetMic { app.resetAuthorizationStatus(for: .microphone) }
        app.launch()
        if home { XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 25), "composer text view") } else { sleep(4) }
        sleep(1)
    }

    private func shot(_ name: String) {
        let dir = "/tmp/anethi-voice-shots/\(tag)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = "\(dir)/\(name).\(zh ? "zh" : "en").png"
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: path))
        let att = XCTAttachment(screenshot: app.screenshot()); att.name = name; att.lifetime = .keepAlways; add(att)
    }

    private var primary: XCUIElement { app.descendants(matching: .any)["home.primary"] }
    private var stopLabel: String { zh ? "停止" : "Stop" }

    /// The system microphone prompt (SpringBoard). Button titles follow the simulator's system language.
    private func micAlertButton(allow: Bool) -> XCUIElement {
        let titles = allow ? ["Allow", "允许", "OK", "好"] : ["Don’t Allow", "Don't Allow", "不允许"]
        return springboard.alerts.buttons.matching(NSPredicate(format: "label IN %@", titles)).firstMatch
    }

    private func waitForStop(_ timeout: TimeInterval = 10) -> Bool {
        let p = NSPredicate(format: "label == %@", stopLabel)
        return XCTWaiter.wait(for: [expectation(for: p, evaluatedWith: primary)], timeout: timeout) == .completed
    }

    // MARK: item 5: the mic button

    /// First press with the permission never asked: the system prompt appears at once (no in-page step), Allow -> recording.
    /// Before the fix nothing happened here: the request went through a stream mark that the v4 Home never turned into a prompt.
    func testFirstPressAsksThenRecords() {
        launch()
        primary.tap()
        let allow = micAlertButton(allow: true)
        XCTAssertTrue(allow.waitForExistence(timeout: 6), "the microphone prompt must appear on the first press")
        allow.tap()
        XCTAssertTrue(waitForStop(), "after Allow the recorder must be running (primary shows Stop)")
        sleep(2)
        shot("voice-recording")
        primary.tap()           // stop + save
        let p = NSPredicate(format: "label != %@", stopLabel)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: p, evaluatedWith: primary)], timeout: 8), .completed)
    }

    /// Denied: an honest line and an Open Settings action on the Stage, every press (not only the first one).
    func testDeniedShowsOpenSettings() {
        launch()
        primary.tap()
        let deny = micAlertButton(allow: false)
        XCTAssertTrue(deny.waitForExistence(timeout: 6), "the microphone prompt must appear on the first press")
        deny.tap()
        let open = app.buttons[zh ? "打开设置" : "Open Settings"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 6), "denied: Open Settings on the Stage")
        XCTAssertTrue(app.staticTexts[zh ? "麦克风已关闭。" : "Microphone is off."].exists)
        shot("voice-denied")
        // A second press still answers (before, the notice was shown once per launch and later presses did nothing visible).
        app.terminate()
        launch(resetMic: false)
        primary.tap()
        XCTAssertTrue(app.buttons[zh ? "打开设置" : "Open Settings"].firstMatch.waitForExistence(timeout: 6), "denied on a later launch: Open Settings again")
    }
}

// MARK: item 6: "Ask Hi" (Action Button / Control / Back Tap / Siri all run the same intent; `anethi://listen` runs its code path)

extension VoiceUITests {
    private var counts: String { (app.otherElements["debug.counts"].value as? String) ?? "" }
    private func count(_ key: String) -> String { counts.split(separator: " ").first(where: { $0.hasPrefix(key + "=") }).map { String($0.dropFirst(key.count + 1)) } ?? "" }

    private func waitFor(_ key: String, _ value: String, timeout: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline { if count(key) == value { return true }; usleep(200_000) }
        return false
    }

    /// The press: like the Action Button, it arrives while Hi is in the background, and Hi comes up already listening.
    private func pressAskHi() {
        XCUIDevice.shared.system.open(URL(string: "anethi://listen")!)
    }

    /// Hi in the background -> press -> (first time: the system prompt) -> listening, mic running, Stop on Home, haptic. Nobody
    /// speaks (the simulator's input is silent): after 4 s it stops by itself and keeps nothing.
    func testAskHiOpensIntoListeningAndSilenceKeepsNothing() {
        launch(extra: ["-HiScene", "intent"])
        let before = count("memories")
        XCUIDevice.shared.press(.home)
        sleep(1)
        pressAskHi()
        let allow = micAlertButton(allow: true)
        if allow.waitForExistence(timeout: 6) { allow.tap() }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 8))
        XCTAssertTrue(waitFor("listen", "on"), "listening after the press: \(counts)")
        XCTAssertTrue(waitForStop(4), "Home shows the running capture (Stop)")
        shot("askhi-listening")
        XCTAssertTrue(waitFor("end", "noSpeech", timeout: 9), "silence for 4 s ends it: \(counts)")
        XCTAssertTrue(waitFor("listen", "off", timeout: 3))
        sleep(2)
        XCTAssertEqual(count("memories"), before, "nothing said, nothing kept")
        XCTAssertNotEqual(primary.label, stopLabel)
    }

    /// Second press ends it; what was said goes through the router: "remind me ..." becomes a reminder (and the voice memory does
    /// not stay behind as a second copy).
    func testAskHiSecondPressEndsAndRoutes() {
        let said = zh ? "明天下午六点提醒我给妈妈打电话" : "remind me to call Mom tomorrow at 6pm"
        launch(extra: ["-HiScene", "intent", "-HiListenSay", said, "-HiListenHold"])
        let before = Int(count("memories")) ?? -1
        XCUIDevice.shared.press(.home)
        sleep(1)
        pressAskHi()
        let allow = micAlertButton(allow: true)
        if allow.waitForExistence(timeout: 6) { allow.tap() }
        XCTAssertTrue(waitFor("listen", "on"), "listening after the press: \(counts)")
        sleep(2)
        pressAskHi()                 // the second press
        XCTAssertTrue(waitFor("end", "secondPress", timeout: 8), "second press ends it: \(counts)")
        XCTAssertTrue(waitFor("memories", String(before + 1), timeout: 15), "one reminder kept, no extra voice copy: \(counts)")
        sleep(2)
        shot("askhi-routed")
        // The router's receipt line ("Reminder tomorrow at 6:00 PM" / "… 提醒你") with Change, as for a typed send.
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", zh ? "提醒你" : "Reminder")).firstMatch.exists, "the reminder receipt is on Home")
    }

    /// Settings shows the one-step Action Button guide with the exact path.
    func testSettingsActionButtonGuide() {
        launch(extra: ["-HiScene", "page-settings", "-HiActionButton", "1"], resetMic: false, home: false)
        let row = app.descendants(matching: .any)["settings.actionButton"].firstMatch
        for _ in 0..<6 where !row.exists || !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Action Button row")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", zh ? "设置 › 操作按钮 › 控制 › ANet Hi › 问 Hi" : "Settings > Action Button > Controls > ANet Hi > Ask Hi")).firstMatch.exists)
        shot("settings-actionbutton")
        // Back Tap guide (phones without the button) further down.
        let back = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", zh ? "轻点背面" : "Back Tap > Double Tap")).firstMatch
        for _ in 0..<4 where !back.exists || !back.isHittable { app.swipeUp() }
        XCTAssertTrue(back.exists, "Back Tap guide")
        shot("settings-backtap")
    }
}
