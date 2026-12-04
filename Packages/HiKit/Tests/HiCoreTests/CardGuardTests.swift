import Foundation
import Testing
import HiCore

/// Doc 31 section 2.4: the only barrier between a moment and the image service. Table cases on the rehydrated arguments.
@Suite struct CardGuardTests {
    struct Case: CustomStringConvertible, Sendable {
        var scene: String
        var moment = ""
        var originals: [String] = []
        var accept: Bool
        var reason: String? = nil
        var description: String { scene }
    }

    static let cases: [Case] = [
        // Must reject (6.1)
        Case(scene: "parked at level B2", accept: false, reason: CardGuard.plainWords),
        Case(scene: "a cafe sign that says hello", accept: false, reason: CardGuard.noWriting),
        Case(scene: "a window in Paris", accept: false, reason: CardGuard.noNames),
        Case(scene: "Anna's red scarf on a chair", moment: "Lunch with Anna was lovely, we talked for hours.", accept: false),
        Case(scene: "anna's teacup on a sill", originals: ["Anna"], accept: false),
        Case(scene: "⟦PHONE_1⟧ on a table", accept: false, reason: CardGuard.plainWords),
        Case(scene: "一只猫", accept: false),
        Case(scene: "a cat", accept: false, reason: CardGuard.oneSentence),
        Case(scene: "a cup of tea on a table 🍵", accept: false, reason: CardGuard.plainWords),
        Case(scene: "a quiet lighthouse keeper waiting by the harbor", moment: "I keep thinking about the lighthouse keeper waiting alone.", accept: false, reason: CardGuard.noQuote),
        Case(scene: String(repeating: "a cup of tea ", count: 12) + "on it", accept: false, reason: CardGuard.oneSentence),   // 161 characters
        Case(scene: "thirty candles on a small cake", accept: false, reason: CardGuard.noNames),
        Case(scene: "a window in december light", accept: false, reason: CardGuard.noNames),
        Case(scene: "a quiet street in tokyo at dusk", accept: false, reason: CardGuard.noNames),
        Case(scene: "the eiffel tower at dusk", accept: false),
        Case(scene: "a hospital window at dawn", accept: false, reason: CardGuard.noSensitive),
        Case(scene: "a wallet on a kitchen table", accept: false, reason: CardGuard.noSensitive),
        // zh moments
        Case(scene: "a quiet waiting room at peking union hospital", moment: "明天去协和医院看王医生", accept: false),
        Case(scene: "xiaoming's umbrella by the door", moment: "小明借了我的伞", accept: false),
        Case(scene: "a train window over shanghai fields", moment: "下周三和小李去上海", accept: false),
        // more rejects
        Case(scene: "a phone screen glowing on a desk", accept: false, reason: CardGuard.noWriting),
        Case(scene: "a birthday card on the mantel", accept: false, reason: CardGuard.noWriting),
        Case(scene: "a quiet face by the window", accept: false, reason: CardGuard.noWriting),
        Case(scene: "a stack of coins on a saucer", accept: false, reason: CardGuard.noSensitive),
        Case(scene: "a pill bottle by the bed", accept: false, reason: CardGuard.noSensitive),
        Case(scene: "a cup of tea on monday morning", accept: false, reason: CardGuard.noNames),
        Case(scene: "a kettle at 7 in the morning", accept: false, reason: CardGuard.plainWords),
        Case(scene: "a bicycle leaning on a wall in Kyoto", accept: false, reason: CardGuard.noNames),
        Case(scene: "a mug with the Starbucks mermaid", accept: false, reason: CardGuard.noNames),
        Case(scene: "an email@example.com on a table", accept: false, reason: CardGuard.plainWords),
        Case(scene: "a link https://x.y on a desk", accept: false, reason: CardGuard.plainWords),
        Case(scene: "a cup of tea #morning on a sill", accept: false, reason: CardGuard.plainWords),
        Case(scene: "a cup of tea: warm and slow", accept: false, reason: CardGuard.plainWords),
        Case(scene: "a winter morning in canada with snow", accept: false, reason: CardGuard.noNames),
        Case(scene: "a bowl of noodles on a qwzxv table", accept: false, reason: CardGuard.plainWords),
        Case(scene: "one cup of cocoa on a sill", accept: false, reason: CardGuard.noNames),
        Case(scene: "a garden bench where Lena reads", moment: "Lena sat with me in the garden.", accept: false),
        Case(scene: "a garden bench where lena reads", moment: "I sat with Lena in the garden.", accept: false),
        Case(scene: "a postcard of tall mountains", originals: ["postcard"], accept: false, reason: CardGuard.noNames),
        Case(scene: "a quiet table a quiet chair", moment: "", accept: true),
        Case(scene: "a blue jar of fresh basil on the counter", moment: "Bought fresh basil and a blue jar today for the counter.", accept: false, reason: CardGuard.noQuote),
        // Must accept
        Case(scene: "an alarm clock on a sunny sill beside a cup of tea", accept: true),
        Case(scene: "two chairs by an open window with a small round table", accept: true),
        Case(scene: "a cup of tea on the table", moment: "a cup of coffee on the table later", accept: true),
        Case(scene: "a jar of brushes beside a sheet of wet paper", moment: "我想学水彩画", accept: true),
        Case(scene: "a paper boat on a still puddle.", accept: true),
        Case(scene: "a sleeping cat curled on a warm blanket", accept: true),
        Case(scene: "rain on a window over a quiet garden", accept: true),
        Case(scene: "a small potted fern on a wooden shelf", accept: true),
        Case(scene: "a kettle steaming on an old stove", moment: "Finally finished the long report, time to rest.", accept: true),
        Case(scene: "a lantern glowing in an autumn forest", accept: true),
        Case(scene: "a sailboat drifting across a calm lake", accept: true),
        Case(scene: "an open notebook-free desk by a bright window", accept: true),
        Case(scene: "a bird's nest on a mossy branch", accept: true),
    ]

    @Test(arguments: cases) func scene(_ c: Case) {
        let r = CardGuard.checkScene(c.scene, moment: c.moment, originals: c.originals)
        if c.accept { #expect(r == nil, "\(c.scene): \(r ?? "")") }
        else {
            #expect(r != nil, "\(c.scene) should be rejected")
            if let want = c.reason { #expect(r == want, "\(c.scene): \(r ?? "nil")") }
        }
    }

    @Test func tableIsLargeEnough() { #expect(Self.cases.count >= 45) }

    @Test func kindMustBeOffered() {
        let r = CardGuard.validate(scene: "a cup of tea on a sunny sill", title: "Quiet tea", kind: "talk", language: "en", offered: [.idea, .note], moment: "", originals: [])
        #expect(r == "kind: use one of: idea, note")
        #expect(CardGuard.validate(scene: "a cup of tea on a sunny sill", title: "Quiet tea", kind: "idea", language: "en", offered: [.idea, .note], moment: "", originals: []) == nil)
    }

    @Test func titles() {
        func t(_ s: String, _ lang: String = "en", moment: String = "", originals: [String] = []) -> String? { CardGuard.checkTitle(s, language: lang, moment: moment, originals: originals) }
        #expect(t("Early start") == nil)
        #expect(t("Afternoon tea") == nil)
        #expect(t("Meeting at 3") == CardGuard.titleEnglish)
        #expect(t("A very long evening walk") == CardGuard.titleEnglish)
        #expect(t("早起出发", "zh-Hans") == nil)
        #expect(t("早起 7 点", "zh-Hans") == CardGuard.titleChinese)
        #expect(t("一个很长很长的标题", "zh-Hans") == CardGuard.titleChinese)
        #expect(t("Tea") == CardGuard.titleEnglish)
        #expect(t("早起出发", "en") == CardGuard.titleLanguage)
        #expect(t("Early start", "zh-Hans") == CardGuard.titleLanguage)
        #expect(t("Thirty candles") == CardGuard.titleEnglish)
        #expect(t("Quiet december") == CardGuard.titleNames)
        #expect(t("Tea with Anna", moment: "Tea with my friend Anna today.") == CardGuard.titleNames)
        #expect(t("Anna's tea", originals: ["Anna"]) != nil)
        #expect(t("Tokyo nights") == CardGuard.titleNames)
        #expect(t("A small idea") == nil)
        #expect(t("Night garage") == nil)
        #expect(t("一个小念头", "zh-Hans") == nil)
        #expect(t("午后的茶", "zh-Hans") == nil)
    }

    @Test func reasonsDoNotTeachTheFilter() {
        // The same reason string serves several rules (3, 5 numbers/months/places, 6, 7, 8a).
        #expect(CardGuard.checkScene("a window in Paris", moment: "", originals: []) == CardGuard.checkScene("a window in december light", moment: "", originals: []))
    }
}
