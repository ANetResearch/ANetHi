import XCTest

/// 意图路由的 UI 测试（意图规格 8、9）：真实输入、真实判别器（Jev 或规则）、真实 Stage / Trace / 菜单；
/// 网络与系统被场景 `intent`（`App/Sources/Debug/RouterScenes.swift`）换成替身：本机 agent = 假内核，对话回答 = 脚本，提醒通知 = 不碰系统。
/// 环境变量（`TEST_RUNNER_` 前缀经 xcodebuild 传入）：`KB_LANG=en|zh-Hans`，`KB_TAG=<截图目录名>`。
/// 截图写到 `/tmp/anethi-intent-shots/<tag>/<name>.<lang>.<宽>.png`（模拟器进程能直接写宿主 /tmp）。
@MainActor
final class IntentUITests: XCTestCase {
    var app: XCUIApplication!
    let lang = ProcessInfo.processInfo.environment["KB_LANG"] ?? "en"
    let tag = ProcessInfo.processInfo.environment["KB_TAG"] ?? "after"
    var zh: Bool { lang.hasPrefix("zh") }

    override func setUp() {
        continueAfterFailure = true
    }

    // MARK: 辅助

    private func launch(fixture: String = "empty", extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-HiFixture", fixture, "-HiScene", "intent", "-HiLang", lang] + extra
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 25), "composer text view")
        sleep(2)
    }

    private func shot(_ name: String) {
        let dir = "/tmp/anethi-intent-shots/\(tag)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let w = Int(app.frame.width)
        let path = "\(dir)/\(name).\(zh ? "zh" : "en").\(w).png"
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: path))
        let att = XCTAttachment(screenshot: app.screenshot()); att.name = name; att.lifetime = .keepAlways; add(att)
    }

    private var keyboard: XCUIElement { app.keyboards.firstMatch }
    private var modeWord: XCUIElement { app.buttons["home.mode"] }
    private var primary: XCUIElement { app.descendants(matching: .any)["home.primary"] }
    private var counts: String { (app.otherElements["debug.counts"].value as? String) ?? "" }
    private var waiting: Int { Int(counts.split(separator: " ").first(where: { $0.hasPrefix("waiting=") })?.dropFirst(8) ?? "") ?? -1 }
    private var memories: Int { Int(counts.split(separator: " ").first(where: { $0.hasPrefix("memories=") })?.dropFirst(9) ?? "") ?? -1 }

    private func focusField() {
        app.textViews.firstMatch.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 8), "software keyboard did not appear (hardware keyboard connected?)")
        sleep(1)
    }

    private func type(_ en: String, _ cn: String) {
        focusField()
        app.typeText(zh ? cn : en)
    }

    /// 模式词（`home.mode`）的文字：en / zh 两种语言下的词。
    private func word(_ en: String, _ cn: String) -> String { zh ? cn : en }

    /// 等模式词变成 `expected`（输入停下 250 ms 后更新；Jev 就绪后可能再换一次，所以等它稳定在这个值上）。
    @discardableResult
    private func expectMode(_ expected: String, timeout: TimeInterval = 8, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        XCTAssertTrue(modeWord.waitForExistence(timeout: 8), "mode word is not on screen", file: file, line: line)
        let p = NSPredicate(format: "label == %@", expected)
        let ok = XCTWaiter().wait(for: [expectation(for: p, evaluatedWith: modeWord)], timeout: timeout) == .completed
        XCTAssertTrue(ok, "mode word is '\(modeWord.label)', expected '\(expected)'", file: file, line: line)
        return ok
    }

    private func tapSend() {
        XCTAssertTrue(primary.waitForExistence(timeout: 5))
        primary.tap()
    }

    private func element(containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// 打开着的模式菜单（`mode.*`）每一行都不压住输入框里的字，也不在键盘下面。
    private func assertMenuClearOfTextAndKeyboard(_ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mode.'")).allElementsBoundByIndex
        XCTAssertFalse(rows.isEmpty, "\(what): no menu rows", file: file, line: line)
        let field = app.textViews.firstMatch.frame
        for r in rows where r.exists {
            XCTAssertFalse(r.frame.intersects(field), "\(what): \(r.identifier) covers the text being written", file: file, line: line)
            if keyboard.exists { XCTAssertFalse(r.frame.intersects(keyboard.frame), "\(what): \(r.identifier) sits under the keyboard", file: file, line: line) }
        }
    }

    private func keyboardGone(timeout: TimeInterval = 3) -> Bool {
        XCTWaiter().wait(for: [expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: keyboard)], timeout: timeout) == .completed
    }

    // MARK: 规格 9：模式词随输入更新，每种模式一个词

    func testChatLineShowsChatAndSendingDoesNotCreateAMemoryEntry() {
        launch()
        let before = memories
        XCTAssertEqual(before, 0, "empty fixture starts with no memories (\(counts))")
        type("How long do I boil a soft egg?", "溏心蛋煮几分钟")
        expectMode(word("Chat", "聊聊"))
        shot("mode-chat")
        tapSend()
        // 对话回答（脚本）出现在 Stage 上，下面一行安静的「Not saved · Keep」；键盘保持（对话继续）
        let keep = app.buttons["chat.keep"]
        XCTAssertTrue(keep.waitForExistence(timeout: 12), "answer did not finish with a quiet Keep")
        shot("chat-answer-not-saved")
        XCTAssertEqual(memories, before, "a chat answer must not be written to memory (\(counts))")
        XCTAssertTrue(keyboard.exists, "a conversational send keeps the keyboard")
        XCTAssertTrue(element(containing: word("Just chatting", "只是聊聊")).exists || element(containing: word("Not saved", "未保存")).exists)
        // 点 Keep 才记下
        keep.tap()
        sleep(1)
        XCTAssertEqual(memories, before + 1, "Keep on the answer writes exactly one memory (\(counts))")
    }

    func testReminderShowsRemindAndTheTraceSaysWhen() {
        launch()
        type("Remind me to submit the report at 8am tomorrow", "明早八点提醒我交报告")
        expectMode(word("Remind", "提醒"))
        shot("mode-remind")
        tapSend()
        XCTAssertTrue(element(containing: word("Reminder tomorrow at 8", "明天 8:00 提醒你")).waitForExistence(timeout: 8), "the Trace line must say when the reminder is set")
        shot("remind-set-line")
        XCTAssertEqual(memories, 1, "a reminder is kept as a to-do (\(counts))")
        XCTAssertTrue(keyboardGone(timeout: 4), "remind dismisses the keyboard")
    }

    func testReminderWithNotificationsOffIsHonest() {
        launch(extra: ["-HiNotifications", "denied"])
        type("Remind me to submit the report at 8am tomorrow", "明早八点提醒我交报告")
        expectMode(word("Remind", "提醒"))
        tapSend()
        XCTAssertTrue(element(containing: word("notifications are off", "通知未开启")).waitForExistence(timeout: 8), "denied permission must be said, not hidden")
        shot("remind-notifications-off")
        XCTAssertEqual(memories, 1, "the to-do is still kept (\(counts))")
    }

    /// Round 6: a reminder said as a duration ("in 30 seconds") is set relative to now and the line says it the same way.
    func testShortReminderSaysInThirtySeconds() {
        launch()
        type("Remind me in 30 seconds", "30秒后提醒我一下")
        expectMode(word("Remind", "提醒"))
        tapSend()
        XCTAssertTrue(element(containing: word("Reminder in 30 seconds", "30 秒后提醒你")).waitForExistence(timeout: 8), "the line says when, as said")
        shot("remind-30s")
        XCTAssertEqual(memories, 1, "a reminder is kept as a to-do (\(counts))")
    }

    /// Round 6: the words ask for an alarm: an alarm is set (`Alarm in 1 minute`); with alarms off for Hi, a notification instead,
    /// said honestly.
    func testAlarmWordsSetAnAlarmOrSayAlarmsAreOff() {
        launch()
        type("Set an alarm in 1 minute", "一分钟后叫醒我")
        expectMode(word("Remind", "提醒"))
        tapSend()
        XCTAssertTrue(element(containing: word("Alarm in 1 minute", "1 分钟后响铃")).waitForExistence(timeout: 8), "an alarm is set")
        shot("alarm-1min")
        app.terminate()
        launch(extra: ["-HiAlarms", "denied"])
        type("Set an alarm in 1 minute", "一分钟后叫醒我")
        tapSend()
        XCTAssertTrue(element(containing: word("alarms off", "闹钟未开启")).waitForExistence(timeout: 8), "alarms off is said")
        shot("alarm-off")
    }

    func testRecallQuestionShowsRecall() {
        launch(fixture: "typical-day")
        type("where did I park last time", "我上次停车在哪")
        expectMode(word("Recall", "回忆"))
        shot("mode-recall")
    }

    func testTaskLineShowsTaskPhoneAndStartsARunCard() {
        launch()
        type("Turn this week's notes into a weekly report", "帮我把这周的笔记整理成周报")
        expectMode(word("Task · phone", "任务 · 这台手机"))
        shot("mode-task-phone")
        tapSend()
        XCTAssertTrue(element(containing: word("On this phone", "在这台手机上")).waitForExistence(timeout: 10), "run card did not appear on the Stage")
        XCTAssertTrue(keyboardGone(timeout: 4), "task dismisses the keyboard")
        shot("task-run-card")
        XCTAssertEqual(memories, 0, "a task is not a note (\(counts))")
    }

    func testNoteLineShowsKeep() {
        launch()
        type("Anna's number is 555-0142", "停车在B2-35")
        expectMode(word("Keep", "记下"))
        shot("mode-note")
    }

    func testAppCommandLineShowsApp() {
        launch()
        type("open approvals", "打开审批")
        expectMode(word("App", "操作"))
        shot("mode-app")
    }

    func testReplyShowsOnlyWhenTheStageHasSomething() {
        launch(fixture: "approval-low")
        type("yes, go ahead", "可以")
        expectMode(word("Reply", "回复"))
        shot("mode-reply")
    }

    /// 规格 8.3：对审批说「可以」只把审批带到前台并预选，**从不**自己批准；批准仍要用户点。
    func testReplyToAnApprovalNeverApprovesByItself() {
        launch(fixture: "approval-low")
        let before = waiting, mem = memories
        XCTAssertGreaterThan(before, 0, "fixture has a waiting approval (\(counts))")
        type("yes, go ahead", "可以")
        expectMode(word("Reply", "回复"))
        tapSend()
        XCTAssertTrue(app.descendants(matching: .any)["approval.said"].waitForExistence(timeout: 8), "the approval must say what was heard and that nothing runs until a tap")
        XCTAssertTrue(keyboardGone(timeout: 4), "a reply to an approval dismisses the keyboard: the next thing is a tap")
        sleep(3)
        XCTAssertEqual(waiting, before, "a typed reply must never approve by itself (\(counts))")
        XCTAssertEqual(memories, mem, "a reply to an approval is not a note (\(counts))")
        shot("reply-approval-waits")
    }

    // MARK: 规格 9：模式词菜单

    func testTappingTheModeWordOpensTheMenuAndChoosingKeepKeepsIt() {
        launch()
        let before = memories
        type("How long do I boil a soft egg?", "溏心蛋煮几分钟")
        expectMode(word("Chat", "聊聊"))
        modeWord.tap()
        let keepItem = app.buttons["mode.note"]
        XCTAssertTrue(keepItem.waitForExistence(timeout: 4), "mode menu did not open")
        XCTAssertTrue(app.buttons["mode.chat"].exists && app.buttons["mode.recall"].exists && app.buttons["mode.remind"].exists && app.buttons["mode.app"].exists)
        XCTAssertTrue(app.buttons["mode.task.phone"].exists, "Task · phone is listed")
        XCTAssertFalse(app.buttons["mode.reply"].exists, "Reply is not listed when the Stage is empty")
        XCTAssertTrue(keepItem.isHittable)
        assertMenuClearOfTextAndKeyboard("mode menu")
        XCTAssertTrue(app.buttons["mode.chat"].isSelected, "the current mode is checked in the menu")
        shot("mode-menu")
        keepItem.tap()
        expectMode(word("Keep", "记下"))
        shot("mode-menu-chose-keep")
        tapSend()
        XCTAssertTrue(element(containing: word("Kept", "已记下")).waitForExistence(timeout: 8))
        sleep(1)
        XCTAssertEqual(memories, before + 1, "choosing Keep keeps the line (\(counts))")
    }

    func testLongPressSendShowsTheSameModeList() {
        launch()
        type("How long do I boil a soft egg?", "溏心蛋煮几分钟")
        expectMode(word("Chat", "聊聊"))
        primary.press(forDuration: 0.9)
        if !app.buttons["mode.note"].waitForExistence(timeout: 2.5) { primary.press(forDuration: 1.2) }
        XCTAssertTrue(app.buttons["mode.note"].waitForExistence(timeout: 4), "send menu did not open")
        XCTAssertTrue(app.buttons["mode.chat"].exists && app.buttons["mode.recall"].exists && app.buttons["mode.task.phone"].exists)
        assertMenuClearOfTextAndKeyboard("send menu")
        shot("send-menu")
    }

    // MARK: 规格 8.4：发送之后的 Change

    func testChangeAfterSendReRoutes() {
        launch()
        type("Anna's number is 555-0142", "停车在B2-35")
        expectMode(word("Keep", "记下"))
        tapSend()
        XCTAssertTrue(element(containing: word("Kept", "已记下")).waitForExistence(timeout: 8))
        let change = app.buttons["home.change"]
        XCTAssertTrue(change.waitForExistence(timeout: 5), "Change button is not shown for 5 s after a send")
        sleep(1)
        XCTAssertEqual(memories, 1, "kept (\(counts))")
        shot("change-after-send")
        change.tap()
        let chat = app.buttons["mode.chat"]
        XCTAssertTrue(chat.waitForExistence(timeout: 4), "Change menu did not open")
        shot("change-menu")
        sleep(5)                                  // 菜单开着时 5 秒窗口不关：菜单不能在手指下消失
        XCTAssertTrue(chat.exists, "the Change menu must stay while it is open")
        chat.tap()
        // 撤销了记下（删掉那条），改走对话：回答出现，不再有记忆
        XCTAssertTrue(app.buttons["chat.keep"].waitForExistence(timeout: 12), "the chosen mode did not run")
        XCTAssertEqual(memories, 0, "Change undid the kept note (\(counts))")
        shot("change-rerouted-to-chat")
    }

    func testChangeButtonDisappearsAfterFiveSeconds() {
        launch()
        type("Anna's number is 555-0142", "停车在B2-35")
        expectMode(word("Keep", "记下"))
        tapSend()
        XCTAssertTrue(app.buttons["home.change"].waitForExistence(timeout: 5))
        let gone = NSPredicate(format: "exists == false")
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: gone, evaluatedWith: app.buttons["home.change"])], timeout: 9), .completed, "Change must go away after about 5 s")
    }

    // MARK: 规格 7：图片附件的 OCR 进入判别

    func testErrorScreenshotWithAQuestionIsAnsweredNotKept() {
        launch(extra: ["-HiAttach", "error", "-HiDraft", zh ? "怎么办" : "what now?"])
        XCTAssertTrue(modeWord.waitForExistence(timeout: 10))
        sleep(4)       // OCR（Vision）+ 250 ms 防抖
        let label = modeWord.label
        shot("image-ocr-decision")
        XCTAssertNotEqual(label, word("Keep", "记下"), "an error screenshot with a question must not be kept (word: \(label))")
    }

    // MARK: 规格 7.1：没有文字的照片 / 截图：先在本机看懂，再问一句（round 6，owner item 3）

    /// Copies a fixture image of the UI test bundle to the host's /tmp (the app in the simulator reads it there) and returns the
    /// launch arguments that attach it to the draft.
    private func fixture(_ name: String, _ ext: String, screenshot: Bool = false) -> [String] {
        guard let src = Bundle(for: IntentUITests.self).url(forResource: name, withExtension: ext) else { XCTFail("fixture \(name).\(ext) missing"); return [] }
        let dir = "/tmp/anethi-photo-fixtures"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let dst = "\(dir)/\(name).\(ext)"
        try? FileManager.default.removeItem(atPath: dst)
        try? FileManager.default.copyItem(atPath: src.path, toPath: dst)
        return ["-HiAttachFile", dst] + (screenshot ? ["-HiAttachShot", "1"] : [])
    }

    private var question: XCUIElement { app.descendants(matching: .any)["stage.question"] }
    private func answer(_ s: String) -> XCUIElement { app.buttons["photo." + s] }

    /// The question is on the Stage with exactly these answers, in this order, and nothing was kept.
    private func expectQuestion(_ answers: [String], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(question.waitForExistence(timeout: 12), "no question about the photo", file: file, line: line)
        XCTAssertTrue(question.label.contains(word("What should I do with this?", "这张要做什么？")), "question reads '\(question.label)'", file: file, line: line)
        let all = ["openLink", "keepDocument", "keepText", "keep", "ask", "remind"]
        for a in all {
            XCTAssertEqual(answer(a).exists, answers.contains(a), "answer \(a) \(answers.contains(a) ? "missing" : "should not be offered")", file: file, line: line)
        }
        let xs = answers.map { answer($0).frame }
        for (a, b) in zip(xs, xs.dropFirst()) {
            XCTAssertTrue(a.minY < b.minY - 1 || (abs(a.minY - b.minY) <= 1 && a.maxX <= b.minX), "answers out of order", file: file, line: line)
        }
        for a in answers { XCTAssertLessThanOrEqual(answer(a).frame.maxX, app.frame.maxX - 8, "answer \(a) runs off the screen", file: file, line: line) }
        XCTAssertEqual(memories, 0, "nothing is kept before an answer (\(counts))", file: file, line: line)
        XCTAssertEqual(primary.label, word("Record", "录音"), "with only a photo the primary records an answer, it does not send", file: file, line: line)
    }

    /// Replaces `testImageWithoutWordsDefaultsToKeep` (spec §2 / §7.1, round 6): a screenshot without words is not kept; Hi asks.
    func testImageWithoutWordsAsksWhatToDo() {
        launch(extra: ["-HiAttach", "receipt"])
        expectQuestion(["keepDocument", "ask", "remind"])
        shot("image-no-text-asks")
        answer("keepDocument").tap()
        let kept = NSPredicate(format: "value CONTAINS 'memories=1'")
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: kept, evaluatedWith: app.otherElements["debug.counts"])], timeout: 8), .completed, "Keep as a document kept it (\(counts))")
        XCTAssertFalse(question.exists, "the question leaves once answered")
    }

    /// The four kinds of photo (fixtures in the UI test bundle), real Vision: the answers follow what was found. Screenshots for doc 33.
    func testPhotoQuestionFollowsWhatWasFound() {
        let cases: [(String, String, Bool, [String])] = [
            ("photo-text-shot", "png", true, ["keepText", "ask", "remind"]),
            ("photo-object", "jpg", false, ["keep", "ask"]),
            ("photo-qr", "jpg", false, ["openLink", "keep", "ask"]),
            ("photo-receipt", "jpg", false, ["keepDocument", "ask", "remind"]),
        ]
        for (name, ext, isShot, answers) in cases {
            launch(extra: fixture(name, ext, screenshot: isShot))
            expectQuestion(answers)
            if name == "photo-qr" { XCTAssertTrue(element(containing: "example.com").exists, "the link's host is said") }
            if name == "photo-text-shot" { XCTAssertTrue(element(containing: "Dinner with Mia").exists, "the first line is said") }
            shot("photo-" + name.replacingOccurrences(of: "photo-", with: ""))
            app.terminate()
        }
    }

    /// A typed answer goes through the router with the photo: a question about it is answered (chat), nothing is kept.
    func testTypedAnswerGoesWithThePhoto() {
        launch(extra: fixture("photo-text-shot", "png", screenshot: true))
        expectQuestion(["keepText", "ask", "remind"])
        answer("ask").tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 8), "Ask about it opens the composer")
        app.typeText(zh ? "这家店几点开门" : "what time should I leave")
        expectMode(word("Chat", "聊聊"))
        shot("photo-typed-answer")
        tapSend()
        XCTAssertTrue(app.buttons["chat.keep"].waitForExistence(timeout: 12), "the answer came")
        XCTAssertFalse(question.exists, "the question left with the send")
        XCTAssertEqual(memories, 0, "asking about the photo keeps nothing (\(counts))")
    }

    /// Leaving without answering keeps the photo, and Hi says so once on return.
    func testLeavingWithoutAnsweringKeepsThePhoto() {
        launch(extra: fixture("photo-object", "jpg"))
        expectQuestion(["keep", "ask"])
        XCUIDevice.shared.press(.home)
        sleep(3)
        app.activate()
        XCTAssertTrue(element(containing: word("Kept the photo you left", "你留下的照片已记下")).waitForExistence(timeout: 8), "the return says it was kept")
        shot("photo-kept-on-leave")
        XCTAssertEqual(memories, 1, "the photo was kept (\(counts))")
        XCTAssertFalse(question.exists)
    }

    // MARK: 规格 9：首次空 Home 的那一句

    func testFirstRunLineShowsOnEmptyHomeAndNotAfterTheFirstSend() {
        launch(fixture: "first-run", extra: [])
        let line = element(containing: word("Type anything", "随便写"))
        // 新夹具库 = 还没发送过：空 Home 上一定有这一句
        XCTAssertTrue(line.waitForExistence(timeout: 6), "the first-run line must show on an empty Home before the first send")
        shot("first-run-line")
        type("hello there", "你好")
        tapSend()
        sleep(2)
        XCTAssertFalse(element(containing: word("Type anything", "随便写")).exists, "the first-run line must be gone after the first send")
    }
}
