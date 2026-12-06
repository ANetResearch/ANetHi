import Foundation

// Home history (round 6, owner item 5): scrolling up on Home shows the past like a conversation. Nothing new is stored: the rows are
// read from what the vault already keeps (memories, asks, tasks) plus the local agent's run records and the in-memory chat turns,
// which the app hands in as `HistoryItem`s. Pure value types and a paged reader; the view lives in the app (`Home/HomeHistory*`).

/// One thing that happened, as Home's history shows it: the owner's words (small, grey) and what Hi said or did (normal text).
public struct HistoryItem: Identifiable, Equatable, Hashable, Sendable {
    public enum Kind: String, Sendable, Hashable {
        /// A kept note (typed); `said` is the owner's words.
        case note
        case voice, photo, screenshot, link, file, tell
        /// A note Hi wrote (a run's report, `capture_note`): a document, opened through the Peek.
        case document
        /// A result Hi kept (a kept run / chat answer, a computer task's result).
        case result
        /// A recall question and its answer.
        case ask
        /// A task sent to the computer (`TaskRecord`).
        case task
        /// A run of the local agent (journal record).
        case run
        /// A chat turn (memory only, never stored: present for this launch only).
        case chat
    }

    public enum Outcome: String, Sendable, Hashable { case none, done, failed, stopped, working }

    public var id: String
    public var at: Date
    public var kind: Kind
    /// The owner's own words; nil when there are none (a photo, a link).
    public var said: String?
    /// What Hi said: an answer, a run's result, a document's title; nil when Hi said nothing.
    public var hi: String?
    /// A short label for things without words (a link's host, a file's name, a photo's title).
    public var label: String?
    /// Hi's tag on the note (the reminder / to-do line, `intent.todo.tag.at`), shown under it.
    public var tag: String?
    public var outcome: Outcome
    /// The stream entry the Peek opens (`mem_` / `ask_` / `task_`); nil = opened by its own drawer (a run, a chat turn).
    public var entryID: String?
    /// A run's saved note (its report): the row opens it.
    public var noteID: String?

    public init(id: String, at: Date, kind: Kind, said: String? = nil, hi: String? = nil, label: String? = nil, tag: String? = nil,
                outcome: Outcome = .none, entryID: String? = nil, noteID: String? = nil) {
        self.id = id; self.at = at; self.kind = kind; self.said = said; self.hi = hi; self.label = label; self.tag = tag
        self.outcome = outcome; self.entryID = entryID; self.noteID = noteID
    }
}

/// One day of history (the sticky date chip and its rows, oldest first).
public struct HistoryDay: Identifiable, Equatable, Sendable {
    /// `day_yyyy-MM-dd` (`StreamProjector.dayID`).
    public var id: String
    public var date: Date
    public var items: [HistoryItem]
    public init(id: String, date: Date, items: [HistoryItem]) { self.id = id; self.date = date; self.items = items }
}

/// Reads history from the vault, a page at a time, newest page first. Thread-safe as the vault is; no state of its own.
public struct HistoryFeed: Sendable {
    /// Rows per page.
    public static let pageSize = 60
    /// Text budgets: a row shows a few lines, the Peek has the rest.
    public static let saidBudget = 280
    public static let hiBudget = 400

    public let vault: Vault
    public init(vault: Vault) { self.vault = vault }

    public struct Page: Sendable, Equatable {
        /// Newest first.
        public var items: [HistoryItem]
        /// Pass as `before` for the next (older) page; nil = this was the oldest page.
        public var next: Date?
    }

    /// Items strictly older than `before` (nil = up to now), newest first, about `limit` of them. The page never splits one timestamp:
    /// every item at the oldest time taken is in it, so the next page (`< next`) misses nothing and repeats nothing.
    public func page(before: Date?, limit: Int = HistoryFeed.pageSize) -> Page {
        let limit = max(1, limit)
        // Each table gives its newest `limit + 1`: the merged first `limit` are then the true newest overall. Fewer than that merged
        // means every table ran out: this is the oldest page.
        var all = items(before: before, since: nil, limit: limit + 1)
        all.sort(by: Self.newestFirst)
        guard all.count > limit else { return Page(items: all, next: nil) }
        let edge = all[limit - 1].at
        // Newer than the edge: complete. At the edge: read that moment whole (a table may hold more rows at it than it returned).
        // "At" is within `tick`: a memory's time comes from its JSON, the window from the REAL column; they can differ by an ulp.
        let page = Self.dedup(all.filter { $0.at >= edge.addingTimeInterval(Self.tick) } + items(around: edge)).sorted(by: Self.newestFirst)
        return Page(items: page, next: edge.addingTimeInterval(-Self.tick))
    }

    /// Everything at or after `since` (the newest page again after something was kept, answered or deleted), newest first.
    public func since(_ since: Date, limit: Int = 2000) -> [HistoryItem] {
        items(before: nil, since: since, limit: limit).sorted(by: Self.newestFirst)
    }

    static func newestFirst(_ a: HistoryItem, _ b: HistoryItem) -> Bool { a.at != b.at ? a.at > b.at : a.id > b.id }

    static func dedup(_ items: [HistoryItem]) -> [HistoryItem] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }

    /// One moment, for page edges (1 ms).
    public static let tick: TimeInterval = 0.001

    private func items(around t: Date) -> [HistoryItem] {
        items(before: t.addingTimeInterval(Self.tick), since: t.addingTimeInterval(-Self.tick), limit: 10_000)
    }

    private func items(before: Date?, since: Date?, limit: Int) -> [HistoryItem] {
        let mems = (try? vault.memoriesNewestFirst(before: before, since: since, limit: limit)) ?? []
        let asks = (try? vault.asksNewestFirst(before: before, since: since, limit: limit)) ?? []
        let tasks = ((try? vault.tasksNewestFirst(before: before, since: since, limit: limit)) ?? []).filter { !$0.isHarnessInternal }
        let tags = (try? vault.annotations(forRefs: mems.map(\.id))) ?? [:]
        var out: [HistoryItem] = []
        out.reserveCapacity(mems.count + asks.count + tasks.count)
        for m in mems { out.append(Self.item(m, tags: tags[m.id] ?? [])) }
        for a in asks { out.append(Self.item(a)) }
        for t in tasks { out.append(Self.item(t)) }
        return out
    }

    // MARK: Mapping (pure)

    public static func clip(_ s: String?, _ n: Int) -> String? {
        guard let s else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        return t.count > n ? String(t.prefix(n)) + "…" : t
    }

    public static func item(_ m: MemoryItem, tags: [AnnotationRecord] = []) -> HistoryItem {
        let tag = tags.last { $0.kind == .entity && $0.state != .dismissed }?.text
        let title = clip(m.title, 120)
        var i = HistoryItem(id: m.id, at: m.capturedAt, kind: .note, tag: tag, entryID: m.id)
        switch m.kind {
        case .text:
            if m.entry == .agent {
                // A note the agent saved (a research report): Hi's words, a document.
                i.kind = .document
                i.hi = title ?? clip(m.contentText, 120)
            } else {
                let rewrite = tags.last { $0.kind == .rewrite && $0.state != .dismissed }?.text
                i.said = clip(rewrite ?? m.userText ?? m.contentText, saidBudget)
            }
        case .voice:
            i.kind = .voice
            i.said = clip(m.userText ?? m.contentText, saidBudget)
        case .photo, .screenshot:
            i.kind = m.kind == .photo ? .photo : .screenshot
            i.said = clip(m.userText, saidBudget)
            i.label = title ?? clip(m.contentText, 80)
        case .link:
            i.kind = .link
            i.said = clip(m.userText, saidBudget)
            i.label = title ?? m.url.flatMap { URL(string: $0)?.host() } ?? clip(m.url, 80)
        case .file:
            i.kind = .file
            i.said = clip(m.userText, saidBudget)
            i.label = title
        case .screenNarration:
            i.kind = .tell
            i.said = clip(m.userText ?? m.contentText, saidBudget)
            i.label = title
        case .agentResult:
            i.kind = .result
            i.said = clip(m.userText, saidBudget)
            i.hi = clip(m.contentText, hiBudget) ?? title
        }
        return i
    }

    public static func item(_ a: AskRecord) -> HistoryItem {
        let outcome: HistoryItem.Outcome = switch a.state {
        case .done, .local: .done
        case .failed: .failed
        case .searching, .streaming: .working
        }
        return HistoryItem(id: a.id, at: a.createdAt, kind: .ask, said: clip(a.question, saidBudget), hi: clip(a.answer, hiBudget), outcome: outcome, entryID: a.id)
    }

    public static func item(_ t: TaskRecord) -> HistoryItem {
        let outcome: HistoryItem.Outcome = switch t.state {
        case .done: .done
        case .failed: .failed
        case .cancelled: .stopped
        default: .working
        }
        return HistoryItem(id: t.id, at: t.createdAt, kind: .task, said: clip(t.title, saidBudget), outcome: outcome, entryID: t.id)
    }
}

/// Puts the vault's pages and the app's own rows (runs, chat turns) on one timeline, grouped by day. Pure.
public enum HistoryTimeline {
    /// - Parameters:
    ///   - stored: the vault rows loaded so far (any order).
    ///   - extras: rows the vault does not hold (local runs, chat turns), all of them.
    ///   - oldestLoaded: the oldest vault time loaded while older pages remain; extras older than it wait for their page (so a run
    ///     from last month never shows above yesterday's notes before last month is loaded). nil = everything is loaded.
    ///   - excluding: ids on the Stage right now (the present is not repeated above it).
    public static func days(stored: [HistoryItem], extras: [HistoryItem], oldestLoaded: Date?, excluding: Set<String>,
                            calendar: Calendar) -> [HistoryDay] {
        var byID: [String: HistoryItem] = [:]
        for i in stored { byID[i.id] = i }
        for i in extras where oldestLoaded.map({ i.at >= $0 }) ?? true { byID[i.id] = i }
        // A kept run / chat answer is a memory `mem_<id>`: the run's own row already says it, so the copy is not repeated.
        for i in extras where byID[i.id] != nil { byID["mem_" + i.id] = nil }
        for id in excluding { byID[id] = nil }
        let sorted = byID.values.sorted { $0.at != $1.at ? $0.at < $1.at : $0.id < $1.id }
        var out: [HistoryDay] = []
        for i in sorted {
            let d = calendar.startOfDay(for: i.at)
            if let last = out.last, last.date == d { out[out.count - 1].items.append(i) }
            else { out.append(HistoryDay(id: StreamProjector.dayID(d, calendar), date: d, items: [i])) }
        }
        return out
    }
}
