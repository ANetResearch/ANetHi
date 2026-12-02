import Foundation
import Testing
import HiAgentCore
import HiCore
@testable import HiAgent

/// Records what a guarded request carries when it leaves, and answers with a fixed text.
final class WireSpy: @unchecked Sendable {
    private let lock = NSLock(); private var _seen: [[Message]] = []
    var seen: [[Message]] { lock.withLock { _seen } }
    let reply: String
    init(reply: String = "SUMMARY") { self.reply = reply }
    func guarded(_ g: RedactingRequestGuard) -> StreamFn {
        g.streamFn { [self] model, t, _ in
            lock.withLock { _seen.append(t.messages) }
            let m = AssistantMessage(content: [.text(TextContent(reply))], provider: model.provider, model: model.id, stopReason: .stop)
            return AsyncStream { c in c.yield(.done(.stop, m)); c.finish() }
        }
    }
    var wireText: String { seen.flatMap { $0 }.map { m -> String in
        switch m { case .system(let s): s.content; case .user(let u): u.content.joinedText; case .toolResult(let t): t.content.joinedText; case .assistant(let a): a.text }
    }.joined(separator: "\n") }
}

@Suite struct HiKernelFactoryTests {
    @Test func theGuardFollowsTheOwnersSensitiveToggleAndDetectors() async throws {
        let db = try HarnessDatabase(url: nil)
        let off = HiKernelFactory.GuardBox(database: db, sessionID: "s1", privacy: .init(policy: SensitivePolicy(sendRedactedSensitive: false)))
        let t = try await #require(off.guardValue).prepare(TranscriptContext(messages: [.toolResult(ToolResultMessage(toolCallId: "1", toolName: "memory_read", content: [.text("card 4111111111111111 ok")]))], tools: []))
        #expect(t.messages.compactMap { m -> String? in if case .toolResult(let r) = m { r.content.joinedText } else { nil } } == ["[withheld: contains sensitive data]"])
        // a detector that only the model side would provide is honoured
        struct Names: PrivacyDetector {
            var id: DetectorID { .financeModel }
            func detect(_ text: String) async throws -> [PrivacySpan] {
                let ns = text as NSString; let r = ns.range(of: "Zhang Wei")
                guard r.location != NSNotFound else { return [] }
                return [PrivacySpan(range: r.location..<(r.location + r.length), kind: .name, source: .financeModel)]
            }
        }
        let on = HiKernelFactory.GuardBox(database: db, sessionID: "s2", privacy: .init(detectors: [RegexDetector(), Names()]))
        let t2 = try await #require(on.guardValue).prepare(TranscriptContext(messages: [.user(UserMessage(text: "tell Zhang Wei hello"))], tools: []))
        if case .user(let u) = t2.messages[0] { #expect(!u.content.joinedText.contains("Zhang Wei")) } else { Issue.record("user message") }
    }

    @Test func theSummarizerSendsThroughTheGuardAndRehydrates() async throws {
        let db = try HarnessDatabase(url: nil)
        let box = HiKernelFactory.GuardBox(database: db, sessionID: "s1")
        let g = try #require(box.guardValue)
        let spy = WireSpy(reply: "ok")
        let summarize = HiKernelFactory.makeSummarizer(stream: spy.guarded(g), model: ModelInfo(id: "m", provider: "p"))
        let out = try await summarize("ignored", "<conversation>\n[User]: my card is 4111111111111111\n</conversation>\n\nSummarize.")
        #expect(out.text == "ok")
        #expect(!spy.wireText.contains("4111111111111111"), "the summary request never carries the original")
        #expect(spy.wireText.contains("Summarize."))
    }

    @Test func aLongTranscriptCrossesTheBudgetAndACompactionEntryIsAppended() async throws {
        let db = try HarnessDatabase(url: nil)
        let g = try #require(HiKernelFactory.GuardBox(database: db, sessionID: "sum").guardValue)
        let spy = WireSpy(reply: "SUMMARY OF EARLIER WORK")
        let big = TestTool(name: "big") { _ in .result(AgentToolResult(text: String(repeating: "lorem ipsum dolor ", count: 250))) }
        let calls = Box(0)
        let rig = try Rig(tools: [big], responder: { _ in
            calls.with { $0 += 1; return $0 } < 11 ? .toolCall("big", ["text": .string("x")]) : .text("finished")   // later turns see the compacted context
        })
        rig.compaction = CompactionSettings(enabled: true, contextBudget: 4000, reserveTokens: 500, keepRecentTokens: 1500)
        rig.summarizer = HiKernelFactory.makeSummarizer(stream: spy.guarded(g), model: ModelInfo(id: "m", provider: "p"))
        try rig.build()
        _ = try await rig.submit("work")
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(await rig.kernel.outcome(for: "r1") == .done(text: "finished"))
        #expect(!spy.seen.isEmpty, "the summarizer ran")
        let compacted = try rig.kernel.store.entries(of: SessionHandle(id: rig.run().sessionID)).contains { if case .compaction = $0.kind { true } else { false } }
        #expect(compacted)
    }
}
