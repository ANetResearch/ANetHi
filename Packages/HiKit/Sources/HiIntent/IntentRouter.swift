import Foundation
import HiCore
import Observation

// 公开 API（规格 §8.3、§8.4、§8.5、§9）：把判别核心接到“做事”上。
//   IntentEnvironment   路由要做的每一件事（记下 / 提醒 / 回忆 / 对话 / 任务 / 回复 / App 命令）的接口；App 里由 `NoteSession` 实现，测试里放替身。
//   IntentRouter        @MainActor 的状态与流程：
//       refresh / refreshSoon   输入变化后 250 ms 更新输入框里的“模式词”（`shown`）：规则立刻、Jev 就绪后换成 Jev；
//       peek(_:)                同步给出此刻会用的判定（已有同一上下文的模型判定就用它，否则规则）：发送瞬间决定键盘去留；
//       send(_:)                按 `IntentPolicy` 决定模式并执行（手选永远赢），产出 `IntentOutcome`（Trace 说什么、能不能撤）；
//       change(to:)             发送后 5 秒内的 `Change`：撤销上一个动作（可逆时），记入纠正日志，再按新模式执行；
//       recordManualChange      发送前手改模式词：记入纠正日志；
//       resetLearning           设置 > 隐私 > Reset intent learning。
//   ModeChoice          菜单里的一行（模式 + task 的去向），固定次序（menuOrder），三处菜单共用。
// 没有任何 UI 依赖：测试用替身环境覆盖每个模式、Change / 撤销与纠正日志。

public typealias UndoAction = @MainActor () async -> Bool

/// 提醒通知的结果（`remind` 找到时间时才会调用）。
public enum ReminderSchedule: Sendable, Equatable {
    case scheduled
    /// The words asked for an alarm (`ReminderTime.asksForAlarm`) and an alarm is set (AlarmKit): it rings like the Clock app's.
    case alarm
    /// An alarm was asked for but Hi may not set alarms (denied in Settings): a notification is set instead. Said honestly.
    case alarmOff
    /// 用户没有允许通知：待办照样记下，只是不会响。要如实说。
    case denied
    case failed
}

public enum FailReason: Sendable, Equatable {
    /// 没存上（磁盘 / 库出错）：文字放回输入框。
    case save
    /// 没有任何 agent 可用（本机没配置模型，也没有配对的电脑）。
    case noAgent
    /// 想回答 agent 的问题，但这次运行已经不在等了。
    case answer
    /// 回复要补充的那条已经不在了。
    case noTarget
}

@MainActor
public protocol IntentEnvironment: AnyObject {
    var now: Date { get }
    var calendar: Calendar { get }

    // note / remind
    /// 记下（today's Keep）。成功返回条 id；失败 nil。
    func keep(text: String, attachments: [Attachment]) async -> String?
    func deleteKept(_ id: String)
    /// 把这条标成待办（批注“To-do · 时间”）。
    func markTodo(_ id: String, text: String, due: ReminderDue?)
    func scheduleReminder(id: String, text: String, due: ReminderDue) async -> ReminderSchedule
    func cancelReminder(id: String)
    /// Keep something said that is already saved (round 6: a voice memory holds the recording and its transcript): it is the note,
    /// so nothing is written again. Returns its id; nil = it is gone (deleted meanwhile).
    func keepSaid(_ source: String, text: String) async -> String?
    /// Undo Keep / Remind for something said: the saved memory stays (it holds the recording); only what Keep / Remind added to it
    /// goes (the to-do mark). The reminder itself is cancelled separately (`cancelReminder`).
    func unkeepSaid(_ id: String)

    // recall / chat
    /// 问记忆（`NoteSession.ask`）；`context` = 附件的 OCR / 场景文字。返回回答 id（用于撤销）。
    func recall(_ question: String, context: String?) async -> String?
    /// 对话回答：同一个模型客户端与隐私脱敏，不检索记忆、不写笔记。返回回答 id。
    func chat(_ message: String, context: String?) async -> String?
    /// 停止并撤掉一个回答（Ask：取消流并删除那条；chat：取消流并清出 Stage）。
    func cancelAnswer(_ id: String)

    // task
    func startTask(_ text: String, place: TaskPlace, context: String?) -> String?
    func cancelTask(_ id: String) async -> Bool

    // reply
    func answerRun(_ id: String, _ text: String) async -> Bool
    /// 给在做 / 暂停着的运行一条新指示（redirect，文档 17 §4 `steer`）：在下一个回合边界交给它，暂停着的同时继续。false = 运行已经结束或不存在。
    func redirectRun(_ id: String, _ text: String) async -> Bool
    /// 把审批带到前台，Approve / Deny 按 `preselect` 预选；用户仍要自己点。`said` = 用户这句话（审批下面复述一遍，说明还没执行）。
    func focusApproval(_ id: String, preselect: AffirmLabel?, said: String)
    /// 在刚记下的那条后面补一行（同 id）。返回撤销（还原原文）；那条不在了返回 nil。
    func amendNote(_ id: String, appending text: String) -> UndoAction?

    // app
    /// 执行一条 App 命令（语言 / 打开页面 / 搜索）。`undoLast` / `deleteLastKept` 由路由自己处理。
    func perform(_ command: AppCommand) -> Bool
}

public extension IntentEnvironment {
    /// Default for environments without saved speech (tests, fixtures): keep the words as a new note.
    func keepSaid(_ source: String, text: String) async -> String? { await keep(text: text, attachments: []) }
    func unkeepSaid(_ id: String) { deleteKept(id) }
}

/// 菜单里的一行：模式（task 带去向）。`id` 稳定，供 UI 与测试用。
public struct ModeChoice: Identifiable, Sendable, Equatable {
    public var mode: IntentMode
    public var place: TaskPlace?
    public var id: String { mode.rawValue + (place.map { "." + $0.rawValue } ?? "") }
    public var manual: ManualIntent { ManualIntent(mode: mode, place: place) }

    public init(mode: IntentMode, place: TaskPlace? = nil) {
        self.mode = mode
        self.place = mode == .task ? place : nil
    }
}

/// 输入框里的“模式词”：当前会做什么，以及菜单（固定次序）。
public struct ShownMode: Sendable, Equatable {
    public var mode: IntentMode
    public var place: TaskPlace?
    public var isManual: Bool
    public var isGuess: Bool
    /// 策略自己（不含手选）会选的模式；纠正日志的 predicted。
    public var predicted: IntentMode
    public var choices: [ModeChoice]
    /// 这次判别的上下文 body（与发送时比对是否过期）。
    public var body: String
    public var source: DecisionSource
    public var route: TaskRoute?

    public var current: ModeChoice { ModeChoice(mode: mode, place: place) }
}

public struct IntentOutcome: Identifiable, Sendable, Equatable {
    public enum ReminderState: Sendable, Equatable {
        /// 通知已排好。
        case scheduled(Date)
        /// An alarm is set (the words asked for one, and Hi may set alarms).
        case alarm(Date)
        /// An alarm was asked for but alarms are off for Hi: a notification is set instead.
        case alarmOff(Date)
        /// 找到时间但通知被关了。
        case notificationsOff(Date)
        /// 找到时间，排程失败。
        case failed(Date)
        /// 没有时间：只是待办。
        case noTime
    }

    public enum Kind: Sendable, Equatable {
        case kept
        case todo(ReminderState)
        case asking
        case answering
        case task(TaskRoute)
        case approval(AffirmLabel?)
        case answered
        /// 回复交给了在做的运行（改方向）：它在下一步之前读到。
        case redirected
        case followUp(chat: Bool)
        case amended
        case command(AppCommand)
        /// app 模式但不是命令：当作对话回答了。
        case notCommand
        case undone
        case nothingToUndo
        case failed(FailReason)
    }

    public let id: UUID
    public var mode: IntentMode
    public var kind: Kind
    /// 策略自己会选的模式（手选时与 `mode` 可能不同）。
    public var predicted: IntentMode
    public var isManual: Bool
    public var at: Date
    /// 判别的 body（纠正日志里记的就是它：不含任何附件原图）。
    public var body: String
    /// 记下的那条（Trace 点按可打开）。
    public var noteID: String?
    /// 能撤销（`Change` 才会先撤再做）。
    public var undoable: Bool
    /// 没有流条目的结果（chat、命令…）在 5 秒窗口之后仍作为 Trace 那一行留着，直到下一次发送。
    public var persists: Bool
    public var place: TaskPlace?
    /// Remind: the duration as said ("in 30 seconds" = 30), so the receipt says "In 30 seconds" rather than a clock time.
    public var reminderAfter: TimeInterval?

    public var failed: Bool { if case .failed = kind { true } else { false } }

    public init(id: UUID = UUID(), mode: IntentMode, kind: Kind, predicted: IntentMode, isManual: Bool, at: Date, body: String, noteID: String? = nil,
                undoable: Bool = false, persists: Bool = false, place: TaskPlace? = nil) {
        self.id = id; self.mode = mode; self.kind = kind; self.predicted = predicted; self.isManual = isManual; self.at = at
        self.body = body; self.noteID = noteID; self.undoable = undoable; self.persists = persists; self.place = place
    }
}

/// 一次发送的原料（文字在 `context.text`）。`Change` 用同一份重新执行。
public struct SendInput: Sendable, Equatable {
    public var context: ContextInput
    public var attachments: [Attachment]
    /// Something said that is already saved (round 6: the voice memory the words came from). Keep and Remind use it as the kept
    /// item (`keepSaid`), so the recording stays with what was made; nil = typed.
    public var source: String?

    public init(context: ContextInput, attachments: [Attachment] = [], source: String? = nil) {
        self.context = context
        self.attachments = attachments
        self.source = source
    }

    public var text: String { context.text }
}

public struct Resolution: Sendable {
    public var context: DecisionContext
    public var decision: IntentDecision
    public var resolved: ResolvedIntent
    public var shown: ShownMode
}

@MainActor @Observable
public final class IntentRouter {
    /// 当前输入框要显示的模式词。
    public private(set) var shown: ShownMode?
    /// 最近一次发送的结果；发送前清空由下一次 `send` 覆盖。
    public private(set) var outcome: IntentOutcome?
    /// 发送后的 `Change` 窗口开着。
    public private(set) var changeOpen = false
    /// 发送后 `Change` 菜单的内容：发送时那份上下文的模式列表（固定次序）。
    public private(set) var changeChoices: [ModeChoice] = []
    /// 手选（模式词菜单）；`nil` = 用预测。
    public private(set) var manual: ManualIntent?
    public private(set) var last: SendRecord?
    public private(set) var lastKept: KeptNote?

    @ObservationIgnored public weak var env: (any IntentEnvironment)?
    @ObservationIgnored public var decider: any IntentDecider
    @ObservationIgnored public let rules: RulesDecider
    @ObservationIgnored public var policy: @Sendable () -> IntentPolicy
    @ObservationIgnored public let log: CorrectionLog
    @ObservationIgnored public var changeWindow: TimeInterval
    @ObservationIgnored public var debounce: TimeInterval
    @ObservationIgnored private var cached: (body: String, decision: IntentDecision)?
    @ObservationIgnored private var lastUndo: UndoAction?
    @ObservationIgnored private var lastInput: SendInput?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var windowTask: Task<Void, Never>?

    public init(decider: any IntentDecider, rules: RulesDecider = RulesDecider(), log: CorrectionLog,
                policy: @escaping @Sendable () -> IntentPolicy = { IntentPolicy() },
                changeWindow: TimeInterval = 5, debounce: TimeInterval = 0.25) {
        self.decider = decider
        self.rules = rules
        self.log = log
        self.policy = policy
        self.changeWindow = changeWindow
        self.debounce = debounce
    }

    // MARK: 判别与模式词

    /// 同步：此刻会用的判定。同一上下文已有判别结果（`refresh` 缓存）就用它，否则只用规则。输入框更新与发送瞬间的键盘去留都用它。
    public func peek(_ input: ContextInput) -> Resolution {
        let ctx = DecisionContextBuilder.build(input)
        if let c = cached, c.body == ctx.body { return resolution(ctx, c.decision, manual: manual) }
        return resolution(ctx, rules.decideSync(ctx), manual: manual)
    }

    /// 异步：缓存里有同一上下文的判定就用它；否则 Jev 就绪走 Jev，否则规则（`decider` 自己选），并缓存。
    public func resolve(_ input: ContextInput) async -> Resolution {
        await resolve(input, manual: manual)
    }

    /// `manual` 在调用时就定下来（发送中途输入框清空会让 `self.manual` 失效，不能影响这一次）。
    func resolve(_ input: ContextInput, manual m: ManualIntent?) async -> Resolution {
        let ctx = DecisionContextBuilder.build(input)
        if let c = cached, c.body == ctx.body { return resolution(ctx, c.decision, manual: m) }
        let d = await decider.decide(ctx)
        cached = (ctx.body, d)
        return resolution(ctx, d, manual: m)
    }

    private func resolution(_ ctx: DecisionContext, _ d: IntentDecision, manual m: ManualIntent?) -> Resolution {
        let r = policy().resolve(decision: d, context: ctx, bias: log.currentBias(), manual: m)
        return Resolution(context: ctx, decision: d, resolved: r, shown: Self.shownMode(ctx: ctx, decision: d, resolved: r))
    }

    /// 菜单的固定次序（规格 §12 UX 复审：不按概率排）：每次都在同一个位置，手指记得住；当前模式在菜单里打勾。
    public static let menuOrder: [IntentMode] = [.note, .remind, .recall, .chat, .task, .reply, .app]

    /// 菜单（固定次序）与模式词。task 带去向；两个去向都能用时多给一行（本机在前）。reply 在 Stage 空着时不列。
    static func shownMode(ctx: DecisionContext, decision: IntentDecision, resolved: ResolvedIntent) -> ShownMode {
        var choices: [ModeChoice] = []
        let taskPlace: TaskPlace = {
            switch resolved.route {
            case .phone, .phoneUnpaired: .phone
            case .computer, .queuedForPairing: .computer
            case .unavailable, nil: ctx.agents == .computer ? .computer : (decision.place.top == .computer && ctx.agents.computerCapable ? .computer : .phone)
            }
        }()
        for m in menuOrder {
            if m == .reply, ctx.stage == .empty { continue }
            if m == .task {
                // 两个去向都列：两边都能用；或者模型想去电脑、没配对而改在本机做（Change 仍可选 Task · computer，它会排队等配对）。
                if ctx.agents == .both || resolved.route == .phoneUnpaired {
                    choices.append(ModeChoice(mode: .task, place: .phone))
                    choices.append(ModeChoice(mode: .task, place: .computer))
                } else {
                    choices.append(ModeChoice(mode: .task, place: taskPlace))
                }
            } else {
                choices.append(ModeChoice(mode: m))
            }
        }
        let place: TaskPlace? = resolved.mode == .task ? taskPlace : nil
        return ShownMode(mode: resolved.mode, place: place, isManual: resolved.isManual, isGuess: resolved.isGuess, predicted: resolved.predicted,
                         choices: choices, body: ctx.body, source: decision.source, route: resolved.route)
    }

    public func refresh(_ input: ContextInput) async {
        let r = await resolve(input)
        if shown != r.shown { shown = r.shown }
    }

    /// 偏置变了（重置学习）等：丢掉缓存的判定。
    public func invalidate() { cached = nil }

    /// 输入停下 `debounce` 秒后更新模式词；第一次（还没有模式词）立刻用规则给一个。
    public func refreshSoon(_ make: @escaping @MainActor () -> ContextInput) {
        refreshTask?.cancel()
        if shown == nil { shown = peek(make()).shown }
        let wait = debounce
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            await self.refresh(make())
        }
    }

    /// 草稿清空（且没有附件）：手选失效，模式词回到“空输入”的样子。
    public func inputCleared() {
        manual = nil
        refreshTask?.cancel()
        shown = nil
    }

    // MARK: 手选（发送前）

    /// 用户在模式词菜单里选了一个。与此刻的预测不同则记入纠正日志。
    public func choose(_ choice: ModeChoice, for input: ContextInput) {
        var s = shown ?? peek(input).shown
        let body = DecisionContextBuilder.build(input).body
        manual = choice.manual
        try? log.record(body: body, predicted: s.predicted, chosen: choice.mode)
        // 立刻把词换成手选的（预测、菜单不动）；250 ms 后的刷新会带着手选重新判别一次。
        s.mode = choice.mode
        s.place = choice.mode == .task ? choice.place : nil
        s.isManual = true
        s.isGuess = false
        shown = s
        refreshSoon { input }
    }

    /// Sets the mode word like `choose`, but is not a correction: nothing goes into the correction log (so it never trains the
    /// router) and the caller fires no selection haptic. For the app setting the mode on the owner's behalf, e.g. tapping a
    /// conversation card presets Chat (doc 31 1.5).
    public func preset(_ choice: ModeChoice, for input: ContextInput) {
        var s = shown ?? peek(input).shown
        manual = choice.manual
        s.mode = choice.mode
        s.place = choice.mode == .task ? choice.place : nil
        s.isManual = true
        s.isGuess = false
        shown = s
        refreshSoon { input }
    }

    public func clearManual() { manual = nil }

    // MARK: 发送

    /// Waits, at most briefly, for a model that is still loading before a send (cold launch, Action Button: the first sentence
    /// must be judged by Jev, not by the rules). nil = no waiting. Set by the app (`IntentEngine.settle`).
    @ObservationIgnored public var settleBeforeSend: (@Sendable () async -> Void)?

    /// Before a send: let the model finish loading, then forget a decision the rules made meanwhile so the send decides again.
    private func settleForSend() async {
        guard let settle = settleBeforeSend else { return }
        await settle()
        if cached?.decision.source == .rules { cached = nil }
    }


    /// Something said, not the draft ("Ask Hi", round 5): judged with no hand-picked mode, because a mode picked for the draft being
    /// typed is not a choice about what was just said. The draft's own choice (`manual`) and mode word (`shown`) are left as they are.
    public func resolveSaid(_ input: ContextInput) async -> Resolution {
        await resolve(input, manual: nil)
    }

    /// Sends something said (see `resolveSaid`) without touching the draft's hand-picked mode or its mode word.
    @discardableResult
    public func sendSaid(_ input: SendInput) async -> IntentOutcome {
        await settleForSend()
        let r = await resolve(input.context, manual: nil)
        changeChoices = r.shown.choices
        return await execute(input, r.resolved, r.context)
    }

    /// 按（已显示的）模式词发送：同一上下文已有判定就直接用（所见即所得），否则当场判别。手选永远赢。
    @discardableResult
    public func send(_ input: SendInput, manual forced: ManualIntent? = nil) async -> IntentOutcome {
        await settleForSend()
        let r = await resolve(input.context, manual: forced ?? manual)
        changeChoices = r.shown.choices
        refreshTask?.cancel()
        let o = await execute(input, r.resolved, r.context)
        manual = nil
        shown = nil
        return o
    }

    private func execute(_ input: SendInput, _ resolved: ResolvedIntent, _ ctx: DecisionContext) async -> IntentOutcome {
        guard let env else { return finish(input, resolved, ctx, .failed(.save), noteID: nil, undo: nil, persists: false) }
        let text = input.text
        let media = Self.mediaContext(input)
        let now = env.now
        switch resolved.mode {
        case .note:
            guard let id = await keep(input, env: env) else {
                return finish(input, resolved, ctx, .failed(.save), noteID: nil, undo: nil, persists: false)
            }
            lastKept = KeptNote(id: id, at: now)
            let said = input.source != nil
            return finish(input, resolved, ctx, .kept, noteID: id, undo: { [weak self] in
                if said { env.unkeepSaid(id) } else { env.deleteKept(id) }
                self?.forgetKept(id); return true
            }, persists: false)

        case .remind:
            guard let id = await keep(input, env: env) else {
                return finish(input, resolved, ctx, .failed(.save), noteID: nil, undo: nil, persists: false)
            }
            lastKept = KeptNote(id: id, at: now)
            let due = ReminderTime.parse(text, now: now, calendar: env.calendar)
            env.markTodo(id, text: text, due: due)
            var state = IntentOutcome.ReminderState.noTime
            if let due {
                switch await env.scheduleReminder(id: id, text: text, due: due) {
                case .scheduled: state = .scheduled(due.date)
                case .alarm: state = .alarm(due.date)
                case .alarmOff: state = .alarmOff(due.date)
                case .denied: state = .notificationsOff(due.date)
                case .failed: state = .failed(due.date)
                }
            }
            let said = input.source != nil
            return finish(input, resolved, ctx, .todo(state), noteID: id, undo: { [weak self] in
                env.cancelReminder(id: id)
                if said { env.unkeepSaid(id) } else { env.deleteKept(id) }
                self?.forgetKept(id); return true
            }, persists: false, reminderAfter: due?.after)

        case .recall:
            guard let id = await env.recall(text, context: media) else {
                return finish(input, resolved, ctx, .failed(.save), noteID: nil, undo: nil, persists: false)
            }
            return finish(input, resolved, ctx, .asking, noteID: nil, undo: { env.cancelAnswer(id); return true }, persists: false)

        case .chat:
            return await runChat(input, resolved, ctx, env: env, media: media, kind: .answering)

        case .task:
            let route = resolved.route ?? .unavailable
            let place: TaskPlace
            switch route {
            case .phone, .phoneUnpaired: place = .phone
            case .computer, .queuedForPairing: place = .computer
            case .unavailable:
                return finish(input, resolved, ctx, .failed(.noAgent), noteID: nil, undo: nil, persists: false)
            }
            guard let id = env.startTask(text, place: place, context: media) else {
                return finish(input, resolved, ctx, .failed(.noAgent), noteID: nil, undo: nil, persists: false)
            }
            return finish(input, resolved, ctx, .task(route), noteID: nil, undo: { await env.cancelTask(id) }, persists: true, place: place)

        case .reply:
            return await runReply(input, resolved, ctx, env: env, media: media)

        case .app:
            return await runApp(input, resolved, ctx, env: env, media: media)
        }
    }

    private func runChat(_ input: SendInput, _ resolved: ResolvedIntent, _ ctx: DecisionContext, env: any IntentEnvironment, media: String?, kind: IntentOutcome.Kind) async -> IntentOutcome {
        guard let id = await env.chat(input.text, context: media) else {
            return finish(input, resolved, ctx, .failed(.save), noteID: nil, undo: nil, persists: false)
        }
        return finish(input, resolved, ctx, kind, noteID: nil, undo: { env.cancelAnswer(id); return true }, persists: true)
    }

    private func runReply(_ input: SendInput, _ resolved: ResolvedIntent, _ ctx: DecisionContext, env: any IntentEnvironment, media: String?) async -> IntentOutcome {
        switch input.context.stage.target {
        case .approval(let id):
            env.focusApproval(id, preselect: resolved.affirmPreselect, said: input.text)
            return finish(input, resolved, ctx, .approval(resolved.affirmPreselect), noteID: nil, undo: nil, persists: true)
        case .agentAsk(let id):
            guard await env.answerRun(id, input.text) else {
                return finish(input, resolved, ctx, .failed(.answer), noteID: nil, undo: nil, persists: false)
            }
            return finish(input, resolved, ctx, .answered, noteID: nil, undo: nil, persists: true)
        case .run(let id):
            guard await env.redirectRun(id, input.text) else {
                return finish(input, resolved, ctx, .failed(.answer), noteID: nil, undo: nil, persists: false)
            }
            return finish(input, resolved, ctx, .redirected, noteID: nil, undo: nil, persists: true)
        case .answer:
            guard let id = await env.recall(input.text, context: media) else {
                return finish(input, resolved, ctx, .failed(.save), noteID: nil, undo: nil, persists: false)
            }
            return finish(input, resolved, ctx, .followUp(chat: false), noteID: nil, undo: { env.cancelAnswer(id); return true }, persists: false)
        case .chat:
            return await runChat(input, resolved, ctx, env: env, media: media, kind: .followUp(chat: true))
        case .note(let nid):
            guard let undo = env.amendNote(nid, appending: input.text) else {
                return finish(input, resolved, ctx, .failed(.noTarget), noteID: nil, undo: nil, persists: false)
            }
            lastKept = KeptNote(id: nid, at: env.now)
            return finish(input, resolved, ctx, .amended, noteID: nid, undo: undo, persists: false)
        case nil:
            // 没有对象（策略已把 stage = none 的 reply 降为 chat；走到这里说明 Stage 在判别后变了）：当对话处理。
            return await runChat(input, resolved, ctx, env: env, media: media, kind: .answering)
        }
    }

    private func runApp(_ input: SendInput, _ resolved: ResolvedIntent, _ ctx: DecisionContext, env: any IntentEnvironment, media: String?) async -> IntentOutcome {
        guard let cmd = AppCommandParser.parse(input.text) else {
            return await runChat(input, resolved, ctx, env: env, media: media, kind: .notCommand)
        }
        switch cmd {
        case .undoLast:
            if let undo = lastUndo, outcome?.undoable == true {
                let ok = await undo()
                lastUndo = nil
                return finish(input, resolved, ctx, ok ? .undone : .nothingToUndo, noteID: nil, undo: nil, persists: true)
            }
            return finish(input, resolved, ctx, .nothingToUndo, noteID: nil, undo: nil, persists: true)
        case .deleteLastKept:
            guard let k = lastKept else { return finish(input, resolved, ctx, .nothingToUndo, noteID: nil, undo: nil, persists: true) }
            env.cancelReminder(id: k.id)
            env.deleteKept(k.id)
            lastKept = nil
            return finish(input, resolved, ctx, .command(cmd), noteID: nil, undo: nil, persists: true)
        default:
            let ok = env.perform(cmd)
            return finish(input, resolved, ctx, ok ? .command(cmd) : .notCommand, noteID: nil, undo: nil, persists: true)
        }
    }

    private func forgetKept(_ id: String) { if lastKept?.id == id { lastKept = nil } }

    /// Keep / Remind: something said and already saved is the kept item itself (`keepSaid`); typed words are written as a new note.
    private func keep(_ input: SendInput, env: any IntentEnvironment) async -> String? {
        if let source = input.source { return await env.keepSaid(source, text: input.text) }
        return await env.keep(text: input.text, attachments: input.attachments)
    }

    private func finish(_ input: SendInput, _ resolved: ResolvedIntent, _ ctx: DecisionContext, _ kind: IntentOutcome.Kind,
                        noteID: String?, undo: UndoAction?, persists: Bool, place: TaskPlace? = nil, reminderAfter: TimeInterval? = nil) -> IntentOutcome {
        let now = env?.now ?? Date()
        var o = IntentOutcome(id: UUID(), mode: resolved.mode, kind: kind, predicted: resolved.predicted, isManual: resolved.isManual, at: now,
                              body: ctx.body, noteID: noteID, undoable: undo != nil, persists: persists, place: place)
        o.reminderAfter = reminderAfter
        outcome = o
        lastUndo = undo
        lastInput = input
        if !o.failed {
            // 记下 `last`：用的是实际执行的模式（app 不是命令时算 chat）。
            let m: IntentMode = { if case .notCommand = kind { .chat } else { resolved.mode } }()
            last = SendRecord(mode: m, at: now)
            openChangeWindow(for: o.id)
        } else {
            changeOpen = false
        }
        return o
    }

    /// `Change` 菜单开着：窗口不按时关（菜单不能在手指下消失）。菜单关上（没有选）：从那一刻起再留 `changeGrace` 秒。
    public func holdChangeWindow(_ hold: Bool) {
        guard changeOpen, let id = outcome?.id else { return }
        windowTask?.cancel()
        if !hold { openChangeWindow(for: id, wait: changeGrace) }
    }

    /// 菜单关上之后 `Change` 还留着的时间。
    @ObservationIgnored public var changeGrace: TimeInterval = 2

    private func openChangeWindow(for id: UUID, wait custom: TimeInterval? = nil) {
        windowTask?.cancel()
        changeOpen = true
        let wait = custom ?? changeWindow
        windowTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self, self.outcome?.id == id else { return }
            self.changeOpen = false
        }
    }

    // MARK: Change（发送后 5 秒内）

    /// 发送后改主意：先撤销上一个动作（可逆时），记入纠正日志，再按新模式用同一份输入执行。
    /// 选了和刚才一样的模式（task 则连去向一起）= 什么也不做，只关窗口。
    @discardableResult
    public func change(to choice: ModeChoice) async -> IntentOutcome? {
        guard changeOpen, let o = outcome, let input = lastInput, !o.failed else { return nil }
        if choice.mode == o.mode, choice.mode != .task || choice.place == o.place {
            changeOpen = false
            return o
        }
        try? log.record(body: o.body, predicted: o.mode, chosen: choice.mode)
        windowTask?.cancel()
        changeOpen = false
        if let undo = lastUndo { _ = await undo() }
        lastUndo = nil
        // 重新判别（带手选）：用发送时的上下文，Stage 已被撤销的动作清掉也不影响。
        let r = await resolve(input.context, manual: choice.manual)
        changeChoices = r.shown.choices
        shown = nil
        return await execute(input, r.resolved, r.context)
    }

    /// 窗口外的最后一次结果还能不能作为 Trace 那一行（chat 之类没有流条目的）。
    public var traceOutcome: IntentOutcome? {
        guard let o = outcome else { return nil }
        return changeOpen || o.persists ? o : nil
    }

    // MARK: 纠正日志

    /// 设置 > 隐私 > Reset intent learning：删日志并清零偏置。
    public func resetLearning() {
        log.reset()
        cached = nil
        shown = nil
    }

    // MARK: 附件文字（recall / chat / task 的上下文；从不带原图）

    /// OCR 与场景组成的文字上下文，最多 2000 个字符。没有时 nil。
    public static func mediaContext(_ input: SendInput) -> String? {
        var parts: [String] = []
        for (i, a) in input.context.attachments.enumerated() {
            var line = "\(a.kind.rawValue) \(i + 1)"
            if let link = a.link { parts.append("\(line): \(link)"); continue }
            guard let s = a.signals, !s.isEmpty else { continue }
            if !s.scene.isEmpty { line += " (" + s.scene.map(\.rawValue).joined(separator: ", ") + ")" }
            let body = ([s.ocr] + s.codes.map { "code: " + $0 }).filter { !$0.isEmpty }.joined(separator: "\n")
            parts.append(body.isEmpty ? line : line + ":\n" + body)
        }
        guard !parts.isEmpty else { return nil }
        return String(parts.joined(separator: "\n\n").prefix(2000))
    }
}
