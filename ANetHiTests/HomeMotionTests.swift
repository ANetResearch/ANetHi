import CoreGraphics
import Foundation
import Testing
@testable import ANetHi

/// Round 5 motion stream (docs/design/ux-v4/32-round5.md): Home's keyboard rule, the smiley on the
/// Stage, and the source-level guards that keep the composer's focus move on the keyboard's own animation.
@Suite struct HomeMotionTests {
    @Test func keyboardUpFromTheReaderOverlap() {
        #expect(!HomeMetrics.keyboardUp(overlap: 0))
        #expect(!HomeMetrics.keyboardUp(overlap: 34), "home indicator only")
        #expect(!HomeMetrics.keyboardUp(overlap: 55), "a hardware keyboard's shortcut bar is not a software keyboard")
        #expect(HomeMetrics.keyboardUp(overlap: 216), "the smallest iPhone keyboard")
        #expect(HomeMetrics.keyboardUp(overlap: 338))
        #expect(HomeMetrics.composerKeyboardGap == 8 && HomeMetrics.chromeInset == 16)
        #expect(HomeMetrics.keyboardSettle >= 0.25 && HomeMetrics.keyboardSettle <= 0.4)
    }

    @Test func stageMarkIsTheFullLightOrDarkFace() {
        #expect(HiStageMark.size > AnetSmiley.smallThreshold, "the Stage mark must be the full mark, never the small dark-only one")
        #expect(AnetSmiley.assetName(size: HiStageMark.size, face: .auto, colorScheme: .light) == "AnetSmileyLight")
        #expect(AnetSmiley.assetName(size: HiStageMark.size, face: .auto, colorScheme: .dark) == "AnetSmiley")
        #expect(HiStageMark.gap >= HiStageMark.size * AnetSmiley.clearSpaceRatio, "clear space to the text below")
        #expect(HomeMetrics.contentInset >= HiStageMark.size * AnetSmiley.clearSpaceRatio, "clear space to the screen edge")
    }

    private var root: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent() }
    private func source(_ path: String) throws -> String { try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }

    /// The composer never changes shape or gap on the focus flag (that is one transaction before the keyboard moves).
    @Test func composerLayoutDoesNotReadFocus() throws {
        let s = try source("App/Sources/Home/HomeComposer.swift")
        #expect(!s.contains("padding(.bottom, focused"), "the keyboard gap must come from keyboardUp")
        let expands = try #require(s.range(of: "static func expands("))
        let tail = s[expands.lowerBound...].prefix(400)
        #expect(!tail.contains("focus"), "the expansion rule must not read focus")
        let group = try source("Packages/HiDesign/Sources/HiDesign/Components/ShInputGroup.swift")
        #expect(!group.contains("value: addon == .blockEnd"), "ShInputGroup must not animate the expansion on its own clock")
        #expect(!group.contains("value: focused)"), "no SwiftUI animation on focus: the keyboard's animation must carry the whole group")
        let home = try source("App/Sources/Home/HomeStage.swift")
        #expect(!home.contains("ignoresSafeArea(.keyboard)"), "Home rides SwiftUI's own keyboard avoidance")
    }

    /// Focus = move, first character = grow (doc 32 motion a). With something to send but no text (an attachment), the composer is
    /// already two rows, so the mode word says what Send will do (round 5 review). The shape never changes while the keyboard moves:
    /// a recording started with the keyboard up grows only once it has landed; a send that dismissed it holds the shape until then.
    @Test func composerExpansionRule() {
        func e(_ draft: String = "", composing: Bool = false, attachment: Bool = false, recording: Bool = false, keyboard: Bool = false,
               hold: Bool = false) -> Bool {
            HomeComposer.expands(draft: draft, composing: composing, hasAttachments: attachment, recording: recording,
                                 keyboardVisible: keyboard, holdsShape: hold)
        }
        #expect(!e(keyboard: true), "focused, empty: the pill only moves with the keyboard")
        #expect(e("W", keyboard: true), "first committed character grows")
        #expect(e(composing: true, keyboard: true), "first marked (pinyin) character grows: the full line width for composing")
        #expect(e(attachment: true, keyboard: true), "focus with an attachment and no draft: Send is available, so the mode word shows")
        #expect(e(attachment: true), "an attachment without focus")
        #expect(!e(recording: true, keyboard: true), "recording started from the keyboard: wait for it to land")
        #expect(e(recording: true), "recording with the keyboard down")
        #expect(e(keyboard: true, hold: true), "a send that dismissed the keyboard holds the shape while it moves")
        #expect(!e(), "rest")
    }

    /// The smiley on the Stage is never part of the occupant swap (blur + offset) and has no transition of its own.
    @Test func stageMarkIsOutsideTheOccupantTransition() throws {
        let s = try source("App/Sources/Home/StageViews.swift")
        let mark = try #require(s.range(of: "HiStageMark(shown: markShown)"))
        let id = try #require(s.range(of: ".id(identity)"))
        #expect(mark.lowerBound < id.lowerBound)
        let m = try source("App/Sources/Home/HiStageMark.swift")
        #expect(!m.contains(".transition("))
        #expect(!m.contains("scaleEffect") && !m.contains("rotationEffect") && !m.contains(".blur(") && !m.contains(".shadow("))
    }
}
