#if DEBUG
import Foundation
import HiCore
import HiDesign
import SwiftUI

/// 本机 agent 的场景（意图规格 11 的截图）。内核换成 `FakeHarnessEngine`，其余是真的：`NoteSession.startTask` -> `LocalAgent` -> 事件 -> `StageDriver` -> run 卡。
///
/// | 场景 | 夹具 | 说明 |
/// |---|---|---|
/// | `agent-run-working` / `agent-run-approval` / `agent-run-done` / `agent-run-asking` / `agent-run-failed` | `typical-day` | Stage 上的 run 卡 |
/// | `agents-local` / `agents-needs-model` | `agents-3` | Agents 页的「在本机」 |
/// | `tasks-local` | `tasks-mixed` | Tasks 页本机 + 电脑一起 |
/// | `agent-live` | （无夹具，真实库） | 真实模型的一次本机运行；等它结束再截图 |
enum AgentScenes {
    private static var zh: Bool { LanguageStore.current == .zhHans }
    @MainActor static func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

    @MainActor static func useFake(configured: Bool = true) -> FakeHarnessEngine {
        let e = FakeHarnessEngine()
        e.autoComplete = false
        LocalAgent.shared.env = LocalAgent.Environment(engine: { e }, isConfigured: { configured }, trustCap: { 1 }, history: { [] },
                                                       answer: { _, _ in true }, backgroundTime: nil, now: { Date() })
        return e
    }

    /// 发起一次运行，等内核给了 run id。
    @MainActor static func start(_ s: NoteSession, _ text: String) async -> (id: String, run: HarnessRunID)? {
        guard let id = s.startTask(text, place: .phone) else { return nil }
        for _ in 0..<60 {
            if let r = s.localAgent.run(id)?.runID { return (id, r) }
            await wait(40)
        }
        return nil
    }

    static var weeklyTask: String { zh ? "把这周的笔记整理成一份简短周报" : "Turn this week's notes into a short weekly report" }
    static var weeklyResult: String {
        zh ? "周报 · 12 月 1 日至 5 日\n- 记了 14 条笔记，其中 3 条关于和 Aria 的合同。\n- 还有两件待办：周五给 Aria 回电话，发出签字版。\n- 值得回头看的想法：记录不该问放在哪里。"
           : "Weekly report, Dec 1 to 5\n- Kept 14 notes, 3 of them about the contract with Aria.\n- Two to-dos are still open: call Aria on Friday, send the signed copy.\n- Idea worth revisiting: capture should never ask where to put it."
    }

    @MainActor static func register() {
        DebugScenes.register(name: "agent-run-working") { s in
            let e = useFake(); _ = e
            await wait(300)
            guard let r = await start(s, weeklyTask) else { return }
            s.localAgent.handle(.toolStarted(r.run, name: "memory_search"))
            await wait(500)
        }
        DebugScenes.register(name: "agent-run-approval") { s in
            let e = useFake(); _ = e
            await wait(300)
            guard let r = await start(s, zh ? "把这周的要点记成一条笔记" : "Save this week's highlights as one note") else { return }
            s.localAgent.handle(.toolStarted(r.run, name: "capture_note"))
            s.localAgent.handle(.parked(r.run, approvalID: "appr_demo"))
            await wait(300)
            let f = V4HomeScenes.fx(s)
            f.pendingTask(id: "demo", title: zh ? "把这周的要点记成一条笔记" : "Save this week's highlights as one note")
            f.pendingApproval("local1", task: "demo", zh ? "允许 Hi 把一条笔记存进记忆" : "Allow Hi to save a note to memory", StreamFixtures.referenceNow.addingTimeInterval(-30), risk: 0,
                              detail: zh ? "把 3 条要点存成一条笔记" : "Saves 3 highlights as one note")
            s.refreshToday()
            await wait(600)
        }
        DebugScenes.register(name: "agent-run-done") { s in
            let e = useFake()
            await wait(300)
            guard let r = await start(s, weeklyTask) else { return }
            s.localAgent.handle(.toolStarted(r.run, name: "memory_search"))
            await wait(200)
            e.finish(requestID: r.id, .done(text: weeklyResult))
            await wait(600)
        }
        DebugScenes.register(name: "agent-run-asking") { s in
            let e = useFake()
            await wait(300)
            guard let r = await start(s, zh ? "给 Aria 写一封关于合同的邮件" : "Draft an email to Aria about the contract") else { return }
            e.finish(requestID: r.id, .needsInput(question: zh ? "要用正式的语气，还是轻松一点？" : "Formal, or more relaxed?"))
            await wait(600)
        }
        DebugScenes.register(name: "agent-run-failed") { s in
            let e = useFake()
            await wait(300)
            guard let r = await start(s, weeklyTask) else { return }
            e.finish(requestID: r.id, .failed(reason: "outbound_blocked"))
            await wait(600)
        }
        DebugScenes.register(name: "agents-local") { s in
            let e = useFake()
            s.debugPaired = true
            await seedRuns(s, e)
            s.menu.destination = .agents
        }
        DebugScenes.register(name: "agents-needs-model") { s in
            _ = useFake(configured: false)
            s.debugPaired = true
            s.menu.destination = .agents
        }
        DebugScenes.register(name: "tasks-local") { s in
            let e = useFake()
            s.debugPaired = true
            await seedRuns(s, e)
            s.menu.destination = .tasks
        }
        DebugScenes.register(name: "local-run-drawer") { s in
            let e = useFake()
            s.debugPaired = true
            await seedRuns(s, e)
            s.menu.destination = .tasks
            if let id = s.localAgent.runs.first(where: { $0.phase == .done })?.id { s.menu.openTask(id, inPlace: true) }
        }
        DebugScenes.register(name: "agent-live") { s in
            // 真实模型、真实内核（需要构建里有 key）：一段无害的合成文字，等它做完（最多 90 秒）再让截图脚本动手。
            await wait(400)
            guard s.localAgent.isAvailable else { print("AGENTLIVE unavailable"); return }
            let id = s.startTask("Reply with one short sentence that says hello and names today's weekday. Do not use any tools.", place: .phone)
            for _ in 0..<225 {
                await wait(400)
                if let id, let r = s.localAgent.run(id), !r.isActive { print("AGENTLIVE ended \(r.phase)"); break }
            }
            await wait(400)
        }
    }

    /// 三次运行：一次做完（旧）、一次失败、一次在跑；同一个运行在 Tasks 页与 Agents 页都看得到。
    @MainActor static func seedRuns(_ s: NoteSession, _ e: FakeHarnessEngine) async {
        if let a = await start(s, zh ? "给 Aria 写一封关于合同的邮件" : "Draft an email to Aria about the contract") {
            e.finish(requestID: a.id, .done(text: zh ? "草稿已写好。" : "Draft is ready."))
        }
        if let b = await start(s, zh ? "总结上周关于旅行的笔记" : "Summarise last week's notes about the trip") {
            e.finish(requestID: b.id, .failed(reason: "turn_limit"))
        }
        if let c = await start(s, weeklyTask) {
            s.localAgent.handle(.toolStarted(c.run, name: "memory_search"))
        }
        await wait(300)
    }
}
#endif
