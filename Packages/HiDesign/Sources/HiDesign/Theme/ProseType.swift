import SwiftUI

/// The report reader's styles (doc 35 section 2.6, "Report reader"): ONE table that maps every element of a document onto the six
/// roles, so the Markdown renderer (and the HTML reports' CSS) never names a size, a weight or a face of its own.
///
/// | Element | Role |
/// |---|---|
/// | h1 | `title` strong |
/// | h2 | `body` strong |
/// | h3 and below | `callout` strong |
/// | paragraph, list item | `body` |
/// | block quote | `body` muted (beside a 2 pt rule) |
/// | list marker (number, bullet) | `body` muted, tabular figures |
/// | code block | `meta` on an 18 pt line box |
/// | inline code | Geist Mono one step below the run (`body` -> 15, `callout` -> 13, `caption` -> 12) |
/// | table header / cell | `caption` strong / `caption`, tabular figures |
/// | source number `[n]`, citation in a run | `meta` strong |
/// | source text, footnote, caption | `caption` muted |
public enum HiProse: Sendable, Equatable {
    case h1, h2, h3
    case paragraph, quote, listMarker
    case codeBlock
    case tableHeader, tableCell
    case sourceNumber, sourceText, caption

    /// Markdown heading level -> style (levels 4-6 share h3).
    public static func heading(_ level: Int) -> HiProse {
        switch level { case 1: .h1; case 2: .h2; default: .h3 }
    }

    public var role: HiType {
        switch self {
        case .h1: .title
        case .h2, .paragraph, .quote, .listMarker: .body
        case .h3: .callout
        case .codeBlock, .sourceNumber: .meta
        case .tableHeader, .tableCell, .sourceText, .caption: .caption
        }
    }

    public var strong: Bool {
        switch self { case .h1, .h2, .h3, .tableHeader, .sourceNumber: true; default: false }
    }

    public var ink: HiInk {
        switch self { case .quote, .listMarker, .sourceNumber, .sourceText, .caption: .muted; default: .primary }
    }

    public var isHeading: Bool { self == .h1 || self == .h2 || self == .h3 }

    /// Line box at the default size: the role's, except code (18, so a listing breathes between its lines).
    public func lineBox(cjk: Bool) -> CGFloat { self == .codeBlock ? 18 : role.lineBox(cjk: cjk) }

    /// The role of inline code inside a run of `role`: Geist Mono one step down (mono reads larger than Geist at the same size).
    public static func inlineCodeRole(in role: HiType) -> HiType {
        switch role { case .display, .title: .body; case .body: .callout; case .callout: .caption; case .caption, .meta: .meta }
    }

    /// Fonts for attributed runs inside a style (strong, links, inline code, citations), at a Dynamic Type size.
    public func font(strong: Bool? = nil, size: DynamicTypeSize = .large) -> Font {
        HiFont.font(role, strong: strong ?? self.strong, size: min(size, role.cap))
    }
    public func codeFont(size: DynamicTypeSize = .large) -> Font {
        let r = Self.inlineCodeRole(in: role)
        return HiFont.font(r, mono: true, size: min(size, r.cap))
    }
    public static func citationFont(size: DynamicTypeSize = .large) -> Font {
        HiFont.font(.meta, strong: true, size: min(size, HiType.meta.cap))
    }
}

private struct HiProseModifier: ViewModifier {
    let style: HiProse
    let script: HiScript?
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.locale) private var locale

    nonisolated init(style: HiProse, script: HiScript?) { self.style = style; self.script = script }

    func body(content: Content) -> some View {
        let s = script ?? HiScript.of(locale)
        let box = HiFont.scaled(style.lineBox(cjk: s == .cjk), style.role, at: size)
        content
            .font(HiFont.font(style.role, strong: style.strong, size: size))
            .lineSpacing(max(0, box - HiFont.naturalLineHeight(style.role, strong: style.strong, script: s, size: size)))
            .typesettingLanguage(HiScript.simplifiedChinese, isEnabled: s == .cjk)
    }
}

public extension View {
    /// Sets a document style from the `HiProse` table: face, size, weight and line box (ink is the caller's: `style.ink.color`).
    nonisolated func hiProse(_ style: HiProse, script: HiScript? = nil) -> some View {
        modifier(HiProseModifier(style: style, script: script)).dynamicTypeSize(...style.role.cap)
    }
}
