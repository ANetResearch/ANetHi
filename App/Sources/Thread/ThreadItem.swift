import Foundation
import HiCore

// UX v3 线程的值类型。`ThreadModel` 把 `StreamEntry` 投成 `[ThreadItem]`（一行 = 一个话轮）。
// Hi 的句子存 **key + 参数**（不是渲染好的字符串），所以语言实时切换时每句都跟着变（§10.2）。

/// Hi 的一句话（V3Thread 表 key，或引擎 / 用户给的原文）。
struct HiSentence: Equatable, Sendable {
    enum Arg: Equatable, Sendable { case int(Int), text(String) }
    var key: String?
    var args: [Arg] = []
    var verbatim: String?

    static func key(_ k: String, _ args: Arg...) -> HiSentence { HiSentence(key: k, args: args) }
    static func text(_ s: String) -> HiSentence { HiSentence(verbatim: s) }

    init(key: String? = nil, args: [Arg] = [], verbatim: String? = nil) { self.key = key; self.args = args; self.verbatim = verbatim }

    init(_ g: GreetingPolicy.Greeting) {
        self.init(key: g.key, args: g.args.map { a in switch a { case .int(let n): .int(n); case .text(let s): .text(s) } })
    }

    /// 视图渲染时调用（读 `LanguageModel`，所以随语言切换重算）。
    var rendered: String {
        _ = LanguageModel.shared.current
        if let verbatim { return verbatim }
        guard let key else { return "" }
        if args.isEmpty { return V3.thread(key) }
        let cv: [CVarArg] = args.map { a in switch a { case .int(let n): n; case .text(let s): s } }
        return V3.format(key, .thread, arguments: cv)
    }
}

/// 话轮里一句可点的文字动作。
struct HiAction: Equatable, Identifiable, Sendable {
    var id: String { command.token + "|" + (title.key ?? title.verbatim ?? "") }
    var title: HiSentence
    var secondary = false
    var underlined = true
    /// 按住确认（高风险 `Hold to allow`）。
    var hold = false
    var command: ThreadCommand

    init(_ titleKey: String, secondary: Bool = false, underlined: Bool = true, hold: Bool = false, _ command: ThreadCommand) {
        title = .key(titleKey); self.secondary = secondary; self.underlined = underlined; self.hold = hold; self.command = command
    }
}

/// 话轮动作的语义（`ThreadActions` 执行）。
enum ThreadCommand: Equatable, Sendable {
    case undoDelete(String)
    case undoSetting(eventID: String, key: String, from: String, to: String)
    case retryVoice(String)
    case retrySave(String)
    case pairNow
    case sendTask(String)
    case editTask(String)
    case sendAllQueued
    case review
    case openTasks
    case openMemory
    case allow(String)
    case deny(String)
    case retryAsk(String)
    case turnOnCloud
    case openResult(String)
    case dismissTask(String)
    case retryTask(String)
    case askWithoutMemory(String)
    case openSettings
    case permAllow(String)
    case permNotNow(String)
    case switchLanguage
    case collapseDigest(String)
    case toggleSent(String)
    case moreFromMemories(String)
    case none

    var token: String {
        switch self {
        case .undoDelete(let s): "undoDelete\(s)"
        case .undoSetting(let e, _, _, _): "undoSetting\(e)"
        case .retryVoice(let s): "retryVoice\(s)"
        case .retrySave(let s): "retrySave\(s)"
        case .pairNow: "pair"
        case .sendTask(let s): "send\(s)"
        case .editTask(let s): "edit\(s)"
        case .sendAllQueued: "sendAll"
        case .review: "review"
        case .openTasks: "tasks"
        case .openMemory: "memory"
        case .allow(let s): "allow\(s)"
        case .deny(let s): "deny\(s)"
        case .retryAsk(let s): "retryAsk\(s)"
        case .turnOnCloud: "cloudOn"
        case .openResult(let s): "result\(s)"
        case .dismissTask(let s): "dismiss\(s)"
        case .retryTask(let s): "retryTask\(s)"
        case .askWithoutMemory(let s): "askNoMem\(s)"
        case .openSettings: "settings"
        case .permAllow(let s): "permAllow\(s)"
        case .permNotNow(let s): "permNot\(s)"
        case .switchLanguage: "lang"
        case .collapseDigest(let s): "collapse\(s)"
        case .toggleSent(let s): "sent\(s)"
        case .moreFromMemories(let s): "more\(s)"
        case .none: "none"
        }
    }
}

enum ThreadCaption: Equatable, Sendable {
    case sentence(HiSentence)
    /// 时间（视图渲染，随语言 / 地区）。
    case time(Date)
    case verbatim(String)
    case mono(String)
}

struct ThumbRef: Equatable, Sendable, Identifiable {
    var id: String
    var path: String?
    /// 点开查看器时的素材 id（条 id）。
    var entryID: String
}

struct VoiceInfo: Equatable, Sendable {
    var state: VoiceState
    var duration: TimeInterval?
    var assetPath: String?
}

/// 你的话轮（更小、更淡、缩进 40 pt）。
struct YouBody: Equatable, Sendable {
    enum Media: Equatable, Sendable {
        case none
        case thumb(ThumbRef)
        case grid([ThumbRef])
        case frames([ThumbRef])
        case voice(VoiceInfo)
    }
    var text: String?
    /// 文字被截断（`NoteLineModel.isTruncated`）：展开时取全文。
    var truncated = false
    var lineCount = 1
    var media: Media = .none
    var caption: [ThreadCaption] = []
    /// 链接：host 用 mono，标题用 `you`。
    var host: String?
    var failed = false
}

struct AskBody: Equatable, Sendable {
    var id: String
    var question: String
    var answer: String
    var state: AskRecord.State
    var failure: String?
    var cites: [CitationModel]
    var from: Date?
    var to: Date?
    var used: Int
    var redacted: Int
    var model: String
    var searched: Int
    var localTitles: [String]
}

struct ApprovalBody: Equatable, Sendable {
    var id: String
    var taskID: String
    var agent: String
    var summary: String
    var detail: String?
    var reason: String?
    var risk: Int
    var isHigh: Bool
    var isRaw: Bool
    var state: ApprovalRecord.State
    var expiresAt: Date
}

struct GreetingBody: Equatable, Sendable {
    var captionKey: String?
    var action: GreetingPolicy.Action
    var isDisplay: Bool
    var isFirstRun: Bool
}

/// Hi 的话轮。
struct HiBody: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case line
        case greeting(GreetingBody)
        case ask(AskBody)
        case approval(ApprovalBody)
    }
    var kind: Kind = .line
    var lines: [HiSentence] = []
    var captions: [ThreadCaption] = []
    var actions: [HiAction] = []
    /// Show & Tell：`Transcript` 展开的文字。
    var transcript: String?
    var transcriptKey = "tell.transcript"
    /// 旧一周被展开后的灰显（hiOld）。
    var settled = false
    /// 多句时每句独占一行（离线本地结果）；否则同一段落。
    var stacked = false
}

struct ThreadItem: Identifiable, Equatable, Sendable {
    enum Content: Equatable, Sendable {
        case day(Date)
        case digest(WeekDigest, expanded: Bool)
        case you(YouBody)
        case hi(HiBody)
    }
    enum Landing: Equatable, Sendable { case none, send, capture }

    var id: String
    /// 引擎里的条 id（动作 / 菜单 / 跳转的目标）；问候等临时行为 nil。
    var entryID: String?
    var at: Date
    var content: Content
    var substantive = false
    var pending = false
    var pinned = false
    var unread = false
    var landing: Landing = .none
    /// 只有 Hi 话轮有：被年龄模型赋值。
    var tier = TierResult(tier: .hi, sizeTier: .hi, fullInk: false, age: 0)
    /// 距上一行的间距（§2.6）。
    var gapBefore: CGFloat = 0
    /// 展开的旧周里的行：永不 hero。
    var isOld = false

    var speaker: TierInput.Speaker? {
        switch content { case .you: .you; case .hi: .hi; default: nil }
    }
    var isTurn: Bool { speaker != nil }
}
