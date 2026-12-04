import Foundation
import Testing
import HiCore

@Suite struct CardLexiconTests {
    @Test func sizeAndContents() {
        #expect((10_000...20_000).contains(CardLexicon.words.count))
        for w in ["umbrella", "window", "kettle"] { #expect(CardLexicon.words.contains(w), "\(w)") }
        for w in ["xiaoming", "peking", "eiffel", "tokyo", "december", "thirty", "hospital"] { #expect(!CardLexicon.contains(w), "\(w)") }
        // Lowercase-only entries.
        #expect(CardLexicon.words.allSatisfy { $0 == $0.lowercased() && $0.allSatisfy { $0 >= "a" && $0 <= "z" } })
    }

    @Test func inflectionsMatchTheirBase() {
        for w in ["umbrellas", "windows", "brushes", "candles", "berries", "sleeping", "painted", "warmer", "quietest"] { #expect(CardLexicon.contains(w), "\(w)") }
        // British spellings and everyday compounds the live model writes (a live consider run was rejected on "blue-grey colour").
        for w in ["colour", "grey", "harbour", "paintbrushes", "sketchbook", "houseplants", "candlelight"] { #expect(CardLexicon.contains(w), "\(w)") }
        // A deny word stays out in its inflected forms too.
        #expect(!CardLexicon.contains("hospitals"))
    }

    @Test func denyListsAreNotInTheLexicon() {
        for w in CardGuard.denyText.union(CardGuard.denyNumbers).union(CardGuard.denyMonths).union(CardGuard.denyWeekdays).union(CardGuard.denySensitive) {
            #expect(!CardLexicon.words.contains(w), "\(w)")
        }
    }
}
