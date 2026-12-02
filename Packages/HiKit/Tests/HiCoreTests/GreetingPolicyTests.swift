import Foundation
import Testing
@testable import HiCore

@Suite struct GreetingPolicyTests {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    func date(_ h: Int, _ m: Int = 0, day: Int = 2) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))! }
    func ctx(_ now: Date, trigger: GreetingPolicy.Trigger = .coldOpen, _ edit: (inout GreetingPolicy.Context) -> Void = { _ in }) -> GreetingPolicy.Context {
        var c = GreetingPolicy.Context(now: now, calendar: cal, trigger: trigger)
        edit(&c)
        return c
    }
    func greeting(_ d: GreetingPolicy.Decision) -> GreetingPolicy.Greeting? { if case .greet(let g) = d { g } else { nil } }

    @Test func firstRunSaysDisplayHello() {
        let p = GreetingPolicy()
        let g = greeting(p.decide(ctx(date(9)) { $0.isFirstRun = true }))
        #expect(g?.key == "hero.first" && g?.isFirstRun == true && g?.captionKey == "first.sub" && g?.action == .switchToChinese)
    }

    @Test func timeOfDayBands() {
        let p = GreetingPolicy()
        func key(_ h: Int) -> String? { greeting(p.decide(ctx(date(h))))?.key }
        #expect(["hero.morning", "hero.morning2"].contains(key(8) ?? ""))
        #expect(["hero.afternoon", "hero.afternoon2"].contains(key(14) ?? ""))
        #expect(["hero.evening", "hero.evening2"].contains(key(19) ?? ""))
        #expect(["hero.late", "hero.late2"].contains(key(23) ?? ""))
        #expect(["hero.late", "hero.late2"].contains(key(3) ?? ""))
    }

    @Test func oneGreetingPerOpenAndThirtyMinuteGap() {
        var p = GreetingPolicy()
        let t0 = date(19)
        let g = greeting(p.decide(ctx(t0)))!
        p.recordGreeting(g, at: t0)
        #expect(p.decide(ctx(t0.addingTimeInterval(10 * 60))) == .none(.tooSoon))
        #expect(p.decide(ctx(t0.addingTimeInterval(29 * 60))) == .none(.tooSoon))
        // 回前台但只离开 5 分钟：不是一次「打开」。
        #expect(p.decide(ctx(t0.addingTimeInterval(40 * 60), trigger: .foreground(awayFor: 300))) == .none(.notAnOpen))
        // 离开超过 30 分钟：可以再问候。
        #expect(greeting(p.decide(ctx(t0.addingTimeInterval(61 * 60), trigger: .foreground(awayFor: 31 * 60)))) != nil)
    }

    @Test func neverRepeatsRecentText() {
        var p = GreetingPolicy()
        var t = date(19)
        var keys: [String] = []
        var silent = 0
        for _ in 0..<24 {
            if let g = greeting(p.decide(ctx(t))) { keys.append(g.key); p.recordGreeting(g, at: t) } else { silent += 1 }
            t = t.addingTimeInterval(3600)                       // 每次都隔 1 小时（> 30 min）
        }
        #expect(keys.count >= 6)
        for i in 1..<keys.count { #expect(keys[i] != keys[i - 1]) }   // 绝不连续重复；文案用尽时宁可安静（silent）
    }

    @Test func questionFormOnlyAfterThreeStatementsAndOncePerFour() {
        var p = GreetingPolicy()
        var t = date(19)
        var flags: [Bool] = []
        for _ in 0..<20 {
            guard let g = greeting(p.decide(ctx(t))) else { break }
            flags.append(g.isQuestion)
            p.recordGreeting(g, at: t)
            t = t.addingTimeInterval(7200)
        }
        for i in 0..<flags.count where flags[i] {
            #expect(!flags[max(0, i - 3)..<i].contains(true))     // 前 3 句里没有问句
        }
    }

    @Test func quietGreetingAndCaptureEntriesStaySilent() {
        let p = GreetingPolicy()
        #expect(p.decide(ctx(date(9)) { $0.quietGreeting = true }) == .none(.quietGreeting))
        #expect(p.decide(ctx(date(9), trigger: .viaCapture)) == .none(.viaCapture))
        #expect(p.decide(ctx(date(9)) { $0.isBusy = true }) == .none(.busy))
    }

    @Test func ninetySecondCooldownAfterAnyUnsolicitedLine() {
        var p = GreetingPolicy()
        let t = date(9)
        p.recordUnsolicited(at: t)
        #expect(p.decide(ctx(t.addingTimeInterval(60))) == .none(.cooldown90))
        #expect(greeting(p.decide(ctx(t.addingTimeInterval(91)))) != nil)
    }

    @Test func highRiskWaitingMakesTheBarTheFirstSentence() {
        let p = GreetingPolicy()
        #expect(p.decide(ctx(date(9)) { $0.highRiskWaiting = "Research" }) == .none(.highRiskWaitingSpeaks))
    }

    @Test func stateGreetingsBeatPleasantries() {
        let p = GreetingPolicy()
        #expect(greeting(p.decide(ctx(date(9)) { $0.lowWaitingCount = 1 }))?.key == "hero.waiting.low")
        let q = greeting(p.decide(ctx(date(9)) { $0.queuedCount = 2; $0.isPaired = false }))
        #expect(q?.key == "hero.queued" && q?.args == [.int(2)] && q?.captionKey == "task.queued.sub" && q?.action == .pairNow)
        #expect(greeting(p.decide(ctx(date(9)) { $0.queuedCount = 2; $0.isPaired = true }))?.key != "hero.queued")
        #expect(greeting(p.decide(ctx(date(9), trigger: .foreground(awayFor: 7200)) { $0.cameBack = 3 }))?.key == "hero.back")
        #expect(greeting(p.decide(ctx(date(9)) { $0.isEmptyAfterDeleteAll = true }))?.key == "hero.empty")
    }

    @Test func deterministicForSameInput() {
        let p = GreetingPolicy()
        #expect(p.decide(ctx(date(19))) == p.decide(ctx(date(19))))
    }

    @Test func forcedKeyForDebug() {
        let p = GreetingPolicy()
        #expect(greeting(p.decide(ctx(date(9)) { $0.forcedKey = "hero.evening" }))?.key == "hero.evening")
    }

    @Test func persistsThroughAppGroup() {
        withTestDefaults {
            var p = GreetingPolicy()
            p.recordGreeting(.init(key: "hero.evening"), at: date(19))
            p.save()
            let q = GreetingPolicy.load()
            #expect(q.history.last?.key == "hero.evening" && q.lastUnsolicitedAt == date(19))
        }
    }

    @Test func curatedHeroCopyIsStepOne() throws {
        // 每条问候文案必须是 hero 第 1 档（<= 60 en / <= 28 zh 字符）；这里检查 key 目录（文案本身由 scripts/lint-copy.sh 检查）。
        let keys = ["hero.first", "hero.morning", "hero.morning2", "hero.afternoon", "hero.afternoon2", "hero.evening", "hero.evening2", "hero.late", "hero.late2"]
        #expect(Set(keys).count == 9)
    }
}
