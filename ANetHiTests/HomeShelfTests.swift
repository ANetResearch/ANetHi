import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import ANetHi

/// Home's card shelf and the Moments grid (doc 31, 1.1, 1.2, 1.7): the fit rule with hysteresis and the grid numbers.
@Suite struct HomeShelfTests {
    private func input(_ occupant: String, measured: String? = nil, content: CGFloat, zone: CGFloat = 600, reserve: CGFloat = 166,
                       streaming: Bool = false) -> CardFit.Input {
        CardFit.Input(occupant: occupant, measured: measured ?? occupant, content: content, zone: zone, reserve: reserve, streaming: streaming)
    }

    @Test func hidesWhenContentAndReserveDoNotFit() {
        #expect(CardFit.hiddenFor(after: nil, input("answer:a", content: 400)) == nil)
        #expect(CardFit.hiddenFor(after: nil, input("answer:a", content: 434)) == nil, "exactly fits")
        #expect(CardFit.hiddenFor(after: nil, input("answer:a", content: 435)) == "answer:a")
    }

    @Test func staysHiddenWhileStreamingAndWithoutSlack() {
        // Streaming: never back for the same occupant, even with plenty of room.
        #expect(CardFit.hiddenFor(after: "answer:a", input("answer:a", content: 100, streaming: true)) == "answer:a")
        // Done but less than 24 pt of slack.
        #expect(CardFit.hiddenFor(after: "answer:a", input("answer:a", content: 420)) == "answer:a")
        // Done with 24 pt of slack.
        #expect(CardFit.hiddenFor(after: "answer:a", input("answer:a", content: 410)) == nil)
    }

    @Test func newOccupantDoesNotInheritTheStaleHeight() {
        // A tall answer hid the shelf; a short one replaces it. Its first input still carries the tall height (measured = old id).
        let stale = input("answer:b", measured: "answer:a", content: 900, streaming: true)
        #expect(CardFit.hiddenFor(after: "answer:a", stale) == nil, "no decision on the old occupant's height")
        // Once measured, the short streaming answer keeps the shelf.
        #expect(CardFit.hiddenFor(after: nil, input("answer:b", content: 80, streaming: true)) == nil)
        // A new tall occupant, once measured, hides it again.
        #expect(CardFit.hiddenFor(after: nil, input("answer:c", content: 900)) == "answer:c")
    }

    @Test func noZoneNoChange() {
        #expect(CardFit.hiddenFor(after: "x", input("y", content: 0, zone: 0)) == "x")
        #expect(CardFit.hiddenFor(after: nil, input("y", content: 999, zone: 0)) == nil)
    }

    @Test func shelfCardSide() {
        #expect(HomeMetrics.cardSide(width: 428) == CGFloat(112))
        #expect(HomeMetrics.cardSide(width: 375) == CGFloat(101))
    }

    @Test func momentsGrid() {
        let w428 = MomentsMetrics(width: 428, titleLine: 18, lines: 1)
        #expect(w428.s == CGFloat(118) && w428.large == CGFloat(248))
        // Block A = max(L + 6 + t, 2 (s + 6 + t) + 12) = max(272, 296).
        #expect(w428.blockA == CGFloat(296))
        let w375 = MomentsMetrics(width: 375, titleLine: 18, lines: 1)
        #expect(w375.s == CGFloat(101) && w375.large == CGFloat(214))
        let two = MomentsMetrics(width: 375, titleLine: 24, lines: 2)
        // max(214 + 6 + 48, 2 (101 + 6 + 48) + 12) = max(268, 322).
        #expect(two.t == CGFloat(48) && two.blockA == CGFloat(322))
        #expect(MomentsMetrics.lines(for: .xxLarge) == 1 && MomentsMetrics.lines(for: .xxxLarge) == 2 && MomentsMetrics.lines(for: .accessibility1) == 2)
    }
}
