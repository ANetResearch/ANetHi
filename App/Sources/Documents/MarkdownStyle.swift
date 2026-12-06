import HiCore
import HiDesign
import SwiftUI
import UIKit

/// The ONE style table for rendered Markdown (doc ux-v4/36 "markdown"). Every size comes from the six-step scale of doc 35
/// (28 / 22 / 17 / 15 / 13 / 12) and two weights (Regular, Medium); no caps, no tracking. The `role` comment on each row names the
/// `HiType` role it maps to at the typography merge (doc 35 section 3, "Report reader"), so the lead can swap the faces in one place.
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
    var size: CGFloat
    var textStyle: Font.TextStyle
    var medium = false
    var mono = false
    var muted = false
    /// Added to the face's natural line height to reach the doc 35 line box (Geist 1.30 em; PingFang 1.40 em is close enough that
    /// one value serves both scripts at these sizes).
    var lineSpacing: CGFloat = 0

    var face: String { mono ? (medium ? "GeistMono-Medium" : "GeistMono-Regular") : (medium ? "Geist-Medium" : "Geist-Regular") }
    var font: Font { .custom(face, size: size, relativeTo: textStyle) }
    var ink: Color { muted ? Color.sh.mutedForeground : Color.sh.foreground }

    /// Emphasis: Geist has no italic face and SwiftUI's `.italic()` does nothing to a custom font, so the face is slanted (12°) and
    /// scaled with Dynamic Type like the rest.
    var italicFont: Font { MarkdownStyle.oblique(face: face, size: size, textStyle: textStyle) }

    /// Strong text: Medium. Text that is already Medium stays Medium (two weights only).
    var strong: MDStyle { var s = self; s.medium = true; return s }
    /// Code inside this text: Geist Mono one step down the scale.
    var code: MDStyle { MDStyle(size: MarkdownStyle.stepDown(size), textStyle: textStyle, mono: true, muted: muted) }
}

enum MarkdownStyle {
    static func style(_ role: MDRole) -> MDStyle {
        switch role {
        case .h1: MDStyle(size: 22, textStyle: .title2, medium: true, lineSpacing: 2)            // title, strong
        case .h2: MDStyle(size: 17, textStyle: .body, medium: true, lineSpacing: 4)              // body, strong
        case .h3: MDStyle(size: 15, textStyle: .subheadline, medium: true, lineSpacing: 3)       // callout, strong
        case .h4: MDStyle(size: 15, textStyle: .subheadline, medium: true, muted: true, lineSpacing: 3)   // callout, strong, muted
        case .body: MDStyle(size: 17, textStyle: .body, lineSpacing: 4)                           // body
        case .quote: MDStyle(size: 17, textStyle: .body, muted: true, lineSpacing: 4)             // body, muted
        case .code: MDStyle(size: 12, textStyle: .caption, mono: true, lineSpacing: 3)            // meta (18 box)
        case .inlineCode: MDStyle(size: 15, textStyle: .body, mono: true)                         // meta face, one step under body
        case .caption: MDStyle(size: 13, textStyle: .footnote, muted: true, lineSpacing: 1.5)     // caption, muted
        case .table: MDStyle(size: 13, textStyle: .footnote, lineSpacing: 1.5)                    // caption
        case .tableHeader: MDStyle(size: 13, textStyle: .footnote, medium: true, lineSpacing: 1.5) // caption, strong
        case .figure: MDStyle(size: 12, textStyle: .caption, mono: true, muted: true)             // meta
        case .cardTitle: MDStyle(size: 15, textStyle: .subheadline, medium: true)                 // callout, strong
        }
    }

    static func heading(_ level: Int) -> MDStyle {
        style(level <= 1 ? .h1 : level == 2 ? .h2 : level == 3 ? .h3 : .h4)
    }

    // Spacing (doc 35 paragraph gaps: body 12 en / 14 zh; one value, the larger).
    static let blockGap: CGFloat = 14
    static let listGap: CGFloat = 8
    static func headingTop(_ level: Int) -> CGFloat { level <= 2 ? 12 : 6 }
    static let quoteRule: CGFloat = 2
    static let codePadding: CGFloat = 12
    static let mediaGap: CGFloat = 8

    static let scale: [CGFloat] = [28, 22, 17, 15, 13, 12]

    /// A slanted Geist (there is no italic face), scaled for Dynamic Type through the text style's metrics.
    static func oblique(face: String, size: CGFloat, textStyle: Font.TextStyle) -> Font {
        guard let base = UIFont(name: face, size: size) else { return Font.custom(face, size: size, relativeTo: textStyle).italic() }
        let slanted = UIFont(descriptor: base.fontDescriptor.withMatrix(CGAffineTransform(a: 1, b: 0, c: 0.21, d: 1, tx: 0, ty: 0)), size: size)
        return Font(UIFontMetrics(forTextStyle: uiStyle(textStyle)).scaledFont(for: slanted))
    }

    private static func uiStyle(_ s: Font.TextStyle) -> UIFont.TextStyle {
        switch s {
        case .largeTitle: .largeTitle; case .title: .title1; case .title2: .title2; case .title3: .title3; case .headline: .headline
        case .subheadline: .subheadline; case .callout: .callout; case .footnote: .footnote; case .caption: .caption1; case .caption2: .caption2
        default: .body
        }
    }
    /// The next size down the scale (12 stays 12). Sizes off the scale (the Stage's own) step to the nearest smaller scale size.
    static func stepDown(_ size: CGFloat) -> CGFloat { scale.first { $0 < size - 0.5 } ?? 12 }

    /// A base style for inline density at a size the call site already uses (history rows, card lines): same scale rules.
    static func inline(size: CGFloat, textStyle: Font.TextStyle, medium: Bool = false, muted: Bool = false) -> MDStyle {
        MDStyle(size: size, textStyle: textStyle, medium: medium, muted: muted)
    }

    /// Inline runs -> fonts and decorations on top of `base`: strong = Medium, emphasis = italic, code = Mono one step down, links =
    /// Medium (A6: weight, not colour or underline), strikethrough, citations `[n]` = Mono figures. Images inside a line are their alt text.
    static func styled(_ src: AttributedString, base: MDStyle, links: Bool = true) -> AttributedString {
        var a = src
        for run in src.runs {
            let intent = run.inlinePresentationIntent ?? []
            let r = run.range
            if intent.contains(.code) {
                a[r].font = base.code.font
                a[r].backgroundColor = Color.sh.muted
                continue
            }
            if let u = run.link {
                if !links { a[r].link = nil }
                let label = String(src[r].characters)
                if label.first == "[", label.last == "]", label.count <= 6 {
                    let fig = style(.figure)
                    a[r].font = MDStyle(size: min(fig.size, base.size), textStyle: fig.textStyle, medium: true, mono: true).font
                } else {
                    a[r].font = base.strong.font
                }
                if u.scheme == MarkdownCitation.scheme { a[r].foregroundColor = Color.sh.mutedForeground }
                continue
            }
            if intent.contains(.stronglyEmphasized) || intent.contains(.emphasized) {
                let st = intent.contains(.stronglyEmphasized) ? base.strong : base
                a[r].font = intent.contains(.emphasized) ? st.italicFont : st.font
            }
            if intent.contains(.strikethrough) { a[r].strikethroughStyle = Text.LineStyle.single }
        }
        return a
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
