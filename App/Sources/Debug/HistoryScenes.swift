#if DEBUG
import Foundation
import HiCore
import SwiftUI

/// Round 6 scenes: Home's history (owner item 5) and folding a finished result (item 4).
///
/// | Scene | Fixture | |
/// |---|---|---|
/// | `history-large` | `large` (5000 items, 120 days) | Home at rest over a long past (scroll up in the UI test); two finished runs |
/// | `run-report-done` | `typical-day` | A research run finished with a saved report and a long answer: shown large, folds |
/// | `run-long-done` | `typical-day` | A run with a long result and no report (taller than the Stage) |
/// | `run-report-folded` | `typical-day` | As `run-report-done`, folded |
enum HistoryScenes {
    private static var zh: Bool { LanguageStore.current == .zhHans }
    @MainActor static func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

    static let reportID = "mem_report_demo"

    static var researchTask: String { zh ? "帮我调研一下康冠科技，形成一份报告" : "Research Kangguan Technology and write me a report" }
    static var reportTitle: String { zh ? "康冠科技调研报告" : "Kangguan Technology: research report" }
    static var reportAnswer: String {
        zh ? "报告写好了，存成了一条笔记：康冠科技的主营、近两年的出货与毛利、研发方向和主要风险。完整的报告（含来源）在笔记里。"
           : "The report is written and saved as a note: what Kangguan Technology makes, two years of shipments and margins, where its R&D goes and the main risks. The full report, with sources, is in the note."
    }

    static var longTask: String { zh ? "把这周的笔记整理成一份详细周报" : "Turn this week's notes into a detailed weekly report" }
    static var longResult: String {
        let en = (1...14).map { "\($0). Kept a note about the contract with Aria, the second draft, and what still needs a signature before Friday." }
        let cn = (1...14).map { "\($0). 记了一条关于和 Aria 的合同的笔记：第二稿，以及周五之前还要签字的部分。" }
        return (zh ? cn : en).joined(separator: "\n")
    }

    @MainActor static func useFake(_ s: NoteSession, savedNote: String? = nil) -> FakeHarnessEngine {
        let e = FakeHarnessEngine()
        e.autoComplete = false
        var env = LocalAgent.Environment(engine: { e }, isConfigured: { true }, trustCap: { 1 }, history: { [] },
                                         answer: { _, _ in true }, backgroundTime: nil, now: { Date() })
        env.savedNote = { _ in savedNote }
        LocalAgent.shared.env = env
        return e
    }

    @MainActor static func finishRun(_ s: NoteSession, _ e: FakeHarnessEngine, task: String, result: String) async {
        guard let r = await AgentScenes.start(s, task) else { return }
        s.localAgent.handle(.toolStarted(r.run, name: "web_search"))
        await wait(200)
        e.finish(requestID: r.id, .done(text: result))
        await wait(600)
    }

    @MainActor static func saveReport(_ s: NoteSession) {
        let m = MemoryItem(id: reportID, kind: .text, capturedAt: StreamFixtures.referenceNow.addingTimeInterval(-60), entry: .agent, title: reportTitle,
                           contentText: "# " + reportTitle + "\n\n" + reportAnswer, status: .ready)
        try? s.store.vault.upsert(m)
        s.refreshToday()
    }

    @MainActor static func register() {
        DebugScenes.register(name: "history-large") { s in
            let e = useFake(s)
            await wait(300)
            await finishRun(s, e, task: AgentScenes.weeklyTask, result: AgentScenes.weeklyResult)
            s.localAgent.releaseFinished()
            await wait(300)
        }
        DebugScenes.register(name: "run-report-done") { s in
            saveReport(s)
            let e = useFake(s, savedNote: reportID)
            await wait(300)
            await finishRun(s, e, task: researchTask, result: reportAnswer)
        }
        DebugScenes.register(name: "run-report-folded") { s in
            saveReport(s)
            let e = useFake(s, savedNote: reportID)
            await wait(300)
            await finishRun(s, e, task: researchTask, result: reportAnswer)
            if let id = s.localAgent.stageRun?.id { withAnimation { s.stage.foldSignal(.fold, id: id) } }
            await wait(400)
        }
        DebugScenes.register(name: "run-long-done") { s in
            let e = useFake(s)
            await wait(300)
            await finishRun(s, e, task: longTask, result: longResult)
        }
    }
}
#endif
