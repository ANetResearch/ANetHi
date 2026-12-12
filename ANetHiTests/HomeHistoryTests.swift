import Foundation
import HiAgent
import HiCore
import Testing
@testable import ANetHi

/// Round 6 (owner items 4 and 5): which Stage occupant folds, what the history leaves out, and how runs and chat turns become rows.
@MainActor @Suite struct HomeHistoryTests {
    let t0 = Date(timeIntervalSince1970: 1_780_000_000)
    let long = String(repeating: "A finished result that runs long. ", count: 12)

    @Test func whatFoldsOnTheStage() {
        let s = StageState()
        s.occupant = .run(StageRun(id: "loc_1", task: "research", phase: .done, result: "ok", noteID: "mem_r"))
        #expect(s.foldableID == "loc_1", "a run that saved its report folds")
        s.occupant = .run(StageRun(id: "loc_2", task: "short", phase: .done, result: "Done."))
        #expect(s.foldableID == nil, "a short result has nothing to fold")
        s.occupant = .run(StageRun(id: "loc_3", task: "long", phase: .done, result: long))
        #expect(s.foldableID == "loc_3")
        s.occupant = .run(StageRun(id: "loc_4", task: "pending", phase: .done, result: long, noteLookupPending: true))
        #expect(s.foldableID == nil, "not before Open or Keep is known")
        s.occupant = .run(StageRun(id: "loc_5", task: "working", phase: .working, result: ""))
        #expect(s.foldableID == nil, "a running task never folds")
        s.occupant = .answer(StageAnswer(entryID: "ask_1", question: "q", text: long, phase: .done))
        #expect(s.foldableID == "ask_1")
        s.occupant = .answer(StageAnswer(entryID: "ask_2", question: "q", text: long, phase: .streaming))
        #expect(s.foldableID == nil, "not while it streams")
        s.occupant = .answer(StageAnswer(entryID: "ask_3", question: "q", text: "Friday.", phase: .done))
        #expect(s.foldableID == nil)
    }

    @Test func foldSignalsGoToTheResultOnTheStage() {
        let s = StageState()
        s.occupant = .run(StageRun(id: "loc_1", task: "research", phase: .done, result: long))
        s.foldSignal(.shown(t0))
        s.foldSignal(.scrolledAway(fits: true))
        #expect(s.isFolded("loc_1"))
        s.occupant = .none
        s.foldSignal(.fold)                       // nothing on the Stage folds: no state appears from nowhere
        #expect(s.folds.count == 1)
    }

    @Test func thePresentIsNotRepeatedInTheHistory() {
        let s = StageState()
        s.occupant = .answer(StageAnswer(entryID: "ask_1", question: "q", phase: .done))
        s.waiting = [.run(StageRun(id: "loc_1", task: "t")), .notice(StageNotice(kind: .askOffline, title: .home("x")))]
        #expect(s.presentIDs == ["ask_1", "loc_1"])
    }

    @Test func runsBecomeRowsWithTheOwnersWordsAndTheResult() {
        let goal = "research Kangguan" + LocalAgent.contextMarker + "OCR text that is data"
        let done = RunRecord(id: "run_1", sessionID: "s", requestID: "loc_1", origin: .user, state: .done, phase: .request, attempt: 0, restarts: 0,
                             quiesced: false, trustCap: 1, tainted: true, goal: goal, outcome: .done(text: "The report is saved."), startedAt: t0, updatedAt: t0)
        let i = HomeHistory.item(done)
        #expect(i.id == "loc_1" && i.kind == .run && i.said == "research Kangguan" && i.hi == "The report is saved." && i.outcome == .done)
        var stopped = done
        stopped.state = .failed; stopped.outcome = .failed(reason: "aborted")
        #expect(HomeHistory.item(stopped).outcome == .stopped)
        var failed = done
        failed.state = .failed; failed.outcome = .failed(reason: "model")
        #expect(HomeHistory.item(failed).outcome == .failed && HomeHistory.item(failed).hi == nil)
    }

    @Test func chatTurnsShowOnlyOnceAnswered() {
        var t = ChatThread.Turn(id: "chat_1", question: "how are you?", at: t0)
        #expect(HomeHistory.item(t) == nil, "thinking: not history yet")
        t.phase = .done; t.answer = "Fine."
        let i = HomeHistory.item(t)
        #expect(i?.kind == .chat && i?.said == "how are you?" && i?.hi == "Fine." && i?.entryID == nil)
    }

    /// Doc 36 "type" open item (scene run-report-done): the report the agent saved is Markdown, and the kept receipt on the Trace names it
    /// in plain words. The note is the scene's (`HistoryScenes.saveReport`), as the stream projects an agent note: its `contentText`.
    @Test func keptReportOnTheTraceHasNoMarkup() {
        let report = "# " + HistoryScenes.reportTitle + "\n\n" + HistoryScenes.reportAnswer
        let line = NoteLineModel(id: HistoryScenes.reportID, at: t0, text: report, isTruncated: false, lineCount: 3, save: .saved,
                                 annotations: [], pinned: false, showsTime: true, sourceIcon: .bot)
        let item = TraceMaker.kept(line)
        let shown = V4.render(item.text)
        #expect(item.text.key == "trace.kept.note" && item.glyph == .note)
        #expect(!shown.contains("#"), "raw heading marker on the Trace: \(shown)")
        guard case .text(let body)? = item.text.args.first else { Issue.record("shape: \(item.text)"); return }
        #expect(body.hasPrefix(String(HistoryScenes.reportTitle.prefix(12))), "the note is named by its heading: \(body)")
        #expect(shown.contains(body))
    }

    @Test func dayChipSaysTodayYesterdayOrTheDate() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = t0
        #expect(HistoryDayChip.label(now, now: now, calendar: cal) == V4.home("history.today"))
        #expect(HistoryDayChip.label(now.addingTimeInterval(-86_400), now: now, calendar: cal) == V4.home("history.yesterday"))
        #expect(HistoryDayChip.label(now.addingTimeInterval(-86_400 * 3), now: now, calendar: cal) != V4.home("history.yesterday"))
    }
}
