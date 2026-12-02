import Foundation

/// UX v3 §2.3：Hero 字号档是**字符串的纯函数**（不测量，渲染 / 动画间稳定）。
/// 字号表在 HiDesign 的 `ConversationTypography`；这里只有规则，所以可在 `swift test` 里测。
public enum HeroStep: Int, Sendable, Comparable, CaseIterable {
    case one = 1, two, three

    public static func < (a: HeroStep, b: HeroStep) -> Bool { a.rawValue < b.rawValue }

    /// 字符数界限（含）：en 60 / 110，zh 28 / 52。
    public static func limits(for language: AppLanguage) -> (one: Int, two: Int) {
        language == .zhHans ? (28, 52) : (60, 110)
    }

    /// 档位：`<= one` -> 1，`<= two` -> 2，其余 -> 3。长度按 `Character`（字形簇）计数。
    public static func of(_ text: String, _ language: AppLanguage) -> HeroStep {
        of(count: text.count, language)
    }

    public static func of(count n: Int, _ language: AppLanguage) -> HeroStep {
        let l = limits(for: language)
        return n <= l.one ? .one : (n <= l.two ? .two : .three)
    }
}
