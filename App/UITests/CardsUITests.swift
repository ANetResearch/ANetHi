import XCTest

/// Watercolor cards on Home and Moments (docs/design/ux-v4/31-cards-spec.md 6.2), against the Debug fixture store (`-HiCards`).
/// Run: `KB_LANG=en|zh-Hans KB_ONLY=CardsUITests scripts/mac.sh test ui`. Geometry and shelf state come from the Debug probe
/// `home.cards.probe` (value: `visible=1 side=112 zoneTop=100 rowTop=112 ...`).
@MainActor
final class CardsUITests: XCTestCase {
    var app: XCUIApplication!
    let lang = ProcessInfo.processInfo.environment["KB_LANG"] ?? "en"
    var zh: Bool { lang.hasPrefix("zh") }

    override func setUp() { continueAfterFailure = false }

    /// ia-spec 3.2 (ANet Hi 0.3.0) removes the card shelf from Home (Home is the task list); the cards stay in Memory > Moments. The
    /// tests of the shelf on Home are skipped; the Moments tests that open Moments directly still run.
    override func setUpWithError() throws {
        let momentsOnly = ["testMomentsXXXLargeBlockA", "testMomentsFailedCardLabel", "testMomentsManyScrollsOffMain", "testMomentsEmptyByAvailability"]
        if !momentsOnly.contains(where: { name.contains($0) }) {
            throw XCTSkip("ia-spec 3.2 removes the card shelf from Home; the cards are in Memory > Moments")
        }
    }

    private func launch(_ scene: String = "cards-home", cards: String = "fixture", fixture: String = "typical-day", extra: [String] = [], home: Bool = true) {
        app = XCUIApplication()
        app.launchArguments = ["-HiFixture", fixture, "-HiScene", scene, "-HiLang", lang, "-HiCards", cards] + extra
        app.launch()
        if home { XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 20), "composer") }
        sleep(1)
    }

    private func card(_ i: Int) -> XCUIElement { app.buttons["home.card.\(i)"] }
    private var probeElement: XCUIElement { app.descendants(matching: .any)["home.cards.probe"] }

    /// The probe's key=value pairs.
    private func probe() -> [String: String] {
        guard let v = probeElement.value as? String else { return [:] }
        var out: [String: String] = [:]
        for part in v.split(separator: " ") {
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { out[kv[0]] = kv[1] }
        }
        return out
    }
    private func probeInt(_ k: String) -> Int { Int(probe()[k] ?? "") ?? -9999 }

    private func waitFor(_ timeout: TimeInterval = 6, _ cond: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if cond() { return true }; usleep(200_000) }
        return cond()
    }

    private func longPress(_ e: XCUIElement) { e.press(forDuration: 0.9) }

    // MARK: Shelf and geometry

    func testThreeCardsAndGeometry() {
        launch()
        XCTAssertTrue(card(0).waitForExistence(timeout: 8))
        XCTAssertTrue(card(1).exists && card(2).exists)
        XCTAssertFalse(card(3).exists)
        XCTAssertTrue(waitFor { self.probe()["visible"] == "1" }, "shelf hidden: \(probe()["why"] ?? "?") history: \(app.descendants(matching: .any)["home.history.probe"].value as? String ?? "-")")
        let width = app.windows.firstMatch.frame.width
        let side: CGFloat = width >= 420 ? 112 : (width >= 400 ? 110 : (width >= 390 ? 107 : 101))
        XCTAssertEqual(probeInt("side"), Int(side))
        let f = (0..<3).map { card($0).frame }
        for r in f { XCTAssertEqual(r.width, side, accuracy: 0.5) }
        XCTAssertEqual(f[0].minX, 24, accuracy: 0.5)
        XCTAssertEqual(f[1].minX - f[0].maxX, 12, accuracy: 0.5)
        XCTAssertEqual(f[2].minX - f[1].maxX, 12, accuracy: 0.5)
        XCTAssertEqual(f[0].minY, CGFloat(probeInt("zoneTop") + 12), accuracy: 1)
        XCTAssertEqual(f[0].minY, CGFloat(probeInt("rowTop")), accuracy: 1)
        XCTAssertGreaterThanOrEqual(probeInt("contentTop"), probeInt("rowBottom") + 24)
        XCTAssertEqual(probe()["trunc"], "0", "a fixture title truncates")
        let shelf = app.descendants(matching: .any)["home.cards"]
        XCTAssertTrue(shelf.exists)
        XCTAssertEqual(shelf.label, zh ? "今天的卡片" : "Today's cards")
    }

    func testVoiceOverLabels() {
        launch()
        XCTAssertTrue(card(0).waitForExistence(timeout: 8))
        XCTAssertTrue(card(0).label.hasPrefix(zh ? "卡片：早起出发。提醒，" : "Card: Early start. Reminder, "), card(0).label)
        XCTAssertTrue(card(1).label.hasPrefix(zh ? "卡片：一个小念头。想法，" : "Card: A small idea. Idea, "), card(1).label)
        XCTAssertTrue(card(2).label.hasPrefix(zh ? "卡片：午后的茶。对话，" : "Card: Afternoon tea. Conversation, "), card(2).label)
        app.terminate()
        launch("cards-painting", cards: "fixture-painting")
        XCTAssertTrue(card(2).waitForExistence(timeout: 8))
        XCTAssertEqual(card(2).label, zh ? "正在画卡片：午后的茶" : "Painting a card: Afternoon tea")
        XCTAssertTrue(app.descendants(matching: .any)["home.cards.privacy"].exists, "one-time privacy line")
    }

    // MARK: Tap

    func testTapEntryCardOpensPeek() {
        launch()
        XCTAssertTrue(card(0).waitForExistence(timeout: 8))
        // The fixture binds each card to a vault item of its own kind (3.4); the tap must open that item.
        XCTAssertTrue(waitFor { !(self.probe()["items"] ?? "mem_fixture_").hasPrefix("mem_fixture_") }, "bound, probe: \(probe())")
        let item = (probe()["items"] ?? "").split(separator: ",").first.map(String.init) ?? "?"
        card(0).tap()
        XCTAssertTrue(waitFor { self.probe()["drawer"] == "peek:" + item }, "Peek of \(item), probe: \(probe())")
        XCTAssertTrue(waitFor { self.probe()["visible"] == "0" }, "the shelf rests while a drawer is open")
    }

    /// The talk card focuses the composer and leaves the Stage and the intent router's correction log alone: a tap on a picture is not
    /// the owner correcting the router. (The chat mode-word preset waits for a non-logging `IntentRouter.preset`, requests.md.)
    func testTalkCardFocusesComposerWithoutCorrection() {
        launch()
        XCTAssertTrue(card(2).waitForExistence(timeout: 8))
        let before = probe()["drawer"]
        let corrections = probe()["corrections"]
        XCTAssertNotNil(corrections)
        card(2).tap()
        let field = app.textViews.firstMatch
        XCTAssertTrue(waitFor { (field.value(forKey: "hasKeyboardFocus") as? Bool) == true }, "composer focused")
        XCTAssertEqual(probe()["drawer"], before, "the Stage is unchanged")
        sleep(1)
        XCTAssertEqual(probe()["corrections"], corrections, "a card tap wrote a correction")
    }

    // MARK: Dynamic Type (1.2)

    func testXXXLargeTwoCardsNoOverlap() {
        launch(extra: ["-HiDynamicType", "xxxl"])
        XCTAssertTrue(card(0).waitForExistence(timeout: 8))
        XCTAssertTrue(waitFor { self.probe()["visible"] == "1" }, "probe: \(probe()) history: \(app.descendants(matching: .any)["home.history.probe"].value as? String ?? "-")")
        XCTAssertEqual(probe()["count"], "2")
        XCTAssertFalse(card(2).exists)
        XCTAssertEqual(probe()["titles"], "1")
        XCTAssertGreaterThanOrEqual(probeInt("contentTop"), probeInt("rowBottom") + 24, "probe: \(probe())")
    }

    func testAX3AtMostTwoCardsNoTitles() {
        launch(extra: ["-HiDynamicType", "ax3"])
        XCTAssertTrue(waitFor { self.probeElement.exists })
        let p = probe()
        XCTAssertLessThanOrEqual(Int(p["count"] ?? "") ?? 99, 2, "probe: \(p)")
        XCTAssertEqual(p["titles"], "0")
        XCTAssertFalse(card(2).exists)
        if p["visible"] == "1" { XCTAssertGreaterThanOrEqual(probeInt("contentTop"), probeInt("rowBottom") + 24, "probe: \(p)") }
    }

    // MARK: Long-press menu

    func testLongPressMenuRemoveAndUndo() {
        launch()
        XCTAssertTrue(card(1).waitForExistence(timeout: 8))
        longPress(card(1))
        XCTAssertTrue(app.buttons["card.menu.paintAgain"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["card.menu.remove"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["card.menu.reason"].exists, "no reason while painting is possible")
        app.buttons["card.menu.remove"].tap()
        XCTAssertTrue(waitFor { !self.card(2).exists && self.card(1).exists }, "2 cards after Remove")
        let undo = app.buttons[zh ? "撤销" : "Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        undo.tap()
        XCTAssertTrue(waitFor { self.card(2).exists }, "3 cards after Undo")
    }

    func testCapReason() {
        launch(cards: "fixture-cap")
        XCTAssertTrue(card(0).waitForExistence(timeout: 8))
        longPress(card(0))
        let reason = app.descendants(matching: .any)["card.menu.reason"]
        XCTAssertTrue(reason.waitForExistence(timeout: 4))
        XCTAssertEqual(reason.label, zh ? "今天的卡片画完了" : "No more cards today")
        XCTAssertFalse(app.buttons["card.menu.paintAgain"].isEnabled)
    }

    func testNoKeyReason() {
        launch(cards: "fixture-nokey")
        XCTAssertTrue(card(0).waitForExistence(timeout: 8))
        longPress(card(0))
        let reason = app.descendants(matching: .any)["card.menu.reason"]
        XCTAssertTrue(reason.waitForExistence(timeout: 4))
        XCTAssertEqual(reason.label, zh ? "没有图像密钥。" : "No image key.")
        XCTAssertFalse(app.buttons["card.menu.paintAgain"].isEnabled)
    }

    func testPaintAgainChangesImageURL() {
        launch()
        XCTAssertTrue(card(0).waitForExistence(timeout: 8))
        let before = (probe()["urls"] ?? "").split(separator: ",").first.map(String.init)
        XCTAssertEqual(before, "card-fixture-remind.jpg")
        longPress(card(0))
        XCTAssertTrue(app.buttons["card.menu.paintAgain"].waitForExistence(timeout: 4))
        app.buttons["card.menu.paintAgain"].tap()
        XCTAssertTrue(waitFor(3) { self.card(0).label.hasPrefix(self.zh ? "正在画卡片" : "Painting a card") }, "painting")
        XCTAssertTrue(waitFor(8) {
            let now = (self.probe()["urls"] ?? "").split(separator: ",").first.map(String.init)
            return now != nil && now != before && now != "-"
        }, "a new versioned URL, probe: \(probe())")
        XCTAssertTrue(card(0).label.hasPrefix(zh ? "卡片：" : "Card: "))
    }

    // MARK: Moments

    func testMomentsNavigation() {
        launch()
        XCTAssertTrue(card(0).waitForExistence(timeout: 8))
        app.buttons["tab.memory"].tap()                       // Moments is a segment of the Memory tab (ia-spec 3.7)
        let item = app.buttons[zh ? "小画" : "Moments"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 4))
        item.tap()
        let day0 = app.descendants(matching: .any)["moments.day.0"]
        XCTAssertTrue(day0.waitForExistence(timeout: 6))
        XCTAssertEqual(day0.label, zh ? "今天" : "Today")
        XCTAssertTrue(app.descendants(matching: .any)["moments.day.1"].exists)
        XCTAssertEqual(app.descendants(matching: .any)["moments.day.1"].label, zh ? "昨天" : "Yesterday")
        let big = app.buttons["moments.card.0.0"]
        XCTAssertTrue(big.exists)
        XCTAssertTrue(app.buttons["moments.card.0.1"].exists)
        // Large tile = 2 small + gap (1.7).
        let small = app.buttons["moments.card.0.1"].frame
        XCTAssertGreaterThan(big.frame.width, small.width * 1.9)
        // A tap returns Home and acts there.
        big.tap()
        XCTAssertTrue(waitFor { (self.probe()["drawer"] ?? "").hasPrefix("peek:") }, "Peek over Home, probe: \(probe())")
    }

    /// xxxL: titles wrap to two lines and Block A (large tile + column of two) never overlaps the column or the next day (1.7).
    func testMomentsXXXLargeBlockA() {
        launch("cards-moments", extra: ["-HiDynamicType", "xxxl"], home: false)
        let mp = app.descendants(matching: .any)["moments.probe"]
        XCTAssertTrue(mp.waitForExistence(timeout: 8))
        XCTAssertTrue((mp.value as? String ?? "").hasPrefix("lines=2 "), "\(mp.value ?? "")")
        let big = app.buttons["moments.card.0.0"].frame, a = app.buttons["moments.card.0.1"].frame, b = app.buttons["moments.card.0.2"].frame
        XCTAssertGreaterThanOrEqual(b.minY, a.maxY + 11, "column tiles overlap")
        XCTAssertGreaterThanOrEqual(a.minX, big.maxX + 11, "large tile overlaps the column")
        let day1 = app.descendants(matching: .any)["moments.day.1"]
        XCTAssertTrue(day1.waitForExistence(timeout: 4))
        XCTAssertGreaterThanOrEqual(day1.frame.minY, max(big.maxY, b.maxY), "Block A runs into the next day")
    }

    func testMomentsFailedCardLabel() {
        launch("cards-moments-failed", cards: "fixture-failed", home: false)
        let failed = app.buttons["moments.card.0.1"]
        XCTAssertTrue(failed.waitForExistence(timeout: 8))
        XCTAssertEqual(failed.label, zh ? "卡片没画成：一个小念头" : "Card not painted: A small idea")
    }

    /// 60 days of cards scroll; every picture decodes off the main thread (`CardImageLoader.decode` asserts it under DEBUG, so a
    /// main-thread decode would crash the app here).
    func testMomentsManyScrollsOffMain() {
        launch("cards-moments-many", cards: "fixture-many", home: false)
        XCTAssertTrue(app.descendants(matching: .any)["moments.day.0"].waitForExistence(timeout: 8))
        let scroll = app.scrollViews.firstMatch
        for _ in 0..<10 { scroll.swipeUp(velocity: .fast) }
        XCTAssertEqual(app.state, .runningForeground)
        let days = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'moments.day.'"))
        let deepest = days.allElementsBoundByIndex.compactMap { Int($0.identifier.split(separator: ".").last ?? "") }.max() ?? 0
        XCTAssertGreaterThanOrEqual(deepest, 5, "scrolled into older days")
        for _ in 0..<4 { scroll.swipeDown(velocity: .fast) }
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testMomentsEmptyByAvailability() {
        launch("cards-moments-off", cards: "fixture-off", home: false)
        let empty = app.descendants(matching: .any)["moments.empty"]
        XCTAssertTrue(empty.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts[zh ? "「画卡片」已关闭。" : "Paint cards is off."].exists)
        XCTAssertTrue(app.buttons["moments.settings"].exists)
        app.terminate()
        launch("cards-moments-empty", cards: "fixture-empty", home: false)
        XCTAssertTrue(app.descendants(matching: .any)["moments.empty"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts[zh ? "值得留下的时刻，会在这里变成一张小画。" : "A small picture appears here when a moment is worth keeping."].exists)
        XCTAssertFalse(app.buttons["moments.settings"].exists)
    }

    // MARK: Resting rules

    func testTypingHidesShelf() {
        launch()
        XCTAssertTrue(card(0).waitForExistence(timeout: 8))
        XCTAssertTrue(waitFor { self.probe()["visible"] == "1" })
        app.textViews.firstMatch.tap()
        XCTAssertTrue(waitFor { self.probe()["visible"] == "0" }, "focus rests the shelf")
        app.textViews.firstMatch.typeText("hello")
        XCTAssertTrue(waitFor { self.probe()["visible"] == "0" }, "typing rests the shelf")
        XCTAssertFalse(card(0).isHittable)
    }

    /// While the long answer streams the shelf hides once and does not come back before the answer is done (fit-rule hysteresis).
    func testStreamingHysteresis() {
        launch("cards-stream", fixture: "ask-long")
        var seq: [String] = []
        let end = Date().addingTimeInterval(16)
        while Date() < end {
            let p = probe()
            if let v = p["visible"], seq.last != v { seq.append(v) }
            usleep(150_000)
        }
        let p = probe()
        XCTAssertGreaterThanOrEqual(Int(p["fitHides"] ?? "") ?? 0, 1, "the tall answer hid the shelf; seq \(seq)")
        XCTAssertEqual(p["showsWhileStreaming"], "0", "shelf came back while streaming; seq \(seq)")
        if let firstHidden = seq.firstIndex(of: "0") {
            XCTAssertFalse(seq[firstHidden...].contains("1"), "flicker: \(seq)")
        } else {
            XCTFail("never hidden: \(seq)")
        }
    }
}
