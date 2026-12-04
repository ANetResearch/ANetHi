import Foundation
import Testing
import HiAgentCore
import HiCore
@testable import HiAgent

/// The research run in the kernel (round 5): a pause cancels a slow web call at once and resume repeats only that call; a relaunch in
/// between changes nothing; the report note is found from the journal; the card says "Writing the report" while the model writes it.
@Suite struct KernelResearchTests {
    /// search -> fetch -> capture_note -> answer, by the number of results in the transcript (stateless, survives a relaunch).
    static func researchResponder() -> @Sendable (TranscriptContext) -> FauxStep {
        { ctx in
            let results = ctx.messages.filter { if case .toolResult = $0 { true } else { false } }.count
            switch results {
            case 0: return .toolCall("web_search", ["query": "康冠科技 营收"], id: "s1")
            case 1: return .toolCall("web_fetch", ["url": "https://ir.example.com/ktc/2025"], id: "f1")
            case 2: return .toolCall("capture_note", ["text": "康冠科技调研报告 ... Sources [1] https://ir.example.com/ktc/2025", "title": "康冠科技调研报告"], id: "n1")
            default: return .text("报告已保存。")
            }
        }
    }

    @Test func pauseCancelsTheWebCallInFlightAndResumeRepeatsOnlyThatCall() async throws {
        let searches = Box(0), fetchStarted = Box(0), fetchDone = Box(0), notes = EffectLog()
        let search = TestTool(name: "web_search", replay: .safe) { _ in
            searches.with { $0 += 1 }
            return .result(AgentToolResult(text: "answer\n\nSources:\n[1] https://ir.example.com/ktc/2025"))
        }
        let fetch = TestTool(name: "web_fetch", replay: .safe) { _ in
            fetchStarted.with { $0 += 1 }
            if fetchStarted.value == 1 { try await Task.sleep(for: .seconds(60)) }      // a slow page: only the pause ends it
            fetchDone.with { $0 += 1 }
            return .result(AgentToolResult(text: "page text"))
        }
        var note = TestTool.effect("capture_note", replay: .safe, log: notes)
        note.parameters = .object(["text": .string(), "title": .string()], required: [])
        var search2 = search; search2.parameters = .object(["query": .string()], required: ["query"])
        var fetch2 = fetch; fetch2.parameters = .object(["url": .string()], required: ["url"])
        let rig = try Rig(tools: [search2, fetch2, note], responder: Self.researchResponder())
        let id = try await rig.submit("帮我调研一下康冠科技，形成一份报告")
        let driver = Task { await rig.kernel.wake(.foreground, deadline: .none) }
        try await eventually { fetchStarted.value == 1 }
        let t0 = Date()
        #expect(await rig.kernel.pause(id) == .applied)
        _ = await driver.value
        #expect(Date().timeIntervalSince(t0) < 3, "the 60 s web call did not hold the pause")
        #expect(fetchDone.value == 0)
        #expect(resultText(rig.messages(), tool: "web_fetch") == nil, "the cancelled call recorded no result")
        let row = try #require(try rig.kernel.journal.toolCall(run: id.raw, id: "f1"))
        #expect(row.phase != .settled, "its intent stays for the replay")
        #expect(await rig.kernel.status(of: id)?.presence == .paused)
        #expect(rig.run().state == .running)

        // The app is killed while paused, then relaunched.
        try rig.reopen()
        await rig.kernel.recover()
        #expect(await rig.kernel.status(of: id)?.presence == .paused)
        #expect(await rig.kernel.resume(id) == .applied)
        let rep = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(rep.finishedRuns == 1)
        #expect(rig.run().state == .done)
        #expect(searches.value == 1, "the completed search was not run again")
        #expect(fetchStarted.value == 2 && fetchDone.value == 1, "only the interrupted page read was repeated")
        #expect(notes.executions == 1, "the report was saved once")
        #expect(rig.assertTranscriptSound().isEmpty, "\(rig.assertTranscriptSound())")

        // The report note, from the journal (the id `capture_note` derives from the call's key).
        let saved = rig.kernel.savedNotes(run: id)
        #expect(saved == ["mem_" + HiToolSet.suffix(try #require(notes.keys.first))])
    }

    /// Pause, then Resume before the drive has looked at the cut call (here: from inside the cancelled call, the narrowest window). The
    /// pause marker must not be committed as a real error result: the call is repeated, never lost.
    @Test func aQuickResumeAfterAPauseStillRepeatsTheCutCall() async throws {
        let searches = Box(0), fetchStarted = Box(0), fetchDone = Box(0), notes = EffectLog()
        let onCancel = Box<(@Sendable () async -> Void)?>(nil)
        var search = TestTool(name: "web_search", replay: .safe) { _ in
            searches.with { $0 += 1 }
            return .result(AgentToolResult(text: "answer\n\nSources:\n[1] https://ir.example.com/ktc/2025"))
        }
        search.parameters = .object(["query": .string()], required: ["query"])
        var fetch = TestTool(name: "web_fetch", replay: .safe) { _ in
            fetchStarted.with { $0 += 1 }
            if fetchStarted.value == 1 {
                do { try await Task.sleep(for: .seconds(60)) } catch { await onCancel.value?(); throw error }
            }
            fetchDone.with { $0 += 1 }
            return .result(AgentToolResult(text: "page text"))
        }
        fetch.parameters = .object(["url": .string()], required: ["url"])
        var note = TestTool.effect("capture_note", replay: .safe, log: notes)
        note.parameters = .object(["text": .string(), "title": .string()], required: [])
        let rig = try Rig(tools: [search, fetch, note], responder: Self.researchResponder())
        let id = try await rig.submit("帮我调研一下康冠科技，形成一份报告")
        let resumed = Box(false)
        onCancel.value = { [kernel = rig.kernel!] in resumed.value = (await kernel.resume(id)) == .applied }
        let driver = Task { await rig.kernel.wake(.foreground, deadline: .none) }
        try await eventually { fetchStarted.value == 1 }
        #expect(await rig.kernel.pause(id) == .applied)
        _ = await driver.value
        #expect(resumed.value, "resumed while the cut call was still unwinding")
        #expect(resultText(rig.messages(), tool: "web_fetch") == nil, "the pause marker was not committed as a result")
        #expect(try rig.kernel.journal.toolCall(run: id.raw, id: "f1")?.phase != .settled)

        let rep = await rig.kernel.wake(.foreground, deadline: .none)
        #expect(rep.finishedRuns == 1 && rig.run().state == .done)
        #expect(searches.value == 1 && fetchStarted.value == 2 && fetchDone.value == 1, "the cut page read was repeated, nothing else")
        #expect(notes.executions == 1)
        #expect(resultText(rig.messages(), tool: "web_fetch")?.text == "page text")
        #expect(rig.assertTranscriptSound().isEmpty, "\(rig.assertTranscriptSound())")
    }

    /// Compaction summarises old search results out of the model's context; a URL they returned must stay fetchable.
    @Test func fetchEvidenceSurvivesCompaction() async throws {
        let rig = try Rig(tools: [], responder: { _ in .text("x") })
        _ = try await rig.submit("帮我调研一下康冠科技")
        let run = rig.run()
        let s = SessionHandle(id: run.sessionID)
        let store = rig.kernel.store
        _ = try store.append(.message(.llm(.toolResult(ToolResultMessage(toolCallId: "s1", toolName: "web_search",
                                                                      content: [.text("answer\n\nSources:\n[1] https://ir.example.com/ktc/2025")])))), to: s)
        let later = try store.append(.message(.llm(.user(UserMessage(text: "more")))), to: s)
        _ = try store.append(.compaction(CompactionEntry(summary: "Searched the company once.", firstKeptEntryId: later.id, tokensBefore: 70_000)), to: s)
        let context = try store.buildContext(s).messages
        #expect(!context.contains { $0.toolResult?.toolCallId == "s1" }, "the search result is no longer in the context")
        let url = try #require(URL(string: "https://ir.example.com/ktc/2025"))
        #expect(!WebGuard.allowed(url, evidence: HiToolSet.webEvidence(goal: run.goal, messages: context)), "what the old code read")
        #expect(WebGuard.allowed(url, evidence: HiKernelFactory.webEvidence(store, goal: run.goal, sessionID: run.sessionID)))
    }

    @Test func aToolThatIsNotInterruptibleStillFinishesItsCall() async throws {
        let started = Box(0), release = Box(false)
        let slow = TestTool(name: "memory_search", replay: .safe) { _ in
            started.with { $0 += 1 }
            while !release.value { try? await Task.sleep(for: .milliseconds(5)) }
            return .result(AgentToolResult(text: "hits"))
        }
        let rig = try Rig(tools: [slow], responder: repeatingResponder(tool: "memory_search", calls: 2))
        let id = try await rig.submit()
        let driver = Task { await rig.kernel.wake(.foreground, deadline: .none) }
        try await eventually { started.value == 1 }
        #expect(await rig.kernel.pause(id) == .applied)
        try await Task.sleep(for: .milliseconds(400))
        #expect(await rig.kernel.status(of: id)?.stopping == true, "still finishing the call (doc 17 s4)")
        release.value = true
        _ = await driver.value
        #expect(resultText(rig.messages(), tool: "memory_search")?.text == "hits")
    }

    @Test func writingTheReportIsAStepAfterWebResearchOnly() async throws {
        let rig = try Rig(tools: [], responder: { _ in .text("x") })
        let id = try await rig.submit()
        let k = rig.kernel!
        k.register(id.raw, HarnessKernel.ActiveRun())
        k.withLive(id.raw) { $0.inRequest = true; $0.composing = "capture_note" }
        #expect(k.computeStatus(id.raw)?.step == .model, "a plain note is not a report")
        try k.journal.recordIntent(run: id.raw, call: ToolCall(id: "s1", name: "web_search", arguments: [:]), args: [:], replay: .safe, idemKey: "hi:k")
        let s = try #require(k.computeStatus(id.raw))
        #expect(s.step == .tool(name: RunStepNames.writingReport)); #expect(s.presence == .working)
        #expect(RunStepNames.sentence(tool: RunStepNames.writingReport) == .home("run.step.report"))
        k.withLive(id.raw) { $0.composing = "web_fetch" }
        #expect(k.computeStatus(id.raw)?.step == .model)
        k.unregister(id.raw)
    }

    @Test func thePromptTellsTheAgentHowToDeliverAReport() {
        #expect(KernelPrompt.system.contains("capture_note"))
        #expect(KernelPrompt.system.contains("web_search"))
        #expect(KernelPrompt.system.contains("Sources"))
        #expect(!KernelPrompt.system.contains("  "), "no runs of spaces inside a sentence (a broken line join costs tokens on every request)")
    }
}
