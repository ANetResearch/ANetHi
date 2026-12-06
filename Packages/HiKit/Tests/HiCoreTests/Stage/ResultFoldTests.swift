import Foundation
import Testing
@testable import HiCore

/// A finished result folds after it has been read (round 6, owner item 4).
@Suite struct ResultFoldTests {
    let t0 = Date(timeIntervalSince1970: 1_000)

    @Test func whatFolds() {
        #expect(ResultFold.folds(text: "", hasDocument: true))                      // a run that saved its report
        #expect(!ResultFold.folds(text: "Done.", hasDocument: false))               // short: nothing to fold
        #expect(!ResultFold.folds(text: "   ", hasDocument: false))
        #expect(ResultFold.folds(text: String(repeating: "word ", count: 60), hasDocument: false))
        #expect(ResultFold.folds(text: "a\nb\nc\nd\ne\nf", hasDocument: false))      // six lines
        #expect(ResultFold.folds(text: String(repeating: "康", count: 170), hasDocument: false))   // CJK weighs 1.6
        #expect(!ResultFold.folds(text: String(repeating: "康", count: 150), hasDocument: false))
    }

    @Test func shownLargeUntilRead() {
        var f = ResultFold(id: "loc_1")
        f.apply(.shown(t0))
        f.apply(.atRest)
        #expect(!f.folded)                     // being on screen is not reading it
    }

    @Test func openingFoldsWhenTheStageIsBack() {
        var f = ResultFold(id: "loc_1")
        f.apply(.shown(t0))
        f.apply(.opened)
        #expect(!f.folded && f.pending)        // not behind the open drawer
        f.apply(.atRest)
        #expect(f.folded && !f.pending)
    }

    @Test func scrollingAwayFoldsAtOnceOnlyWhenNothingMoves() {
        var fits = ResultFold(id: "a")
        fits.apply(.shown(t0))
        fits.apply(.scrolledAway(fits: true))
        #expect(fits.folded)

        var tall = ResultFold(id: "b")
        tall.apply(.shown(t0))
        tall.apply(.scrolledAway(fits: false))
        #expect(!tall.folded && tall.pending)
        tall.apply(.atRest)
        #expect(tall.folded)
    }

    @Test func scrollingBeforeItWasShownDoesNothing() {
        var f = ResultFold(id: "a")
        f.apply(.scrolledAway(fits: true))
        #expect(!f.folded && !f.pending)
    }

    @Test func returningLaterFoldsOnlyWhatWasSeen() {
        var seen = ResultFold(id: "a")
        seen.apply(.shown(t0))
        seen.apply(.backgrounded(t0.addingTimeInterval(ResultFold.seenAfter + 1)))
        seen.apply(.foregrounded)
        #expect(seen.folded)

        var glimpse = ResultFold(id: "b")
        glimpse.apply(.shown(t0))
        glimpse.apply(.backgrounded(t0.addingTimeInterval(0.5)))       // finished as the owner left: not read
        glimpse.apply(.foregrounded)
        #expect(!glimpse.folded)
        glimpse.apply(.shown(t0.addingTimeInterval(100)))
        #expect(glimpse.shownAt == t0.addingTimeInterval(100))           // seen from this showing on
    }

    @Test func theOwnerFoldsAndUnfoldsAtWill() {
        var f = ResultFold(id: "a")
        f.apply(.fold)
        #expect(f.folded)
        f.apply(.unfold)
        #expect(!f.folded && f.shownAt == nil)
        f.apply(.shown(t0))
        f.apply(.scrolledAway(fits: true))
        #expect(f.folded)                      // read again: folds again
    }
}
