import Foundation
import HiAgent
import HiCore
import Observation

/// Home's past (round 6, owner item 5): what scrolling up on Home shows, grouped by day, oldest at the top, newest just above the present.
///
/// Nothing is stored for it: the rows are the vault's memories, asks and tasks (`HistoryFeed`, read a page at a time off the main actor),
/// the local agent's runs (its journal, `LocalAgent.Environment.archive`, plus the runs in memory) and this launch's chat turns (chat
/// answers are never stored; a kept one is a memory). What is on the Stage right now is left out (`present`): the present is not repeated.
@MainActor @Observable
final class HomeHistory {
    /// The timeline, oldest day first.
    private(set) var days: [HistoryDay] = []
    /// Older pages remain in the vault.
    private(set) var hasMore = true
    /// Bumps on every change of `days` (the view re-checks whether it still needs an older page).
    private(set) var revision = 0
    private(set) var itemCount = 0

    @ObservationIgnored private weak var session: NoteSession?
    @ObservationIgnored private var feed: HistoryFeed?
    @ObservationIgnored private var stored: [String: HistoryItem] = [:]
    /// Next page: strictly older than this.
    @ObservationIgnored private var cursor: Date?
    /// The newest page's lower bound: everything at or after it is read again when something changes.
    @ObservationIgnored private var headSince: Date = .distantPast
    @ObservationIgnored private var loading = false
    @ObservationIgnored private var started = false
    @ObservationIgnored private var archive: [String: HistoryItem] = [:]
    @ObservationIgnored private var present: Set<String> = []
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var byID: [String: HistoryItem] = [:]

    /// How many journal runs the history reads (newest first).
    static let archiveLimit = 500

    var isEmpty: Bool { itemCount == 0 }

    func item(_ id: String) -> HistoryItem? { byID[id] }

    // MARK: Start

    func start(session: NoteSession) {
        guard !started else { return }
        started = true
        self.session = session
        feed = HistoryFeed(vault: session.store.vault)
        loadEarlier()
        observe()
        Task { [weak self] in
            let records = await session.localAgent.env.archive(Self.archiveLimit)
            guard let self else { return }
            var out: [String: HistoryItem] = [:]
            for r in records { let i = Self.item(r); out[i.id] = i }
            self.archive = out
            self.rebuild()
        }
    }

    /// Re-read the newest page when the stream, the runs or the chat change (debounced: an answer streaming changes the stream often).
    private func observe() {
        guard let session else { return }
        withObservationTracking {
            _ = session.entries
            _ = session.localAgent.runs
            _ = session.chat.turns
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleRefresh()
                self?.observe()
            }
        }
    }

    private func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await self?.refreshHead()
        }
    }

    // MARK: Paging

    /// The next older page (no-op while one is loading or none is left; `recheck` looks once more after the feed ran out).
    func loadEarlier(recheck: Bool = false) {
        guard !loading, hasMore || recheck, let feed, let session else { return }
        loading = true
        let before = cursor
        let first = cursor == nil
        Task { [weak self] in
            let page = await Task.detached(priority: .userInitiated) { feed.page(before: before) }.value
            guard let self else { return }
            for i in page.items { self.stored[i.id] = i }
            // Out of pages: keep the cursor at the oldest row read, so a later look (below) asks only for what is older still.
            self.cursor = page.next ?? page.items.last.map { $0.at.addingTimeInterval(-HistoryFeed.tick) } ?? before
            self.hasMore = page.next != nil
            if first { self.headSince = page.items.last?.at ?? session.calendar.startOfDay(for: session.now) }
            self.loading = false
            self.rebuild()
        }
    }

    /// Everything at or after the newest page's bound again: new rows arrive, changed rows update, deleted rows leave.
    func refreshHead() async {
        guard let feed, started else { return }
        let since = headSince
        let fresh = await Task.detached(priority: .utility) { feed.since(since) }.value
        stored = stored.filter { $0.value.at < since }
        for i in fresh { stored[i.id] = i }
        rebuild()
        // The store changed: "nothing older" may no longer hold (the first page was read while the vault was still filling, on a
        // first launch, a restore or a fixture). One quiet look below the oldest row read; paging resumes if it finds any.
        if !hasMore { loadEarlier(recheck: true) }
    }

    /// A row the owner opened may have been forgotten from its Peek: drop it when the vault no longer has it.
    func revalidate(_ id: String) {
        guard let session, stored[id] != nil else { return }
        let vault = session.store.vault
        let gone: Bool = if id.hasPrefix("ask_") { ((try? vault.ask(id: id)) ?? nil)?.deletedAt != nil || ((try? vault.ask(id: id)) ?? nil) == nil }
            else if id.hasPrefix("task_") { ((try? vault.task(id: id)) ?? nil)?.deletedAt != nil || ((try? vault.task(id: id)) ?? nil) == nil }
            else { ((try? vault.get(id: id)) ?? nil) == nil }
        if gone { stored[id] = nil; rebuild() }
    }

    /// What is on the Stage now (and queued behind it): not repeated in the history.
    func setPresent(_ ids: Set<String>) {
        guard ids != present else { return }
        present = ids
        rebuild()
    }

    // MARK: Timeline

    private func rebuild() {
        guard let session else { return }
        var extras = archive
        for r in session.localAgent.runs { let i = Self.item(r); extras[i.id] = i }
        for t in session.chat.turns { if let i = Self.item(t) { extras[i.id] = i } }
        let d = HistoryTimeline.days(stored: Array(stored.values), extras: Array(extras.values), oldestLoaded: hasMore ? cursor : nil,
                                     excluding: present, calendar: session.calendar)
        var index: [String: HistoryItem] = [:]
        var n = 0
        for day in d { for i in day.items { index[i.id] = i; n += 1 } }
        byID = index
        if d != days { days = d; revision += 1 }
        itemCount = n
    }

    // MARK: Rows the vault does not hold

    static func item(_ r: RunRecord) -> HistoryItem {
        var i = HistoryItem(id: r.requestID, at: r.startedAt, kind: .run, said: HistoryFeed.clip(LocalAgent.userText(fromGoal: r.goal), HistoryFeed.saidBudget))
        switch (r.state, r.outcome) {
        case (.done, .done(let t)?): i.hi = HistoryFeed.clip(t, HistoryFeed.hiBudget); i.outcome = .done
        case (.done, _): i.outcome = .done
        case (.failed, .failed(let why)?): i.outcome = why == "aborted" ? .stopped : .failed
        case (.failed, _): i.outcome = .failed
        default: i.outcome = .working
        }
        return i
    }

    static func item(_ r: LocalAgent.Run) -> HistoryItem {
        var i = HistoryItem(id: r.id, at: r.startedAt, kind: .run, said: HistoryFeed.clip(r.text, HistoryFeed.saidBudget),
                            hi: HistoryFeed.clip(r.result, HistoryFeed.hiBudget), noteID: r.noteID)
        switch r.phase {
        case .done: i.outcome = .done
        case .failed: i.outcome = .failed
        case .stopped: i.outcome = .stopped
        default: i.outcome = .working
        }
        return i
    }

    static func item(_ t: ChatThread.Turn) -> HistoryItem? {
        switch t.phase {
        case .thinking, .streaming: return nil
        case .done, .stopped:
            return HistoryItem(id: t.id, at: t.at, kind: .chat, said: HistoryFeed.clip(t.question, HistoryFeed.saidBudget),
                               hi: HistoryFeed.clip(t.answer, HistoryFeed.hiBudget), outcome: .done)
        case .failed:
            return HistoryItem(id: t.id, at: t.at, kind: .chat, said: HistoryFeed.clip(t.question, HistoryFeed.saidBudget), outcome: .failed)
        }
    }
}
