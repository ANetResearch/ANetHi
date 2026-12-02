import Foundation
import Testing
@testable import HiCore

@Suite("ThreadTiers (spec 2.4)")
struct ThreadTiersTests {
    func hi(_ id: String, sub: Bool = true, pending: Bool = false, hero: Bool = true) -> TierInput {
        TierInput(id: id, speaker: .hi, substantive: sub, pending: pending, heroEligible: hero)
    }
    func you(_ id: String) -> TierInput { TierInput(id: id, speaker: .you) }

    @Test func hiAgeSteps() {
        let t = ThreadTiers.assign([hi("a"), hi("b"), hi("c"), hi("d"), hi("e")])
        #expect(t["e"]?.tier == .hero)
        #expect(t["d"]?.tier == .hi)
        #expect(t["c"]?.tier == .hi)
        #expect(t["b"]?.tier == .hiOld)
        #expect(t["a"]?.tier == .hiOld)
    }

    @Test func youAgeSteps() {
        let t = ThreadTiers.assign([you("a"), you("b"), you("c")])
        #expect(t["c"]?.tier == .you)
        #expect(t["b"]?.tier == .you)
        #expect(t["a"]?.tier == .youOld)
    }

    @Test func acknowledgementsNeverTakeHeroAndDoNotAge() {
        let t = ThreadTiers.assign([hi("greet"), you("y"), hi("ack", sub: false)])
        #expect(t["greet"]?.tier == .hero)
        #expect(t["ack"]?.tier == .hi)
        #expect(t["greet"]?.age == 0)
    }

    @Test func acknowledgementDropsToOldAtAgeThree() {
        let t = ThreadTiers.assign([hi("ack", sub: false), hi("s1"), hi("s2"), hi("s3")])
        #expect(t["ack"]?.tier == .hiOld)
        let t2 = ThreadTiers.assign([hi("ack", sub: false), hi("s1"), hi("s2")])
        #expect(t2["ack"]?.tier == .hi)
    }

    @Test func pendingNeverAges() {
        var inputs = [hi("approval", pending: true)]
        for i in 0..<6 { inputs.append(hi("s\(i)")) }
        let t = ThreadTiers.assign(inputs)
        #expect(t["approval"]?.tier == .hi)
        #expect(t["approval"]?.fullInk == true)
        #expect(t["s0"]?.tier == .hiOld)
    }

    @Test func heroOnlyWhenEligible() {
        let t = ThreadTiers.assign([hi("old", hero: false)])
        #expect(t["old"]?.tier == .hi)
    }

    @Test func onlyOneHero() {
        let t = ThreadTiers.assign([hi("a"), hi("b"), hi("c")])
        #expect(t.values.filter { $0.tier == .hero }.count == 1)
    }

    @Test func flattenKeepsInkTierButNotSize() {
        let t = ThreadTiers.assign([hi("a"), hi("b"), hi("c"), hi("d"), hi("e"), you("y1"), you("y2"), you("y3")], flatten: true)
        #expect(t["a"]?.tier == .hiOld)
        #expect(t["a"]?.sizeTier == .hi)
        #expect(t["e"]?.sizeTier == .hero)
        #expect(t["y1"]?.sizeTier == .you)
    }

    @Test func tiersChangeOnlyWhenListChanges() {
        let a = ThreadTiers.assign([hi("a"), you("y")])
        let b = ThreadTiers.assign([hi("a"), you("y")])
        #expect(a == b)
        let c = ThreadTiers.assign([hi("a"), you("y"), hi("b")])
        #expect(c["a"]?.tier == .hi)
    }
}
