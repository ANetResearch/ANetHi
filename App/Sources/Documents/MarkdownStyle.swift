import HiCore
import HiDesign
import SwiftUI

/// The ONE style table for rendered Markdown (doc ux-v4/36 "markdown", doc 35 section 3 "Report reader"). Every row is a `HiType`
/// role (28 / 22 / 17 / 15 / 13 / 12), a weight (Regular or Medium), an ink; no caps, no tracking, no sizes of its own. Faces, the
/// PingFang cascade, Dynamic Type and line boxes come from `HiFont`.
enum MDRole: CaseIterable {
    case h1, h2, h3, h4
    case body, quote
    /// Code blocks.
    case code
    /// Code spans inside body text.
    case inlineCode
    /// Image and video captions, link card addresses, footnotes.
    case caption
    case table, tableHeader
    /// The `[n]` numbers of sources and citations.
    case figure
    case cardTitle
}

struct MDStyle: Equatable {
    var role: HiType
    var medium = false
    var mono = false
    var muted = false
    /// The line box at the default size when it is not the role's own (code blocks: 18, so a listing breathes between its lines).
    var lineBox: CGFloat?

    var size: CGFloat { role.size }
    var face: String { role.face(strong: medium, mono: mono) }
    var ink: Color { muted ? Color.sh.mutedForeground : Color.sh.foreground }

    /// The font at a Dynamic Type size (capped at the role's cap). `italic`: Markdown emphasis (a slanted Geist; there is no italic face).
    /// `script`: the text's script (`.cjk` sets curly quotes and the ellipsis from PingFang).
    func font(_ size: DynamicTypeSize = .large, italic: Bool = false, script: HiScript = .latin) -> Font {
        HiFont.font(role, strong: medium, mono: mono, size: min(size, role.cap), oblique: italic, script: script)
    }

    /// Strong text: Medium. Text that is already Medium stays Medium (two weights only).
    var strong: MDStyle { var s = self; s.medium = true; return s }
    /// Code inside this text: Geist Mono one step down the scale.
    var code: MDStyle { MDStyle(role: MarkdownStyle.stepDown(role), mono: true, muted: muted) }
}

enum MarkdownStyle {
    static func style(_ role: MDRole) -> MDStyle {
        switch role {
        case .h1: MDStyle(role: .title, medium: true)
        case .h2: MDStyle(role: .body, medium: true)
        case .h3: MDStyle(role: .callout, medium: true)
        case .h4: MDStyle(role: .callout, medium: true, muted: true)
        case .body: MDStyle(role: .body)
        case .quote: MDStyle(role: .body, muted: true)
        case .code: MDStyle(role: .meta, lineBox: 18)
        case .inlineCode: MDStyle(role: .callout, mono: true)
        case .caption: MDStyle(role: .caption, muted: true)
        case .table: MDStyle(role: .caption)
        case .tableHeader: MDStyle(role: .caption, medium: true)
        case .figure: MDStyle(role: .meta, muted: true)
        case .cardTitle: MDStyle(role: .callout, medium: true)
        }
    }

    static func heading(_ level: Int) -> MDStyle {
        style(level <= 1 ? .h1 : level == 2 ? .h2 : level == 3 ? .h3 : .h4)
    }

    /// A base style for inline density (history rows, card lines, task asks): any role, same rules.
    static func inline(_ role: HiType, medium: Bool = false, muted: Bool = false) -> MDStyle {
        MDStyle(role: role, medium: medium, muted: muted)
    }

    // Spacing (doc 35 paragraph gaps: body 12 en / 14 zh; one value, the larger).
    static let blockGap: CGFloat = 14
    static let listGap: CGFloat = 8
    static func headingTop(_ level: Int) -> CGFloat { level <= 2 ? 12 : 6 }
    static let quoteRule: CGFloat = 2
    static let codePadding: CGFloat = 12
    static let mediaGap: CGFloat = 8

    static var scale: [CGFloat] { HiType.allCases.map(\.size) }

    /// The next role down the scale (meta stays meta).
    static func stepDown(_ role: HiType) -> HiType {
        switch role { case .display: .title; case .title: .body; case .body: .callout; case .callout: .caption; case .caption, .meta: .meta }
    }

    /// Inline runs -> fonts and decorations on top of `base`: strong = Medium, emphasis = slanted, code = Mono one step down, links =
    /// Medium (A6: weight, not colour or underline), strikethrough, citations `[n]` = `meta` Medium. Images inside a line are their alt
    /// text. `size`: the view's Dynamic Type size (the runs carry concrete fonts).
    static func styled(_ src: AttributedString, base: MDStyle, links: Bool = true, size: DynamicTypeSize = .large,
                       script: HiScript = .latin) -> AttributedString {
        var a = src
        for run in src.runs {
            let intent = run.inlinePresentationIntent ?? []
            let r = run.range
            if intent.contains(.code) {
                a[r].font = base.code.font(size, script: script)
                a[r].backgroundColor = Color.sh.muted
                continue
            }
            if let u = run.link {
                if !links { a[r].link = nil }
                let label = String(src[r].characters)
                a[r].font = label.first == "[" && label.last == "]" && label.count <= 6
                    ? MDStyle(role: .meta, medium: true).font(size, script: script)
                    : base.strong.font(size, script: script)
                if u.scheme == MarkdownCitation.scheme { a[r].foregroundColor = Color.sh.mutedForeground }
                continue
            }
            if intent.contains(.stronglyEmphasized) || intent.contains(.emphasized) {
                let st = intent.contains(.stronglyEmphasized) ? base.strong : base
                a[r].font = st.font(size, italic: intent.contains(.emphasized), script: script)
            }
            if intent.contains(.strikethrough) { a[r].strikethroughStyle = Text.LineStyle.single }
        }
        return a
    }
}

private struct MDStyleModifier: ViewModifier {
    let style: MDStyle
    let script: HiScript?
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.locale) private var locale

    func body(content: Content) -> some View {
        let s = script ?? HiScript.of(locale)
        let dts = min(size, style.role.cap)
        let box = style.lineBox.map { HiFont.scaled($0, style.role, at: dts) } ?? HiFont.lineBox(style.role, script: s, size: dts)
        content
            .font(style.font(dts, script: s))
            .lineSpacing(max(0, box - HiFont.naturalLineHeight(style.role, strong: style.medium, script: s, size: dts)))   // lint-type:allow the table's line box from HiFont (code: 18)
            .typesettingLanguage(HiScript.simplifiedChinese, isEnabled: s == .cjk)
            .foregroundStyle(style.ink)
    }
}

extension View {
    /// Sets a row of the Markdown table: face, size, weight, line box (per script) and ink.
    func mdStyle(_ style: MDStyle, script: HiScript? = nil) -> some View {
        modifier(MDStyleModifier(style: style, script: script)).dynamicTypeSize(...style.role.cap)
    }
}

/// `[n]` citations inside rendered answers link to `hi-cite://n`; the renderer's open-URL action hands the number to the Stage.
enum MarkdownCitation {
    static let scheme = "hi-cite"
    static func references(count: Int) -> [String: URL] {
        guard count > 0 else { return [:] }
        return Dictionary(uniqueKeysWithValues: (1...count).compactMap { n in URL(string: "\(scheme)://\(n)").map { ("\(n)", $0) } })
    }
    static func number(_ url: URL) -> Int? { url.scheme == scheme ? url.host().flatMap(Int.init) : nil }
}
