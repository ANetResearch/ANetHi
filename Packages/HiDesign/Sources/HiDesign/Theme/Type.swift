import CoreText
import HiCore
import SwiftUI
import UIKit

// Typography v2 (docs/design/ux-v4/35-typography.md): one scale of six sizes, two weights, two inks.
// This file is the only place in the app that names a face, a point size, a tracking value or a line box (scripts/lint-type.sh).

/// The six type roles. Sizes are Apple's default text-style sizes, so every role scales 1:1 on its own Dynamic Type curve.
public enum HiType: String, CaseIterable, Sendable {
    /// 28 · the one sentence on the Stage: greeting, short answer, approval, notice, short transcript.
    case display
    /// 22 · Stage text of medium length, run task line; strong: page and drawer titles.
    case title
    /// 17 · reading text: long answers, notes, reports, excerpts, the composer.
    case body
    /// 15 · things you act on: Trace, buttons, menu items, row titles, dropdown items, toasts, widget rows.
    case callout
    /// 13 · things you glance at: meta lines, descriptions, section labels (strong), card titles.
    case caption
    /// 12 Geist Mono · figures that tick or align: times, durations, counts, progress n/m, IDs, code. Never words, never CJK.
    case meta

    public var size: CGFloat {
        switch self { case .display: 28; case .title: 22; case .body: 17; case .callout: 15; case .caption: 13; case .meta: 12 }
    }

    public var textStyle: Font.TextStyle {
        switch self { case .display: .title; case .title: .title2; case .body: .body; case .callout: .subheadline; case .caption: .footnote; case .meta: .caption }
    }

    public var uiTextStyle: UIFont.TextStyle {
        switch self { case .display: .title1; case .title: .title2; case .body: .body; case .callout: .subheadline; case .caption: .footnote; case .meta: .caption1 }
    }

    /// Target line box (baseline to baseline) at the default size. On a 2 pt grid. `field` = composer and text inputs (tighter box).
    public func lineBox(cjk: Bool, field: Bool = false) -> CGFloat {
        switch self {
        case .display: cjk ? 40 : 34
        case .title: cjk ? 32 : 28
        case .body: field ? (cjk ? 26 : 24) : (cjk ? 28 : 26)
        case .callout: cjk ? 24 : 22
        case .caption: cjk ? 20 : 18
        case .meta: 16
        }
    }

    /// Letter-spacing in points at the default size: display Latin -0.01 em, everything else 0. Ideographs are never tracked.
    public func tracking(cjk: Bool) -> CGFloat { self == .display && !cjk ? -0.01 * size : 0 }

    /// Gap between paragraphs of this role.
    public var paragraphGap: (en: CGFloat, zh: CGFloat) {
        switch self { case .display: (20, 20); case .title: (16, 16); case .body: (12, 14); case .callout: (8, 8); case .caption: (6, 6); case .meta: (0, 0) }
    }

    /// Largest Dynamic Type size this role follows (call sites may clamp further: the Stage holds at AX1, controls at AX3).
    public var cap: DynamicTypeSize {
        switch self { case .display: .accessibility1; case .title: .accessibility2; case .body, .callout, .caption: .accessibility5; case .meta: .accessibility3 }
    }

    /// Stack gap between a text of this role and a `caption` under it (doc 35 section 2.2): display 12, title 8, body 8, callout 2
    /// (row title over description), caption 4. Other pairs: the paragraph gap of the upper role.
    public func gap(above lower: HiType) -> CGFloat {
        guard lower == .caption else { return paragraphGap.en }
        switch self { case .display: return 12; case .title, .body: return 8; case .callout: return 2; case .caption: return 4; case .meta: return 4 }
    }

    public var isMono: Bool { self == .meta }

    /// Default ink: headings and reading text in `foreground`, glances and figures in `mutedForeground`.
    public var defaultInk: HiInk { self == .caption || self == .meta ? .muted : .primary }

    /// Latin face. Two weights only: 400 and 500.
    public func face(strong: Bool, mono: Bool = false) -> String {
        if mono || isMono { return strong ? "GeistMono-Medium" : "GeistMono-Regular" }
        return strong ? "Geist-Medium" : "Geist-Regular"
    }

    /// The Han face paired with `face(strong:)` by weight (explicit cascade, not the system's guess).
    public static func cjkFace(strong: Bool) -> String { strong ? "PingFangSC-Medium" : "PingFangSC-Regular" }
}

/// Stage roles (HiCore) are the three display steps of the type scale.
public extension HiType {
    init(_ stage: StageRole) {
        switch stage { case .display: self = .display; case .title: self = .title; case .body: self = .body }
    }
}

/// Two inks only.
public enum HiInk: Sendable {
    case primary, muted
    public var color: Color { self == .primary ? Color.sh.foreground : Color.sh.mutedForeground }
}

/// Which line box and tracking a string gets. Decided by the string, not by the app language.
public enum HiScript: Sendable {
    case latin, cjk
    /// Any Han character, CJK punctuation or full-width form makes the string `cjk`.
    public static func of(_ s: String) -> HiScript { TextScript.containsCJK(s) ? .cjk : .latin }
    /// For copy whose text is not known here (localized keys, concatenations): the UI language decides.
    public static func of(_ locale: Locale) -> HiScript { locale.language.languageCode == .chinese ? .cjk : .latin }
    public static let simplifiedChinese = Locale.Language(identifier: "zh-Hans")
}

// MARK: - Fonts

/// Builds the role fonts: Geist with an explicit PingFang SC cascade of the same weight, scaled on the role's text style for a
/// given Dynamic Type size. One cache keyed by (role, strong, mono, size, script).
///
/// Han text (`script: .cjk`): Geist also has curly quotes, the ellipsis, the em dash and the middle dot, so in a Chinese string they
/// would be set from Geist, narrow and Latin-shaped, next to PingFang Han. The CJK variant takes those characters out of Geist's
/// coverage (`hanPunctuation`), so the cascade sets them from PingFang, as the system does for Chinese text. Latin text keeps Geist's.
public enum HiFont {
    private struct Key: Hashable {
        let role: HiType; let strong: Bool; let mono: Bool; let size: DynamicTypeSize; let fixed: Bool; let oblique: Bool; let cjk: Bool
    }
    /// UIFont is immutable; the lock guards the dictionary only.
    private final class Cache: @unchecked Sendable {
        private var map: [Key: UIFont] = [:]
        private let lock = NSLock()
        func get(_ k: Key) -> UIFont? { lock.withLock { map[k] } }
        func set(_ k: Key, _ f: UIFont) { lock.withLock { map[k] = f } }
    }
    private static let cache = Cache()

    /// Punctuation that Chinese text takes from PingFang even though Geist has it: curly quotes, ellipsis, em dash, middle dot.
    public static let hanPunctuation = CharacterSet(charactersIn: "\u{2018}\u{2019}\u{201C}\u{201D}\u{2026}\u{2014}\u{00B7}")

    /// Geist's coverage without `hanPunctuation`, per face (computed once; the face files never change at run time).
    private final class Coverage: @unchecked Sendable {
        private var sets: [String: CharacterSet] = [:]
        private let lock = NSLock()
        func latin(_ face: String) -> CharacterSet? {
            lock.withLock {
                if let s = sets[face] { return s }
                let f = CTFontCreateWithName(face as CFString, 17, nil)
                guard (CTFontCopyPostScriptName(f) as String) == face else { return nil }
                var s = CTFontCopyCharacterSet(f) as CharacterSet
                s.subtract(HiFont.hanPunctuation)
                sets[face] = s
                return s
            }
        }
    }
    private static let coverage = Coverage()

    static func traits(_ size: DynamicTypeSize) -> UITraitCollection {
        UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
    }

    /// Point size of `role` at `size`: the system size of the role's text style (Apple's table, 1:1; `UIFontMetrics.scaledValue`
    /// is a linear approximation that ran 1.7-2 pt small at AX1).
    public static func pointSize(_ role: HiType, at size: DynamicTypeSize) -> CGFloat {
        if size == .large { return role.size }
        return UIFontDescriptor.preferredFontDescriptor(withTextStyle: role.uiTextStyle, compatibleWith: traits(size)).pointSize
    }

    /// Scales any role-relative length (line boxes, gaps, boxes sized from text) in proportion to the role's size.
    public static func scaled(_ value: CGFloat, _ role: HiType, at size: DynamicTypeSize) -> CGFloat {
        value * pointSize(role, at: size) / role.size
    }

    /// The UIKit font of a role. `mono`: Geist Mono at this role's size (inline code inside prose). `fixed`: never scales.
    /// `oblique`: Markdown emphasis only. Geist has no italic face and `.italic()` does nothing to a custom font, so the face is
    /// slanted 12 degrees (Han text has no italic: the PingFang cascade stays upright). `script`: `.cjk` sets `hanPunctuation` from
    /// PingFang (Geist Mono keeps its own: code is never typeset as Chinese prose).
    public static func ui(_ role: HiType, strong: Bool = false, mono: Bool = false, size: DynamicTypeSize = .large, fixed: Bool = false,
                          oblique: Bool = false, script: HiScript = .latin) -> UIFont {
        HiDesign.bootstrap()
        let cjk = script == .cjk && !(mono || role.isMono)
        let key = Key(role: role, strong: strong, mono: mono, size: fixed ? .large : size, fixed: fixed, oblique: oblique, cjk: cjk)
        if let f = cache.get(key) { return f }
        let points = fixed ? role.size : pointSize(role, at: size)
        let face = role.face(strong: strong, mono: mono)
        let cascade = UIFontDescriptor(fontAttributes: [.name: HiType.cjkFace(strong: strong)])
        var attributes: [UIFontDescriptor.AttributeName: Any] = [.name: face, .cascadeList: [cascade]]
        if cjk, let latin = coverage.latin(face) { attributes[.characterSet] = latin as NSCharacterSet }
        let descriptor = UIFontDescriptor(fontAttributes: attributes)
        var font = UIFont(descriptor: descriptor, size: points)
        if font.fontName.hasPrefix("Geist") == false {
            font = mono || role.isMono ? .monospacedSystemFont(ofSize: points, weight: strong ? .medium : .regular)
                : .systemFont(ofSize: points, weight: strong ? .medium : .regular)
        }
        if oblique {
            font = UIFont(descriptor: font.fontDescriptor.withMatrix(CGAffineTransform(a: 1, b: 0, c: 0.21, d: 1, tx: 0, ty: 0)), size: points)
        }
        cache.set(key, font)
        return font
    }

    /// The SwiftUI font of a role at a Dynamic Type size (rebuilt by `.hiType` when the size changes).
    public static func font(_ role: HiType, strong: Bool = false, mono: Bool = false, size: DynamicTypeSize = .large, fixed: Bool = false,
                            oblique: Bool = false, script: HiScript = .latin) -> Font {
        Font(ui(role, strong: strong, mono: mono, size: size, fixed: fixed, oblique: oblique, script: script) as CTFont)
    }

    /// Natural line height of the face that sets a string of `script` (PingFang 1.40 em for CJK, Geist 1.30 em otherwise).
    public static func naturalLineHeight(_ role: HiType, strong: Bool = false, script: HiScript, size: DynamicTypeSize = .large) -> CGFloat {
        let latin = ui(role, strong: strong, size: size)
        guard script == .cjk else { return latin.lineHeight }
        let han = UIFont(name: HiType.cjkFace(strong: strong), size: latin.pointSize)?.lineHeight ?? latin.pointSize * 1.4
        return max(latin.lineHeight, han)
    }

    /// The role's line box at a Dynamic Type size.
    public static func lineBox(_ role: HiType, script: HiScript, field: Bool = false, size: DynamicTypeSize = .large) -> CGFloat {
        scaled(role.lineBox(cjk: script == .cjk, field: field), role, at: size)
    }

    /// Extra space between lines so the line box is the role's: target minus the natural line height of the face. Never `size * 1.2`.
    public static func lineSpacing(_ role: HiType, strong: Bool = false, script: HiScript, field: Bool = false, size: DynamicTypeSize = .large) -> CGFloat {
        max(0, lineBox(role, script: script, field: field, size: size) - naturalLineHeight(role, strong: strong, script: script, size: size))
    }

    /// Tracking in points at a Dynamic Type size.
    public static func tracking(_ role: HiType, script: HiScript, size: DynamicTypeSize = .large) -> CGFloat {
        let t = role.tracking(cjk: script == .cjk)
        return t == 0 ? 0 : t * pointSize(role, at: size) / role.size
    }

    /// Paragraph gap at a Dynamic Type size.
    public static func paragraphGap(_ role: HiType, script: HiScript, size: DynamicTypeSize = .large) -> CGFloat {
        scaled(script == .cjk ? role.paragraphGap.zh : role.paragraphGap.en, role, at: size)
    }

    /// Stack gap (doc 35 section 2.2) between a text of `upper` and a text of `lower` set under it, at a Dynamic Type size:
    /// `HiType.gap(above:)` on the upper role's curve, held at that role's cap (where the text above stops growing).
    public static func gap(_ upper: HiType, above lower: HiType, size: DynamicTypeSize = .large) -> CGFloat {
        scaled(upper.gap(above: lower), upper, at: min(size, upper.cap))
    }
}

// MARK: - SwiftUI

private struct HiTypeModifier: ViewModifier {
    let role: HiType
    let strong: Bool
    let script: HiScript?
    let field: Bool
    let mono: Bool
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.locale) private var locale

    nonisolated init(role: HiType, strong: Bool, script: HiScript?, field: Bool, mono: Bool) {
        self.role = role; self.strong = strong; self.script = script; self.field = field; self.mono = mono
    }

    func body(content: Content) -> some View {
        let s = script ?? HiScript.of(locale)
        content
            .font(HiFont.font(role, strong: strong, mono: mono, size: size, script: s))
            .tracking(HiFont.tracking(role, script: s, size: size))
            .lineSpacing(HiFont.lineSpacing(role, strong: strong, script: s, field: field, size: size))
            // Han glyph forms and kinsoku follow the string's script, so Chinese in the English UI still gets the Simplified forms.
            .typesettingLanguage(HiScript.simplifiedChinese, isEnabled: s == .cjk)
    }
}

public extension View {
    /// Sets a role: face (Geist + PingFang cascade), size on the role's Dynamic Type curve (capped at `role.cap`), tracking and line box.
    /// `script`: the script of the text when it is known (`HiScript.of(string)`); nil = the UI language decides (localized copy).
    /// `field`: the tighter line box of text inputs. `mono`: Geist Mono at this role's size (inline code only).
    nonisolated func hiType(_ role: HiType, strong: Bool = false, script: HiScript? = nil, field: Bool = false, mono: Bool = false) -> some View {
        modifier(HiTypeModifier(role: role, strong: strong, script: script, field: field, mono: mono))
            .dynamicTypeSize(...role.cap)
    }
}

/// Texts set one under the other: a label over its description, a title over its meta line, paragraphs of one role. The spacing is
/// the type scale's (doc 35 section 2.2) and follows Dynamic Type: `HiFont.gap(upper, above: lower)` for two roles, the role's
/// paragraph gap for paragraphs. Every stack that separates text roles takes its spacing from here; the spacing between blocks,
/// controls and sections stays the layout's (`scripts/lint-type.sh` reports a number between two texts).
public struct HiTextStack<Content: View>: View {
    private let upper: HiType
    private let lower: HiType?
    private let script: HiScript?
    private let alignment: HorizontalAlignment
    private let content: Content
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.locale) private var locale

    /// `upper` over `lower`, for example a `callout` row title over its `caption` description.
    public init(_ upper: HiType, above lower: HiType, alignment: HorizontalAlignment = .leading, @ViewBuilder content: () -> Content) {
        self.upper = upper; self.lower = lower; self.script = nil; self.alignment = alignment; self.content = content()
    }

    /// Paragraphs of one role: its paragraph gap for `script` (nil = the UI language decides, as in `.hiType`).
    public init(paragraphs role: HiType, script: HiScript? = nil, alignment: HorizontalAlignment = .leading, @ViewBuilder content: () -> Content) {
        self.upper = role; self.lower = nil; self.script = script; self.alignment = alignment; self.content = content()
    }

    public var body: some View {
        VStack(alignment: alignment, spacing: spacing) { content }
    }

    private var spacing: CGFloat {
        if let lower { return HiFont.gap(upper, above: lower, size: size) }
        return HiFont.paragraphGap(upper, script: script ?? HiScript.of(locale), size: min(size, upper.cap))
    }
}

/// The one way to set a string: role, weight, ink; the script (line box, tracking) is read from the string. Wraps; never truncates
/// unless the caller sets a line limit.
public struct HiText: View {
    let text: String
    let role: HiType
    let strong: Bool
    let ink: HiInk

    public init(_ text: String, _ role: HiType, strong: Bool = false, ink: HiInk? = nil) {
        self.text = text; self.role = role; self.strong = strong; self.ink = ink ?? role.defaultInk
    }

    public var body: some View {
        Text(verbatim: text)
            .hiType(role, strong: strong, script: HiScript.of(text))
            .foregroundStyle(ink.color)
            .fixedSize(horizontal: false, vertical: true)
    }
}
