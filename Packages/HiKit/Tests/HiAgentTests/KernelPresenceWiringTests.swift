import Foundation
import Testing
import HiAgentCore
import HiCore
@testable import HiAgent

/// What the app wiring needs from the kernel (doc 17 s10): the date and language in the system message, and an offline park that the network coming back can bring forward.
@Suite struct PromptEnvironmentTests {
    // 2026-12-03 06:05 UTC = Thursday 14:05 in Shanghai, Thursday 01:05 in New York; Wednesday 20:05 in Honolulu.
    let instant = Date(timeIntervalSince1970: 1_796_277_900)

    @Test func theSentenceNamesTheWeekdayTheTimeZoneAndTheLanguage() {
        let sh = KernelPrompt.environment(now: instant, PromptEnvironment(timeZone: TimeZone(identifier: "Asia/Shanghai")!, languageTag: "zh-Hans"))
        #expect(sh.contains("Thursday, 3 December 2026, 14:05"), "\(sh)")
        #expect(sh.contains("Asia/Shanghai") && sh.contains("UTC+08:00"))
        #expect(sh.contains("Chinese (Simplified)"))
        let ny = KernelPrompt.environment(now: instant, PromptEnvironment(timeZone: TimeZone(identifier: "America/New_York")!, languageTag: "en"))
        #expect(ny.contains("Thursday, 3 December 2026, 01:05"), "\(ny)")
        let hi = KernelPrompt.environment(now: instant, PromptEnvironment(timeZone: TimeZone(identifier: "Pacific/Honolulu")!, languageTag: "en"))
        #expect(hi.contains("Wednesday, 2 December 2026, 20:05"), "the weekday follows the time zone: \(hi)")
        #expect(ny.contains("UTC-05:00")); #expect(ny.contains("English"))
        let india = KernelPrompt.environment(now: instant, PromptEnvironment(timeZone: TimeZone(identifier: "Asia/Kolkata")!, languageTag: "en"))
        #expect(india.contains("UTC+05:30"))
    }

    @Test func itContainsNoUserDataTheGuardWouldRedact() {
        let t = KernelPrompt.environment(now: instant, PromptEnvironment(timeZone: TimeZone(identifier: "Asia/Shanghai")!, languageTag: "zh-Hans"))
        #expect(RegexDetector().detectSync(t).isEmpty, "a date is not private; the guard must not turn it into a placeholder")
    }

    @Test func aRunStartsWithTheEnvironmentInItsSystemMessageAndTheStaticPromptStaysStatic() async throws {
        let rig = try Rig(tools: [], responder: { _ in .text("hi") })
        rig.promptEnvironment = { PromptEnvironment(timeZone: TimeZone(identifier: "Asia/Shanghai")!, languageTag: "zh-Hans") }
        try rig.build()
        _ = try await rig.submit()
        let sys = rig.messages().compactMap { m -> String? in if case .llm(.system(let s)) = m { s.content } else { nil } }.joined(separator: "\n")
        #expect(sys.contains("Current date and time on the owner's phone:"), "\(sys.prefix(300))")
        #expect(sys.contains(KernelPrompt.system.prefix(60)))
        #expect(!KernelPrompt.system.contains("Current date"), "the static prompt is audited to carry no runtime data")
    }

    @Test func withoutAnEnvironmentTheSystemMessageIsUnchanged() async throws {
        let rig = try Rig(tools: [], responder: { _ in .text("hi") })
        _ = try await rig.submit()
        let sys = rig.messages().compactMap { m -> String? in if case .llm(.system(let s)) = m { s.content } else { nil } }.joined(separator: "\n")
        #expect(!sys.contains("Current date"))
    }
}

@Suite struct ConnectivityTests {
    @Test func theNetworkComingBackBringsAnOfflineParkForwardAndTheNextWakeDrivesIt() async throws {
        let calls = Box(0)
        let rig = try Rig(tools: [], responder: { _ in calls.with { $0 += 1; return $0 } == 1 ? .error("offline") : .text("back online") })
        let id = try await rig.submit()
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        let waiting = try #require(await rig.kernel.status(of: id))
        #expect(waiting.presence == .waiting)
        guard case .sleeping(let until?) = waiting.step else { Issue.record("not a sleep: \(waiting.step)"); return }
        #expect(until > rig.clock.now.addingTimeInterval(30), "the backoff is still ahead")

        let early = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(early.ranTurns == 0, "no new request while the delay runs")

        #expect(await rig.kernel.connectivityRestored() == 1)
        let rep = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(rep.finishedRuns == 1)
        #expect(await rig.kernel.status(of: id)?.presence == .completed)
        #expect(calls.value == 2, "one failed request, one repeated: nothing was done twice")
        #expect(await rig.kernel.connectivityRestored() == 0, "nothing left to bring forward")
    }

    @Test func aPausedRunStaysPausedWhenTheNetworkReturns() async throws {
        let rig = try Rig(tools: [], responder: { _ in .error("offline") })
        let id = try await rig.submit()
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        _ = await rig.kernel.pause(id)
        #expect(await rig.kernel.connectivityRestored() == 0)
        #expect(await rig.kernel.status(of: id)?.presence == .paused)
    }
}
