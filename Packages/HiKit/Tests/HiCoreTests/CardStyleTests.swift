import Foundation
import Testing
import HiCore

@Suite struct CardStyleTests {
    @Test func lockIsPinned() {
        #expect(CardStyle.lock == "Small square watercolor illustration in one consistent hand: loose wet-on-wet washes, soft blooms and visible brush strokes, cold-press paper grain, slightly uneven pigment edges, light pencil underdrawing showing in places. Warm, gentle, cozy mood; a single quiet subject with generous white paper around it (about 40% blank), no people's faces in detail, no text, no letters, no logos, no frame.")
    }

    @Test func promptIsLockPaletteSubject() {
        #expect(CardStyle.prompt(scene: "a paper boat on a still puddle.", palette: .harbor)
                == CardStyle.lock + " Palette: muted teal, sea glass and a touch of coral, no bright red. Subject: a paper boat on a still puddle.")
        // Trailing period trimmed before composing; never doubled.
        #expect(CardStyle.prompt(scene: "  a kettle on a stove  ", palette: .ink).hasSuffix("Subject: a kettle on a stove."))
    }

    @Test func everyPaletteHasText() {
        for p in CardPalette.allCases { #expect(!CardStyle.paletteText(p).isEmpty) }
        #expect(CardStyle.paletteText(.dawn) == "warm apricot, pale rose and soft morning gold")
        #expect(CardStyle.paletteText(.autumn) == "burnt sienna, rust and mustard")
    }
}
