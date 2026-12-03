import Foundation

/// 投影规则（纯函数、无 I/O，可单测）：Vault 多表 → 一日的 `[StreamEntry]`。
/// 规则出处：§4.1 STACK 簇、§4.2 rail 时间/未读、§3.4 旧日折叠、§5.20a DAY NOTE。
public enum StreamRules {
    /// 早于该天数的日默认折叠（今天=0）。最近 3 天（今天、昨天、前天）保持展开。
    public static let foldAfterDays = 3
    /// rail 时间簇：间隔 ≤30 分钟且同日，只首条显示时间。
    public static let railGap: TimeInterval = 30 * 60
    /// STACK 折叠簇：同种类 ≥3 条且相邻间隔 ≤10 分钟。
    public static let stackGap: TimeInterval = 10 * 60
    public static let stackMin = 3
    /// 纯文字行折叠态上限。
    public static let lineCollapseLimit = 6
    public static let summaryLimit = 200
    /// DAY NOTE：当日条数 ≥3。
    public static let dayNoteMin = 3
    public static let dayNoteHour = 21
    public static let undoSeconds: TimeInterval = 5
    public static let undoKeep = 3
    public static let trashDays: TimeInterval = 7 * 86_400
}

/// 投影样式（UX v3，加法）：v2 `classic` = 簇 + rail 时间 + 旧日折叠；v3 `conversation` = 平铺的话轮流（无簇、无 rail、不折叠）。
public struct StreamStyle: Equatable, Sendable {
    public var clusters: Bool
    public var rail: Bool
    public var folds: Bool
    public init(clusters: Bool, rail: Bool, folds: Bool) { self.clusters = clusters; self.rail = rail; self.folds = folds }
    public static let classic = StreamStyle(clusters: true, rail: true, folds: true)
    public static let conversation = StreamStyle(clusters: false, rail: false, folds: false)
}

public struct ProjectionContext: Sendable {
    public var style: StreamStyle = .classic
    public var calendar: Calendar
    public var now: Date
    public var foldAfterDays: Int
    /// 用户手动展开 / 搜索命中而展开的旧日（day id）。
    public var expandedDays: Set<String>
    public var pins: Set<String>
    public var seen: Set<String>
    public var filter: StreamFilter
    /// 搜索命中的条 id；nil = 非搜索态。
    public var matches: Set<String>?
    public var durations: [String: TimeInterval]
    public var dupCounts: Set<String>
    /// 落盘失败的条（行尾 `NOT SAVED` 章 + `重试`）。
    public var unsaved: Set<String>
    public init(calendar: Calendar = .current, now: Date = Date(), foldAfterDays: Int = StreamRules.foldAfterDays, expandedDays: Set<String> = [],
                pins: Set<String> = [], seen: Set<String> = [], filter: StreamFilter = .all, matches: Set<String>? = nil,
                durations: [String: TimeInterval] = [:], dupCounts: Set<String> = [], unsaved: Set<String> = []) {
        self.unsaved = unsaved
        self.calendar = calendar; self.now = now; self.foldAfterDays = foldAfterDays; self.expandedDays = expandedDays; self.pins = pins
        self.seen = seen; self.filter = filter; self.matches = matches; self.durations = durations; self.dupCounts = dupCounts
    }
}

/// 一日的原始输入（已按日取出）。
public struct DayInputs: Sendable {
    public var memories: [MemoryItem] = []
    public var asks: [AskRecord] = []
    public var tasks: [TaskRecord] = []
    public var approvals: [ApprovalRecord] = []
    public var settings: [SettingEvent] = []
    public var marks: [StreamMark] = []             // setup / permission
    public var dayNote: StreamMark?
    public var annotations: [String: [AnnotationRecord]] = [:]
    public var citations: [String: CitationModel] = [:]
    public init() {}
}

public enum StreamProjector {
    public static func dayID(_ day: Date, _ cal: Calendar) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: day)
        return String(format: "day_%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func excerpt(_ s: String?, _ n: Int = StreamRules.summaryLimit) -> String? {
        guard let s, !s.isEmpty else { return nil }
        return s.count > n ? String(s.prefix(n)) + "…" : s
    }

    static func sourceIcon(_ m: MemoryItem) -> SourceIcon {
        switch m.kind {
        case .text: .penLine
        case .voice: .mic
        case .screenshot: .image
        case .photo: m.entry == .camera ? .camera : .image
        case .link: m.entry == .shareExtension ? .share : .link
        case .file: m.entry == .shareExtension ? .share : .file
        case .screenNarration: .monitorPlay
        case .agentResult: .bot
        }
    }

    public static func citation(for m: MemoryItem?, id: String) -> CitationModel {
        guard let m else { return CitationModel(id: id, title: "", kind: nil, at: nil, icon: .penLine, deleted: true) }
        return CitationModel(id: id, title: m.title, kind: m.kind, at: m.capturedAt, icon: sourceIcon(m), deleted: m.deletedAt != nil)
    }

    // MARK: 单条映射

    /// 暂不带 `showsTime`（后处理统一算）。
    static func memoryEntry(_ m: MemoryItem, _ ctx: ProjectionContext, _ ins: DayInputs) -> StreamEntry {
        let anns = (ins.annotations[m.id] ?? []).filter { $0.state != .dismissed }.map(AnnotationModel.init)
        let pinned = ctx.pins.contains(m.id)
        let icon = sourceIcon(m)
        let hasAsset = !m.assets.isEmpty
        let original = m.assets.first { $0.role == .original }
        switch m.kind {
        case .text:
            // A note the agent saved (`capture_note`) has its words in `contentText` (agent text is data, never the owner's own words), and no
            // `userText`: without this fallback it showed as an empty line in the stream and "Kept:" with nothing after it in the Trace.
            let userText = m.userText ?? (m.entry == .agent ? (m.contentText ?? m.title ?? "") : "")
            let rewrite = (ins.annotations[m.id] ?? []).last { $0.kind == .rewrite && $0.state != .dismissed }
            let text = rewrite?.text ?? userText
            let truncated = text.count > 2000
            return .line(NoteLineModel(id: m.id, at: m.capturedAt, text: truncated ? String(text.prefix(2000)) : text, isTruncated: truncated,
                                       lineCount: text.split(separator: "\n", omittingEmptySubsequences: false).count,
                                       save: ctx.unsaved.contains(m.id) ? .notSaved : .saved, annotations: anns.filter { $0.kind != .rewrite || $0.state == .shown },
                                       pinned: pinned, showsTime: true, sourceIcon: icon, original: rewrite == nil ? nil : userText))
        case .voice:
            let live = m.status == .processing && !hasAsset
            let transcribing = m.status == .processing && hasAsset && (m.contentText ?? "").isEmpty
            let state: VoiceState = m.status == .failed ? .failed : live ? .live : transcribing ? .transcribing : .ready
            return .slip(SlipModel(id: m.id, kind: .voice, at: m.capturedAt, stamp: state == .live ? .live : state == .failed ? .retry : nil,
                                   title: m.title, body: excerpt(m.userText ?? m.contentText), sourceIcon: icon, annotations: anns,
                                   payload: .voice(.init(state: state, duration: ctx.durations[m.id], assetPath: original?.path)), pinned: pinned))
        case .screenshot, .photo:
            let kind: SlipModel.Kind = m.kind == .screenshot ? .shot : .photo
            let thumb = m.assets.first { $0.role == .thumbnail } ?? original
            let processing = m.status == .processing
            let noText = m.kind == .screenshot && !processing && (m.contentText ?? "").isEmpty
            return .slip(SlipModel(id: m.id, kind: kind, at: m.capturedAt, stamp: ctx.dupCounts.contains(m.id) ? .dup : m.status == .failed ? .failed : nil,
                                   title: m.title, body: excerpt(m.contentText ?? m.userText), sourceIcon: icon, annotations: anns,
                                   payload: .media(.init(assetPath: thumb?.path, processing: processing, sourceApp: m.sourceApp, noText: noText)), pinned: pinned))
        case .link:
            let host = m.url.flatMap { URL(string: $0)?.host } ?? ""
            return .slip(SlipModel(id: m.id, kind: .link, at: m.capturedAt, stamp: nil, title: m.title, body: excerpt(m.contentText),
                                   sourceIcon: icon, annotations: anns, payload: .link(.init(url: m.url ?? "", host: host, sourceApp: m.sourceApp)), pinned: pinned))
        case .file:
            let a = original ?? m.assets.first
            let name = a.map { ($0.path as NSString).lastPathComponent } ?? m.title
            return .slip(SlipModel(id: m.id, kind: .file, at: m.capturedAt, stamp: nil, title: m.title, body: excerpt(m.contentText),
                                   sourceIcon: icon, annotations: anns,
                                   payload: .file(.init(name: name, bytes: a?.bytes ?? 0, mime: a?.mime ?? "", referenceOnly: anns.contains { $0.kind == .info && $0.text == "reference-only" })), pinned: pinned))
        case .screenNarration:
            let live = m.status == .processing && !hasAsset
            let frames = m.assets.filter { $0.role == .keyframe }.prefix(4).map(\.path)
            return .slip(SlipModel(id: m.id, kind: .showAndTell, at: m.capturedAt, stamp: live ? .live : m.status == .failed ? .failed : nil,
                                   title: m.title, body: excerpt(m.userText), sourceIcon: icon, annotations: anns,
                                   payload: .showAndTell(.init(state: live ? .live : m.status == .processing ? .processing : .ready,
                                                               duration: ctx.durations[m.id], keyframePaths: Array(frames))), pinned: pinned))
        case .agentResult:
            return .slip(SlipModel(id: m.id, kind: .result, at: m.capturedAt, stamp: nil, title: m.title, body: excerpt(m.userText ?? m.contentText),
                                   sourceIcon: icon, annotations: anns, payload: .result(.init(memoryID: m.id, agent: m.sourceApp)),
                                   unread: !ctx.seen.contains(m.id), pinned: pinned))
        }
    }

    static func askEntry(_ a: AskRecord, _ ctx: ProjectionContext, _ ins: DayInputs) -> StreamEntry {
        let cits = a.citationIDs.map { ins.citations[$0] ?? CitationModel(id: $0, title: "", kind: nil, at: nil, icon: .penLine, deleted: true) }
        let stamp: StampKind? = a.state == .failed ? .failed : a.state == .local ? .local : nil
        return .slip(SlipModel(id: a.id, kind: .ask, at: a.createdAt, stamp: stamp, title: a.question, body: excerpt(a.answer), sourceIcon: .search,
                               annotations: (ins.annotations[a.id] ?? []).map(AnnotationModel.init),
                               payload: .ask(.init(question: a.question, rangeFrom: a.rangeFrom, rangeTo: a.rangeTo, state: a.state, citations: cits,
                                                   used: a.usedCount, redacted: a.redactedCount, blocked: a.blockedCount, model: a.model,
                                                   failure: a.failure, supersededBy: a.supersededBy)),
                               unread: a.state == .failed && !ctx.seen.contains(a.id), pinned: ctx.pins.contains(a.id)))
    }

    static func taskEntry(_ t: TaskRecord, _ ctx: ProjectionContext, _ ins: DayInputs) -> StreamEntry {
        let stamp: StampKind? = switch t.state {
        case .draft: .draft
        case .queued: .queued
        case .sent, .running: .running
        case .done: .done
        case .failed: .failed
        case .cancelled: nil
        }
        return .slip(SlipModel(id: t.id, kind: t.state == .draft ? .taskDraft : .task, at: t.createdAt, stamp: stamp, title: t.title,
                               body: t.steps.last?.title, sourceIcon: .bot, annotations: (ins.annotations[t.id] ?? []).map(AnnotationModel.init),
                               payload: .task(.init(taskID: t.id, state: t.state, agent: t.agent, trust: t.trust, dueAt: t.dueAt, steps: t.steps, resultMemoryID: t.resultMemoryID)),
                               unread: t.state == .failed && !ctx.seen.contains(t.id), pinned: ctx.pins.contains(t.id)))
    }

    static func approvalEntry(_ a: ApprovalRecord, _ ctx: ProjectionContext, _ ins: DayInputs) -> StreamEntry {
        let stamp: StampKind = switch a.state { case .waiting: .waiting; case .allowed: .allowed; case .denied: .denied; case .expired: .expired }
        return .slip(SlipModel(id: a.id, kind: .approve, at: a.createdAt, stamp: stamp, title: a.summary, body: nil, sourceIcon: .shield,
                               annotations: (ins.annotations[a.id] ?? []).map(AnnotationModel.init),
                               payload: .approve(.init(approvalID: a.id, taskID: a.taskID, state: a.state, kind: a.kind, risk: a.risk, scope: a.scope,
                                                       expiresAt: a.expiresAt, memoryRefs: a.memoryRefs)),
                               unread: a.state == .waiting && !ctx.seen.contains(a.id), pinned: ctx.pins.contains(a.id)))
    }

    static func settingEntry(_ e: SettingEvent, _ ctx: ProjectionContext) -> StreamEntry {
        .slip(SlipModel(id: e.id, kind: .setting, at: e.createdAt, stamp: nil, title: e.key, body: nil, sourceIcon: .settings,
                        payload: .setting(.init(key: e.key, from: e.from, to: e.to, undone: e.undone)), pinned: ctx.pins.contains(e.id)))
    }

    static func markEntry(_ m: StreamMark) -> StreamEntry {
        let kind: SlipModel.Kind = m.kind == .permission ? .permission : .setup
        return .slip(SlipModel(id: m.id, kind: kind, at: m.createdAt, title: m.key, sourceIcon: m.kind == .permission ? .lock : .penLine,
                               payload: .mark(.init(key: m.key, state: m.state, raw: m.payload))))
    }

    // MARK: 过滤

    /// 条是否永不折叠（待批 / 钉住）。
    static func isSticky(_ e: StreamEntry) -> Bool {
        switch e {
        case .line(let l): return l.pinned
        case .slip(let s): return s.pinned || s.stamp == .waiting
        default: return false
        }
    }

    static func isPinned(_ e: StreamEntry) -> Bool {
        switch e {
        case .line(let l): l.pinned
        case .slip(let s): s.pinned
        default: false
        }
    }

    static func filterKind(_ e: StreamEntry) -> StreamFilter.Kind? {
        guard case .slip(let s) = e else { return nil }
        switch s.kind {
        case .voice: return .voice
        case .shot, .photo: return .shot
        case .link: return .link
        case .task, .taskDraft, .approve, .result: return .task
        case .ask: return .ask
        default: return nil
        }
    }

    static func passes(_ e: StreamEntry, _ f: StreamFilter) -> Bool {
        if f.kinds.isEmpty { return true }
        if f.kinds.contains(.pinned), isPinned(e) { return true }
        guard let k = filterKind(e) else { return false }
        return f.kinds.contains(k)
    }

    // MARK: 一日

    /// 投影一日。`counts/total` 来自内存索引（折叠日只用它们，不取条）。
    public static func project(day: Date, inputs ins: DayInputs, counts: DayCounts, total: Int, ctx: ProjectionContext) -> [StreamEntry] {
        let cal = ctx.calendar
        let start = cal.startOfDay(for: day)
        let id = dayID(start, cal)
        let ageDays = cal.dateComponents([.day], from: cal.startOfDay(for: ctx.now), to: start).day.map { -$0 } ?? 0
        let isToday = ageDays == 0
        let searching = ctx.matches != nil
        let expanded = ctx.expandedDays.contains(id) || searching
        let naturallyFolded = ageDays >= ctx.foldAfterDays
        let folded = naturallyFolded && !expanded

        var items: [StreamEntry] = []
        for m in ins.memories { items.append(memoryEntry(m, ctx, ins)) }
        for a in ins.asks { items.append(askEntry(a, ctx, ins)) }
        for t in ins.tasks { items.append(taskEntry(t, ctx, ins)) }
        for a in ins.approvals { items.append(approvalEntry(a, ctx, ins)) }
        for e in ins.settings { items.append(settingEntry(e, ctx)) }
        for m in ins.marks { items.append(markEntry(m)) }
        items.sort { ($0.at, $0.id) < ($1.at, $1.id) }

        let header = DayBreak(id: id, date: start, count: total, counts: counts, folded: folded, expanded: naturallyFolded && expanded, isToday: isToday)
        if folded {
            return [.dayBreak(header)] + items.filter(isSticky)
        }

        if let matches = ctx.matches {
            return [.dayBreak(header)] + hide(items, matches: matches) + dayNoteEntry(ins, day: start, ctx: ctx)
        }
        if !ctx.filter.kinds.isEmpty { items = items.filter { passes($0, ctx.filter) } }
        var out = ctx.style.clusters ? cluster(items) : items
        if ctx.style.rail { out = applyRail(out) }
        return [.dayBreak(header)] + out + dayNoteEntry(ins, day: start, ctx: ctx)
    }

    static func dayNoteEntry(_ ins: DayInputs, day: Date, ctx: ProjectionContext) -> [StreamEntry] {
        guard let m = ins.dayNote, ctx.filter.kinds.isEmpty, ctx.matches == nil,
              let counts: DayNoteCounts = Vault.unjson(m.payload) else { return [] }
        let end = ctx.calendar.date(byAdding: .day, value: 1, to: day)!.addingTimeInterval(-1)
        return [.slip(SlipModel(id: m.id, kind: .dayNote, at: min(m.createdAt, end), title: m.key, sourceIcon: .clipboard,
                                payload: .dayNote(counts), showsTime: false))]
    }

    /// 搜索态：未命中的连续条折叠为 `hidden`。
    static func hide(_ items: [StreamEntry], matches: Set<String>) -> [StreamEntry] {
        var out: [StreamEntry] = []
        var run = 0
        var runAt = Date()
        var runFirst = ""
        func flush() { if run > 0 { out.append(.hidden(.init(id: "hidden_" + runFirst, count: run, at: runAt))); run = 0 } }
        for e in items {
            if matches.contains(e.id) { flush(); out.append(e) }
            else { if run == 0 { runAt = e.at; runFirst = e.id }; run += 1 }
        }
        flush()
        return applyRail(out)
    }

    // MARK: STACK 簇

    static func clusterKind(_ e: StreamEntry) -> ClusterModel.Kind? {
        guard case .slip(let s) = e, !s.pinned, s.stamp != .live, s.stamp != .failed, s.stamp != .retry else { return nil }
        switch s.kind {
        case .shot: return .shot
        case .voice: return .voice
        case .photo: return .photo
        default: return nil
        }
    }

    /// 同种类（截图/语音/照片）≥3 条且相邻间隔 ≤10 分钟 → 折叠为一簇。待批/任务/审批永不进簇。
    public static func cluster(_ items: [StreamEntry]) -> [StreamEntry] {
        var out: [StreamEntry] = []
        var i = 0
        while i < items.count {
            guard let kind = clusterKind(items[i]) else { out.append(items[i]); i += 1; continue }
            var j = i + 1
            while j < items.count, clusterKind(items[j]) == kind, items[j].at.timeIntervalSince(items[j - 1].at) <= StreamRules.stackGap { j += 1 }
            if j - i >= StreamRules.stackMin {
                let members: [SlipModel] = items[i..<j].compactMap { if case .slip(let s) = $0 { return s } else { return nil } }
                let thumbs: [String] = members.compactMap { s in
                    if case .media(let m) = s.payload { return m.assetPath }
                    return nil
                }
                out.append(.cluster(.init(id: "stack_" + members[0].id, kind: kind, from: members.first!.at, to: members.last!.at,
                                          members: members, thumbPaths: Array(thumbs.prefix(4)))))
            } else {
                out.append(contentsOf: items[i..<j])
            }
            i = j
        }
        return out
    }

    // MARK: rail 时间

    /// 同一簇内（与上一条间隔 ≤30 分钟且同日）只首条显示时间，其余显示来源图标。
    public static func applyRail(_ entries: [StreamEntry], calendar: Calendar = .current) -> [StreamEntry] {
        var prev: Date?
        return entries.map { e in
            func shows(_ at: Date, upto: Date) -> Bool {
                defer { prev = upto }
                guard let p = prev else { return true }
                return at.timeIntervalSince(p) > StreamRules.railGap || !calendar.isDate(at, inSameDayAs: p)
            }
            switch e {
            case .line(var l): l.showsTime = shows(l.at, upto: l.at); return .line(l)
            case .slip(var s):
                if s.kind == .dayNote { return e }
                s.showsTime = shows(s.at, upto: s.at); return .slip(s)
            case .cluster(let c): _ = shows(c.from, upto: c.to); return e
            default: return e
            }
        }
    }
}
