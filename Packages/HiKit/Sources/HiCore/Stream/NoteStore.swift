import Foundation
import Observation
import UniformTypeIdentifiers

/// 后台批注的产出（标题 / 批注文字）。绝不包含对 userText 的改写。
public struct EnrichmentOutput: Sendable {
    public struct Note: Sendable { public var kind: AnnotationRecord.Kind; public var text: String
        public init(kind: AnnotationRecord.Kind, text: String) { self.kind = kind; self.text = text } }
    public var title: String?
    public var notes: [Note]
    public init(title: String? = nil, notes: [Note] = []) { self.title = title; self.notes = notes }
}

/// 流的存储与投影：Vault 多表 → 按日窗口。`@Observable`，视图观察 `entries`。
/// 线程：状态由内部锁保护；DB 访问在 Vault 内部加锁；`entries` 由 refresh 发布。
@Observable
public final class NoteStore: NoteStreaming, @unchecked Sendable {
    public typealias AskProvider = @Sendable (_ question: String, _ range: ClosedRange<Date>?) -> AsyncStream<AskEvent>?
    public typealias Enricher = @Sendable (MemoryItem) async -> EnrichmentOutput

    public static let maxAttachments = 10
    public static let maxTextLength = 20_000
    public static let pageRows = 120
    public static let maxWindowRows = 400
    public static let maxWindowDays = 90

    // MARK: 可观察状态
    public private(set) var entries: [StreamEntry] = []
    public private(set) var hasMoreBefore = false
    public private(set) var hasMoreAfter = false
    public private(set) var pendingCount = 0
    public private(set) var filter: StreamFilter = .all

    // MARK: 配置
    @ObservationIgnored public let vault: Vault
    @ObservationIgnored public var calendar: Calendar
    @ObservationIgnored public var clock: @Sendable () -> Date
    @ObservationIgnored public var askProvider: AskProvider?
    @ObservationIgnored public var enrichers: [Enricher] = []
    @ObservationIgnored public var foldAfterDays = StreamRules.foldAfterDays
    /// 投影样式（v3 设为 `.conversation`：不成簇、不折叠旧日）。变更后需重新 `window`。
    @ObservationIgnored public var style: StreamStyle = .classic
    /// 为 false 时跳过 NSDataDetector 日期批注（测试用）。
    @ObservationIgnored public var detectsDates = true

    // MARK: 内部状态
    private struct DayIndex {
        var days: [Date] = []
        var counts: [Date: DayCounts] = [:]
        var memTime: [String: Date] = [:]
    }
    @ObservationIgnored private let lock = NSRecursiveLock()
    @ObservationIgnored private var index: DayIndex?
    @ObservationIgnored private var windowDays: [Date] = []
    @ObservationIgnored private var chunks: [Date: [StreamEntry]] = [:]
    @ObservationIgnored private var expanded: Set<String> = []
    @ObservationIgnored private var pins: [String: Date]?
    @ObservationIgnored private var seen: Set<String>?
    @ObservationIgnored private var dupIDs: Set<String>?
    @ObservationIgnored private var undoRows: [String: UndoRowModel] = [:]
    @ObservationIgnored private var undoOrder: [String] = []
    @ObservationIgnored private var unsaved: [String: MemoryItem] = [:]
    @ObservationIgnored private var matches: Set<String>?
    @ObservationIgnored private var summaryIDs: Set<String> = []
    @ObservationIgnored private var enrichTasks: [Task<Void, Never>] = []

    public init(vault: Vault, calendar: Calendar = .current, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.vault = vault; self.calendar = calendar; self.clock = clock
        _ = try? vault.failInterruptedAsks()
    }

    // MARK: - 缓存

    private func locked<T>(_ body: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try body() }

    private func invalidateIndex() { locked { index = nil } }

    private func ensureIndex() -> DayIndex {
        if let i = locked({ index }) { return i }
        var idx = DayIndex()
        var curStart = Date.distantFuture, curEnd = Date.distantPast
        var curDay = Date.distantPast
        func day(_ t: Date) -> Date {
            if t >= curStart && t < curEnd { return curDay }
            curDay = calendar.startOfDay(for: t)
            curStart = curDay
            curEnd = calendar.date(byAdding: .day, value: 1, to: curDay) ?? curDay.addingTimeInterval(86_400)
            return curDay
        }
        for s in (try? vault.memoryStubs()) ?? [] {
            let d = day(s.at)
            idx.memTime[s.id] = s.at
            var c = idx.counts[d] ?? DayCounts()
            switch s.kind {
            case .voice: c.voice += 1
            case .screenshot: c.shot += 1
            case .photo: c.photo += 1
            case .link: c.link += 1
            case .text: c.text += 1
            case .file, .screenNarration, .agentResult: c.other += 1
            }
            idx.counts[d] = c
        }
        let others: [(Date, Int64)] = (try? vault.read("""
            SELECT created_at, 1 FROM asks WHERE deleted_at IS NULL
            UNION ALL SELECT created_at, 2 FROM tasks WHERE deleted_at IS NULL
            UNION ALL SELECT created_at, 3 FROM approvals
            UNION ALL SELECT created_at, 3 FROM setting_events
            UNION ALL SELECT created_at, 3 FROM stream_marks WHERE kind IN ('setup','permission')
            """) { ($0.date(0), $0.int(1)) }) ?? []
        for (t, k) in others {
            let d = calendar.startOfDay(for: t)
            var c = idx.counts[d] ?? DayCounts()
            if k == 1 { c.ask += 1 } else if k == 2 { c.task += 1 } else { c.other += 1 }
            idx.counts[d] = c
        }
        idx.days = idx.counts.keys.sorted()
        locked { index = idx }
        return idx
    }

    private func loadPins() -> [String: Date] {
        if let p = locked({ pins }) { return p }
        let p = (try? vault.pins()) ?? [:]
        locked { pins = p }
        return p
    }
    private func loadSeen() -> Set<String> {
        if let s = locked({ seen }) { return s }
        let s = Set(((try? vault.marks(.seen)) ?? []).map(\.key))
        locked { seen = s }
        return s
    }
    private func loadDups() -> Set<String> {
        if let s = locked({ dupIDs }) { return s }
        let s = Set(((try? vault.marks(.dup)) ?? []).map(\.key))
        locked { dupIDs = s }
        return s
    }

    private func context(matches: Set<String>? = nil) -> ProjectionContext {
        var c = ProjectionContext(calendar: calendar, now: clock(), foldAfterDays: style.folds ? foldAfterDays : Int.max, expandedDays: locked { expanded },
                                  pins: Set(loadPins().keys), seen: loadSeen(), filter: locked { filter }, matches: matches ?? locked { self.matches },
                                  dupCounts: loadDups(), unsaved: Set(locked { unsaved.keys }))
        c.style = style
        return c
    }

    private func dayBounds(_ day: Date) -> (Date, Date) {
        let s = calendar.startOfDay(for: day)
        return (s, calendar.date(byAdding: .day, value: 1, to: s) ?? s.addingTimeInterval(86_400))
    }

    // MARK: - 一日的输入与投影

    private func isFolded(_ day: Date, ctx: ProjectionContext) -> Bool {
        let age = calendar.dateComponents([.day], from: calendar.startOfDay(for: ctx.now), to: day).day.map { -$0 } ?? 0
        return age >= ctx.foldAfterDays && !ctx.expandedDays.contains(StreamProjector.dayID(day, calendar)) && ctx.matches == nil
    }

    private func buildInputs(day: Date, folded: Bool, ctx: ProjectionContext) -> (DayInputs, ProjectionContext) {
        let (from, to) = dayBounds(day)
        var ins = DayInputs()
        var ctx = ctx
        if folded {
            // 折叠日只取不能折叠的：待批审批 + 钉住条。
            ins.approvals = ((try? vault.approvals(states: [.waiting], from: from, to: to)) ?? [])
            let pinned = ctx.pins
            let idx = ensureIndex()
            let memIDs = pinned.filter { id in idx.memTime[id].map { $0 >= from && $0 < to } ?? false }
            ins.memories = (try? vault.memories(ids: Array(memIDs))) ?? []
            for id in pinned where id.hasPrefix("ask_") { if let a = try? vault.ask(id: id), a.createdAt >= from, a.createdAt < to, a.deletedAt == nil { ins.asks.append(a) } }
            for id in pinned where id.hasPrefix("task_") { if let t = try? vault.task(id: id), t.createdAt >= from, t.createdAt < to, t.deletedAt == nil { ins.tasks.append(t) } }
        } else {
            ins.memories = ((try? vault.memories(from: from, to: to)) ?? []).filter { !summaryIDs.contains($0.id) }
            ins.asks = (try? vault.asks(from: from, to: to)) ?? []
            ins.tasks = (try? vault.tasks(from: from, to: to)) ?? []
            ins.approvals = (try? vault.approvals(from: from, to: to)) ?? []
            ins.settings = (try? vault.settingEvents(from: from, to: to)) ?? []
            ins.marks = ((try? vault.marks(nil, from: from, to: to)) ?? []).filter { $0.kind == .setup || $0.kind == .permission }
            ins.dayNote = try? vault.mark(.daynote, key: StreamProjector.dayID(day, calendar))
            let unsavedHere = locked { unsaved.values }.filter { $0.capturedAt >= from && $0.capturedAt < to }
            ins.memories += unsavedHere
        }
        let refs = ins.memories.map(\.id) + ins.asks.map(\.id) + ins.tasks.map(\.id) + ins.approvals.map(\.id)
        ins.annotations = (try? vault.annotations(forRefs: refs)) ?? [:]
        let cited = Array(Set(ins.asks.flatMap(\.citationIDs)))
        if !cited.isEmpty {
            let found = Dictionary(((try? vault.memories(ids: cited)) ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for id in cited { ins.citations[id] = StreamProjector.citation(for: found[id], id: id) }
        }
        ctx.durations = (try? vault.durations(for: ins.memories.filter { $0.kind == .voice || $0.kind == .screenNarration }.map(\.id))) ?? [:]
        return (ins, ctx)
    }

    private func buildChunk(day: Date, ctx: ProjectionContext) -> [StreamEntry] {
        let idx = ensureIndex()
        let d = calendar.startOfDay(for: day)
        let counts = idx.counts[d] ?? DayCounts()
        let folded = isFolded(d, ctx: ctx)
        let (ins, c2) = buildInputs(day: d, folded: folded, ctx: ctx)
        var out = StreamProjector.project(day: d, inputs: ins, counts: counts, total: counts.total, ctx: c2)
        // 搜索/类型过滤下没有任何内容的日不显示。
        if (c2.matches != nil || !c2.filter.kinds.isEmpty), out.count == 1 { return [] }
        // 撤销行占位：原位替换被删条。
        let (from, to) = dayBounds(d)
        for u in locked({ undoOrder.compactMap { undoRows[$0] } }) where u.at >= from && u.at < to {
            let at = out.firstIndex { if case .dayBreak = $0 { return false }; return $0.at > u.at } ?? out.count
            out.insert(.undo(u), at: at)
        }
        return out
    }

    // MARK: - 窗口

    private func publish() {
        let days = locked { windowDays }
        var flat: [StreamEntry] = []
        locked { for d in days { flat += chunks[d] ?? [] } }
        if let s = currentSummary() { flat.append(.summary(s)) }
        let pending = self.computePending()
        let (hb, ha) = locked { (self.beforeFlag, self.afterFlag) }
        entries = flat
        hasMoreBefore = hb
        hasMoreAfter = ha
        pendingCount = pending
    }
    @ObservationIgnored private var beforeFlag = false
    @ObservationIgnored private var afterFlag = false

    private func computePending() -> Int {
        let w = (try? vault.read("SELECT count(*) FROM approvals WHERE state = 'waiting'") { Int($0.int(0)) }.first) ?? 0
        let q = (try? vault.read("SELECT count(*) FROM tasks WHERE state = 'queued' AND deleted_at IS NULL") { Int($0.int(0)) }.first) ?? 0
        return w + q
    }

    private func eligibleDays(_ idx: DayIndex, filter f: StreamFilter) -> [Date] {
        var days = idx.days
        if let r = f.range { days = days.filter { $0 >= calendar.startOfDay(for: r.lowerBound) && $0 <= r.upperBound } }
        if !f.kinds.isEmpty {
            let pinDays = Set(loadPins().keys.compactMap { dayOf($0, idx) })
            days = days.filter { d in
                let c = idx.counts[d] ?? DayCounts()
                return f.kinds.contains { k in
                    switch k {
                    case .voice: c.voice > 0
                    case .shot: c.shot + c.photo > 0
                    case .link: c.link > 0
                    case .task: c.task + c.other > 0
                    case .ask: c.ask > 0
                    case .pinned: pinDays.contains(d)
                    }
                }
            }
        }
        return days
    }

    private func estimatedRows(_ d: Date, idx: DayIndex, ctx: ProjectionContext) -> Int {
        isFolded(d, ctx: ctx) ? 1 : (idx.counts[d]?.total ?? 0) + 1
    }

    /// 以某日为中心载入窗口（冷启动传 `Date()`）。
    public func window(around day: Date, filter f: StreamFilter) async -> StreamWindow {
        locked {
            filter = f
            matches = nil
            summaryIDs = []
        }
        let idx = ensureIndex()
        prepareSummary()
        if f.isSearching { return searchWindow(f, idx) }
        generateDayNotes(idx)
        let days = eligibleDays(idx, filter: f)
        guard !days.isEmpty else {
            locked { windowDays = []; chunks = [:]; beforeFlag = false; afterFlag = false }
            publish()
            return StreamWindow(entries: entries, hasMoreBefore: false, anchor: nil)
        }
        let ctx = context()
        let target = calendar.startOfDay(for: day)
        let ai = days.lastIndex { $0 <= target } ?? 0
        var lo = ai, hi = ai
        var rows = estimatedRows(days[ai], idx: idx, ctx: ctx)
        var before = 0, after = 0
        while (before < Self.pageRows || after < Self.pageRows), (lo > 0 || hi < days.count - 1), rows < Self.maxWindowRows, hi - lo < Self.maxWindowDays {
            if lo > 0, before < Self.pageRows { lo -= 1; let r = estimatedRows(days[lo], idx: idx, ctx: ctx); before += r; rows += r }
            else if hi < days.count - 1, after < Self.pageRows { hi += 1; let r = estimatedRows(days[hi], idx: idx, ctx: ctx); after += r; rows += r }
            else { break }
        }
        let sel = Array(days[lo...hi])
        var built: [Date: [StreamEntry]] = [:]
        for d in sel { built[d] = buildChunk(day: d, ctx: ctx) }
        locked {
            windowDays = sel
            chunks = built
            beforeFlag = lo > 0
            afterFlag = hi < days.count - 1
        }
        publish()
        return StreamWindow(entries: entries, hasMoreBefore: hasMoreBefore, hasMoreAfter: hasMoreAfter, anchor: StreamProjector.dayID(days[ai], calendar))
    }

    private func searchWindow(_ f: StreamFilter, _ idx: DayIndex) -> StreamWindow {
        let refs = (try? vault.searchRefs(f.query, limit: 60, range: f.range)) ?? []
        var hit = Set<String>()
        var days = Set<Date>()
        for r in refs {
            guard let d = dayOf(r, idx) else { continue }
            hit.insert(r); days.insert(d)
        }
        // 引用批注的条：ref 即条 id；已软删除的不显示。
        locked { matches = hit }
        let ctx = context(matches: hit)
        let sorted = days.sorted()
        var built: [Date: [StreamEntry]] = [:]
        for d in sorted { built[d] = buildChunk(day: d, ctx: ctx) }
        locked { windowDays = sorted; chunks = built; beforeFlag = false; afterFlag = false }
        publish()
        return StreamWindow(entries: entries, hasMoreBefore: false, anchor: sorted.last.map { StreamProjector.dayID($0, calendar) })
    }

    public func loadEarlier() async { extend(earlier: true) }
    public func loadLater() async { extend(earlier: false) }

    private func extend(earlier: Bool) {
        guard locked({ matches == nil }) else { return }
        let idx = ensureIndex()
        let days = eligibleDays(idx, filter: locked { filter })
        let ctx = context()
        var cur = locked { windowDays }
        guard let edge = earlier ? cur.first : cur.last, var i = days.firstIndex(of: edge) else { return }
        var rows = 0
        var add: [Date] = []
        while rows < Self.pageRows {
            i += earlier ? -1 : 1
            guard days.indices.contains(i) else { break }
            add.append(days[i]); rows += estimatedRows(days[i], idx: idx, ctx: ctx)
        }
        guard !add.isEmpty else { locked { if earlier { beforeFlag = false } else { afterFlag = false } }; publish(); return }
        var built: [Date: [StreamEntry]] = [:]
        for d in add { built[d] = buildChunk(day: d, ctx: ctx) }
        cur = earlier ? add.reversed() + cur : cur + add
        let lastIdx = earlier ? days.firstIndex(of: cur.first!) ?? 0 : days.firstIndex(of: cur.last!) ?? 0
        locked {
            for (k, v) in built { chunks[k] = v }
            windowDays = cur
            if earlier { beforeFlag = lastIdx > 0 } else { afterFlag = lastIdx < days.count - 1 }
            // 内存窗口 ≤400 行：超出时丢弃远离阅读方向的一端。
            var total = cur.reduce(0) { $0 + (chunks[$1]?.count ?? 0) }
            while total > Self.maxWindowRows, cur.count > 1 {
                let dropped = earlier ? cur.removeLast() : cur.removeFirst()
                total -= chunks[dropped]?.count ?? 0
                chunks[dropped] = nil
                if earlier { afterFlag = true } else { beforeFlag = true }
            }
            windowDays = cur
        }
        publish()
    }

    public func setDay(_ day: Date, expanded isExpanded: Bool) {
        let id = StreamProjector.dayID(calendar.startOfDay(for: day), calendar)
        locked { if isExpanded { expanded.insert(id) } else { expanded.remove(id) } }
        refresh(days: [day])
    }

    /// 重新投影若干日并发布（窗口内已有的日；末尾新出现的日会追加）。
    public func refresh(days touched: [Date]) {
        invalidateIndex()
        let idx = ensureIndex()
        let ctx = context()
        var changed = false
        for t in touched {
            let d = calendar.startOfDay(for: t)
            let inWindow = locked { windowDays.contains(d) }
            if inWindow {
                let c = buildChunk(day: d, ctx: ctx)
                locked { chunks[d] = c }
                changed = true
            } else if locked({ !afterFlag && matches == nil && (windowDays.last.map { d > $0 } ?? true) }), idx.counts[d] != nil {
                let c = buildChunk(day: d, ctx: ctx)
                locked { chunks[d] = c; windowDays.append(d) }
                changed = true
            }
        }
        if changed || true { publish() }
    }

    /// 跨午夜 / 前台恢复：末尾补新日，不重载整个窗口。
    public func refreshTail() { refresh(days: [clock()]) }

    private func dayOf(_ ref: String, _ idx: DayIndex) -> Date? {
        if ref.hasPrefix("mem_") || ref.hasPrefix("shot_") || idx.memTime[ref] != nil { return idx.memTime[ref].map { calendar.startOfDay(for: $0) } }
        if ref.hasPrefix("ask_") { return (try? vault.ask(id: ref)).flatMap { $0 }.flatMap { $0.deletedAt == nil ? calendar.startOfDay(for: $0.createdAt) : nil } }
        if ref.hasPrefix("task_") { return (try? vault.task(id: ref)).flatMap { $0 }.flatMap { $0.deletedAt == nil ? calendar.startOfDay(for: $0.createdAt) : nil } }
        if ref.hasPrefix("appr_") { return (try? vault.approval(id: ref)).flatMap { $0 }.map { calendar.startOfDay(for: $0.createdAt) } }
        if ref.hasPrefix("set_") { return (try? vault.settingEvent(id: ref)).flatMap { $0 }.map { calendar.startOfDay(for: $0.createdAt) } }
        return idx.memTime[ref].map { calendar.startOfDay(for: $0) }
    }

    // MARK: - 截屏汇总（派生）

    private func prepareSummary() {
        let wm = try? vault.mark(.shotsSummarySeen, key: "shots")
        guard let wm, let seenAt = Double(wm.payload) else {
            // 首次：水位线设为现在，不回溯。
            try? vault.upsert(StreamMark(kind: .shotsSummarySeen, key: "shots", state: "seen", payload: String(clock().timeIntervalSince1970)))
            locked { summaryIDs = [] }
            return
        }
        let shots = ((try? vault.read("SELECT json FROM memories WHERE kind = 'screenshot' AND captured_at > ? AND deleted_at IS NULL ORDER BY captured_at",
                                      [.real(seenAt)]) { Vault.unjson($0.text(0), as: MemoryItem.self) }) ?? [])
            .filter { $0.entry == .screenshotAutomation }
        locked { summaryIDs = Set(shots.map(\.id)); summaryAt = shots.last?.capturedAt }
    }
    @ObservationIgnored private var summaryAt: Date?

    private func currentSummary() -> SummaryRow? {
        let (ids, at, ok) = locked { (summaryIDs, summaryAt, matches == nil && filter.kinds.isEmpty && !afterFlag) }
        guard ok, !ids.isEmpty, let at else { return nil }
        let dups = Int((try? vault.value(for: "screenshots.dups")) ?? "") ?? 0
        return SummaryRow(id: "sum_shots", at: at, count: ids.count, duplicates: dups, memoryIDs: Array(ids).sorted())
    }

    /// 汇总行被点开：水位线前移，截屏作为簇落回各自的日。
    public func acknowledgeShotsSummary() {
        try? vault.upsert(StreamMark(kind: .shotsSummarySeen, key: "shots", state: "seen", payload: String(clock().timeIntervalSince1970)))
        try? vault.setValue("0", for: "screenshots.dups")
        let days = Set(locked { summaryIDs }.compactMap { ensureIndex().memTime[$0] }.map { calendar.startOfDay(for: $0) })
        locked { summaryIDs = []; summaryAt = nil }
        refresh(days: Array(days))
    }

    // MARK: - DAY NOTE（本机计数，惰性生成一次并持久）

    private func generateDayNotes(_ idx: DayIndex) {
        let now = clock()
        let today = calendar.startOfDay(for: now)
        let cutoff = calendar.date(bySettingHour: StreamRules.dayNoteHour, minute: 0, second: 0, of: now) ?? now
        let ctxDays = idx.days.suffix(Self.maxWindowDays)
        for d in ctxDays {
            let c = idx.counts[d] ?? DayCounts()
            guard c.total >= StreamRules.dayNoteMin else { continue }
            guard d < today || (d == today && now >= cutoff) else { continue }
            let key = StreamProjector.dayID(d, calendar)
            if ((try? vault.mark(.daynote, key: key)) ?? nil) != nil { continue }
            let (from, to) = dayBounds(d)
            let waiting = (try? vault.approvals(states: [.waiting], from: from, to: to).count) ?? 0
            let tasks = (try? vault.tasks(from: from, to: to)) ?? []
            let queued = tasks.filter { $0.state == .queued }.count
            let unfinished = tasks.filter { [.queued, .sent, .running].contains($0.state) }.count
            let payload = Vault.json(DayNoteCounts(entries: c.total, pending: waiting + queued, unfinishedTasks: unfinished))
            try? vault.upsert(StreamMark(kind: .daynote, key: key, state: "generated", payload: payload, createdAt: min(now, to.addingTimeInterval(-1))))
        }
    }

    // MARK: - 查询

    public func entry(_ id: String) -> StreamEntry? {
        let hit: StreamEntry? = locked {
            for d in windowDays {
                for e in chunks[d] ?? [] {
                    if e.id == id { return e }
                    if case .cluster(let c) = e, let m = c.members.first(where: { $0.id == id }) { return .slip(m) }
                }
            }
            return nil
        }
        if hit != nil { return hit }
        let idx = ensureIndex()
        guard let d = dayOf(id, idx) else { return nil }
        var ctx = context()
        ctx.filter = .all
        ctx.matches = nil
        let (ins, c2) = buildInputs(day: d, folded: false, ctx: ctx)
        let counts = idx.counts[d] ?? DayCounts()
        return StreamProjector.project(day: d, inputs: ins, counts: counts, total: counts.total, ctx: c2).first { $0.id == id }
    }

    public func fullText(_ id: String) -> String? {
        if id.hasPrefix("ask_") { return (try? vault.ask(id: id))?.flatMap { $0.answer } }
        if let m = (try? vault.get(id: id)) ?? nil { return [m.userText, m.contentText].compactMap { $0 }.first { !$0.isEmpty } }
        return nil
    }

    // MARK: - 写入：保存先于理解

    @discardableResult
    private func save(_ item: MemoryItem) -> Bool {
        do { try vault.upsert(item); locked { unsaved[item.id] = nil }; return true }
        catch { locked { unsaved[item.id] = item }; return false }
    }

    public func submitText(_ text: String, attachments: [Attachment] = []) async -> String {
        await submit(text, attachments: attachments).first ?? ""
    }

    /// 同 `submitText`，但返回这次落盘的**所有**条 id（文字在前，附件按顺序）。意图路由的撤销 / Change 要把整次记下一起删掉。
    public func submit(_ text: String, attachments: [Attachment] = []) async -> [String] {
        let now = clock()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var items: [MemoryItem] = []

        if !trimmed.isEmpty {
            var it = MemoryItem(kind: .text, capturedAt: now, entry: .hiInput, userText: text)
            if trimmed.count > Self.maxTextLength, let a = try? importText(text, id: it.id) {
                it.kind = .file
                it.assets = [a]
            }
            it.title = Titler.title(for: it)
            items.append(it)
        }
        for (n, a) in attachments.prefix(Self.maxAttachments).enumerated() {
            let at = now.addingTimeInterval(Double(n + 1) * 0.001)
            switch a {
            case .text(let s):
                var it = MemoryItem(kind: .text, capturedAt: at, entry: .hiInput, userText: s); it.title = Titler.title(for: it); items.append(it)
            case .link(let u, let app):
                var it = MemoryItem(kind: .link, capturedAt: at, entry: .hiInput, sourceApp: app, url: u.absoluteString); it.title = Titler.title(for: it); items.append(it)
            case .image(let u):
                var it = MemoryItem(kind: .photo, capturedAt: at, entry: .hiInput)
                if let (p, b) = try? vault.importFile(u, move: false) { it.assets = [.init(role: .original, path: p, mime: Self.mime(u), bytes: b)] }
                it.title = Titler.title(for: it); it.status = .processing; items.append(it)
            case .file(let u, let mime):
                var it = MemoryItem(kind: .file, capturedAt: at, entry: .hiInput)
                if let (p, b) = try? vault.importFile(u, move: false) { it.assets = [.init(role: .original, path: p, mime: mime ?? Self.mime(u), bytes: b)] }
                it.title = Titler.title(for: it); items.append(it)
            }
        }
        guard !items.isEmpty else { return [] }
        for it in items { save(it) }
        invalidateIndex()
        let days = Set(items.map { calendar.startOfDay(for: $0.capturedAt) })
        let ids = items.map(\.id)
        // 理解在落盘之后：刷新流 + 后台批注。不阻塞返回。
        track(Task { [weak self] in
            guard let self else { return }
            self.refresh(days: Array(days))
            for id in ids { await self.enrich(id) }
        })
        return ids
    }

    private static func mime(_ u: URL) -> String { UTType(filenameExtension: u.pathExtension)?.preferredMIMEType ?? "application/octet-stream" }

    private func importText(_ text: String, id: String) throws -> MemoryItem.Asset {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(id).txt")
        try Data(text.utf8).write(to: tmp)
        let (p, b) = try vault.importFile(tmp, preferredName: "\(id).txt")
        return .init(role: .original, path: p, mime: "text/plain", bytes: b)
    }

    /// 重试落盘失败的条（不吞字：文本一直在 `unsaved` 里）。
    @discardableResult
    public func retrySave(_ id: String) -> Bool {
        guard let it = locked({ unsaved[id] }) else { return true }
        let ok = save(it)
        refresh(days: [it.capturedAt])
        return ok
    }

    private func track(_ t: Task<Void, Never>) { locked { enrichTasks.append(t) } }

    /// 等待后台批注完成（测试/自检用）。
    public func waitForEnrichment() async {
        while true {
            let ts = locked { let t = enrichTasks; enrichTasks = []; return t }
            if ts.isEmpty { return }
            for t in ts { await t.value }
        }
    }

    // MARK: - 批注（后台理解）

    /// 只写批注 + 标题 + 状态；**永不修改 userText**。
    private var enrichInFlight: Set<String> = []
    public func enrich(_ id: String) async {
        guard enrichInFlight.insert(id).inserted else { return }    // 同一条不并发跑两遍（否则批注重复）
        defer { enrichInFlight.remove(id) }
        guard let item = (try? vault.get(id: id)) ?? nil, item.status == .captured || item.status == .processing else { return }
        var notes: [EnrichmentOutput.Note] = []
        var title: String?
        if detectsDates, item.kind == .text, let t = item.userText, let d = DateEntity.detect(in: t, now: clock(), calendar: calendar) {
            notes.append(.init(kind: .entity, text: d))
        }
        for e in enrichers {
            let out = await e(item)
            if let t = out.title, !t.isEmpty { title = t }
            notes += out.notes
        }
        guard var latest = (try? vault.get(id: id)) ?? nil else { return }     // 期间可能被删
        for n in notes {
            try? vault.upsert(AnnotationRecord(memoryID: id, entryRef: id, kind: n.kind, text: n.text))
        }
        if let title {
            latest.title = title
            if latest.kind != .text { try? vault.upsert(AnnotationRecord(memoryID: id, entryRef: id, kind: .title, text: title)) }
        }
        if latest.status != .failed, !(latest.kind == .voice && latest.status == .processing) { latest.status = .ready }
        try? vault.upsert(latest)
        refresh(days: [latest.capturedAt])
    }

    /// 写一条批注（采集引擎用：被打断、没认出文字、来自 App 等）。
    @discardableResult
    public func annotate(_ ref: String, kind: AnnotationRecord.Kind = .info, text: String, original: String? = nil) -> String {
        let a = AnnotationRecord(memoryID: ref.hasPrefix("mem_") ? ref : nil, entryRef: ref, kind: kind, text: text, original: original)
        try? vault.upsert(a)
        if let d = dayOf(ref, ensureIndex()) { refresh(days: [d]) }
        return a.id
    }

    private func mutateAnnotation(_ id: String, _ body: (inout AnnotationRecord) -> Void) {
        guard var a = (try? vault.annotation(id: id)) ?? nil else { return }
        body(&a)
        try? vault.upsert(a)
        if let d = dayOf(a.entryRef, ensureIndex()) { refresh(days: [d]) }
    }

    public func acceptAnnotation(_ id: String) { mutateAnnotation(id) { $0.state = .ownInk } }
    public func dismissAnnotation(_ id: String) { mutateAnnotation(id) { $0.state = .dismissed } }
    /// 还原：丢弃改写，行恢复显示 userText（本来就从未被覆盖）。
    public func revertRewrite(_ id: String) { mutateAnnotation(id) { $0.state = .dismissed } }
    /// 直接改批注文字 = 变成你的墨。
    public func editAnnotation(_ id: String, text: String) { mutateAnnotation(id) { $0.text = text; $0.state = .ownInk } }

    // MARK: - 删除 / 撤销 / 钉住

    public func delete(_ id: String) {
        let idx = ensureIndex()
        guard let day = dayOf(id, idx) else { return }
        var at = idx.memTime[id] ?? day
        let now = clock()
        if id.hasPrefix("ask_"), var a = (try? vault.ask(id: id)) ?? nil { a.deletedAt = now; at = a.createdAt; try? vault.upsert(a) }
        else if id.hasPrefix("task_"), var t = (try? vault.task(id: id)) ?? nil {
            guard [.done, .failed, .cancelled, .draft].contains(t.state) else { return }     // 进行中任务不可删（先取消）
            t.deletedAt = now; at = t.createdAt; try? vault.upsert(t)
        }
        else if id.hasPrefix("appr_") || id.hasPrefix("set_") || id.hasPrefix("mark_") { return }   // 审批记录不可删（审计）
        else { try? vault.softDelete(id: id, at: now) }
        locked {
            undoRows[id] = UndoRowModel(id: "undo_" + id, targetID: id, at: at, expiresAt: now.addingTimeInterval(StreamRules.undoSeconds))
            undoOrder.removeAll { $0 == id }; undoOrder.append(id)
            while undoOrder.count > StreamRules.undoKeep { undoRows[undoOrder.removeFirst()] = nil }
        }
        refresh(days: [day])
    }

    /// 撤销行超时塌缩（条保持软删除，7 天内可在「最近删除」找回）。
    public func expireUndo(_ id: String) {
        guard let day = locked({ () -> Date? in let u = undoRows[id]; undoRows[id] = nil; undoOrder.removeAll { $0 == id }; return u?.at }) else { return }
        refresh(days: [day])
    }

    public func undoDelete(_ id: String) {
        let at = locked { () -> Date? in let u = undoRows[id]; undoRows[id] = nil; undoOrder.removeAll { $0 == id }; return u?.at }
        if id.hasPrefix("ask_"), var a = (try? vault.ask(id: id, includeDeleted: true)) ?? nil { a.deletedAt = nil; try? vault.upsert(a) }
        else if id.hasPrefix("task_"), var t = (try? vault.task(id: id)) ?? nil { t.deletedAt = nil; try? vault.upsert(t) }
        else { try? vault.restore(id: id) }
        refresh(days: [at ?? clock()])
    }

    public func pin(_ id: String, _ on: Bool) {
        try? vault.setPinned(id, on, at: clock())
        locked { pins = nil }
        if let d = dayOf(id, ensureIndex()) { refresh(days: [d]) }
    }

    public func markSeen(_ id: String) {
        guard !loadSeen().contains(id) else { return }
        try? vault.upsert(StreamMark(kind: .seen, key: id, state: "seen", createdAt: clock()))
        locked { seen?.insert(id) }
        // 就地熄灭未读点，不重投影。
        locked {
            for d in windowDays {
                guard var arr = chunks[d], let i = arr.firstIndex(where: { $0.id == id }), case .slip(var s) = arr[i] else { continue }
                s.unread = false; arr[i] = .slip(s); chunks[d] = arr
            }
        }
        publish()
    }

    // MARK: - 设置事件

    @discardableResult
    public func recordSetting(key: String, from: String, to: String) -> String {
        let e = SettingEvent(key: key, from: from, to: to, createdAt: clock())
        try? vault.upsert(e)
        refresh(days: [e.createdAt])
        return e.id
    }

    /// 标记已撤销（反向写回由调用方——AppModel——完成）。
    public func markSettingUndone(_ id: String) {
        guard var e = (try? vault.settingEvent(id: id)) ?? nil else { return }
        e.undone = true
        try? vault.upsert(e)
        refresh(days: [e.createdAt])
    }

    // MARK: - Ask

    public func ask(_ question: String, range: ClosedRange<Date>?) -> AsyncStream<AskEvent> {
        let initial = AskRecord(question: question, rangeFrom: range?.lowerBound, rangeTo: range?.upperBound, state: .searching, createdAt: clock())
        try? vault.upsert(initial)       // 先落盘：杀进程后重启落为 failed
        invalidateIndex()
        refresh(days: [initial.createdAt])
        let upstream = askProvider?(question, range)
        return AsyncStream { cont in
            let task = Task { [weak self] in
                guard let self else { cont.finish(); return }
                var rec = initial
                var text = ""
                var failed: AskFailure?
                var gotCitations = false
                func persist() { try? self.vault.upsert(rec); self.refresh(days: [rec.createdAt]) }
                if let upstream {
                    for await ev in upstream {
                        if Task.isCancelled { break }
                        switch ev {
                        case .citations(let ids): gotCitations = true; rec.citationIDs = ids; rec.state = .streaming; persist()
                        case .text(let c): text += c; rec.answer = text; rec.state = .streaming
                            if text.count < 400 || text.count % 8 == 0 { persist() }
                        case .privacy(let u, let r, let b, let m): rec.usedCount = u; rec.redactedCount = r; rec.blockedCount = b; rec.model = m
                        case .failed(let f): failed = f
                        }
                        cont.yield(ev)
                    }
                } else {
                    failed = .noModel
                }
                if Task.isCancelled && failed == nil && rec.state == .streaming { failed = .interrupted }
                if let f = failed {
                    rec.failure = f.rawValue
                    if text.isEmpty, f == .offline || f == .noModel {
                        // 离线 / 无模型：给本机检索到的相关记忆（§5.12）。
                        if !gotCitations || rec.citationIDs.isEmpty {
                            let hits = (try? self.vault.search(question, limit: 8, range: range)) ?? []
                            rec.citationIDs = hits.map(\.id)
                            if upstream == nil { cont.yield(.citations(rec.citationIDs)) }
                        }
                        rec.state = .local
                    } else { rec.state = .failed }
                    if upstream == nil { cont.yield(.failed(f)) }
                } else {
                    rec.state = .done
                }
                persist()
                cont.finish()
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }

    /// 重来：新 ask 行 supersede 旧的（旧回答保留，事实不重算）。
    public func redoAsk(_ id: String) -> AsyncStream<AskEvent>? {
        guard var old = (try? vault.ask(id: id)) ?? nil else { return nil }
        let range: ClosedRange<Date>? = old.rangeFrom.flatMap { f in old.rangeTo.map { f...$0 } }
        let stream = ask(old.question, range: range)
        if let newest = ((try? vault.asks(from: old.createdAt)) ?? []).last(where: { $0.id != id }) {
            old.supersededBy = newest.id
            try? vault.upsert(old)
            refresh(days: [old.createdAt, newest.createdAt])
        }
        return stream
    }

    // MARK: - 维护

    /// 前台：过期审批、物理删除超 7 天的软删除、刷新窗口。
    public func housekeeping() {
        _ = try? vault.expireApprovals(now: clock())
        _ = try? vault.purgeDeleted(now: clock())
        invalidateIndex()
    }
}

// MARK: - 日期实体（本机，<50ms）

enum DateEntity {
    static func detect(in text: String, now: Date, calendar: Calendar) -> String? {
        guard let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
        let ns = text as NSString
        guard let m = det.firstMatch(in: text, options: [], range: NSRange(location: 0, length: min(ns.length, 400))), let d = m.date else { return nil }
        return d.formatted(.dateTime.weekday(.abbreviated).month(.twoDigits).day(.twoDigits))
    }
}

// MARK: - Vault 辅助：截图去重、汇总

extension Vault {
    public func ask(id: String, includeDeleted: Bool) throws -> AskRecord? {
        try asks(includeDeleted: includeDeleted).first { $0.id == id }
    }

    /// 同哈希的已有记忆（截图去重）。
    public func memoryID(withSHA256 hash: String) throws -> String? {
        try read("SELECT id FROM memories WHERE deleted_at IS NULL AND json LIKE ? LIMIT 1", [.text("%\"sha256\":\"\(hash)\"%")]) { $0.text(0) }.first
    }

    /// 截图重复：原条显示 `DUP` 章，不新增条；汇总行计数 +1。
    public func noteScreenshotDuplicate(of id: String) throws {
        let n = Int(try mark(.dup, key: id)?.payload ?? "") ?? 0
        try upsert(StreamMark(kind: .dup, key: id, state: "dup", payload: String(n + 1)))
        let total = Int(try value(for: "screenshots.dups") ?? "") ?? 0
        try setValue(String(total + 1), for: "screenshots.dups")
    }
}
