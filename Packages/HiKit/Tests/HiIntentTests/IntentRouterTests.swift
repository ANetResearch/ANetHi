import Foundation
import HiCore
import Testing
@testable import HiIntent

// MARK: 替身

private struct FixedDecider: IntentDecider {
    var mode: [IntentMode: Double]
    var place: [TaskPlace: Double] = [.phone: 0.9, .computer: 0.1]
    var affirm: [AffirmLabel: Double] = [.yes: 0.1, .no: 0.1, .other: 0.8]
    func decide(_ ctx: DecisionContext) async -> IntentDecision {
        IntentDecision(mode: HeadResult(probabilities: mode), place: HeadResult(probabilities: place), affirm: HeadResult(probabilities: affirm), source: .jev)
    }
}

/// The app's `AdaptiveDecider` in miniature: the rules until Jev has loaded, Jev after (the owner's research request as Jev reads it).
private final class LoadingDecider: IntentDecider, @unchecked Sendable {
    private let lock = NSLock()
    private var _ready = false
    var ready: Bool { get { lock.withLock { _ready } } set { lock.withLock { _ready = newValue } } }
    let rules = RulesDecider()
    func decide(_ ctx: DecisionContext) async -> IntentDecision {
        guard ready else { return await rules.decide(ctx) }
        return IntentDecision(mode: HeadResult(probabilities: [.task: 0.999, .chat: 0.001]), place: HeadResult(probabilities: [.phone: 0.003, .computer: 0.997]),
                              affirm: HeadResult(probabilities: [.yes: 0.1, .no: 0.1, .other: 0.8]), source: .jev)
    }
}

@MainActor
private final class FakeEnv: IntentEnvironment {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Shanghai")!; return c }()
    var calls: [String] = []
    var keepAttachments: [[HiCore.Attachment]] = []
    var keepResult: String? = "mem_1"
    var reminderResult = ReminderSchedule.scheduled
    var todo: [(String, ReminderDue?)] = []
    var recallResult: String? = "ask_1"
    var chatResult: String? = "chat_1"
    var recallContexts: [String?] = []
    var chatContexts: [String?] = []
    var taskResult: String? = "loc_1"
    var taskCalls: [(String, TaskPlace, String?)] = []
    var cancelTaskResult = true
    var answerRunResult = true
    var answerRunCalls: [(String, String)] = []
    var redirectResult = true
    var redirectCalls: [(String, String)] = []
    var focusCalls: [(String, AffirmLabel?)] = []
    var amendResult = true
    var amended: [(String, String)] = []
    var restored: [String] = []
    var commands: [AppCommand] = []
    var performResult = true

    func keep(text: String, attachments: [HiCore.Attachment]) async -> String? { calls.append("keep:\(text)"); keepAttachments.append(attachments); return keepResult }
    func deleteKept(_ id: String) { calls.append("deleteKept:\(id)") }
    func markTodo(_ id: String, text: String, due: ReminderDue?) { calls.append("markTodo:\(id)"); todo.append((id, due)) }
    func scheduleReminder(id: String, text: String, due: ReminderDue) async -> ReminderSchedule { calls.append("schedule:\(id)"); return reminderResult }
    func cancelReminder(id: String) { calls.append("cancelReminder:\(id)") }
    func keepSaid(_ source: String, text: String) async -> String? { calls.append("keepSaid:\(source)"); return keepResult == nil ? nil : source }
    func unkeepSaid(_ id: String) { calls.append("unkeepSaid:\(id)") }
    func recall(_ question: String, context: String?) async -> String? { calls.append("recall:\(question)"); recallContexts.append(context); return recallResult }
    func chat(_ message: String, context: String?) async -> String? { calls.append("chat:\(message)"); chatContexts.append(context); return chatResult }
    func cancelAnswer(_ id: String) { calls.append("cancelAnswer:\(id)") }
    func startTask(_ text: String, place: TaskPlace, context: String?) -> String? { calls.append("task:\(place.rawValue)"); taskCalls.append((text, place, context)); return taskResult }
    func cancelTask(_ id: String) async -> Bool { calls.append("cancelTask:\(id)"); return cancelTaskResult }
    func answerRun(_ id: String, _ text: String) async -> Bool { calls.append("answerRun:\(id)"); answerRunCalls.append((id, text)); return answerRunResult }
    func redirectRun(_ id: String, _ text: String) async -> Bool { calls.append("redirect:\(id)"); redirectCalls.append((id, text)); return redirectResult }
    func focusApproval(_ id: String, preselect: AffirmLabel?, said: String) { calls.append("focus:\(id)"); focusCalls.append((id, preselect)) }
    func amendNote(_ id: String, appending text: String) -> UndoAction? {
        calls.append("amend:\(id)")
        guard amendResult else { return nil }
        amended.append((id, text))
        return { [weak self] in self?.restored.append(id); return true }
    }
    func perform(_ command: AppCommand) -> Bool { calls.append("perform"); commands.append(command); return performResult }
}

private func tmpLog() -> CorrectionLog {
    CorrectionLog(url: FileManager.default.temporaryDirectory.appendingPathComponent("corr-\(UUID().uuidString).jsonl"))
}

@MainActor
private func make(_ mode: [IntentMode: Double], place: [TaskPlace: Double] = [.phone: 0.9, .computer: 0.1], affirm: [AffirmLabel: Double] = [.yes: 0.1, .no: 0.1, .other: 0.8],
                  window: TimeInterval = 5) -> (IntentRouter, FakeEnv, CorrectionLog) {
    let env = FakeEnv()
    let log = tmpLog()
    let r = IntentRouter(decider: FixedDecider(mode: mode, place: place, affirm: affirm), log: log, changeWindow: window, debounce: 0.01)
    r.env = env
    return (r, env, log)
}

@MainActor
private func input(_ text: String, env: FakeEnv, stage: StageSnapshot = .empty, phone: Bool = true, computer: Bool = false,
                   attachments: [AttachmentSignal] = [], files: [HiCore.Attachment] = []) -> SendInput {
    SendInput(context: ContextInput(stage: stage, now: env.now, phoneAgent: phone, computerPaired: computer, attachments: attachments, text: text), attachments: files)
}

// MARK: 测试

@MainActor @Suite struct IntentRouterTests {
    // MARK: note / remind

    @Test func noteKeepsWithAttachmentsAndRemembersTheKeptNote() async {
        let (r, env, _) = make([.note: 0.9, .chat: 0.1])
        let img = URL(fileURLWithPath: "/tmp/a.jpg")
        let o = await r.send(input("停车在B2-35", env: env, attachments: [AttachmentSignal(kind: .image)], files: [.image(img)]))
        #expect(o.mode == .note && o.kind == .kept && o.noteID == "mem_1" && o.undoable && !o.failed)
        #expect(env.calls == ["keep:停车在B2-35"])
        #expect(env.keepAttachments == [[.image(img)]])
        #expect(r.lastKept?.id == "mem_1")
        #expect(r.last?.mode == .note)
        #expect(r.changeOpen)
    }

    @Test func remindWithATimeKeepsAsTodoAndSchedules() async {
        let (r, env, _) = make([.remind: 0.9, .note: 0.1])
        let o = await r.send(input("明早八点提醒我交报告", env: env))
        #expect(o.mode == .remind)
        guard case .todo(.scheduled(let date)) = o.kind else { Issue.record("kind \(o.kind)"); return }
        #expect(date > env.now && date.timeIntervalSince(env.now) < 86_400 * 2)
        #expect(env.calls == ["keep:明早八点提醒我交报告", "markTodo:mem_1", "schedule:mem_1"])
        #expect(env.todo.first?.1 != nil)
    }

    @Test func remindWithDeniedNotificationsIsHonest() async {
        let (r, env, _) = make([.remind: 0.9, .note: 0.1])
        env.reminderResult = .denied
        let o = await r.send(input("明早八点提醒我交报告", env: env))
        guard case .todo(.notificationsOff) = o.kind else { Issue.record("kind \(o.kind)"); return }
        #expect(env.calls.contains("keep:明早八点提醒我交报告"))
        env.reminderResult = .failed
        let o2 = await r.send(input("明早八点提醒我交报告", env: env))
        guard case .todo(.failed) = o2.kind else { Issue.record("kind \(o2.kind)"); return }
    }

    @Test func remindWithoutATimeIsJustATodo() async {
        let (r, env, _) = make([.remind: 0.9, .note: 0.1])
        let o = await r.send(input("buy milk", env: env))
        #expect(o.kind == .todo(.noTime))
        #expect(env.calls == ["keep:buy milk", "markTodo:mem_1"])       // 没有时间：不排通知
    }

    @Test func keepFailureIsReportedAndNothingIsRecorded() async {
        let (r, env, _) = make([.note: 0.9, .chat: 0.1])
        env.keepResult = nil
        let o = await r.send(input("x", env: env))
        #expect(o.failed && o.kind == .failed(.save))
        #expect(r.lastKept == nil && r.last == nil && !r.changeOpen)
    }

    // MARK: recall / chat

    @Test func recallAsksNotesWithMediaContextButNeverTheImage() async {
        let (r, env, _) = make([.recall: 0.9, .chat: 0.1])
        let sig = MediaSignals(ocr: "Order 8832-1190\nPaid 1280", scene: [.receipt])
        let o = await r.send(input("这单我付了多少", env: env, attachments: [AttachmentSignal(kind: .screenshot, signals: sig)], files: [.image(URL(fileURLWithPath: "/tmp/s.png"))]))
        #expect(o.mode == .recall && o.kind == .asking && o.noteID == nil)
        #expect(env.calls == ["recall:这单我付了多少"])             // 没有 keep：问答不写笔记
        let ctx = env.recallContexts.first ?? nil
        #expect(ctx?.contains("Order 8832-1190") == true && ctx?.contains("receipt") == true)
        #expect(ctx?.contains("/tmp/s.png") == false)
    }

    @Test func chatAnswersWithoutWritingANote() async {
        let (r, env, _) = make([.chat: 0.9, .note: 0.1])
        let o = await r.send(input("溏心蛋煮几分钟", env: env))
        #expect(o.mode == .chat && o.kind == .answering && o.persists && o.noteID == nil)
        #expect(env.calls == ["chat:溏心蛋煮几分钟"])
        #expect(r.lastKept == nil)
        #expect(r.traceOutcome?.id == o.id)
    }

    // MARK: task

    @Test func taskRoutesToThePhoneWithOCRContext() async {
        let (r, env, _) = make([.task: 0.95, .note: 0.05])
        let sig = MediaSignals(ocr: "Q3 notes", scene: [.document])
        let o = await r.send(input("帮我把这周的笔记整理成周报", env: env, attachments: [AttachmentSignal(kind: .image, signals: sig)]))
        #expect(o.mode == .task && o.kind == .task(.phone) && o.place == .phone && o.undoable)
        #expect(env.taskCalls.count == 1)
        #expect(env.taskCalls[0].0 == "帮我把这周的笔记整理成周报" && env.taskCalls[0].1 == .phone)
        #expect(env.taskCalls[0].2?.contains("Q3 notes") == true)
    }

    @Test func taskToTheComputerAndQueued() async {
        let (r, env, _) = make([.task: 0.95, .note: 0.05], place: [.phone: 0.1, .computer: 0.9])
        let o = await r.send(input("在我电脑上跑一下测试", env: env, phone: true, computer: true))
        #expect(o.kind == .task(.computer) && env.taskCalls.last?.1 == .computer)
        // 没配对：想去电脑，本机能做 -> 本机立刻做（round 5；以前 p(phone) < 0.2 时排队，什么都没跑）。
        let o2 = await r.send(input("在我电脑上跑一下测试", env: env, phone: true, computer: false))
        #expect(o2.kind == .task(.phoneUnpaired) && o2.place == .phone && env.taskCalls.last?.1 == .phone)
        // 本机也做不了：仍交给电脑草稿，排队等配对（诚实的 queued 文案由 startTask 负责）。
        let o3 = await r.send(input("在我电脑上跑一下测试", env: env, phone: false, computer: false))
        #expect(o3.kind == .task(.queuedForPairing) && env.taskCalls.last?.1 == .computer)
    }

    @Test func taskWithNoAgentFailsAndStartsNothing() async {
        let (r, env, _) = make([.task: 0.95, .note: 0.05])
        let o = await r.send(input("帮我整理周报", env: env, phone: false, computer: false))
        #expect(o.kind == .failed(.noAgent) && env.taskCalls.isEmpty)
        env.taskResult = nil
        let o2 = await r.send(input("帮我整理周报", env: env, phone: true, computer: false))
        #expect(o2.kind == .failed(.noAgent))
    }

    @Test func taskBelowItsThresholdIsNeverStarted() async {
        let (r, env, _) = make([.task: 0.7, .recall: 0.2, .note: 0.1])
        let o = await r.send(input("整理一下", env: env))
        #expect(o.mode == .recall && env.taskCalls.isEmpty)
    }

    @Test func manualChoiceWinsEvenAgainstTheModel() async {
        let (r, env, _) = make([.chat: 0.9, .note: 0.1])
        let inp = input("今天好累", env: env)
        r.choose(ModeChoice(mode: .note), for: inp.context)
        let o = await r.send(inp)
        #expect(o.mode == .note && o.isManual && o.predicted == .chat)
        #expect(env.calls == ["keep:今天好累"])
        #expect(r.manual == nil)                // 发送后手选失效
    }

    /// "Ask Hi" (round 5 review): what was said is routed on its own, and the mode picked by hand for the draft survives it.
    @Test func somethingSaidIgnoresAndKeepsTheDraftsManualMode() async {
        let (r, env, _) = make([.remind: 0.9, .note: 0.1])
        let draft = input("会议纪要", env: env)
        r.choose(ModeChoice(mode: .chat), for: draft.context)
        let said = input("明早八点提醒我交报告", env: env)
        #expect(await r.resolveSaid(said.context).resolved.mode == .remind)
        let o = await r.sendSaid(said)
        #expect(o.mode == .remind && !o.isManual)
        #expect(r.manual?.mode == .chat && r.shown?.mode == .chat && r.shown?.isManual == true)
        let typed = await r.send(draft)
        #expect(typed.mode == .chat && typed.isManual)
    }

    // MARK: something said (round 6: the voice memory is what is kept)

    @Test func somethingSaidIsKeptInItsOwnMemoryAndChangeLeavesItThere() async {
        let (r, env, _) = make([.note: 0.9, .chat: 0.1])
        var said = input("停车在B2-35", env: env)
        said.source = "mem_voice"
        let o = await r.sendSaid(said)
        #expect(o.kind == .kept && o.noteID == "mem_voice" && o.undoable)
        #expect(env.calls == ["keepSaid:mem_voice"])          // nothing written again: the recording is the note
        let c = await r.change(to: ModeChoice(mode: .chat))
        #expect(c?.mode == .chat)
        #expect(env.calls.contains("unkeepSaid:mem_voice") && !env.calls.contains("deleteKept:mem_voice"))
    }

    @Test func saidReminderInThirtySecondsUsesTheVoiceMemoryAndKeepsTheDuration() async {
        let (r, env, _) = make([.remind: 0.9, .note: 0.1])
        var said = input("30s后提醒我一下", env: env)
        said.source = "mem_voice"
        let o = await r.sendSaid(said)
        guard case .todo(.scheduled(let d)) = o.kind else { Issue.record("kind \(o.kind)"); return }
        #expect(d.timeIntervalSince(env.now) == 30)
        #expect(o.reminderAfter == 30 && o.noteID == "mem_voice")
        #expect(env.calls == ["keepSaid:mem_voice", "markTodo:mem_voice", "schedule:mem_voice"])
        _ = await r.change(to: ModeChoice(mode: .note))
        #expect(env.calls.contains("cancelReminder:mem_voice") && env.calls.contains("unkeepSaid:mem_voice"))
        #expect(!env.calls.contains("deleteKept:mem_voice"))
    }

    @Test func typedReminderHasNoSourceAndDeletesOnUndo() async {
        let (r, env, _) = make([.remind: 0.9, .note: 0.1])
        let o = await r.send(input("remind me in 5 min", env: env))
        #expect(o.reminderAfter == 300)
        _ = await r.change(to: ModeChoice(mode: .note))
        #expect(env.calls.contains("deleteKept:mem_1") && !env.calls.contains { $0.hasPrefix("unkeepSaid") })
    }

    @Test func alarmStatesAreReported() async {
        let (r, env, _) = make([.remind: 0.9, .note: 0.1])
        env.reminderResult = .alarm
        let o = await r.send(input("一分钟后叫醒我", env: env))
        guard case .todo(.alarm(let d)) = o.kind else { Issue.record("kind \(o.kind)"); return }
        #expect(d.timeIntervalSince(env.now) == 60)
        env.reminderResult = .alarmOff
        let o2 = await r.send(input("set an alarm in 30 seconds", env: env))
        guard case .todo(.alarmOff) = o2.kind else { Issue.record("kind \(o2.kind)"); return }
    }

    @Test func presetSetsTheModeWithoutACorrection() async {
        let (r, env, log) = make([.note: 0.9, .chat: 0.1])
        let inp = input("那天聊的", env: env)
        r.preset(ModeChoice(mode: .chat), for: inp.context)
        #expect(r.shown?.mode == .chat && r.shown?.isManual == true && r.manual?.mode == .chat)
        #expect(log.records().isEmpty)          // a card tap never trains the router (doc 31 1.5)
        let o = await r.send(inp)
        #expect(o.mode == .chat && log.records().isEmpty)
    }

    @Test func manualTaskComputerIsNeverRerouted() async {
        let (r, env, _) = make([.note: 0.9, .task: 0.1], place: [.phone: 0.9, .computer: 0.1])
        let inp = input("发给小林", env: env, phone: true, computer: false)
        r.choose(ModeChoice(mode: .task, place: .computer), for: inp.context)
        let o = await r.send(inp)
        #expect(o.kind == .task(.queuedForPairing) && env.taskCalls.last?.1 == .computer)
    }

    // MARK: reply

    @Test func replyToAnApprovalFocusesItWithTheAffirmPreselectAndNeverApproves() async {
        let (r, env, _) = make([.reply: 0.9, .chat: 0.1], affirm: [.yes: 0.9, .no: 0.05, .other: 0.05])
        let o = await r.send(input("可以", env: env, stage: StageSnapshot(kind: .approval, since: env.now, target: .approval("ap1"))))
        #expect(o.mode == .reply && o.kind == .approval(.yes) && o.persists)
        #expect(env.focusCalls.count == 1 && env.focusCalls[0].0 == "ap1" && env.focusCalls[0].1 == .yes)
        #expect(env.calls == ["focus:ap1"])         // 没有 keep、没有任何批准动作
    }

    @Test func replyToAnApprovalWithAnUnsureAffirmPreselectsNothing() async {
        let (r, env, _) = make([.reply: 0.9, .chat: 0.1], affirm: [.yes: 0.4, .no: 0.3, .other: 0.3])
        let o = await r.send(input("嗯", env: env, stage: StageSnapshot(kind: .approval, since: env.now, target: .approval("ap1"))))
        #expect(o.kind == .approval(nil) && env.focusCalls[0].1 == nil)
    }

    @Test func replyToAnAgentQuestionAnswersTheRun() async {
        let (r, env, _) = make([.reply: 0.9, .chat: 0.1])
        let o = await r.send(input("用正式的语气", env: env, stage: StageSnapshot(kind: .agentAsk, since: env.now, target: .agentAsk("loc_7"))))
        #expect(o.kind == .answered && env.answerRunCalls.first?.0 == "loc_7" && env.answerRunCalls.first?.1 == "用正式的语气")
        #expect(!env.calls.contains { $0.hasPrefix("keep") })
        env.answerRunResult = false
        let o2 = await r.send(input("用正式的语气", env: env, stage: StageSnapshot(kind: .agentAsk, since: env.now, target: .agentAsk("loc_7"))))
        #expect(o2.kind == .failed(.answer))
    }

    /// Owner requirement (doc 17 s4): redirect a task at any time. A reply to a working or paused run is a new instruction for that run, never a chat.
    @Test func replyToARunningTaskRedirectsIt() async {
        let (r, env, _) = make([.reply: 0.9, .chat: 0.1])
        let stage = StageSnapshot(kind: .taskRunning, since: env.now, target: .run("loc_7"))
        let o = await r.send(input("also include last week", env: env, stage: stage))
        #expect(o.kind == .redirected && env.redirectCalls.first?.0 == "loc_7" && env.redirectCalls.first?.1 == "also include last week")
        #expect(!env.calls.contains { $0.hasPrefix("chat") || $0.hasPrefix("keep") || $0.hasPrefix("task") })
        env.redirectResult = false
        let o2 = await r.send(input("also include last week", env: env, stage: stage))
        #expect(o2.kind == .failed(.answer), "a run that ended meanwhile: the words go back into the field")
    }

    @Test func replyToAnAnswerContinuesTheSameThread() async {
        let (r, env, _) = make([.reply: 0.9, .chat: 0.1])
        let o = await r.send(input("再详细点", env: env, stage: StageSnapshot(kind: .answer, since: env.now, target: .answer("ask_3"))))
        #expect(o.kind == .followUp(chat: false) && env.calls == ["recall:再详细点"])
        let o2 = await r.send(input("再详细点", env: env, stage: StageSnapshot(kind: .chat, since: env.now, target: .chat("chat_3"))))
        #expect(o2.kind == .followUp(chat: true) && env.calls.last == "chat:再详细点")
    }

    @Test func replyToAJustKeptNoteAmendsItInPlace() async {
        let (r, env, _) = make([.reply: 0.9, .note: 0.1])
        let o = await r.send(input("改成4点", env: env, stage: StageSnapshot(kind: .note, since: env.now, target: .note("mem_9"))))
        #expect(o.kind == .amended && o.noteID == "mem_9" && o.undoable)
        #expect(env.amended.first?.0 == "mem_9" && env.amended.first?.1 == "改成4点")
        #expect(!env.calls.contains { $0.hasPrefix("keep") })          // 不新建一条
        env.amendResult = false
        let o2 = await r.send(input("改成4点", env: env, stage: StageSnapshot(kind: .note, since: env.now, target: .note("mem_9"))))
        #expect(o2.kind == .failed(.noTarget))
    }

    @Test func replyWithNothingOnStageBecomesChat() async {
        let (r, env, _) = make([.reply: 0.9, .chat: 0.1])
        let o = await r.send(input("好", env: env))
        #expect(o.mode == .chat && env.calls == ["chat:好"])
    }

    // MARK: app

    @Test func appCommandRunsTheParserResult() async {
        let (r, env, _) = make([.app: 0.95, .chat: 0.05])
        let o = await r.send(input("切换到中文", env: env))
        #expect(o.mode == .app && o.kind == .command(.setLanguage(.zhHans)) && env.commands == [.setLanguage(.zhHans)])
        let o2 = await r.send(input("open approvals", env: env))
        #expect(o2.kind == .command(.openPage(.approvals)))
    }

    @Test func appWithoutAMatchAnswersAsChatWithAHint() async {
        let (r, env, _) = make([.app: 0.95, .chat: 0.05])
        let o = await r.send(input("用中文回答我", env: env))
        #expect(o.mode == .app && o.kind == .notCommand && env.calls == ["chat:用中文回答我"] && env.commands.isEmpty)
        #expect(r.last?.mode == .chat)
    }

    @Test func undoAndDeleteLastCommands() async {
        let (r, env, _) = make([.note: 0.5, .app: 0.5])      // 逐条用手选
        let first = input("买牛奶", env: env)
        r.choose(ModeChoice(mode: .note), for: first.context)
        _ = await r.send(first)
        // 撤销上一步
        let u = input("撤销", env: env)
        r.choose(ModeChoice(mode: .app), for: u.context)
        let o = await r.send(u)
        #expect(o.kind == .undone && env.calls.contains("deleteKept:mem_1"))
        // 没有可撤的
        r.choose(ModeChoice(mode: .app), for: u.context)
        let o2 = await r.send(u)
        #expect(o2.kind == .nothingToUndo)
        // 删掉刚才那条
        let again = input("买面包", env: env)
        r.choose(ModeChoice(mode: .note), for: again.context)
        env.keepResult = "mem_2"
        _ = await r.send(again)
        let d = input("删掉刚才那条", env: env)
        r.choose(ModeChoice(mode: .app), for: d.context)
        let o3 = await r.send(d)
        #expect(o3.kind == .command(.deleteLastKept) && env.calls.contains("deleteKept:mem_2") && r.lastKept == nil)
    }

    // MARK: Change / 撤销 / 纠正

    @Test func changeUndoesTheKeepThenRunsTheChosenMode() async {
        let (r, env, log) = make([.note: 0.9, .chat: 0.1])
        let o = await r.send(input("今天好累", env: env))
        #expect(o.mode == .note)
        let o2 = await r.change(to: ModeChoice(mode: .chat))
        #expect(o2?.mode == .chat && o2?.kind == .answering && o2?.isManual == true)
        #expect(env.calls == ["keep:今天好累", "deleteKept:mem_1", "chat:今天好累"])
        #expect(r.lastKept == nil)
        let recs = log.records()
        #expect(recs.count == 1 && recs[0].predicted == .note && recs[0].chosen == .chat)
        #expect(recs[0].body.contains("msg=今天好累") && !recs[0].body.contains("jpg"))
        #expect(r.changeOpen)               // 新结果又开一个窗口
    }

    @Test func changeFromARemindCancelsTheNotificationAndDeletesTheNote() async {
        let (r, env, _) = make([.remind: 0.9, .note: 0.1])
        _ = await r.send(input("明早八点提醒我交报告", env: env))
        let o = await r.change(to: ModeChoice(mode: .note))
        #expect(o?.mode == .note)
        #expect(Array(env.calls.dropFirst(3)) == ["cancelReminder:mem_1", "deleteKept:mem_1", "keep:明早八点提醒我交报告"])
    }

    @Test func changeFromAnAskCancelsTheStreamAndRunsTheNewMode() async {
        let (r, env, _) = make([.recall: 0.9, .chat: 0.1])
        _ = await r.send(input("我上次停车在哪", env: env))
        _ = await r.change(to: ModeChoice(mode: .chat))
        #expect(env.calls == ["recall:我上次停车在哪", "cancelAnswer:ask_1", "chat:我上次停车在哪"])
    }

    @Test func changeFromATaskCancelsItAndStillRunsWhenItAlreadyHadEffects() async {
        let (r, env, _) = make([.task: 0.95, .note: 0.05])
        _ = await r.send(input("帮我整理周报", env: env))
        env.cancelTaskResult = false              // 已经有了效果：撤不回来，但选择仍然执行
        let o = await r.change(to: ModeChoice(mode: .note))
        #expect(env.calls == ["task:phone", "cancelTask:loc_1", "keep:帮我整理周报"] && o?.mode == .note)
    }

    @Test func changeToTheSameModeOnlyClosesTheWindow() async {
        let (r, env, log) = make([.note: 0.9, .chat: 0.1])
        let first = await r.send(input("x y z", env: env))
        let o = await r.change(to: ModeChoice(mode: .note))
        #expect(o?.id == first.id && env.calls == ["keep:x y z"] && log.records().isEmpty && !r.changeOpen)
    }

    @Test func changeToTheOtherPlaceOfATaskIsAChange() async {
        let (r, env, _) = make([.task: 0.95, .note: 0.05])
        _ = await r.send(input("帮我整理周报", env: env, phone: true, computer: true))
        let o = await r.change(to: ModeChoice(mode: .task, place: .computer))
        #expect(env.calls == ["task:phone", "cancelTask:loc_1", "task:computer"] && o?.kind == .task(.computer))
    }

    @Test func anOpenChangeMenuHoldsTheWindowAndClosingItLeavesAShortGrace() async throws {
        let (r, env, _) = make([.note: 0.9, .chat: 0.1], window: 0.05)
        r.changeGrace = 0.1
        _ = await r.send(input("x y z", env: env))
        r.holdChangeWindow(true)                          // 用户点开了 Change 菜单
        try await Task.sleep(for: .milliseconds(200))
        #expect(r.changeOpen)                             // 窗口过了，菜单还开着：不关
        r.holdChangeWindow(false)                         // 菜单关上（没有选）
        try await Task.sleep(for: .milliseconds(30))
        #expect(r.changeOpen)
        try await Task.sleep(for: .milliseconds(250))
        #expect(!r.changeOpen)
        r.holdChangeWindow(true)                          // 窗口已关：不会重新打开
        #expect(!r.changeOpen)
    }

    @Test func changeIsOnlyAvailableInsideTheWindow() async throws {
        let (r, env, log) = make([.note: 0.9, .chat: 0.1], window: 0.05)
        _ = await r.send(input("x y z", env: env))
        #expect(r.changeOpen)
        try await Task.sleep(for: .milliseconds(200))
        #expect(!r.changeOpen)
        let o = await r.change(to: ModeChoice(mode: .chat))
        #expect(o == nil && env.calls == ["keep:x y z"] && log.records().isEmpty)
        #expect(r.traceOutcome == nil)          // note 的结果不再占 Trace 行（流里的条目接手）
    }

    @Test func aFailedSendHasNothingToChange() async {
        let (r, env, _) = make([.note: 0.9, .chat: 0.1])
        env.keepResult = nil
        _ = await r.send(input("x y z", env: env))
        #expect(await r.change(to: ModeChoice(mode: .chat)) == nil)
    }

    @Test func manualChangeBeforeSendIsLoggedOnlyWhenItDiffers() async {
        let (r, env, log) = make([.chat: 0.9, .note: 0.1])
        let inp = input("今天好累", env: env)
        r.choose(ModeChoice(mode: .chat), for: inp.context)         // 与预测相同：不记
        #expect(log.records().isEmpty)
        r.choose(ModeChoice(mode: .note), for: inp.context)
        let recs = log.records()
        #expect(recs.count == 1 && recs[0].predicted == .chat && recs[0].chosen == .note)
        #expect(r.shown?.mode == .note && r.shown?.isManual == true && r.shown?.predicted == .chat)
    }

    @Test func correctionsFeedPersonalBiasIntoThePolicy() async {
        let (r, env, log) = make([.note: 0.62, .chat: 0.38])
        let inp = input("今天好累", env: env)
        await r.refresh(inp.context)
        #expect(r.shown?.mode == .note)
        for _ in 0..<3 {
            r.choose(ModeChoice(mode: .chat), for: inp.context)
            r.clearManual()
        }
        #expect(log.records().count == 3)
        await r.refresh(inp.context)
        #expect(r.shown?.mode == .chat && r.shown?.isManual == false, "偏置把 0.62 / 0.38 翻成了 chat")
        // Reset intent learning
        r.resetLearning()
        #expect(log.records().isEmpty && log.currentBias() == .zero)
        await r.refresh(inp.context)
        #expect(r.shown?.mode == .note)
    }

    // MARK: 模式词与菜单

    @Test func refreshShowsTheModeWordAndTheMenuInAFixedOrder() async {
        let (r, env, _) = make([.chat: 0.55, .note: 0.2, .remind: 0.1, .recall: 0.06, .task: 0.05, .reply: 0.02, .app: 0.02])
        await r.refresh(input("hi", env: env).context)
        let s = r.shown
        #expect(s?.mode == .chat && s?.isManual == false)
        // reply 在 Stage 空时不列；顺序固定（不随概率变），手指记得住
        #expect(s?.choices.map(\.mode) == [.note, .remind, .recall, .chat, .task, .app])
        r.decider = FixedDecider(mode: [.app: 0.9, .note: 0.1])
        await r.refresh(input("open approvals", env: env).context)
        #expect(r.shown?.mode == .app && r.shown?.choices.map(\.mode) == [.note, .remind, .recall, .chat, .task, .app])
        #expect(s?.choices.first(where: { $0.mode == .task })?.place == .phone)
    }

    @Test func menuListsReplyWhenTheStageHasSomething() async {
        let (r, env, _) = make([.reply: 0.7, .chat: 0.15, .note: 0.15])
        await r.refresh(input("好", env: env, stage: StageSnapshot(kind: .answer, since: env.now, target: .answer("a"))).context)
        #expect(r.shown?.mode == .reply)
        #expect(r.shown?.choices.map(\.mode).contains(.reply) == true)
    }

    @Test func taskShowsBothPlacesWhenBothAgentsAreAvailable() async {
        let (r, env, _) = make([.task: 0.9, .note: 0.1], place: [.phone: 0.2, .computer: 0.8])
        await r.refresh(input("在我电脑上跑测试", env: env, phone: true, computer: true).context)
        #expect(r.shown?.mode == .task && r.shown?.place == .computer)
        let tasks = r.shown?.choices.filter { $0.mode == .task }
        #expect(tasks?.map(\.place) == [.phone, .computer])
        // 只有手机、模型却想去电脑（round 5）：本机做，模式词说 phone；Change 菜单仍列 Task · computer（选了就排队等配对）。
        await r.refresh(input("帮我调研一下康冠科技，形成一份报告", env: env, phone: true, computer: false).context)
        #expect(r.shown?.mode == .task && r.shown?.place == .phone && r.shown?.route == .phoneUnpaired)
        #expect(r.shown?.choices.filter { $0.mode == .task }.map(\.place) == [.phone, .computer])
        // 只有手机、模型也想用手机：只有一行
        r.decider = FixedDecider(mode: [.task: 0.9, .note: 0.1], place: [.phone: 0.9, .computer: 0.1])
        await r.refresh(input("帮我整理周报", env: env, phone: true, computer: false).context)
        #expect(r.shown?.choices.filter { $0.mode == .task }.map(\.place) == [.phone])
    }

    /// Cold launch (Action Button, first sentence): a send while Jev is still loading waits for it (`settleBeforeSend`) and drops the
    /// rules decision cached meanwhile, so the research request starts as a task instead of being kept as a note.
    @Test func aSendWhileJevLoadsWaitsForItAndDecidesAgain() async {
        let d = LoadingDecider()
        let env = FakeEnv()
        let r = IntentRouter(decider: d, log: tmpLog(), changeWindow: 5, debounce: 0.01)
        r.env = env
        let text = "帮我调研一下康冠科技，形成一份报告"
        await r.refresh(input(text, env: env, phone: true, computer: false).context)
        #expect(r.shown?.source == .rules)
        r.settleBeforeSend = { d.ready = true }          // the model finishes loading during the wait
        let o = await r.send(input(text, env: env, phone: true, computer: false))
        #expect(o.kind == .task(.phoneUnpaired) && env.taskCalls.count == 1 && env.calls.allSatisfy { !$0.hasPrefix("keep:") })
    }

    /// Round 5, second root cause: text typed while Jev was loading kept the rules' decision (Keep) after Jev was ready. The app drops the
    /// cached decision when the engine changes state (`NoteSession.intentEngineChanged` on `IntentEngine.stateDidChange` -> `invalidate`).
    @Test func aDecisionCachedFromTheRulesIsDroppedWhenJevBecomesReady() async {
        let d = LoadingDecider()
        let env = FakeEnv()
        let r = IntentRouter(decider: d, log: tmpLog(), changeWindow: 5, debounce: 0.01)
        r.env = env
        let text = "帮我调研一下康冠科技，形成一份报告"
        await r.refresh(input(text, env: env, phone: true, computer: false).context)
        #expect(r.shown?.source == .rules && r.shown?.mode != .task, "the rules alone do not start this task (below the threshold)")
        d.ready = true
        await r.refresh(input(text, env: env, phone: true, computer: false).context)
        #expect(r.shown?.source == .rules, "same text: the cached rules decision is still used (the bug, without the invalidation)")
        r.invalidate()
        await r.refresh(input(text, env: env, phone: true, computer: false).context)
        #expect(r.shown?.source == .jev && r.shown?.mode == .task && r.shown?.place == .phone && r.shown?.route == .phoneUnpaired)
        let o = await r.send(input(text, env: env, phone: true, computer: false))
        #expect(o.kind == .task(.phoneUnpaired) && env.taskCalls.count == 1 && env.calls.allSatisfy { !$0.hasPrefix("keep:") })
    }

    @Test func researchWithNoComputerRunsOnThePhoneAndChangeCanStillQueueIt() async {
        // The owner's case (2026-12-04): Jev says task p 0.999, where = computer; no computer is paired.
        let (r, env, _) = make([.task: 0.999, .chat: 0.001], place: [.phone: 0.01, .computer: 0.99])
        let inp = input("帮我调研一下康冠科技，形成一份报告", env: env, phone: true, computer: false)
        let o = await r.send(inp)
        #expect(o.mode == .task && o.kind == .task(.phoneUnpaired) && o.place == .phone)
        #expect(env.taskCalls.count == 1 && env.taskCalls[0].1 == .phone)
        // Manual Task · computer from the menu: honoured, queued for pairing, never silently run here.
        let again = input("帮我调研一下康冠科技，形成一份报告", env: env, phone: true, computer: false)
        r.choose(ModeChoice(mode: .task, place: .computer), for: again.context)
        let q = await r.send(again)
        #expect(q.kind == .task(.queuedForPairing) && env.taskCalls.last?.1 == .computer)
    }

    @Test func sendUsesTheDisplayedDecisionForTheSameContextAndAsksAgainForANewOne() async {
        let (r, env, _) = make([.note: 0.9, .chat: 0.1])
        let shownInput = input("same text", env: env)
        await r.refresh(shownInput.context)                          // 模式词显示 note
        r.decider = FixedDecider(mode: [.chat: 0.9, .note: 0.1])       // 之后模型“改了主意”
        #expect(r.peek(shownInput.context).resolved.mode == .note)      // 同一上下文：所见即所得
        _ = await r.send(shownInput)
        #expect(env.calls == ["keep:same text"])
        // 文字变了（模式词还没来得及更新）：重新判别
        let o = await r.send(input("changed text", env: env))
        #expect(env.calls.last == "chat:changed text" && o.mode == .chat)
    }

    @Test func peekFallsBackToRulesWhenNothingIsCached() async {
        let (r, env, _) = make([.note: 0.9, .chat: 0.1])
        let p = r.peek(input("明早八点提醒我交报告", env: env).context)
        #expect(p.decision.source == .rules && p.resolved.mode == .remind)
    }

    @Test func inputClearedDropsTheManualChoiceAndTheWord() async {
        let (r, env, _) = make([.chat: 0.9, .note: 0.1])
        let inp = input("abc", env: env)
        r.choose(ModeChoice(mode: .note), for: inp.context)
        #expect(r.manual != nil && r.shown != nil)
        r.inputCleared()
        #expect(r.manual == nil && r.shown == nil)
    }

    @Test func refreshSoonDebouncesAndShowsRulesFirst() async throws {
        let (r, env, _) = make([.chat: 0.9, .note: 0.1])
        var text = "a"
        r.refreshSoon { input(text, env: env).context }
        #expect(r.shown != nil)                       // 立刻有一个（规则）
        text = "ab"
        r.refreshSoon { input(text, env: env).context }
        try await Task.sleep(for: .milliseconds(150))
        #expect(r.shown?.mode == .chat && r.shown?.source == .jev)
        #expect(r.shown?.body.hasSuffix("msg=ab") == true)
    }

    // MARK: 附件文字

    @Test func mediaContextIsTextOnlyAndBounded() {
        let big = MediaSignals(ocr: String(repeating: "x", count: 5000), scene: [.document])
        let i = SendInput(context: ContextInput(attachments: [AttachmentSignal(kind: .link, link: "example.com · Hi"),
                                                              AttachmentSignal(kind: .image, signals: big),
                                                              AttachmentSignal(kind: .video, signals: nil)], text: "t"))
        let c = IntentRouter.mediaContext(i)
        #expect(c != nil && c!.count <= 2000)
        #expect(c!.contains("image 2 (document)") && c!.contains("link 1: example.com · Hi"))
        #expect(IntentRouter.mediaContext(SendInput(context: ContextInput(text: "t"))) == nil)
    }
}
