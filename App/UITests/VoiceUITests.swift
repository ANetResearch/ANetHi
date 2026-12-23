import XCTest

/// Voice input on Home (round 5, owner item 5) and the "Ask Hi" entry (item 6; docs/design/ux-v4/32-round5.md, voice).
/// Real microphone permission: each test resets it with `resetAuthorizationStatus(for: .microphone)` and answers the real system
/// prompt on SpringBoard, so the permission path is the one a person takes on a phone.
///
/// What is NOT exercised here: real audio. Every test passes `-HiFakeMic` (the SSH-driven simulator has no usable input;
/// `AVAudioEngine.inputNode` aborts in AURemoteIO), so AVAudioSession, AVAudioEngine, live captions (LiveSpeech), the recording
/// Live Activity and the end of speech on real levels are device checks (docs/design/ux-v4/32-round5.md, voice). "Ask Hi" is
/// driven through the debug-only `anethi://listen` link, which runs the same `ListenCapture.press` as `ListenIntent` /
/// `AskHiControlIntent`; the intents themselves (and the Action Button) are device checks too.
/// `KB_LANG=en|zh-Hans`, `KB_TAG=<dir>`; screenshots go to `/tmp/anethi-voice-shots/<tag>/`.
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

    // MARK: round 6, owner item 1: what is said into the Home mic goes through the router like typed text

    private func text(containing s: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", s)).firstMatch
    }

    /// Records with the Home mic (tap, Allow on first use, tap to stop); `-HiListenSay` is what the silent fake microphone "heard".
    private func sayIntoTheMic(_ said: String, extra: [String] = []) -> Int {
        launch(extra: ["-HiScene", "intent", "-HiListenSay", said] + extra)
        let before = Int(count("memories")) ?? -1
        primary.tap()
        let allow = micAlertButton(allow: true)
        if allow.waitForExistence(timeout: 6) { allow.tap() }
        XCTAssertTrue(waitForStop(), "recording (Stop)")
        sleep(1)
        primary.tap()                // stop: saved, transcribed, then understood
        return before
    }

    /// "帮我调研一下康冠科技，形成一份报告" said into the mic starts the research task on this phone (it was kept as a voice memo:
    /// "Kept: voice"). The voice memory stays as the task's source (its recording), so the count goes up by one, not two.
    func testHomeMicResearchStartsATask() {
        let before = sayIntoTheMic(zh ? "帮我调研一下康冠科技，形成一份报告" : "Research KTC Technology and write me a report")
        XCTAssertTrue(text(containing: zh ? "在这台手机上" : "On this phone").waitForExistence(timeout: 15), "the task's run card is on the Stage: \(counts)")
        sleep(3)                     // the Stage hand-off (1.2 s) settles
        shot("mic-research-task")
        XCTAssertFalse(text(containing: zh ? "已记下：语音" : "Kept: voice").exists, "not a silent voice memo")
        XCTAssertTrue(waitFor("memories", String(before + 1), timeout: 6), "the voice memory stays as the task's source, nothing else is written: \(counts)")
    }

    /// "30s后提醒我一下" becomes a reminder that rings in 30 s; the receipt says so ("30 秒后提醒你" / "Reminder in 30 seconds"). The
    /// voice memory is the to-do (audio kept): one memory, not two.
    func testHomeMicThirtySecondsIsAReminder() {
        let before = sayIntoTheMic(zh ? "30s后提醒我一下" : "remind me in 30 seconds")
        XCTAssertTrue(text(containing: zh ? "30 秒后提醒你" : "Reminder in 30 seconds").waitForExistence(timeout: 15), "the receipt says when: \(counts)")
        sleep(3)                     // the Stage hand-off (1.2 s) settles
        shot("mic-remind-30s")
        XCTAssertTrue(waitFor("memories", String(before + 1), timeout: 6), "the voice memory is the to-do: \(counts)")
    }

    /// A plain memo said into the mic is kept as it was (audio + transcript), with the router's receipt, not a second copy.
    func testHomeMicPlainMemoIsKept() {
        let before = sayIntoTheMic(zh ? "停车在B2-35" : "I parked on level B2, spot 35")
        // The router's receipt ("Kept"), not the stream's own "Kept: voice" line: the trace above Home's composer (ia-spec 3.2 removes
        // the 5-second Change).
        XCTAssertTrue(app.descendants(matching: .any)["home.trace"].firstMatch.waitForExistence(timeout: 15), "the Keep receipt: \(counts)")
        _ = counts
        XCTAssertTrue(text(containing: zh ? "已记下" : "Kept").exists)
        sleep(3)                     // the Stage hand-off (1.2 s) settles
        shot("mic-plain-kept")
        XCTAssertTrue(waitFor("memories", String(before + 1), timeout: 6), "one voice memory: \(counts)")
    }

    // MARK: round 7: a tap says one thing and Hi notices when you are done (docs/design/ux-v4/36-round7.md, voice)

    /// `-HiFakeSpeech`: the fake mic "speaks" the script (words, then `|seconds|` of quiet, then words). No `-HiListenSay`: the
    /// spoken words are the transcript. `-HiFakeFinalize` keeps the stop "finalizing" as long as the real one may (3 s), so the
    /// understanding state is on screen long enough to look at.
    private func tapAndSpeak(_ script: String, extra: [String] = []) -> Int {
        launch(extra: ["-HiScene", "intent", "-HiFakeSpeech", script, "-HiFakeFinalize", "3"] + extra)
        let before = Int(count("memories")) ?? -1
        primary.tap()
        let allow = micAlertButton(allow: true)
        if allow.waitForExistence(timeout: 6) { allow.tap() }
        XCTAssertTrue(waitForStop(), "recording (Stop)")
        return before
    }

    private var understandingText: XCUIElement { text(containing: zh ? "正在理解" : "Understanding") }
    private var notStop: NSPredicate { NSPredicate(format: "label != %@", stopLabel) }

    /// Tap, say "remind me in 30 seconds", stop talking: Hi ends it by itself (the intent model read the still partial as a complete
    /// request), the recording look leaves, "Understanding…" loops over the frozen words, then the reminder receipt.
    func testTapEndsByItselfWhenTheRequestIsComplete() {
        // About 2.5 s of words after a 1 s breath, so the listening state is on screen long enough for its picture.
        let before = tapAndSpeak(zh ? "|1|30秒后提醒我起来喝一杯温水再走一走" : "|1|remind me in 30 seconds to get up and drink a glass of water")
        XCTAssertTrue(app.descendants(matching: .any)["voice.keep"].waitForExistence(timeout: 2), "Keep listening is offered under the live words")
        usleep(1_300_000)            // the words arrive
        shot("r7-1-listening")
        // Nobody taps Stop: it ends by itself.
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: notStop, evaluatedWith: primary)], timeout: 6), .completed, "ended by itself: \(counts)")
        // The picture is best effort: the looping sweep keeps the app from ever being idle, and XCUITest's snapshots can outlast the
        // 1 to 2 s of understanding. The Stage counts when it showed it.
        if understandingText.waitForExistence(timeout: 2) { shot("r7-2-understanding") }
        XCTAssertTrue(waitFor("understood", "1", timeout: 6), "the Stage showed Understanding: \(counts)")
        XCTAssertEqual(count("verdict"), "complete", "the partial was read as a complete request (0.7 s of silence): \(counts)")
        XCTAssertNotEqual(count("said"), "0", "partials were read while listening: \(counts)")
        let receipt = text(containing: zh ? "30 秒后提醒你" : "Reminder in 30 seconds")
        XCTAssertTrue(receipt.waitForExistence(timeout: 12), "acted: the reminder receipt: \(counts)")
        shot("r7-3-acted")
        sleep(1)
        XCTAssertEqual(count("end"), "speechEnded", "\(counts)")
        XCTAssertTrue(waitFor("memories", String(before + 1), timeout: 6), "one voice memory, the to-do: \(counts)")
    }

    /// Keep listening: tapped under the live words, the recording no longer ends when the owner pauses (long recording from a tap);
    /// Stop ends it, then it is understood as usual.
    func testKeepListeningTurnsTheAutoEndOff() {
        let before = tapAndSpeak(zh ? "|2.5|明天上午十点提醒我交报告" : "|2.5|remind me to send the report tomorrow at 10am")
        let keep = app.descendants(matching: .any)["voice.keep"].firstMatch
        XCTAssertTrue(keep.waitForExistence(timeout: 3), "Keep listening is offered")
        keep.tap()
        XCTAssertTrue(app.staticTexts[zh ? "一直在听，点停止结束" : "Listening until you stop"].waitForExistence(timeout: 3), "the line says it runs until Stop")
        XCTAssertFalse(keep.exists, "the word is gone once used")
        sleep(6)                     // the words are said, then long quiet: it must not end
        XCTAssertEqual(primary.label, stopLabel, "still recording after the pause: \(counts)")
        XCTAssertEqual(count("turn"), "listening", "\(counts)")
        shot("r7-4-keep-listening")
        primary.tap()                // Stop
        XCTAssertTrue(text(containing: zh ? "提醒你" : "Reminder").waitForExistence(timeout: 12), "understood after Stop: \(counts)")
        XCTAssertTrue(waitFor("memories", String(before + 1), timeout: 6), "\(counts)")
    }

    /// Too early is cheap: heard after "remind me in 30 seconds", the owner goes on ("to drink water") inside the window: the same
    /// recording continues and the whole sentence is understood once.
    func testTalkingOnAfterAnEarlyEndContinuesTheSameRecording() {
        let before = tapAndSpeak(zh ? "30秒后提醒我|1.3|喝水" : "remind me in 30 seconds|1.3|to drink water")
        let receipt = text(containing: zh ? "30 秒后提醒你" : "Reminder in 30 seconds")
        XCTAssertTrue(receipt.waitForExistence(timeout: 15), "acted: \(counts)")
        XCTAssertEqual(count("resumes"), "1", "heard once too early, then resumed by talking on: \(counts)")
        XCTAssertEqual(count("out"), "remind", "\(counts)")
        shot("r7-5-resumed-acted")
        sleep(1)
        XCTAssertTrue(waitFor("memories", String(before + 1), timeout: 6), "one recording, not two: \(counts)")
    }

    /// Hold = you decide: held through a long quiet it never ends by itself; release ends it and it is understood.
    func testHoldNeverEndsByItself() {
        let script = zh ? "|2.5|30秒后提醒我" : "|2.5|remind me in 30 seconds"
        launch(extra: ["-HiScene", "intent", "-HiFakeSpeech", script])
        // First use: a tap asks for the microphone; that tapped recording is discarded during its quiet start.
        primary.tap()
        let allow = micAlertButton(allow: true)
        if allow.waitForExistence(timeout: 6) {
            allow.tap()
            XCTAssertTrue(waitForStop(), "recording after Allow")
            app.descendants(matching: .any)["home.plus"].firstMatch.tap()      // x = Discard
            XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: notStop, evaluatedWith: primary)], timeout: 6), .completed)
            sleep(7)                 // the Discarded toast (6 s, with Undo) sits over the composer
        }
        let before = Int(count("memories")) ?? -1
        let endBefore = count("end")
        let receipt = text(containing: zh ? "30 秒后提醒你" : "Reminder in 30 seconds")
        primary.press(forDuration: 7)    // 2.5 s quiet, ~1 s of words, then 3.5 s of quiet, still held
        // XCUITest only returns once the app is idle after the release, so the receipt may already be there; what matters is that
        // nothing watched the hold for its end: no partial was read, no end of speech, no heard.
        XCTAssertEqual(count("said"), "0", "a hold is not read for its end: \(counts)")
        XCTAssertEqual(count("end"), endBefore, "no automatic end while held: \(counts)")
        XCTAssertEqual(count("listen"), "off", "\(counts)")
        XCTAssertTrue(receipt.waitForExistence(timeout: 12), "release ends it and it is understood: \(counts)")
        shot("r7-6-hold-acted")
        XCTAssertTrue(waitFor("memories", String(before + 1), timeout: 6), "\(counts)")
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
    /// not stay behind as a second copy). A third press lands while the stop is still finalizing (`-HiFakeFinalize 3` keeps the
    /// fake recorder "finalizing" as long as the real one may): it must not stop, save or route a second time (round 5 review).
    func testAskHiSecondPressEndsAndRoutes() {
        let said = zh ? "明天下午六点提醒我给妈妈打电话" : "remind me to call Mom tomorrow at 6pm"
        launch(extra: ["-HiScene", "intent", "-HiListenSay", said, "-HiListenHold", "-HiFakeFinalize", "3"])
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
        // Round 7: the recording look leaves at once (no Stop while it finalizes); Hi is understanding.
        XCTAssertTrue(waitFor("turn", "ending", timeout: 3), "still finalizing when the third press comes: \(counts)")
        XCTAssertNotEqual(primary.label, stopLabel, "not shown as recording while it is being understood")
        pressAskHi()                 // a third press inside the finalize window
        // The voice memory counts from the start, so wait for the stop to finish and the receipt, not for the count.
        let notStop = NSPredicate(format: "label != %@", stopLabel)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: notStop, evaluatedWith: primary)], timeout: 12), .completed, "the stop finished")
        // The router's receipt line ("Reminder tomorrow at 6:00 PM" / "… 提醒你") with Change, as for a typed send.
        let receipt = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", zh ? "提醒你" : "Reminder")).firstMatch
        XCTAssertTrue(receipt.waitForExistence(timeout: 10), "the reminder receipt is on Home")
        sleep(3)                     // the Stage hand-off settles
        XCTAssertEqual(count("memories"), String(before + 1), "one reminder kept, no extra voice copy, nothing saved or routed twice: \(counts)")
        XCTAssertEqual(count("listen"), "off", "and the third press did not start a new capture: \(counts)")
        XCTAssertNotEqual(primary.label, stopLabel)
        shot("askhi-routed")
    }

    /// Cold launch, microphone off (round 5 review): the press arrives before any Home session exists. Hi must still say
    /// "Microphone is off" with Open Settings, not open on a silent Home. `-HiListenAtLaunch` presses the moment the runtime hook is
    /// installed, as the intent does on a cold launch (a URL would arrive only after Home is up). On this simulator Home's session
    /// still wins the race, so this checks the outcome end to end; `ListenTests.aDenialBeforeHomeExistsIsShownWhenHomeArrives`
    /// checks the buffering itself.
    func testAskHiColdLaunchWithTheMicOffSaysSo() {
        // The first cold-launch press asks; Don't Allow. (Only Ask Hi touches the permission here: the mic button would also leave a
        // `denied` stream mark that Home shows by itself, which would hide the bug.)
        launch(extra: ["-HiListenAtLaunch"])
        let deny = micAlertButton(allow: false)
        XCTAssertTrue(deny.waitForExistence(timeout: 8), "the cold-launch press asks for the microphone")
        deny.tap()
        XCTAssertTrue(app.buttons[zh ? "打开设置" : "Open Settings"].firstMatch.waitForExistence(timeout: 6), "Don't Allow: Open Settings")
        // Next cold launch, mic off: the press finds it denied at once, before Home exists.
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 6))
        launch(extra: ["-HiListenAtLaunch"], resetMic: false)
        let open = app.buttons[zh ? "打开设置" : "Open Settings"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 8), "cold launch, mic off: Open Settings on the Stage")
        XCTAssertTrue(app.staticTexts[zh ? "麦克风已关闭。" : "Microphone is off."].exists)
        shot("askhi-cold-denied")
    }

    /// Cold launch, first use: the press opens Hi, the system prompt comes, Allow -> listening (the start retries until the app is
    /// active). The Action Button's own intent runs the same `press` and stays a device check.
    func testAskHiColdLaunchAsksThenListens() {
        app = make(extra: ["-HiScene", "intent", "-HiListenHold"])
        app.terminate()
        app.resetAuthorizationStatus(for: .microphone)
        app.open(URL(string: "anethi://listen")!)
        let allow = micAlertButton(allow: true)
        XCTAssertTrue(allow.waitForExistence(timeout: 20), "cold launch: the microphone prompt")
        allow.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 8))
        XCTAssertTrue(waitFor("listen", "on", timeout: 12), "cold launch: listening after Allow: \(counts)")
        XCTAssertTrue(waitForStop(6), "Home shows the running capture (Stop)")
        shot("askhi-cold-listening")
        pressAskHi()
        XCTAssertTrue(waitFor("listen", "off", timeout: 8), "the second press ends it: \(counts)")
    }

    /// Drags the Settings list a third of a screen at a time until `e` is on screen (a full swipe jumped past short rows).
    private func scroll(to e: XCUIElement, max: Int = 14) {
        let top = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
        let bottom = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        for _ in 0..<max {
            if e.exists, e.isHittable { return }
            bottom.press(forDuration: 0.1, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.2)     // no fling
            usleep(400_000)
        }
    }

    /// Settings shows the one-step Action Button guide with the exact path and the "press it now to test" check.
    func testSettingsActionButtonGuide() {
        launch(extra: ["-HiScene", "page-settings", "-HiSettingsPage", "capture", "-HiActionButton", "1"], resetMic: false, home: false)
        let row = app.descendants(matching: .any)["settings.actionButton"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Action Button row")
        scroll(to: row)
        XCTAssertTrue(row.isHittable, "Action Button row on screen")
        // The path as the system names it (iOS 26: Action Button, the Controls page, its "Choose a Control" button, then the app's control).
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", zh ? "设置 › 操作按钮，滑到「控制」› 选取控制 › ANet Hi › 问 Hi" : "Settings > Action Button, swipe to Controls > Choose a Control > ANet Hi > Ask Hi")).firstMatch.exists)
        // Only the Ask Hi control marks it; the debug link the other tests use does not.
        XCTAssertTrue(app.staticTexts[zh ? "现在按一下试试" : "Press it now to test"].exists, "untested until the control itself ran")
        shot("settings-actionbutton")
    }

    /// Round 6: Settings > Developer (Debug) shows what the last Lock Screen press did: the path, the audio session's code with its
    /// four characters, the Live Activity request and the timings. `-HiActionDiagSample` writes a sample press (the device writes
    /// the real one).
    func testDeveloperShowsTheActionButtonDiagnostic() {
        launch(extra: ["-HiScene", "page-settings", "-HiActionDiagSample"], resetMic: false, home: false)
        let table = app.descendants(matching: .any)["settings.dev.actionButton"].firstMatch
        XCTAssertTrue(table.waitForExistence(timeout: 10), "diagnostic table")
        scroll(to: table, max: 30)
        XCTAssertTrue(app.staticTexts["background-failed-opened"].waitForExistence(timeout: 4), "the path")
        XCTAssertTrue(app.staticTexts["active 561015905 '!pla'"].exists, "the audio session code")
        shot("settings-dev-actionbutton")
    }

    /// A phone without the Action Button (the owner's 13 Pro Max): no Action Button row, the Back Tap guide instead.
    func testSettingsBackTapGuideWithoutActionButton() {
        launch(extra: ["-HiScene", "page-settings", "-HiSettingsPage", "capture", "-HiActionButton", "0"], resetMic: false, home: false)
        // The row is one switch element whose label is the title plus the guide (the texts inside report no frame).
        let guide = zh ? "轻点背面 › 轻点两下 › 问 Hi" : "Back Tap > Double Tap > Ask Hi"
        let row = app.switches.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", zh ? "背面轻点" : "Back Tap", guide)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Back Tap row with its guide")
        scroll(to: row)
        XCTAssertTrue(row.isHittable, "Back Tap row on screen")
        XCTAssertFalse(app.descendants(matching: .any)["settings.actionButton"].exists, "no Action Button row on this phone")
        shot("settings-backtap")
    }
}
