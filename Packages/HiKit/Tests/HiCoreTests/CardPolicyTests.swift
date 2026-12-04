import Foundation
import Testing
import HiCore

@Suite struct CardPolicyTests {
    let now = Date(timeIntervalSince1970: 1_796_000_000)
    let reflection = "I keep thinking about how quiet the mornings feel lately."

    func gate(_ trigger: CardPolicy.Trigger = .note, availability: CardAvailability = .ready, attempts: Int = 0, last: Date? = nil, painting: Int = 0,
              inFlight: Bool = false, text: String? = nil) -> CardPolicy.Gate {
        CardPolicy.Gate(trigger: trigger, availability: availability, considerInFlight: inFlight, lastEnqueuedAt: last, now: now, paintingCount: painting,
                        attemptsToday: attempts, text: text ?? reflection)
    }

    @Test func capAtSix() {
        #expect(CardPolicy.dailyCap == 6)
        #expect(CardPolicy.shouldConsider(gate(attempts: 6), random: { 0 }) == .skip("cap"))
        #expect(CardPolicy.shouldConsider(gate(availability: .cap), random: { 0 }) == .skip("cap"))
        #expect(CardPolicy.shouldConsider(gate(attempts: 5), random: { 0 }) == .consider)
    }

    @Test func cooldownSinceLastEnqueue() {
        #expect(CardPolicy.shouldConsider(gate(last: now.addingTimeInterval(-19 * 60)), random: { 0 }) == .skip("cooldown"))
        #expect(CardPolicy.shouldConsider(gate(last: now.addingTimeInterval(-20 * 60)), random: { 0 }) == .consider)
        for t in [CardPolicy.Trigger.remind, .chat, .run] {
            #expect(CardPolicy.shouldConsider(gate(t, last: now.addingTimeInterval(-60)), random: { 0 }) == .skip("cooldown"))
        }
    }

    @Test func randomGateTable() {
        #expect(CardPolicy.gate == [0.90, 0.70, 0.55, 0.40, 0.30, 0.20])
        #expect(CardPolicy.passesGate(attempts: 0, random: 0.89))
        #expect(!CardPolicy.passesGate(attempts: 0, random: 0.91))
        #expect(CardPolicy.passesGate(attempts: 5, random: 0.19))
        #expect(!CardPolicy.passesGate(attempts: 5, random: 0.21))
        #expect(!CardPolicy.passesGate(attempts: 6, random: 0))
        // Injected sequence: the first call draws once.
        var seq = [0.91, 0.5].makeIterator()
        #expect(CardPolicy.shouldConsider(gate(), random: { seq.next()! }) == .skip("random"))
        #expect(CardPolicy.shouldConsider(gate(), random: { seq.next()! }) == .consider)
    }

    @Test func everyAvailabilityCase() {
        for a in CardAvailability.allCases where a != .ready {
            #expect(CardPolicy.shouldConsider(gate(availability: a), random: { 0 }) == .skip(a.rawValue))
        }
        #expect(CardPolicy.shouldConsider(gate(availability: .ready), random: { 0 }) == .consider)
    }

    @Test func atMostThreePainting() {
        #expect(CardPolicy.maxPainting == 3)
        #expect(CardPolicy.shouldConsider(gate(painting: 3), random: { 0 }) == .skip("busy"))
        #expect(CardPolicy.shouldConsider(gate(painting: 2), random: { 0 }) == .consider)
        #expect(CardPolicy.shouldConsider(gate(inFlight: true), random: { 0 }) == .skip("busy"))
    }

    @Test func sensitiveSkip() {
        // A valid Chinese ID number and a Luhn-valid bank card: skipped locally, nothing sent.
        // Long enough to pass the eligibility step (digits / letters <= 0.2), so the sensitive step is the one that skips.
        let id = "Remember to renew the travel papers for my identity number 11010519491231002X this week, before the long trip to see the family in the mountains."
        let card = "Moved the savings over to the new card 6222 0212 3456 7894 so everything is ready for the long trip to see the family in the mountains."
        #expect(CardPolicy.isEligible(id, trigger: .note) && CardPolicy.isEligible(card, trigger: .note))
        #expect(CardPolicy.shouldConsider(gate(text: id), random: { 0 }) == .skip("sensitive"))
        #expect(CardPolicy.shouldConsider(gate(text: card), random: { 0 }) == .skip("sensitive"))
        #expect(CardPolicy.isSensitive("password: hunter2abc for the garden shed"))
        #expect(!CardPolicy.isSensitive(reflection))
    }

    @Test func eligibility() {
        #expect(!CardPolicy.isEligible("parked at B2-35", trigger: .note))
        #expect(CardPolicy.isEligible("Slow mornings feel right", trigger: .note))
        #expect(!CardPolicy.isEligible("https://example.com/a/long/path/that/is/long", trigger: .note))
        #expect(!CardPolicy.isEligible("Call 13812345678 at 9 on 12/24 about 2 boxes", trigger: .note))
        #expect(CardPolicy.isEligible("想去海边走走，看看日落和潮水", trigger: .note))
        #expect(!CardPolicy.isEligible("想去海边", trigger: .note))
        #expect(CardPolicy.isEligible("Dentist Fri", trigger: .remind))
        #expect(!CardPolicy.isEligible("Gym", trigger: .remind))
        #expect(CardPolicy.shouldConsider(gate(text: "parked at B2-35"), random: { 0 }) == .skip("ineligible"))
        var g = gate(); g.notOwnerWords = true
        #expect(CardPolicy.shouldConsider(g, random: { 0 }) == .skip("ineligible"))
    }

    @Test func localDayRollover() {
        // 2026-12-04 15:59:59 UTC = 23:59:59 in Shanghai, 07:59:59 in Los Angeles.
        let t = Date(timeIntervalSince1970: 1_796_399_999)
        var sh = Calendar(identifier: .gregorian); sh.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        var la = Calendar(identifier: .gregorian); la.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        #expect(CardPolicy.dayKey(t, calendar: sh) == "2026-12-04")
        #expect(CardPolicy.dayKey(t.addingTimeInterval(1), calendar: sh) == "2026-12-05")
        #expect(CardPolicy.dayKey(t, calendar: la) == "2026-12-04")         // 07:59:59 in Los Angeles
        // 2026-12-05 07:59:59 UTC = 23:59:59 on Dec 4 in Los Angeles.
        let tla = t.addingTimeInterval(16 * 3600)
        #expect(CardPolicy.dayKey(tla, calendar: la) == "2026-12-04")
        #expect(CardPolicy.dayKey(tla.addingTimeInterval(1), calendar: la) == "2026-12-05")
        #expect(CardPolicy.dayKey(tla, calendar: sh) == "2026-12-05")
    }

    @Test func seasonAndPartOfDay() {
        #expect(CardPolicy.season(month: 12, region: "CN") == "winter")
        #expect(CardPolicy.season(month: 12, region: "AU") == "summer")
        #expect(CardPolicy.season(month: 4, region: "NZ") == "autumn")
        #expect(CardPolicy.season(month: 7, region: nil) == "summer")
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        func at(_ h: Int) -> Date { c.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: h))! }
        #expect(CardPolicy.partOfDay(at(5), calendar: c) == "morning")
        #expect(CardPolicy.partOfDay(at(12), calendar: c) == "afternoon")
        #expect(CardPolicy.partOfDay(at(19), calendar: c) == "evening")
        #expect(CardPolicy.partOfDay(at(2), calendar: c) == "night")
    }

    @Test func offeredKinds() {
        #expect(CardPolicy.offered(for: .note, text: reflection) == [.idea, .note])
        #expect(CardPolicy.offered(for: .note, text: String(repeating: "long thought ", count: 20)) == [.note, .idea])
        #expect(CardPolicy.offered(for: .remind, text: "") == [.remind])
        #expect(CardPolicy.offered(for: .chat, text: "") == [.talk])
        #expect(CardPolicy.offered(for: .run, text: "") == [.talk, .idea])
        #expect(CardPolicy.replacingURLs("see https://x.example/a b") == "see link b")
    }
}
