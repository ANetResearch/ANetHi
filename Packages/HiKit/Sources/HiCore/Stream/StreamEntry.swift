import Foundation

// 便笺流的投影类型（design ux-v2 §9.4）。视图只吃这些值类型，不直接读 MemoryItem。
// 大字段（OCR 全文/转写全文/回答全文）不进模型：只带 ≤200 字摘要，展开时按 id 取（NoteStore.fullText）。

/// 来源图标（Lucide 名）。HiCore 不依赖 HiDesign，视图层用 `rawValue` 取 `LucideIcon`。
public enum SourceIcon: String, Sendable, Hashable, CaseIterable {
    case mic, image, link, clipboard, camera
    case share = "share-2", monitorPlay = "monitor-play", bot, penLine = "pen-line"
    case file, search, settings, shield, lock
}

/// 章（与 HiStampKind 同名一一对应；视图层映射）。nil = 默认成功态（SAVED 只在落盘后 1.2s 瞬态显示，由视图负责）。
public enum StampKind: String, Sendable, Hashable, CaseIterable {
    case saved, done, waiting, allowed, denied, queued, draft, running, live, retry, notSaved, failed, expired, dup, local
}

public enum SaveState: String, Sendable, Hashable { case saving, saved, notSaved }

public struct AnnotationModel: Identifiable, Hashable, Sendable {
    public var id: String
    public var kind: AnnotationRecord.Kind
    public var text: String
    public var original: String?
    public var state: AnnotationRecord.State
    /// 变成「你的墨」后（接受/编辑）为 true。
    public var isOwnInk: Bool { state == .ownInk || state == .accepted }
    public init(_ r: AnnotationRecord) { id = r.id; kind = r.kind; text = r.text; original = r.original; state = r.state }
    public init(id: String, kind: AnnotationRecord.Kind, text: String, original: String? = nil, state: AnnotationRecord.State = .shown) {
        self.id = id; self.kind = kind; self.text = text; self.original = original; self.state = state
    }
}

public struct CitationModel: Identifiable, Hashable, Sendable {
    public var id: String          // 被引用条的 id
    public var title: String
    public var kind: MemoryItem.Kind?
    public var at: Date?
    public var icon: SourceIcon
    /// 被引用的记忆已删除：灰显「已删除」，不可跳转；回答文字保留。
    public var deleted: Bool
    public init(id: String, title: String, kind: MemoryItem.Kind?, at: Date?, icon: SourceIcon, deleted: Bool) {
        self.id = id; self.title = title; self.kind = kind; self.at = at; self.icon = icon; self.deleted = deleted
    }
}

// MARK: 条的载荷

public enum VoiceState: String, Sendable, Hashable { case live, transcribing, ready, failed }
public enum TellState: String, Sendable, Hashable { case live, processing, ready }

public struct VoicePayload: Hashable, Sendable {
    public var state: VoiceState
    public var duration: TimeInterval?
    public var assetPath: String?
    public init(state: VoiceState, duration: TimeInterval? = nil, assetPath: String? = nil) { self.state = state; self.duration = duration; self.assetPath = assetPath }
}
public struct MediaPayload: Hashable, Sendable {
    public var assetPath: String?
    public var processing: Bool
    public var sourceApp: String?
    /// OCR 没认出文字（批注 `没认出文字`）。
    public var noText: Bool
    public init(assetPath: String?, processing: Bool, sourceApp: String?, noText: Bool) { self.assetPath = assetPath; self.processing = processing; self.sourceApp = sourceApp; self.noText = noText }
}
public struct LinkPayload: Hashable, Sendable {
    public var url: String
    public var host: String
    public var sourceApp: String?
    public init(url: String, host: String, sourceApp: String?) { self.url = url; self.host = host; self.sourceApp = sourceApp }
}
public struct TellPayload: Hashable, Sendable {
    public var state: TellState
    public var duration: TimeInterval?
    public var keyframePaths: [String]     // ≤4
    public init(state: TellState, duration: TimeInterval?, keyframePaths: [String]) { self.state = state; self.duration = duration; self.keyframePaths = keyframePaths }
}
public struct FilePayload: Hashable, Sendable {
    public var name: String
    public var bytes: Int64
    public var mime: String
    public var referenceOnly: Bool
    public init(name: String, bytes: Int64, mime: String, referenceOnly: Bool = false) { self.name = name; self.bytes = bytes; self.mime = mime; self.referenceOnly = referenceOnly }
}
public struct AskPayload: Hashable, Sendable {
    public var question: String
    public var rangeFrom: Date?
    public var rangeTo: Date?
    public var state: AskRecord.State
    public var citations: [CitationModel]
    public var used: Int
    public var redacted: Int
    public var blocked: Int
    public var model: String
    public var failure: String?
    public var supersededBy: String?
    public init(question: String, rangeFrom: Date?, rangeTo: Date?, state: AskRecord.State, citations: [CitationModel], used: Int, redacted: Int,
                blocked: Int, model: String, failure: String?, supersededBy: String?) {
        self.question = question; self.rangeFrom = rangeFrom; self.rangeTo = rangeTo; self.state = state; self.citations = citations
        self.used = used; self.redacted = redacted; self.blocked = blocked; self.model = model; self.failure = failure; self.supersededBy = supersededBy
    }
}
public struct TaskPayload: Hashable, Sendable {
    public var taskID: String
    public var state: TaskRecord.State
    public var agent: String?
    public var trust: Int
    public var dueAt: Date?
    public var steps: [TaskStep]
    public var resultMemoryID: String?
    public init(taskID: String, state: TaskRecord.State, agent: String?, trust: Int, dueAt: Date?, steps: [TaskStep], resultMemoryID: String?) {
        self.taskID = taskID; self.state = state; self.agent = agent; self.trust = trust; self.dueAt = dueAt; self.steps = steps; self.resultMemoryID = resultMemoryID
    }
}
public struct ApprovalPayload: Hashable, Sendable {
    public var approvalID: String
    public var taskID: String
    public var state: ApprovalRecord.State
    public var kind: ApprovalRecord.Kind
    public var risk: Int
    public var scope: ApprovalRecord.Scope
    public var expiresAt: Date
    public var memoryRefs: [String]
    public init(approvalID: String, taskID: String, state: ApprovalRecord.State, kind: ApprovalRecord.Kind, risk: Int, scope: ApprovalRecord.Scope, expiresAt: Date, memoryRefs: [String]) {
        self.approvalID = approvalID; self.taskID = taskID; self.state = state; self.kind = kind; self.risk = risk; self.scope = scope; self.expiresAt = expiresAt; self.memoryRefs = memoryRefs
    }
}
public struct ResultPayload: Hashable, Sendable {
    public var memoryID: String
    public var agent: String?
    public init(memoryID: String, agent: String?) { self.memoryID = memoryID; self.agent = agent }
}
public struct SettingPayload: Hashable, Sendable {
    public var key: String
    public var from: String
    public var to: String
    public var undone: Bool
    public init(key: String, from: String, to: String, undone: Bool) { self.key = key; self.from = from; self.to = to; self.undone = undone }
}
public struct MarkPayload: Hashable, Sendable {
    public var key: String
    public var state: String
    public var raw: String
    public init(key: String, state: String, raw: String) { self.key = key; self.state = state; self.raw = raw }
}
public struct DayNoteCounts: Codable, Hashable, Sendable {
    public var entries: Int
    public var pending: Int
    public var unfinishedTasks: Int
    public init(entries: Int, pending: Int, unfinishedTasks: Int) { self.entries = entries; self.pending = pending; self.unfinishedTasks = unfinishedTasks }
}

public enum SlipPayload: Hashable, Sendable {
    case voice(VoicePayload)
    case media(MediaPayload)          // shot / photo
    case link(LinkPayload)
    case showAndTell(TellPayload)
    case file(FilePayload)
    case ask(AskPayload)
    case task(TaskPayload)            // taskDraft / task
    case approve(ApprovalPayload)
    case result(ResultPayload)
    case setting(SettingPayload)
    case mark(MarkPayload)            // permission / setup（WP5 解释 key/state）
    case dayNote(DayNoteCounts)
}

// MARK: 条模型

public struct SlipModel: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable, Hashable, CaseIterable {
        case voice, shot, photo, link, showAndTell, file, ask, taskDraft, task, approve, result, setting, permission, setup, dayNote
    }
    /// 与源表主键一致：mem_/ask_/task_/appr_/set_/mark_。
    public var id: String
    public var kind: Kind
    public var at: Date
    public var stamp: StampKind?
    public var title: String?
    /// ≤200 字摘要（折叠态正文）；全文用 `NoteStreaming.fullText`。
    public var body: String?
    public var sourceIcon: SourceIcon
    public var annotations: [AnnotationModel]
    public var payload: SlipPayload
    public var unread: Bool
    public var pinned: Bool
    /// rail 是否显示时间（同簇 ≤30 分钟且同日，仅首条显示）；否则显示来源图标。
    public var showsTime: Bool
    public init(id: String, kind: Kind, at: Date, stamp: StampKind? = nil, title: String? = nil, body: String? = nil, sourceIcon: SourceIcon,
                annotations: [AnnotationModel] = [], payload: SlipPayload, unread: Bool = false, pinned: Bool = false, showsTime: Bool = true) {
        self.id = id; self.kind = kind; self.at = at; self.stamp = stamp; self.title = title; self.body = body; self.sourceIcon = sourceIcon
        self.annotations = annotations; self.payload = payload; self.unread = unread; self.pinned = pinned; self.showsTime = showsTime
    }
}

public struct NoteLineModel: Identifiable, Hashable, Sendable {
    public var id: String
    public var at: Date
    /// 用户原话（最多 2000 字；`isTruncated` 时展开取全文）。
    public var text: String
    public var isTruncated: Bool
    public var lineCount: Int
    public var save: SaveState
    public var annotations: [AnnotationModel]
    public var pinned: Bool
    public var showsTime: Bool
    public var sourceIcon: SourceIcon
    /// Hi 改写了你的字时：`text` 为改写后的显示文字，`original` 为原话（userText，永不被覆盖；点按看原话 / 还原）。
    public var original: String?
    public var unread: Bool { false }
    public init(id: String, at: Date, text: String, isTruncated: Bool, lineCount: Int, save: SaveState, annotations: [AnnotationModel],
                pinned: Bool, showsTime: Bool, sourceIcon: SourceIcon = .penLine, original: String? = nil) {
        self.original = original
        self.id = id; self.at = at; self.text = text; self.isTruncated = isTruncated; self.lineCount = lineCount; self.save = save
        self.annotations = annotations; self.pinned = pinned; self.showsTime = showsTime; self.sourceIcon = sourceIcon
    }
}

public struct DayCounts: Codable, Hashable, Sendable {
    public var voice = 0, shot = 0, photo = 0, link = 0, text = 0, ask = 0, task = 0, other = 0
    public var total: Int { voice + shot + photo + link + text + ask + task + other }
    public init() {}
}

public struct DayBreak: Identifiable, Hashable, Sendable {
    public var id: String          // day_yyyy-MM-dd
    public var date: Date          // 当日 00:00（本地日历）
    public var count: Int
    public var counts: DayCounts
    /// 折叠态（旧日只显示一行；待批/钉住条仍在其后）。
    public var folded: Bool
    /// 当日已展开（旧日被用户展开或搜索命中）。
    public var expanded: Bool
    public var isToday: Bool
    public init(id: String, date: Date, count: Int, counts: DayCounts, folded: Bool, expanded: Bool, isToday: Bool) {
        self.id = id; self.date = date; self.count = count; self.counts = counts; self.folded = folded; self.expanded = expanded; self.isToday = isToday
    }
}

public struct ClusterModel: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable, Hashable { case shot, voice, photo }
    public var id: String          // stack_<首条 id>
    public var kind: Kind
    public var from: Date
    public var to: Date
    public var members: [SlipModel]
    public var thumbPaths: [String]        // ≤4
    public init(id: String, kind: Kind, from: Date, to: Date, members: [SlipModel], thumbPaths: [String]) {
        self.id = id; self.kind = kind; self.from = from; self.to = to; self.members = members; self.thumbPaths = thumbPaths
    }
}

public struct SummaryRow: Identifiable, Hashable, Sendable {
    public var id: String
    public var at: Date
    public var count: Int          // 已入库张数
    public var duplicates: Int     // 已合并的重复张数
    public var memoryIDs: [String]
    public init(id: String, at: Date, count: Int, duplicates: Int, memoryIDs: [String]) {
        self.id = id; self.at = at; self.count = count; self.duplicates = duplicates; self.memoryIDs = memoryIDs
    }
}

public struct UndoRowModel: Identifiable, Hashable, Sendable {
    public var id: String          // undo_<原条 id>
    public var targetID: String
    public var at: Date            // 原条时间（占位于原位）
    public var expiresAt: Date
    public init(id: String, targetID: String, at: Date, expiresAt: Date) { self.id = id; self.targetID = targetID; self.at = at; self.expiresAt = expiresAt }
}

public struct HiddenRun: Identifiable, Hashable, Sendable {
    public var id: String
    public var count: Int
    public var at: Date
    public init(id: String, count: Int, at: Date) { self.id = id; self.count = count; self.at = at }
}

public enum StreamEntry: Identifiable, Hashable, Sendable {
    case dayBreak(DayBreak)                     // 派生
    case line(NoteLineModel)                    // kind=.text
    case slip(SlipModel)                        // 其余结构化
    case cluster(ClusterModel)                  // 派生 STACK
    case summary(SummaryRow)                    // 派生 截屏汇总
    case undo(UndoRowModel)                     // 瞬态
    /// 搜索态：无关条折叠为 `· · · N hidden`（相对规格新增的一例）。
    case hidden(HiddenRun)

    public var id: String {
        switch self {
        case .dayBreak(let d): d.id
        case .line(let l): l.id
        case .slip(let s): s.id
        case .cluster(let c): c.id
        case .summary(let s): s.id
        case .undo(let u): u.id
        case .hidden(let h): h.id
        }
    }

    public var at: Date {
        switch self {
        case .dayBreak(let d): d.date
        case .line(let l): l.at
        case .slip(let s): s.at
        case .cluster(let c): c.from
        case .summary(let s): s.at
        case .undo(let u): u.at
        case .hidden(let h): h.at
        }
    }
}

public struct StreamWindow: Sendable {
    public var entries: [StreamEntry]
    public var hasMoreBefore: Bool
    public var hasMoreAfter: Bool
    /// 目标日的 dayBreak id（视图据此滚动）。
    public var anchor: String?
    public init(entries: [StreamEntry], hasMoreBefore: Bool, hasMoreAfter: Bool = false, anchor: String?) {
        self.entries = entries; self.hasMoreBefore = hasMoreBefore; self.hasMoreAfter = hasMoreAfter; self.anchor = anchor
    }
}

public struct StreamFilter: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable, CaseIterable { case voice, shot, link, task, ask, pinned }
    /// 空 = 全部。
    public var kinds: Set<Kind>
    /// 搜索词（本机 FTS）；非空即进入搜索态。
    public var query: String
    public var range: ClosedRange<Date>?
    public init(kinds: Set<Kind> = [], query: String = "", range: ClosedRange<Date>? = nil) { self.kinds = kinds; self.query = query; self.range = range }
    public static let all = StreamFilter()
    public var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
}

/// 输入行附件（≤10 个）。
public enum Attachment: Sendable, Hashable {
    case link(URL, sourceApp: String? = nil)
    case file(URL, mime: String? = nil)
    case image(URL)
    case text(String)
}
