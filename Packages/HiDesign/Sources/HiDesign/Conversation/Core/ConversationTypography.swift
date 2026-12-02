import HiCore
import CoreText
import SwiftUI
import UIKit

/// UX v3 §2.2 字体角色。16 个具名角色，实现为 9 个家族（hero 三档、hi/you 各两档只是同一角色的两个年龄）。
/// 尺寸是 en / zh 各一套；zh 字距恒为 0、行高 >= 1.4×。字体 Geist（静态 Regular/Medium/SemiBold），中文走 PingFang SC 级联。
public enum ConversationRole: Hashable, Sendable, CaseIterable {
    case display
    case hero, heroM, heroS
    case hi, hiOld
    case you, youOld
    case live
    case composer
    case action
    case caption, cite
    case day, mono
    case digest

    /// Hero 档位（§2.3）。
    public static func forHero(_ step: HeroStep) -> ConversationRole {
        switch step { case .one: .hero; case .two: .heroM; case .three: .heroS }
    }
    /// Hi 话轮按年龄（§2.4 的 Hi 列；age 0 的 hero 由调用方用 `forHero(_:)`）。
    public static func hiTurn(age: Int) -> ConversationRole { age >= 3 ? .hiOld : .hi }
    /// 你的话轮按年龄。
    public static func youTurn(age: Int) -> ConversationRole { age >= 2 ? .youOld : .you }

    public var isHeroFamily: Bool { self == .hero || self == .heroM || self == .heroS }
}

/// 一个角色的全部参数（表 2.2）。
public struct ConversationRoleSpec: Sendable {
    public enum Weight: Sendable { case regular, medium }
    public var sizeEN: CGFloat, sizeZH: CGFloat
    public var leadingEN: CGFloat, leadingZH: CGFloat
    public var weight: Weight
    public var trackEN: CGFloat
    public var ink: CGFloat
    public var style: Font.TextStyle
    public var cap: DynamicTypeSize
    public var mono = false

    public func size(_ l: AppLanguage) -> CGFloat { l == .zhHans ? sizeZH : sizeEN }
    public func leading(_ l: AppLanguage) -> CGFloat { l == .zhHans ? leadingZH : leadingEN }
    /// zh 字距恒为 0。
    public func tracking(_ l: AppLanguage) -> CGFloat { l == .zhHans ? 0 : trackEN }
}

public enum ConversationTypography {
    /// 表 2.2。
    public static func spec(_ r: ConversationRole) -> ConversationRoleSpec {
        func s(_ en: CGFloat, _ zh: CGFloat, _ lenEN: CGFloat, _ lenZH: CGFloat, _ w: ConversationRoleSpec.Weight, _ tr: CGFloat, _ ink: CGFloat,
               _ st: Font.TextStyle, _ cap: DynamicTypeSize, mono: Bool = false) -> ConversationRoleSpec {
            ConversationRoleSpec(sizeEN: en, sizeZH: zh, leadingEN: lenEN, leadingZH: lenZH, weight: w, trackEN: tr, ink: ink, style: st, cap: cap, mono: mono)
        }
        typealias I = ConversationTokens.Ink
        switch r {
        case .display: return s(44, 40, 48, 58, .medium, -1.1, I.full, .largeTitle, .accessibility1)
        case .hero: return s(34, 32, 40, 46, .regular, -0.7, I.full, .largeTitle, .accessibility1)
        case .heroM: return s(28, 27, 34, 40, .regular, -0.5, I.full, .title, .accessibility3)
        case .heroS: return s(22, 21, 29, 32, .regular, -0.3, I.full, .title3, .accessibility3)
        case .hi: return s(24, 23, 31, 35, .regular, -0.4, I.hi, .title2, .accessibility3)
        case .hiOld: return s(19, 18, 26, 28, .regular, -0.2, I.hiOld, .body, .accessibility3)
        case .you: return s(22, 21, 30, 33, .regular, -0.2, I.you, .title3, .accessibility3)
        case .youOld: return s(18, 17, 25, 28, .regular, 0, I.youOld, .callout, .accessibility3)
        case .live: return s(30, 28, 38, 42, .regular, -0.5, I.full, .title, .accessibility2)
        case .composer: return s(22, 21, 28, 31, .regular, -0.2, I.full, .title3, .accessibility3)
        case .action: return s(20, 19, 26, 28, .medium, -0.1, I.full, .title3, .accessibility3)
        case .caption: return s(13, 13, 18, 19, .regular, 0.1, I.full, .footnote, .accessibility2)
        case .cite: return s(13, 13, 18, 19, .medium, 0.1, I.full, .footnote, .accessibility2)
        case .day: return s(13, 13, 16, 18, .regular, 0.8, I.full, .footnote, .accessibility2, mono: true)
        case .mono: return s(12, 12, 16, 16, .regular, 0.2, I.full, .caption, .accessibility2, mono: true)
        case .digest: return s(15, 15, 21, 24, .regular, 0, I.youOld, .subheadline, .accessibility3)
        }
    }

    /// `caption` / `day` / `mono` 用 `Color.sh.mutedForeground`（实色，满足 4.5:1），不是墨色透明度。
    public static func usesMutedForeground(_ r: ConversationRole) -> Bool {
        switch r { case .caption, .day, .mono: true; default: false }
    }

    // MARK: 尺寸（含序关系夹取）

    /// 角色在某 Dynamic Type 档位下的磅值。先按角色的 `cap` 封顶，再 `UIFontMetrics` 缩放，最后做 §2.6 / §9.1 的序关系夹取：
    /// `hero >= hi × 1.12`，`hi >= you`。
    ///
    /// 决策：`heroS`（长文本的 hero，表值 22/21 < hi 的 24/23）也夹到 `>= hi`，使「hero >= hi >= you」在所有档位成立
    /// （默认字号下 heroS 因此是 24/23，与 hi 同大，仅墨色 1.0 vs 0.72 区分）。需要还原表值时把 `heroSFloorsAtHi` 设为 false。
    public static func size(_ role: ConversationRole, language: AppLanguage, category: DynamicTypeSize) -> CGFloat {
        let own = scaled(role, language, category)
        switch role {
        case .hero, .heroM:
            return max(own, scaled(.hi, language, category) * 1.12)
        case .heroS:
            return heroSFloorsAtHi ? max(own, scaled(.hi, language, category)) : own
        case .you:
            return min(own, scaled(.hi, language, category))
        default:
            return own
        }
    }

    public static let heroSFloorsAtHi = true

    private static func scaled(_ role: ConversationRole, _ language: AppLanguage, _ category: DynamicTypeSize) -> CGFloat {
        let sp = spec(role)
        let capped = min(category, sp.cap)
        let base = sp.size(language)
        let metrics = UIFontMetrics(forTextStyle: sp.style.uiStyle)
        return metrics.scaledValue(for: base, compatibleWith: UITraitCollection(preferredContentSizeCategory: capped.uiCategory))
    }

    /// 行高随字号等比（表值 / 表字号 × 实际字号）。
    public static func lineHeight(_ role: ConversationRole, language: AppLanguage, category: DynamicTypeSize) -> CGFloat {
        let sp = spec(role)
        return size(role, language: language, category: category) * sp.leading(language) / sp.size(language)
    }

    // MARK: 字体（Geist + PingFang SC 级联）

    /// `bold`：系统「粗体文本」开启时 Regular 角色升为 Medium（Medium 保持；页面上没有 SemiBold 档）。
    public static func uiFont(_ role: ConversationRole, language: AppLanguage, category: DynamicTypeSize, bold: Bool = false) -> UIFont {
        let sp = spec(role)
        let pt = size(role, language: language, category: category)
        let medium = sp.weight == .medium || bold
        let face = sp.mono ? (medium ? "GeistMono-Medium" : "GeistMono-Regular") : (medium ? "Geist-Medium" : "Geist-Regular")
        let cjk = medium ? "PingFangSC-Medium" : "PingFangSC-Regular"
        return makeFont(face: face, cjk: cjk, size: pt)
    }

    private static let fontCache = ConversationFontCache()
    static func makeFont(face: String, cjk: String, size: CGFloat) -> UIFont {
        let key = "\(face)|\(cjk)|\(size)"
        if let f = fontCache.get(key) { return f }
        let font: UIFont
        if UIFont(name: face, size: size) != nil {
            let base = UIFontDescriptor(fontAttributes: [.name: face, .size: size])
            let fallback = UIFontDescriptor(fontAttributes: [.name: cjk, .size: size])
            font = UIFont(descriptor: base.addingAttributes([.cascadeList: [fallback]]), size: size)
        } else {
            // Geist 未注册（HiDesign.bootstrap 未调用的预览 / 测试）：退回系统字体。
            font = UIFont.systemFont(ofSize: size, weight: face.contains("Medium") ? .medium : .regular)
        }
        fontCache.set(key, font)
        return font
    }
}

/// 字体缓存（加锁字典）。
final class ConversationFontCache: @unchecked Sendable {
    private let lock = NSLock()
    private var dict: [String: UIFont] = [:]
    func get(_ k: String) -> UIFont? { lock.lock(); defer { lock.unlock() }; return dict[k] }
    func set(_ k: String, _ v: UIFont) { lock.lock(); dict[k] = v; lock.unlock() }
}

extension Font.TextStyle {
    var uiStyle: UIFont.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .body: .body
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        default: .body
        }
    }
}

extension DynamicTypeSize {
    var uiCategory: UIContentSizeCategory {
        switch self {
        case .xSmall: .extraSmall
        case .small: .small
        case .medium: .medium
        case .large: .large
        case .xLarge: .extraLarge
        case .xxLarge: .extraExtraLarge
        case .xxxLarge: .extraExtraExtraLarge
        case .accessibility1: .accessibilityMedium
        case .accessibility2: .accessibilityLarge
        case .accessibility3: .accessibilityExtraLarge
        case .accessibility4: .accessibilityExtraExtraLarge
        case .accessibility5: .accessibilityExtraExtraExtraLarge
        @unknown default: .large
        }
    }
}

// MARK: - 视图修饰

private struct ConversationTextStyle: ViewModifier {
    let role: ConversationRole
    let inkLevel: CGFloat?
    let colored: Bool
    @Environment(\.dynamicTypeSize) private var dts
    @Environment(\.legibilityWeight) private var legibility
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        // 读 `LanguageModel.shared.current`：切换语言时本视图重算（zh 字号 / 行高 / 字距不同）。
        let lang = LanguageModel.shared.current
        let sp = ConversationTypography.spec(role)
        let ui = ConversationTypography.uiFont(role, language: lang, category: dts, bold: legibility == .bold)
        let lead = ConversationTypography.lineHeight(role, language: lang, category: dts)
        let styled = content
            .font(Font(ui as CTFont))
            .tracking(sp.tracking(lang))
            .lineSpacing(max(0, lead - ui.lineHeight))
        if !colored { styled }
        else if ConversationTypography.usesMutedForeground(role) { styled.foregroundStyle(Color.sh.mutedForeground) }
        else {
            styled.foregroundStyle(ConversationTokens.ink(inkLevel ?? sp.ink, dark: scheme == .dark, highContrast: contrast == .increased))
        }
    }
}

public extension View {
    /// 字体 + 行高 + 字距 + 墨色（按角色）。`ink` 覆盖角色默认墨色（如待决话轮在 hi 字号用 1.0）。
    func conversationText(_ role: ConversationRole, ink: CGFloat? = nil) -> some View {
        modifier(ConversationTextStyle(role: role, inkLevel: ink, colored: true))
    }
    /// 只要字体（颜色另设）。
    func conversationFont(_ role: ConversationRole) -> some View {
        modifier(ConversationTextStyle(role: role, inkLevel: nil, colored: false))
    }
}
