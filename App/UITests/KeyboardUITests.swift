import XCTest

/// 键盘协同的 UI 测试（规格 10）：真实点按 + 软键盘（模拟器需断开硬件键盘）。
/// 环境变量（`TEST_RUNNER_` 前缀经 xcodebuild 传入）：`KB_LANG=en|zh-Hans`，`KB_TAG=before|after`（截图目录名）。
/// 截图写到 `/tmp/anethi-kb-shots/<tag>/<name>.<lang>.<宽>.png`（模拟器进程能直接写宿主 /tmp）。
@MainActor
final class KeyboardUITests: XCTestCase {
    var app: XCUIApplication!
    let lang = ProcessInfo.processInfo.environment["KB_LANG"] ?? "en"
    let tag = ProcessInfo.processInfo.environment["KB_TAG"] ?? "after"
    var zh: Bool { lang.hasPrefix("zh") }

    override func setUp() {
        continueAfterFailure = true
    }

    private func launch(scene: String = "kb-answer") {
        app = XCUIApplication()
        app.launchArguments = ["-HiFixture", "ask-3-sources", "-HiScene", scene, "-HiLang", lang]
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 20), "composer text view")
        sleep(2)
    }

    private func shot(_ name: String) {
        let dir = "/tmp/anethi-kb-shots/\(tag)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let w = Int(app.frame.width)
        let path = "\(dir)/\(name).\(zh ? "zh" : "en").\(w).png"
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: path))
        let att = XCTAttachment(screenshot: app.screenshot()); att.name = name; att.lifetime = .keepAlways; add(att)
    }

    private var keyboard: XCUIElement { app.keyboards.firstMatch }
    private var plus: XCUIElement { app.buttons["home.plus"] }
    private var primary: XCUIElement { app.descendants(matching: .any)["home.primary"] }
    private func focusField(english: Bool = true) {
        app.textViews.firstMatch.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 8), "software keyboard did not appear (hardware keyboard connected?)")
        sleep(1)
        if english { ensureEnglish() }
    }
    /// 地球键在键盘元素之外（底部栏），在整个 app 里找。
    private var globe: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'next keyboard' OR label CONTAINS '键盘'")).firstMatch
    }

    /// 轮换键盘（点地球键）直到 `done`；首次出现的「Quickly Change Keyboards」提示先点掉。
    /// 模拟器启用的键盘 = English / Pinyin 26 键 / 手写（+ 表情键）。判据（空输入框时）：英文键帽是大写 `Q`（shift 开），拼音是小写 `q`，手写没有字母键。
    private func cycleKeyboard(until done: () -> Bool) {
        for _ in 0..<5 {
            if done() || !globe.exists { return }
            globe.tap()
            let cont = app.buttons["Continue"]
            if cont.waitForExistence(timeout: 1.0) { cont.tap(); sleep(1); if !done() { globe.tap() } }
            sleep(1)
        }
    }
    /// 空格键的 label：英文键盘「空格键 / space」，中文键盘「空格」（拼音与手写同标签，再用有没有字母键区分）。
    private var hasLetterKeys: Bool { keyboard.keys.matching(NSPredicate(format: "label ==[c] 'q'")).count > 0 }
    private var spaceLabel: String { keyboard.keys["space"].label }
    private var isEnglishKeyboard: Bool { hasLetterKeys && spaceLabel != "空格" }
    private var isPinyinKeyboard: Bool { hasLetterKeys && spaceLabel == "空格" }
    private func ensureEnglish() { cycleKeyboard { self.isEnglishKeyboard } }
    private func ensurePinyin() { cycleKeyboard { self.isPinyinKeyboard } }
    private func keyboardGone(timeout: TimeInterval = 3) -> Bool {
        let p = NSPredicate(format: "exists == false")
        return XCTWaiter().wait(for: [expectation(for: p, evaluatedWith: keyboard)], timeout: timeout) == .completed
    }
    private func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }
    private func blankStagePoint() -> XCUICoordinate {
        // 顶栏（约 47 + 44）之下、Stage 上部：答案贴底，这里是空白。
        at(app.frame.width * 0.5, 150)
    }

    /// 项 3：`+`、主按钮在键盘之上（含 5 行、拼音候选条）。
    private func assertChromeAboveKeyboard(_ label: String) {
        guard keyboard.exists else { return }
        // XCUI 的键盘元素不含上方的候选 / 预测条（约 44 pt）：真正的键盘顶 = 元素顶 - 44。
        let top = keyboard.frame.minY - 44
        XCTAssertLessThanOrEqual(plus.frame.maxY, top + 0.5, "\(label): plus covered by keyboard / candidate bar")
        XCTAssertLessThanOrEqual(primary.frame.maxY, top + 0.5, "\(label): primary covered by keyboard / candidate bar")
        XCTAssertGreaterThanOrEqual(plus.frame.minY, 0)
    }

    // MARK: 项 1：点空白收起键盘

    func testTapBlankStageDismissesKeyboard() {
        launch()
        focusField()
        shot("tap-blank-1-keyboard-up")
        blankStagePoint().tap()
        XCTAssertTrue(keyboardGone(), "tap on blank Stage must dismiss the keyboard")
        shot("tap-blank-2-after-tap")
    }

    func testTapBlankTraceRowDismissesKeyboard() {
        launch()
        focusField()
        let field = app.textViews.firstMatch.frame
        at(app.frame.width * 0.5, max(100, field.minY - 40)).tap()
        XCTAssertTrue(keyboardGone(), "tap on the Trace row blank must dismiss the keyboard")
    }

    func testDragDownOnStageDismissesKeyboard() {
        launch()
        focusField()
        blankStagePoint().press(forDuration: 0.05, thenDragTo: at(app.frame.width * 0.5, 420))
        XCTAssertTrue(keyboardGone(), "dragging down on the Stage must dismiss the keyboard")
    }

    func testTapOnFieldKeepsKeyboard() {
        launch()
        focusField()
        app.textViews.firstMatch.tap()
        sleep(1)
        XCTAssertTrue(keyboard.exists, "tapping the field itself must not dismiss")
    }

    // MARK: 项 2：+ 先收键盘，菜单在输入区之上；关菜单回焦点

    func testPlusMenuNeverUnderKeyboardAndRefocuses() {
        launch()
        focusField()
        app.typeText(zh ? "你好" : "hello")
        plus.tap()
        sleep(1)
        let photo = app.buttons[zh ? "照片" : "Photo"]
        XCTAssertTrue(photo.waitForExistence(timeout: 4), "attach menu did not open")
        shot("plus-menu-open")
        XCTAssertTrue(photo.isHittable, "attach menu item is not tappable (covered)")
        if keyboard.exists { XCTAssertFalse(keyboard.frame.intersects(photo.frame), "attach menu item sits under the keyboard") }
        XCTAssertTrue(app.windows.firstMatch.frame.contains(photo.frame), "menu item outside the window")
        XCTAssertLessThanOrEqual(app.buttons[zh ? "链接" : "Link"].frame.maxY, app.textViews.firstMatch.frame.minY + 1, "attach menu must sit above the composer, not on the text")
        // 点菜单外：不选择就关闭 -> 键盘回来
        at(app.frame.width * 0.5, 160).tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 4), "focus must return to the field after the menu closes without a choice")
        shot("plus-menu-closed-refocus")
    }

    // MARK: 项 3：1 行 / 5 行 / 拼音

    func testComposerOneAndFiveLines() {
        launch()
        focusField()
        app.typeText(zh ? "合同在哪里" : "where is the contract")
        sleep(1); shot("composer-1line"); assertChromeAboveKeyboard("1 line")
        app.typeText(zh ? "\n第二行\n第三行\n第四行\n第五行\n第六行" : "\nsecond line\nthird line\nfourth line\nfifth line\nsixth line")
        sleep(1); shot("composer-5lines"); assertChromeAboveKeyboard("5 lines")
    }

    func testPinyinComposing() {
        launch()
        focusField(english: false)
        ensurePinyin()
        XCTAssertTrue(isPinyinKeyboard, "pinyin keyboard was not selected (globe not found?)")
        // 拼音组合中（标记文本 + 候选条）：键盘里的键帽小写；逐键点
        for k in ["n", "i", "h", "a", "o"] where app.keys[k].exists { app.keys[k].tap() }
        sleep(1)
        shot("composer-pinyin-candidates"); assertChromeAboveKeyboard("pinyin")
    }

    /// 拼音组合中（标记文本）点空白 / 点 `+`：先提交标记文本再收键盘，字不丢（IME 修复保持完整：绝不在标记文本上直接 resign）。
    private func composePinyin() {
        focusField(english: false)
        ensurePinyin()
        for k in ["n", "i", "h", "a", "o"] where app.keys[k].exists { app.keys[k].tap() }
        sleep(1)
    }
    private var fieldText: String { (app.textViews.firstMatch.value as? String) ?? "" }

    func testTapBlankWhileComposingCommitsAndDismisses() {
        launch()
        composePinyin()
        XCTAssertFalse(fieldText.isEmpty, "composing text should be in the field")
        blankStagePoint().tap()
        XCTAssertTrue(keyboardGone(timeout: 4), "tap blank while composing must still dismiss")
        XCTAssertFalse(fieldText.isEmpty && !fieldText.contains("Say or write"), "composed text must not be lost")
        shot("tap-blank-while-composing")
    }

    func testPlusWhileComposingKeepsTextAndOpensMenuAbove() {
        launch()
        composePinyin()
        plus.tap()
        let photo = app.buttons[zh ? "照片" : "Photo"]
        XCTAssertTrue(photo.waitForExistence(timeout: 4), "attach menu did not open while composing")
        XCTAssertTrue(photo.isHittable)
        XCTAssertFalse(fieldText.isEmpty, "composed text must survive")
        // 组合态不收键盘：收键盘会把原始拼音字母（"ni hao"）提交进草稿
        XCTAssertTrue(keyboard.exists, "plus while composing must keep the keyboard (and the marked text) up")
        shot("plus-while-composing")
    }

    // MARK: 项 4：发送后键盘去留

    /// ia-spec 3.5: the Send to chip says where a message goes (the long-press *send as* is gone). `note` sends to Note through the
    /// chip; anything else sends to Hi, whose router decides (an ask keeps the conversation going). The chip keeps its choice, so a
    /// test that chose Note puts it back to Hi (`resetSendTo`).
    private func sendViaMenu(_ modeID: String) {
        if modeID == "note" {
            let chip = app.buttons["home.sendTo"]
            XCTAssertTrue(chip.waitForExistence(timeout: 4), "the Send to chip is not on screen")
            chip.tap()
            let item = app.buttons["sendTo.note"]
            XCTAssertTrue(item.waitForExistence(timeout: 4), "the Send to menu did not open")
            XCTAssertTrue(item.isHittable, "the Note item is not tappable (covered by the keyboard?)")
            shot("send-menu-open")
            item.tap()
        }
        XCTAssertTrue(primary.waitForExistence(timeout: 4))
        primary.tap()
    }

    private func resetSendTo() {
        let chip = app.buttons["home.sendTo"]
        guard chip.waitForExistence(timeout: 4) else { return }
        chip.tap()
        let hi = app.buttons["sendTo.hi"]
        if hi.waitForExistence(timeout: 4) { hi.tap() }
    }

    func testAfterSendAskKeepsKeyboard() {
        launch()
        focusField()
        app.typeText(zh ? "那周五呢" : "and what about Friday")
        sendViaMenu("recall")
        sleep(3)
        shot("after-send-ask-keyboard-stays")
        XCTAssertTrue(keyboard.exists, "a conversational send (ask) must keep the keyboard up")
    }

    func testAfterKeepDismissesKeyboard() {
        launch()
        focusField()
        app.typeText(zh ? "买牛奶" : "buy milk")
        sendViaMenu("note")
        XCTAssertTrue(keyboardGone(timeout: 4), "keep must dismiss the keyboard")
        shot("after-keep-keyboard-dismissed")
        resetSendTo()
    }
}
