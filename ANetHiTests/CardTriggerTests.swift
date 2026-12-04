import Foundation
import Testing
import HiAgent
import HiCore
import HiIntent
@testable import ANetHi

/// Doc 31 2.1 and 6.1: pending moments, settle, scene phase, chat end rules, run duplicates. A fake clock; `pump()` stands in for the scheduled wakes.
@MainActor @Suite(.serialized) struct CardTriggerTests {
    final class World {
        let clock = CardClock(Date(timeIntervalSince1970: 1_796_356_800))
        var items: [String: String] = [:]
        var turns: [CardTrigger.Turn] = []
        var runs: [String: CardTrigger.RunInfo] = [:]
        var runsWithCards: Set<String> = []
        var considered: [CardMoment] = []
        var sent = 0
        var saved: [String: CardVault.Pending] = [:]
    }

    /// One `beginBackgroundTask` stand-in: the test fires the expiration.
    final class FakeBackground: CardBackgroundTime {
        var expiration: (@MainActor () -> Void)?
        func begin(expiration: @escaping @MainActor () -> Void) -> Int? { self.expiration = expiration; return 1 }
        func end(_ token: Int) {}
    }

    func trigger(_ w: World, active: Bool = true) -> CardTrigger {
        var env = CardTrigger.Environment()
        env.now = { w.clock.now }
        env.item = { id in w.items[id].map { CardTrigger.Item(text: $0, notOwnerWords: false) } }
        env.chatTurns = { w.turns }
        env.run = { w.runs[$0] }
        env.runHasCard = { w.runsWithCards.contains($0) }
        env.gate = { CardTrigger.GateState(availability: .ready, attempts: 0, painting: 0, lastEnqueued: nil) }
        env.consider = { m in
            w.considered.append(m)
            return CardConsider.Result(outcome: .skip, sentRequest: true, calls: 0, turns: 1)
        }
        env.countSent = { w.sent += 1 }
        env.random = { 0 }
        env.savePending = { w.saved[$0.itemID] = $0 }
        env.removePending = { w.saved[$0] = nil }
        env.loadPending = { Array(w.saved.values) }
        return CardTrigger(env: env, active: active)
    }

    func settle(_ t: CardTrigger) async {
        for _ in 0..<50 where t.inFlight != nil { try? await Task.sleep(for: .milliseconds(10)) }
        try? await Task.sleep(for: .milliseconds(20))
    }

    func note(_ t: CardTrigger, _ w: World, _ id: String, _ text: String) {
        w.items[id] = text
        t.sent(SendReceipt(id: id, mode: .note, text: text, at: w.clock.now))
    }

    let reflection = "I keep thinking about how quiet the mornings feel lately, and I like it."

    @Test func noteIsConsideredOnceAfterTheSettle() async {
        let w = World(); let t = trigger(w)
        note(t, w, "mem_1", reflection)
        #expect(w.saved["mem_1"] != nil, "pending moments persist ids only")
        w.clock.advance(7); t.pump(); await settle(t)
        #expect(w.considered.isEmpty)
        w.clock.advance(1.5); t.pump(); await settle(t)
        #expect(w.considered.count == 1)
        #expect(w.considered.first?.itemID == "mem_1" && w.considered.first?.offered == [.idea, .note])
        #expect(w.sent == 1)
        #expect(w.saved.isEmpty)
        t.pump(); await settle(t)
        #expect(w.considered.count == 1)
    }

    @Test func changeToAskWithinTheWindowMeansNone() async {
        let w = World(); let t = trigger(w)
        note(t, w, "mem_c", reflection)
        w.clock.advance(3)
        w.items["mem_c"] = nil                 // Change undid the note (deleted)
        w.clock.advance(6); t.pump(); await settle(t)
        #expect(w.considered.isEmpty)
    }

    @Test func threeNotesInOneWindowMakeOneConsider() async {
        let w = World(); let t = trigger(w)
        note(t, w, "mem_a", "A short note that is long enough to count as words.")
        w.clock.advance(2)
        note(t, w, "mem_b", reflection + " " + reflection)
        w.clock.advance(2)
        note(t, w, "mem_c", "Another short one that has enough words in it.")
        w.clock.advance(9); t.pump(); await settle(t)
        #expect(w.considered.count == 1)
        #expect(w.considered.first?.itemID == "mem_b", "the longest")
    }

    @Test func backgroundDuringTheSettleConsidersOnTheNextActive() async {
        let w = World(); let t = trigger(w)
        note(t, w, "mem_bg", reflection)
        w.clock.advance(4)
        t.sceneChanged(active: false)
        w.clock.advance(10); t.pump(); await settle(t)
        #expect(w.considered.isEmpty, "never in the background")
        t.sceneChanged(active: true); await settle(t)
        #expect(w.considered.count == 1)
    }

    @Test func pendingOlderThanSixHoursIsDropped() async {
        let w = World(); let t = trigger(w, active: false)
        note(t, w, "mem_old", reflection)
        w.clock.advance(6 * 3600 + 60)
        t.sceneChanged(active: true); await settle(t)
        #expect(w.considered.isEmpty)
        #expect(w.saved.isEmpty)
    }

    @Test func pendingSurvivesARelaunchFromKV() async {
        let w = World(); let t = trigger(w, active: false)
        note(t, w, "mem_kv", reflection)
        let t2 = trigger(w, active: true)          // a new process reads cards.pending.*
        w.clock.advance(9); t2.pump(); await settle(t2)
        #expect(w.considered.map(\.itemID) == ["mem_kv"])
        _ = t
    }

    func chat(_ w: World, _ n: Int) {
        for i in 0..<n {
            w.turns.append(CardTrigger.Turn(id: "chat_\(w.turns.count)", question: "What makes a slow morning feel good to you, really \(i)?",
                                            answer: "Light, quiet and a warm cup, mostly.", done: true, at: w.clock.now))
        }
    }

    @Test func chatEndsWhenASendGoesElsewhere() async {
        let w = World(); let t = trigger(w)
        chat(w, 2)
        t.sent(SendReceipt(id: "chat_1", mode: .chat, text: "q", at: w.clock.now))
        await settle(t)
        #expect(w.considered.isEmpty, "a chat send continues the conversation")
        t.sent(SendReceipt(id: nil, mode: .recall, text: "where are my keys", at: w.clock.now))
        await settle(t)
        #expect(w.considered.count == 1)
        let m = w.considered[0]
        #expect(m.trigger == .chat && m.itemID == "chat_1" && m.turnIDs == ["chat_0", "chat_1"] && m.offered == [.talk])
        #expect(w.saved.isEmpty, "a T3 moment lives in memory only")
    }

    @Test func chatEndsWhenTheAppLeavesAndIsConsideredOnReturn() async {
        let w = World(); let t = trigger(w)
        chat(w, 3)
        t.sceneChanged(active: false); await settle(t)
        #expect(w.considered.isEmpty)
        t.sceneChanged(active: true); await settle(t)
        #expect(w.considered.count == 1)
        #expect(w.considered.first?.turnIDs.count == 3)
    }

    @Test func chatEndsFifteenMinutesAfterTheLastTurn() async {
        let w = World(); let t = trigger(w)
        chat(w, 2)
        t.sent(SendReceipt(id: "chat_1", mode: .chat, text: "q", at: w.clock.now))
        w.clock.advance(14 * 60); t.pump(); await settle(t)
        #expect(w.considered.isEmpty)
        w.clock.advance(2 * 60); t.pump(); await settle(t)
        #expect(w.considered.count == 1)
    }

    @Test func oneTurnIsNotAConversation() async {
        let w = World(); let t = trigger(w)
        chat(w, 1)
        t.sent(SendReceipt(id: nil, mode: .note, text: "x", at: w.clock.now))
        await settle(t)
        #expect(!w.considered.contains { $0.trigger == .chat })
    }

    @Test func runDoneWithOneTurnIsNotConsidered() async {
        let w = World(); let t = trigger(w)
        w.runs["loc_1"] = CardTrigger.RunInfo(done: true, goal: "plan a slow weekend by the sea", result: "Here is a plan for a slow weekend by the sea.", turns: 1, hasContext: false)
        t.runFinished("loc_1")
        w.clock.advance(4); t.pump(); await settle(t)
        #expect(w.considered.isEmpty)
    }

    @Test func runDoneIsConsideredAfterThreeSeconds() async {
        let w = World(); let t = trigger(w)
        w.runs["loc_2"] = CardTrigger.RunInfo(done: true, goal: "plan a slow weekend by the sea", result: "Here is a plan for a slow weekend by the sea with long walks.", turns: 3, hasContext: false)
        t.runFinished("loc_2")
        w.clock.advance(2); t.pump(); await settle(t)
        #expect(w.considered.isEmpty)
        w.clock.advance(2); t.pump(); await settle(t)
        #expect(w.considered.map(\.itemID) == ["loc_2"])
        #expect(w.considered.first?.offered == [.talk, .idea])
    }

    /// T4 + T5: the run already painted through `paint_card` (`source_run`): no second card.
    @Test func runThatAlreadyMadeACardIsSkipped() async {
        let w = World(); let t = trigger(w)
        w.runs["loc_3"] = CardTrigger.RunInfo(done: true, goal: "paint me a card of my watercolor plan", result: "Painted a card for your watercolor plan, and saved the plan.", turns: 3, hasContext: false)
        w.runsWithCards = ["loc_3"]
        t.runFinished("loc_3")
        w.clock.advance(4); t.pump(); await settle(t)
        #expect(w.considered.isEmpty)
    }

    @Test func attachedContentRunIsNotConsidered() async {
        let w = World(); let t = trigger(w)
        w.runs["loc_4"] = CardTrigger.RunInfo(done: true, goal: "summarise this", result: "A long and thoughtful summary of the shared page.", turns: 3, hasContext: true)
        t.runFinished("loc_4")
        w.clock.advance(4); t.pump(); await settle(t)
        #expect(w.considered.isEmpty)
    }

    /// Review fix: a consider run whose background time expires after its request went out is still counted in "Sent today"; the
    /// moment goes back to pending and its second request is counted too.
    @Test func expiredRunStillCountsTheSentRequest() async {
        let w = World(); let t = trigger(w)
        let bg = FakeBackground()
        t.env.background = bg
        t.env.consider = { m in
            w.considered.append(m)
            if w.considered.count == 1 {
                for _ in 0..<300 where !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
            }
            return CardConsider.Result(outcome: .skip, sentRequest: true, calls: 0, turns: 1)
        }
        note(t, w, "mem_x", reflection)
        w.clock.advance(9); t.pump()
        for _ in 0..<50 where w.considered.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(w.considered.count == 1)
        bg.expiration?()
        #expect(t.inFlight == nil && t.pending.count == 1, "back to pending")
        for _ in 0..<50 where w.sent == 0 { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(w.sent == 1, "the expired run's request is counted")
        t.pump(); await settle(t)
        #expect(w.considered.count == 2)
        #expect(w.sent == 2)
    }
}

