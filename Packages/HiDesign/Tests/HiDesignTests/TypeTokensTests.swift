import HiCore
import SwiftUI
import Testing
import UIKit
@testable import HiDesign

/// Doc 35: the type scale is six sizes on Apple's default curve, two weights, per-script line boxes. These pins keep it from growing
/// quietly (scripts/lint-type.sh keeps stray sizes out of the views).
@Suite struct TypeTokensTests {
    @Test func exactlySixSizes() {
        #expect(HiType.allCases.map(\.size) == [28, 22, 17, 15, 13, 12])
        #expect(Set(HiType.allCases.map(\.size)).count == 6)
    }

    @Test func textStylesAreOneToOne() {
        #expect(HiType.allCases.map(\.textStyle) == [.title, .title2, .body, .subheadline, .footnote, .caption])
        #expect(HiType.allCases.map(\.uiTextStyle) == [.title1, .title2, .body, .subheadline, .footnote, .caption1])
        // The default size of each text style is the role's size: Dynamic Type has no off-by-one steps.
        for r in HiType.allCases {
            #expect(abs(HiFont.pointSize(r, at: .large) - r.size) < 0.01, "\(r)")
        }
    }

    @Test func lineBoxesAndGapsPerScript() {
        #expect(HiType.allCases.map { $0.lineBox(cjk: false) } == [34, 28, 26, 22, 18, 16])
        #expect(HiType.allCases.map { $0.lineBox(cjk: true) } == [40, 32, 28, 24, 20, 16])
        #expect(HiType.body.lineBox(cjk: false, field: true) == 24 && HiType.body.lineBox(cjk: true, field: true) == 26)
        for r in HiType.allCases { #expect(r.lineBox(cjk: true).truncatingRemainder(dividingBy: 2) == 0) }
        #expect(HiType.body.paragraphGap.en == 12 && HiType.body.paragraphGap.zh == 14)
    }

    @Test func trackingOnlyOnLatinDisplay() {
        #expect(abs(HiType.display.tracking(cjk: false) + 0.28) < 0.0001)
        #expect(HiType.display.tracking(cjk: true) == 0)
        for r in HiType.allCases where r != .display { #expect(r.tracking(cjk: false) == 0 && r.tracking(cjk: true) == 0) }
    }

    @Test func twoWeightsAndMonoOnlyForMeta() {
        let faces = Set(HiType.allCases.flatMap { [$0.face(strong: false), $0.face(strong: true)] })
        #expect(faces == ["Geist-Regular", "Geist-Medium", "GeistMono-Regular", "GeistMono-Medium"])
        #expect(HiType.allCases.filter(\.isMono) == [.meta])
        #expect(HiType.cjkFace(strong: false) == "PingFangSC-Regular" && HiType.cjkFace(strong: true) == "PingFangSC-Medium")
        #expect(!HiDesign.fontNames.contains { $0.contains("SemiBold") || $0.contains("Bold") })
    }

    @Test func scriptIsReadFromTheString() {
        #expect(HiScript.of("Evening.") == .latin)
        #expect(HiScript.of("晚上好。") == .cjk)
        #expect(HiScript.of("发送到 Mac") == .cjk)            // mixed: the tallest face decides
        #expect(HiScript.of("Done，") == .cjk)                 // full-width punctuation
        #expect(HiScript.of("（a）") == .cjk)
        #expect(HiScript.of("14:05") == .latin)
        #expect(HiScript.of(Locale(identifier: "zh-Hans")) == .cjk && HiScript.of(Locale(identifier: "en")) == .latin)
    }

    @Test func fontsCascadeToPingFangByWeight() {
        let regular = HiFont.ui(.body)
        let medium = HiFont.ui(.body, strong: true)
        #expect(regular.fontName == "Geist-Regular" && medium.fontName == "Geist-Medium")
        let cascade = { (f: UIFont) in (f.fontDescriptor.fontAttributes[.cascadeList] as? [UIFontDescriptor])?.first?.fontAttributes[.name] as? String }
        #expect(cascade(regular) == "PingFangSC-Regular")
        #expect(cascade(medium) == "PingFangSC-Medium")
        #expect(HiFont.ui(.meta).fontName == "GeistMono-Regular")
        #expect(HiFont.ui(.body, mono: true).fontName == "GeistMono-Regular" && HiFont.ui(.body, mono: true).pointSize == 17)
        #expect(HiFont.ui(.meta, fixed: true).pointSize == 12 && HiFont.ui(.meta, size: .accessibility3, fixed: true).pointSize == 12)
    }

    /// Printed reports (HiCore `MarkdownHTML`) carry the same scale: sizes and both line boxes per role.
    @Test func printScaleEqualsTheTypeScale() {
        #expect(MarkdownHTML.scale.map(\.role) == HiType.allCases.map(\.rawValue))
        for (row, role) in zip(MarkdownHTML.scale, HiType.allCases) {
            #expect(CGFloat(row.size) == role.size, "\(role)")
            #expect(CGFloat(row.en) == role.lineBox(cjk: false) && CGFloat(row.zh) == role.lineBox(cjk: true), "\(role)")
        }
    }

    /// Doc 36 round 7 open item: in Han text, curly quotes, the ellipsis and the em dash are PingFang's (as the system sets Chinese),
    /// not Geist's narrow Latin forms; Latin text keeps Geist's; the CJK variant keeps Geist as its face (metrics, Latin letters).
    @Test func hanPunctuationComesFromPingFangInChineseText() {
        func faces(_ font: UIFont, _ s: String) -> [String: String] {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font]))
            var out: [String: String] = [:]
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let f = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
                let r = CTRunGetStringRange(run)
                for ch in (s as NSString).substring(with: NSRange(location: r.location, length: r.length)) {
                    out[String(ch)] = CTFontCopyPostScriptName(f) as String
                }
            }
            return out
        }
        let text = "他说\u{201C}好的\u{201D}\u{2026}\u{2014}\u{2018}OK\u{2019}"
        for strong in [false, true] {
            let zh = HiFont.ui(.body, strong: strong, script: .cjk)
            let en = HiFont.ui(.body, strong: strong)
            let han = HiType.cjkFace(strong: strong), geist = strong ? "Geist-Medium" : "Geist-Regular"
            #expect(zh.fontName == geist && zh.lineHeight == en.lineHeight)
            let zf = faces(zh, text), ef = faces(en, text)
            for p in ["\u{201C}", "\u{201D}", "\u{2026}", "\u{2014}", "\u{2018}", "\u{2019}"] {
                #expect(zf[p] == han, "zh \(p) set by \(zf[p] ?? "-")")
                #expect(ef[p] == geist, "en \(p) set by \(ef[p] ?? "-")")
            }
            #expect(zf["O"] == geist && zf["他"] == han && ef["他"] == han)
        }
        // Code stays Geist Mono whatever the script.
        #expect(HiFont.ui(.body, mono: true, script: .cjk).fontName == "GeistMono-Regular")
        #expect(HiFont.ui(.meta, script: .cjk).fontName == "GeistMono-Regular")
    }

    /// Line spacing comes from the measured face metrics (Geist 1.30 em, PingFang 1.40 em), never `size * 1.2`.
    @Test func lineSpacingUsesMeasuredFaceMetrics() {
        let geist = HiFont.ui(.body).lineHeight / 17
        #expect(abs(geist - 1.30) < 0.02, "Geist line height \(geist) em")
        let han = HiFont.naturalLineHeight(.body, script: .cjk) / 17
        #expect(abs(han - 1.40) < 0.03, "PingFang line height \(han) em")
        let en = HiFont.lineSpacing(.body, script: .latin)
        let zh = HiFont.lineSpacing(.body, script: .cjk)
        #expect(abs(en - (26 - HiFont.ui(.body).lineHeight)) < 0.01)
        #expect(abs(zh - (28 - HiFont.naturalLineHeight(.body, script: .cjk))) < 0.01)
        #expect(abs(en - (26 - 17 * 1.2)) > 1)                 // not the old formula
    }

    @Test func dynamicTypeScalesEachRoleOnItsCurve() {
        // Apple's table (doc 35 section 2.5), AX1 column.
        let ax1: [HiType: CGFloat] = [.display: 38, .title: 34, .body: 28, .callout: 25, .caption: 23, .meta: 22]
        for (r, s) in ax1 {
            let ours = HiFont.pointSize(r, at: .accessibility1)
            let system = UIFont.preferredFont(forTextStyle: r.uiTextStyle, compatibleWith: UITraitCollection(preferredContentSizeCategory: .accessibilityMedium)).pointSize
            #expect(abs(ours - system) < 1, "\(r) at AX1: ours \(ours), system \(system), table \(s)")
        }
        #expect(HiFont.lineBox(.body, script: .latin, size: .accessibility1) > 26)
        #expect(HiType.display.cap == .accessibility1 && HiType.meta.cap == .accessibility3 && HiType.body.cap == .accessibility5)
    }

    @Test func stageRolesMapOntoTheScale() {
        #expect(StageRole.allCases.map { HiType($0) } == [.display, .title, .body])
    }
}

@Test func stackGapsOverCaptions() {
    #expect([HiType.display, .title, .body, .callout, .caption].map { $0.gap(above: .caption) } == [12, 8, 8, 2, 4])
}

/// Stack gaps at a Dynamic Type size (`HiFont.gap`, used by `HiTextStack`): the table at the default size, the upper role's curve above
/// it, held at that role's cap.
@Test func stackGapsScaleOnTheUpperRolesCurve() {
    for upper in HiType.allCases {
        for lower in HiType.allCases { #expect(HiFont.gap(upper, above: lower) == upper.gap(above: lower)) }
    }
    #expect(HiFont.gap(.callout, above: .caption) == 2 && HiFont.gap(.caption, above: .caption) == 4)
    #expect(HiFont.gap(.caption, above: .callout) == 6 && HiFont.gap(.body, above: .callout) == 12)
    let ax3 = HiFont.gap(.caption, above: .caption, size: .accessibility3)
    #expect(abs(ax3 - 4 * HiFont.pointSize(.caption, at: .accessibility3) / 13) < 0.001 && ax3 > 4)
    #expect(HiFont.gap(.display, above: .caption, size: .accessibility5) == HiFont.gap(.display, above: .caption, size: .accessibility1))
    #expect(HiFont.gap(.display, above: .caption, size: .accessibility1) > 12)
}

/// The composer's two variants (`ShTextView.font`): the same face, size and metrics, so switching never moves the line; only the CJK
/// one sets the Han punctuation from PingFang. At AX3 too (the composer's cap, 40 pt).
@MainActor @Test func composerVariantsShareTheLineAndDifferInHanPunctuation() {
    func face(_ font: UIFont, _ s: String, _ ch: Character) -> String? {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font]))
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let r = CTRunGetStringRange(run)
            if (s as NSString).substring(with: NSRange(location: r.location, length: r.length)).contains(ch) {
                return CTFontCopyPostScriptName((CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont) as String
            }
        }
        return nil
    }
    let en = ShTextView.font(.latin), zh = ShTextView.font(.cjk)
    #expect(en.fontName == zh.fontName && en.pointSize == zh.pointSize)
    #expect(en.lineHeight == zh.lineHeight && en.ascender == zh.ascender && en.descender == zh.descender)
    let a = ShTextView.attributes(.latin), b = ShTextView.attributes(.cjk)
    #expect((a[.baselineOffset] as? CGFloat) == (b[.baselineOffset] as? CGFloat))
    #expect((a[.paragraphStyle] as? NSParagraphStyle)?.minimumLineHeight == (b[.paragraphStyle] as? NSParagraphStyle)?.minimumLineHeight)
    let text = "他说\u{201C}好的\u{201D}\u{2026}"
    for p: Character in ["\u{201C}", "\u{201D}", "\u{2026}"] {
        #expect(face(zh, text, p) == "PingFangSC-Regular", "cjk \(p)")
        #expect(face(en, text, p) == "Geist-Regular", "latin \(p)")
    }
    // The scaled size path keeps the coverage too.
    let big = UIFont(descriptor: HiFont.ui(.body, script: .cjk).fontDescriptor, size: 40)
    #expect(face(big, text, "\u{201C}") == "PingFangSC-Regular")
}
