import Foundation

// UX v4 Stage / Trace 的值类型（规格 1.2 / 4.3 / 4.5）。WP0 冻结；WP2 只改下面三个纯逻辑文件的函数体，不改这些类型的形状
// （要加字段：在 requests.md 提需求，或用带默认值的新字段并同步通知 WP0 负责人合并）。

/// 一句文案：V4 表里的 key + 参数（不是渲染好的字符串），语言实时切换时随之重算。
/// App 侧用 `V4.render(_:)` 渲染（`Session/V4Strings.swift`）。
public struct V4Sentence: Equatable, Sendable {
    public enum Table: String, Sendable { case home, menu, pages }
    public enum Arg: Equatable, Sendable { case int(Int), text(String) }
    public var table: Table
    public var key: String?
    public var args: [Arg]
    /// 引擎或用户给的原文（不翻译）。
    public var verbatim: String?

    public init(table: Table = .home, key: String? = nil, args: [Arg] = [], verbatim: String? = nil) {
        self.table = table; self.key = key; self.args = args; self.verbatim = verbatim
    }
    public static func home(_ key: String, _ args: Arg...) -> V4Sentence { V4Sentence(table: .home, key: key, args: args) }
    public static func menu(_ key: String, _ args: Arg...) -> V4Sentence { V4Sentence(table: .menu, key: key, args: args) }
    public static func pages(_ key: String, _ args: Arg...) -> V4Sentence { V4Sentence(table: .pages, key: key, args: args) }
    public static func text(_ s: String) -> V4Sentence { V4Sentence(verbatim: s) }
}

/// Trace 行最前面的图标种类（规格 2.7）。`lucideName` 是 Lucide 图标名；App 侧用 `LucideIcon.all[name]` 取图标。
public enum TraceGlyph: String, Sendable, CaseIterable {
    case voice, note, screenshot, photo, link, paste, tell, ask
    case taskQueued, taskRunning, taskDone, taskFailed, approval, offline, mic, sending
    /// 意图路由的结果行（规格 8.4）：提醒 / 对话 / App 命令。
    case remind, chat, command

    public var lucideName: String {
        switch self {
        case .voice: "audio-lines"
        case .note: "pen-line"
        case .screenshot: "scan-text"
        case .photo: "camera"
        case .link: "link"
        case .paste: "clipboard-paste"
        case .tell: "screen-share"
        case .ask: "circle-help"
        case .taskQueued: "circle-dashed"
        case .taskRunning: "loader-circle"
        case .taskDone: "circle-check"
        case .taskFailed: "circle-alert"
        case .approval: "shield-check"
        case .offline: "cloud-off"
        case .mic: "mic-off"
        case .sending: "loader-circle"
        case .remind: "bell"
        case .chat: "message-circle"
        case .command: "sliders-horizontal"
        }
    }
}

/// Home 上唯一的一行历史（Trace）。同一类回执 8 秒内合并（`TraceFormatter.coalesce`）。
public struct TraceItem: Equatable, Sendable, Identifiable {
    public var id: String
    /// 对应流 / 记忆条（Peek 抽屉打开它）；合并后是最新一条。
    public var entryID: String?
    public var glyph: TraceGlyph
    /// 已套好 `<Verb>: <body>` 的文案（key + 参数）；正文截断在渲染前由 `TraceFormatter.truncate` 做。
    public var text: V4Sentence
    public var at: Date
    /// 合并的条数（1 = 未合并）。
    public var count: Int
    /// 合并进来的所有条 id（Peek 列表）。
    public var mergedIDs: [String]

    public init(id: String, entryID: String? = nil, glyph: TraceGlyph, text: V4Sentence, at: Date, count: Int = 1, mergedIDs: [String] = []) {
        self.id = id; self.entryID = entryID; self.glyph = glyph; self.text = text; self.at = at; self.count = count; self.mergedIDs = mergedIDs
    }
}

public struct StageRecording: Equatable, Sendable {
    /// Round 7 (docs/design/ux-v4/36-round7.md, voice): listening -> understanding -> (the router acted: the hand-off).
    public enum Phase: String, Equatable, Sendable {
        /// Recording: the words grow.
        case listening
        /// Heard (it ended by itself, or Stop / release): the words are frozen and Hi is understanding them. The view waits 150 ms
        /// before it shows the looping animation, so a router that answers at once never flashes it.
        case understanding
    }
    /// Round 7: how this recording ends. `auto`: by itself when you are done (a tap; "Keep listening" is offered). `kept`: "Keep
    /// listening" was tapped, it runs until Stop. `held`: hold to talk, release ends it.
    public enum Ending: String, Equatable, Sendable { case auto, kept, held }

    public var isShowAndTell: Bool
    public var transcript: String
    /// 还没确定的最后一个词（Shimmer）。
    public var pendingTail: String
    public var elapsed: TimeInterval
    public var phase: Phase
    public var ending: Ending
    public init(isShowAndTell: Bool = false, transcript: String = "", pendingTail: String = "", elapsed: TimeInterval = 0,
                phase: Phase = .listening, ending: Ending = .kept) {
        self.isShowAndTell = isShowAndTell; self.transcript = transcript; self.pendingTail = pendingTail; self.elapsed = elapsed
        self.phase = phase; self.ending = ending
    }
}

public struct StageApproval: Equatable, Sendable, Identifiable {
    public var id: String
    public var sentence: String
    public var risk: Int
    public var agent: String?
    public var createdAt: Date
    public var expiresAt: Date?
    /// 队列里的位置（1 起）与总数（`1 of 3`）。
    public var position: Int
    public var count: Int
    public var requiresHold: Bool { risk >= 2 }
    public init(id: String, sentence: String, risk: Int = 0, agent: String? = nil, createdAt: Date, expiresAt: Date? = nil, position: Int = 1, count: Int = 1) {
        self.id = id; self.sentence = sentence; self.risk = risk; self.agent = agent; self.createdAt = createdAt
        self.expiresAt = expiresAt; self.position = position; self.count = count
    }
}

public struct StageAnswer: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// 1 搜索记忆 · 2 阅读 N 条 · 3 撰写（`thinking.1…3`）。
        case thinking(step: Int, notes: Int)
        case streaming
        case done
        case stopped
    }
    public var entryID: String?
    public var question: String
    public var text: String
    public var phase: Phase
    /// 按首次出现顺序的来源 id（标记 `[n]` 的编号来源）。
    public var citationIDs: [String]
    public var usedCount: Int
    public var redactedCount: Int
    public var blockedCount: Int
    /// 本地 / 离线答案：没有任何内容离开手机。
    public var isLocal: Bool
    public init(entryID: String? = nil, question: String, text: String = "", phase: Phase, citationIDs: [String] = [],
                usedCount: Int = 0, redactedCount: Int = 0, blockedCount: Int = 0, isLocal: Bool = false) {
        self.entryID = entryID; self.question = question; self.text = text; self.phase = phase; self.citationIDs = citationIDs
        self.usedCount = usedCount; self.redactedCount = redactedCount; self.blockedCount = blockedCount; self.isLocal = isLocal
    }
}

/// Stage 上的通知类占用者（失败 / 排队诚实 / 权限 / 任务草稿）。
public struct StageNotice: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case askOffline, askFailed, askNone, micDenied, cameraDenied, taskDraft, taskQueued, saveFailed, transcribeFailed, taskFailed, setup
        /// Hi asks the owner one short question, with 2-3 answers as actions (round 6: a photo sent without words). The composer stays
        /// open for any other answer. Generic: the title is the question, the detail what it is about, the actions the answers.
        case question
    }
    /// 一个动作按钮：文案 + 路由标识（WP2 解释；如 `retry` `pair` `openSettings` `send` `edit`）。
    public struct Action: Equatable, Sendable {
        public var title: V4Sentence
        public var id: String
        public init(title: V4Sentence, id: String) { self.title = title; self.id = id }
    }
    public var kind: Kind
    public var title: V4Sentence
    public var detail: V4Sentence?
    public var actions: [Action]
    public init(kind: Kind, title: V4Sentence, detail: V4Sentence? = nil, actions: [Action] = []) {
        self.kind = kind; self.title = title; self.detail = detail; self.actions = actions
    }
}

/// 本机 agent 的一次运行（意图规格 11）：用户的原话、当前唯一的一行步骤、结果。审批不在这里：审批是 `approval` 占用者，运行在它后面排队。
public struct StageRun: Equatable, Sendable, Identifiable {
    public enum Phase: Equatable, Sendable {
        /// 在跑（含等待模型）。
        case working
        /// 停在一个审批上（Stage 上现在是审批；运行在队列里）。
        case waiting
        /// agent 问了用户一个问题（`ask` 工具）：下一次发送就是回答。
        case asking(question: String)
        case done
        /// `reason` 是内核的原因码（`aborted` 之外的失败）；视图把它说成人话。
        case failed(reason: String?)
        /// 用户点了 Stop。
        case stopped
        /// 暂停（Live Activity 的 Pause，或系统卡片的 Cancel / 到期，D2）：停在检查点，Resume 继续。
        case paused
    }
    /// 任务 id（`NoteSession.startTask` 返回的那个）。
    public var id: String
    /// 用户的原话。
    public var task: String
    /// 当前这一步（`RunStepNames.sentence`）；`nil` = 还没有可说的。
    public var step: V4Sentence?
    public var phase: Phase
    /// 结果文字（`done`）。
    public var result: String
    /// 已经「记下」（Keep 之后只剩 Copy）。
    public var kept: Bool
    /// 这次运行自己用 `capture_note` 存下的笔记（调研报告，round 5）：完成时卡上是 Open（打开它）而不是 Keep。
    public var noteID: String?
    /// The app is still finding out whether the run saved a note (`done` only; a journal and vault read). The card offers neither Open nor
    /// Keep until it knows: Keep in that window would save the short answer as a second note next to the report.
    public var noteLookupPending: Bool
    public init(id: String, task: String, step: V4Sentence? = nil, phase: Phase = .working, result: String = "", kept: Bool = false, noteID: String? = nil,
                noteLookupPending: Bool = false) {
        self.id = id; self.task = task; self.step = step; self.phase = phase; self.result = result; self.kept = kept; self.noteID = noteID
        self.noteLookupPending = noteLookupPending
    }
    /// 还在进行（会被审批 / 录音挤到队列里，而不是被 Trace 取代）。
    public var isActive: Bool { switch phase { case .working, .waiting, .asking, .paused: true; default: false } }
}

/// Stage 的唯一占用者，优先级从高到低：recording > approval > answer = run > notice > greeting > none（规格 1.2）。
public enum StageOccupant: Equatable, Sendable {
    case none
    case greeting(V4Sentence)
    case notice(StageNotice)
    case answer(StageAnswer)
    case approval(StageApproval)
    case recording(StageRecording)
    case run(StageRun)

    /// 5 = recording … 0 = none。仲裁器比较它。
    public var rank: Int {
        switch self {
        case .recording: 5
        case .approval: 4
        case .answer, .run: 3
        case .notice: 2
        case .greeting: 1
        case .none: 0
        }
    }
}
