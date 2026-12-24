import Foundation

// Contract 1.3 on the phone: following a task while it is on screen, and presence. Rules (ia-spec 0.2, contract `topics/sessions.rst`):
// - A task on screen in the foreground is followed with waiting reads (`wait_s` 15): its transcript's changes after the cursor when
//   this phone may read the transcript, else its session. A new step arrives within about a second of the agent writing it.
// - At most one waiting read per session and four per Inbox, one of them kept for the list of sessions (`InboxLiveSlots`), as each
//   Inbox counts the reads of a device. A read the phone gave up (the screen went away, the app left the foreground) keeps its slot
//   until the Inbox's wait has surely ended, because the Inbox still holds it until then.
// - While the app is visible, the list of sessions of every Inbox with `live` is followed with waiting reads too (`runListLive`), so
//   that a session's Working state shows within about a second on the task list.
// - Waiting reads stop when the screen goes away or the app leaves the foreground, and never run in a background wake.
// - A computer without `live` keeps today's refresh: the foreground tick (`pollWatched`) fetches the newer entries while the session works.
// - The reset rule: an answer with `reset` replaces the cached transcript with its page (never a gap); otherwise the entries changed or
//   added replace or join the cache (changed in place: their cached tool entry goes), and removed entries go.
// - Presence (`presence`): reported to every Inbox that has the feature when the app becomes visible, when what it shows changes, at
//   most 60 s after the last report while visible, and when it stops being visible (so that the Inbox no longer counts this phone as
//   showing the task). The Inbox counts a waiting read as presence until it ends, also a read the phone gave up; so when the phone leaves
//   with such reads held, "not visible" is reported once more after they have surely ended.
// - A read the phone gave up (its task cancelled) says nothing about the computer: it never marks the computer unreachable.

/// The waiting reads of this phone: at most one per session, at most `limit` (4) per Inbox, of which one is reserved for the list of
/// sessions (`list`). Pure; the client holds one.
public struct InboxLiveSlots: Sendable, Equatable {
    public struct Hold: Sendable, Equatable {
        public var id: Int
        public var inbox: String
        public var session: String
        /// Set when the phone gave the read up: the slot stays taken until then (the Inbox may still hold the read).
        public var abandonedUntil: Date?
    }
    public private(set) var holds: [Hold] = []
    private var next = 0
    public let limit: Int
    public init(limit: Int = InboxWire.maxWaitsDevice) { self.limit = limit }
    /// The slot of the list of sessions (`sessions` with a cursor), one per Inbox.
    public static let list = "*list"

    /// Takes a slot for a waiting read of `session` (or `list`) on `inbox`: its id, or nil when the read must not start now (a read of
    /// that session still runs, or the Inbox's slots are taken: `limit` in all, the list's slot kept free for the list). A read of the
    /// same session that was given up is replaced: the Inbox ends the older read when the newer one arrives in its slot.
    public mutating func acquire(inbox: String, session: String, now: Date) -> Int? {
        expire(now)
        if let i = holds.firstIndex(where: { $0.inbox == inbox && $0.session == session }) {
            guard holds[i].abandonedUntil != nil else { return nil }
            holds.remove(at: i)
        }
        let mine = holds.filter { $0.inbox == inbox }
        guard mine.count < limit else { return nil }
        if session != Self.list, mine.filter({ $0.session != Self.list }).count >= limit - 1 { return nil }
        next += 1
        holds.append(Hold(id: next, inbox: inbox, session: session, abandonedUntil: nil))
        return next
    }

    /// The read `id` ended. `abandoned`: the phone gave it up, or its answer did not come back, so the Inbox may still hold it; its
    /// slot stays taken until `maxWaitS` (and 2 s) after it started. Otherwise the slot is free at once.
    public mutating func release(_ id: Int, abandoned: Bool, startedAt: Date, now: Date) {
        guard let i = holds.firstIndex(where: { $0.id == id }) else { return }
        if abandoned {
            let until = startedAt.addingTimeInterval(TimeInterval(InboxWire.maxWaitS + 2))
            if until > now { holds[i].abandonedUntil = until } else { holds.remove(at: i) }
        } else {
            holds.remove(at: i)
        }
    }

    /// Slots of reads given up whose time has passed are free again.
    public mutating func expire(_ now: Date) { holds.removeAll { h in h.abandonedUntil.map { $0 <= now } ?? false } }

    /// Reads held now, the given-up ones included.
    public var count: Int { holds.count }
    /// Reads held now on one Inbox.
    public func count(inbox: String) -> Int { holds.filter { $0.inbox == inbox }.count }
    /// Whether a read of `session` is running (not given up).
    public func running(inbox: String, session: String) -> Bool {
        holds.contains { $0.inbox == inbox && $0.session == session && $0.abandonedUntil == nil }
    }
}

/// When presence is reported (pure). Due when the app becomes visible, when what it shows changes while visible, when it stops being
/// visible, and every `interval` seconds while visible.
public struct InboxPresencePlan: Sendable, Equatable {
    public static let interval: TimeInterval = 60
    public private(set) var visible = false
    public private(set) var focus: String?
    public private(set) var sentAt: Date?
    public init() {}

    /// The app's state is now `visible`, showing `focus` (a local task or session id; nil for an overview). Returns whether a report
    /// is due now.
    public mutating func update(visible: Bool, focus: String?) -> Bool {
        let wasVisible = self.visible, oldFocus = self.focus
        self.visible = visible
        self.focus = visible ? focus : nil
        if visible { return !wasVisible || oldFocus != focus }
        return wasVisible
    }

    /// The periodic report: due while visible once `interval` has passed since the last one (or none was sent).
    public func due(now: Date) -> Bool {
        guard visible else { return false }
        guard let sentAt else { return true }
        return now.timeIntervalSince(sentAt) >= Self.interval - 1
    }

    /// How long the periodic report waits before it looks again: until `interval` after the last report (a report made on a change
    /// moves it), at least 1 s; `interval` while not visible.
    public func untilDue(now: Date) -> TimeInterval {
        guard visible else { return Self.interval }
        guard let sentAt else { return 1 }
        return max(1, sentAt.addingTimeInterval(Self.interval).timeIntervalSince(now))
    }

    public mutating func sent(at now: Date) { sentAt = now }
}

/// The client's live state.
struct InboxLiveState: Sendable {
    /// The app is in the foreground with the owner seeing it (`reportPresence`).
    var visible = false
    /// The session whose task is on screen (`watchLive`).
    var watched: String?
    var watchGeneration = 0
    var presenceGeneration = 0
    var slots = InboxLiveSlots()
    /// The loop of waiting reads and the session it follows.
    var loop: Task<Void, Never>?
    var loopRef: String?
    var presence = InboxPresencePlan()
    var presenceTicks: Task<Void, Never>?
    /// The report of "not visible" made again once the reads given up on leaving have ended.
    var presenceTrail: Task<Void, Never>?
    /// When the session of a followed transcript was last read again (its state, turns and subtasks).
    var sessionReadAt: [String: Date] = [:]
    /// Scales the loop's pauses (tests shorten them).
    var pauseScale: Double = 1
    /// The loops of waiting reads of the list of sessions, per Inbox, and the Inboxes whose loop ended on a refusal (not started again
    /// until the app is visible again).
    var listLoops: [String: Task<Void, Never>] = [:]
    var listStopped: Set<String> = []
}

/// One read of the live loop: how it ended, whether it brought a change, and whether the change was only of the session (a turn, a
/// request, a subtask) rather than of the transcript's entries.
struct InboxLiveRead: Sendable, Equatable {
    var outcome: InboxFetchOutcome
    var changed: Bool
    var sessionOnly = false
}

extension InboxANetClient {
    /// The longest a waiting read may take: its wait and the time a call needs.
    static let liveBudget: TimeInterval = TimeInterval(InboxWire.maxWaitS) + 10

    // MARK: Screens and presence

    /// The task of session `ref` is on screen (nil: none is). `generation` orders calls made from the main actor; an older one is
    /// ignored. The tick's refresh follows the same session (`watch`), for a computer without `live`.
    public func watchLive(_ ref: String?, generation: Int) {
        guard generation > live.watchGeneration else { return }
        live.watchGeneration = generation
        watch(ref)
        live.watched = ref
        restartLive()
    }

    /// The app is `visible` (in the foreground) or not, showing `focus` (a local task or session id; nil for an overview). Reports
    /// presence when it is due, starts or stops the periodic report, and starts or stops the waiting reads.
    public func setPresence(visible: Bool, focus: String?, generation: Int) async {
        guard generation > live.presenceGeneration else { return }
        live.presenceGeneration = generation
        if visible, !live.visible { live.listStopped = [] }
        live.visible = visible
        let due = live.presence.update(visible: visible, focus: focus)
        restartLive()
        live.presenceTrail?.cancel(); live.presenceTrail = nil
        if visible {
            if live.presenceTicks == nil { startPresenceTicks() }
        } else {
            live.presenceTicks?.cancel(); live.presenceTicks = nil
        }
        if due { await sendPresence() }
        if due, !visible { scheduleTrailingPresence() }
    }

    /// Whether the session `ref` is followed with a waiting read now (the tick then leaves it alone). A loop that waits for a free
    /// slot does not cover it: the tick refreshes meanwhile.
    func liveCovers(_ ref: String) -> Bool {
        guard live.loop != nil, live.loopRef == ref, let s = store.session(ref) else { return false }
        return live.slots.running(inbox: s.inbox, session: s.sid)
    }

    /// The session followed now (tests).
    public var liveSession: String? { live.loop != nil ? live.loopRef : nil }
    /// Waiting reads held now (tests).
    public var liveSlots: InboxLiveSlots { live.slots }

    /// Tests: shortens the loop's pauses.
    func setLivePauseScale(_ s: Double) { live.pauseScale = s }

    /// The Inboxes whose list of sessions is followed now (tests).
    public var listLive: Set<String> { Set(live.listLoops.keys) }

    /// Starts, keeps or stops the loops of the list of sessions: one per paired Inbox with `live` while the app is visible.
    func restartListLive() {
        let want: Set<String> = live.visible
            ? Set(store.peers().filter { $0.features.contains(InboxWire.featLive) && InboxWire.servesSessions($0.info) }.map(\.aid)).subtracting(live.listStopped)
            : []
        for (aid, t) in live.listLoops where !want.contains(aid) { t.cancel(); live.listLoops[aid] = nil }
        for aid in want where live.listLoops[aid] == nil { live.listLoops[aid] = Task { await self.runListLive(aid) } }
    }

    /// The loop of waiting reads of the list of sessions of `aid`, while the app is visible: each answer's sessions are stored and its
    /// cursor kept (as `refreshSessions`). Outcomes and pauses as `runLive`; a refusal other than `wait_limit` ends it until the app is
    /// visible again.
    func runListLive(_ aid: String) async {
        var failures = 0
        while !Task.isCancelled, live.visible {
            guard let p = store.peer(aid), p.features.contains(InboxWire.featLive) else { break }
            let started = now()
            guard let slot = live.slots.acquire(inbox: aid, session: InboxLiveSlots.list, now: started) else {
                await pause(2)
                continue
            }
            let r = await listStep(aid, wait: InboxWire.maxWaitS)
            let gaveUp = Task.isCancelled || r.outcome == .unavailable
            live.slots.release(slot, abandoned: gaveUp, startedAt: started, now: now())
            if Task.isCancelled { return }
            switch r.outcome {
            case .fetched:
                failures = 0
                if !r.changed, now().timeIntervalSince(started) < 1 { await pause(1) }
            case .refused(InboxReason.waitLimit):
                await pause(Double(InboxWire.maxWaitS))
            case .unavailable:
                failures += 1
                await pause(min(30, Double(1 << min(failures, 5))))
            case .refused, .skipped:
                live.listStopped.insert(aid)
                live.listLoops[aid] = nil
                return
            }
        }
        if !Task.isCancelled { live.listLoops[aid] = nil }
    }

    /// One read of the list of sessions of `aid` after its cursor, waiting up to `wait` seconds (the first read, without a cursor,
    /// gives one); only root sessions while `subtasks` is in effect.
    func listStep(_ aid: String, wait: Int) async -> InboxLiveRead {
        guard let p = store.peer(aid) else { return InboxLiveRead(outcome: .skipped, changed: false) }
        let roots: Bool? = p.features.contains(InboxWire.featSubtasks) ? true : nil
        do {
            let r = try await call(aid, InboxWire.capQuery, InboxQuery.sessions(since: p.listCursor, wait: wait, roots: roots),
                                   deadline: now().addingTimeInterval(Self.liveBudget), background: false, as: InboxSessionsReply.self)
            guard let c = r.cursor else { return InboxLiveRead(outcome: .refused("no_cursor"), changed: false) }
            let moved = c != p.listCursor
            if moved {
                for s in r.sessions { upsertSession(aid, s, more: nil) }
                if var x = store.peer(aid) { x.listCursor = c; try? store.put(x) }
            }
            reached(aid)
            if moved { changed([now()]) }
            return InboxLiveRead(outcome: .fetched, changed: moved)
        } catch {
            let o = failed(aid, error)
            sessionsRefused(o, inbox: aid)
            return InboxLiveRead(outcome: o, changed: false)
        }
    }

    /// Starts, keeps or stops the loop: it runs while the app is visible and a session is on screen.
    func restartLive() {
        restartListLive()
        let want = live.visible ? live.watched : nil
        if let want, want == live.loopRef, live.loop != nil { return }
        live.loop?.cancel()
        live.loop = nil
        live.loopRef = nil
        guard let ref = want else { return }
        live.loopRef = ref
        live.loop = Task { await self.runLive(ref) }
    }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(max(0, seconds * live.pauseScale) * 1_000_000_000))
    }

    /// The loop of waiting reads for the session `ref`, while it is the one on screen and the app is visible. It ends when the
    /// computer lacks `live` (the tick refreshes then), when the Inbox refuses (other than `wait_limit`), or when it is cancelled.
    func runLive(_ ref: String) async {
        var failures = 0
        while !Task.isCancelled, live.loopRef == ref, live.visible {
            guard let s = store.session(ref), let p = store.peer(s.inbox), p.features.contains(InboxWire.featLive) else { break }
            let started = now()
            guard let slot = live.slots.acquire(inbox: s.inbox, session: s.sid, now: started) else {
                await pause(2)
                continue
            }
            let r = await liveStep(ref, wait: InboxWire.maxWaitS)
            let gaveUp = Task.isCancelled || r.outcome == .unavailable
            live.slots.release(slot, abandoned: gaveUp, startedAt: started, now: now())
            if Task.isCancelled { break }
            switch r.outcome {
            case .fetched:
                failures = 0
                // A read that came back at once without a change (an Inbox that does not hold it) is not repeated at once.
                if !r.changed, now().timeIntervalSince(started) < 1 { await pause(1) }
            case .refused(InboxReason.waitLimit):
                await pause(Double(InboxWire.maxWaitS))
            case .unavailable:
                failures += 1
                await pause(min(30, Double(1 << min(failures, 5))))
            case .refused, .skipped:
                if live.loopRef == ref { live.loop = nil; live.loopRef = nil }
                return
            }
        }
        if live.loopRef == ref, !Task.isCancelled { live.loop = nil; live.loopRef = nil }
    }

    /// One read of the session on screen: the transcript's changes after its cursor (waiting up to `wait` seconds) when this phone may
    /// read the transcript, else the session's. Without a cursor yet, the first read (newest page, or the session) gives one.
    func liveStep(_ ref: String, wait: Int?) async -> InboxLiveRead {
        guard let s = store.session(ref) else { return InboxLiveRead(outcome: .skipped, changed: false) }
        let st = store.transcriptState(session: ref)
        if s.transcriptAllowed, st?.gone != true {
            if let cur = st?.cursor {
                let r = await transcriptChanges(ref, cursor: cur, wait: wait, deadline: nil)
                if r.outcome == .fetched, r.changed { await readSessionAfterChange(ref, sessionOnly: r.sessionOnly) }
                return r
            }
            let o = await transcript(ref, .newest)
            guard o == .fetched else { return InboxLiveRead(outcome: o, changed: false) }
            // An Inbox that gave no cursor cannot be followed.
            if store.transcriptState(session: ref)?.cursor == nil { return InboxLiveRead(outcome: .refused("no_cursor"), changed: true) }
            return InboxLiveRead(outcome: .fetched, changed: true)
        }
        guard let cur = s.cursor else {
            let o = await openSession(ref)
            guard o == .fetched else { return InboxLiveRead(outcome: o, changed: false) }
            if store.session(ref)?.cursor == nil { return InboxLiveRead(outcome: .refused("no_cursor"), changed: true) }
            return InboxLiveRead(outcome: .fetched, changed: true)
        }
        return await sessionChanges(ref, cursor: cur, wait: wait)
    }

    /// The session of a followed transcript is read again after a change: at once when the change was only of the session (its turns,
    /// requests or subtasks), otherwise at most every 5 s (the sync's messages move it on between).
    private func readSessionAfterChange(_ ref: String, sessionOnly: Bool) async {
        let t = now()
        if !sessionOnly, let last = live.sessionReadAt[ref], t.timeIntervalSince(last) < 5 * live.pauseScale { return }
        live.sessionReadAt[ref] = t
        _ = await openSession(ref)
    }

    // MARK: Reads with a cursor

    /// `transcript` with the cache's cursor: the changes after it, waiting up to `wait` seconds (nil: answered at once).
    func transcriptChanges(_ ref: String, cursor: InboxCursor, wait: Int?, deadline: Date?) async -> InboxLiveRead {
        guard let s = store.session(ref) else { return InboxLiveRead(outcome: .skipped, changed: false) }
        let budget = wait == nil ? Self.callBudget : Self.liveBudget
        let end = min(deadline ?? .distantFuture, now().addingTimeInterval(budget))
        do {
            let r = try await call(s.inbox, InboxWire.capQuery, InboxQuery.transcript(s.sid, since: cursor, wait: wait), deadline: end, background: false,
                                   as: InboxTranscriptPage.self)
            let at = now()
            let didChange = applyTranscriptChanges(r, ref: ref, at: at)
            // A cache purged while the read waited (`sessions_off`, `transcript_off` of another call) is not offered again here.
            if store.transcriptState(session: ref) != nil, s.info.transcript != true, var t = store.session(ref) { t.info.transcript = true; try? store.put(t) }
            reached(s.inbox)
            if didChange { changed([at]) }
            let sessionOnly = !r.reset && r.entries.isEmpty && r.removed.isEmpty && r.cursor != nil && r.cursor != cursor
            return InboxLiveRead(outcome: .fetched, changed: didChange, sessionOnly: sessionOnly)
        } catch {
            // Given up by the phone (the screen went away, the app left the foreground): nothing is learnt of the computer.
            if Task.isCancelled { return InboxLiveRead(outcome: .unavailable, changed: false) }
            let o = failed(s.inbox, error)
            transcriptRefused(o, ref: ref, inbox: s.inbox)
            changed([now()])
            return InboxLiveRead(outcome: o, changed: false)
        }
    }

    /// Applies an answer of `transcript` read with a cursor to the cached transcript; returns whether anything changed.
    ///
    /// The reset rule: with `reset` (another epoch, a cursor older than the removals the Inbox remembers, or one it never gave), the
    /// page is the newest page and replaces the cache, whose older pages are read again on scroll. Otherwise every entry changed or
    /// added replaces its copy or joins the cache, and every entry removed leaves it. An entry older than the oldest one held is outside
    /// the cache and is not stored: the older page brings it in its current form, so the cache never holds a gap.
    /// Without a cached transcript (purged while the read waited), an answer that is not a `reset` holds only the changes after the
    /// cursor, not a page: it is dropped, and the next read starts from the newest page.
    @discardableResult
    func applyTranscriptChanges(_ r: InboxTranscriptPage, ref: String, at: Date) -> Bool {
        if r.reset {
            try? store.purgeTranscripts(session: ref)
            let fresh = InboxTranscriptState(first: r.entries.first?.seq, last: r.entries.last?.seq, moreOlder: r.more, fetchedAt: at, cursor: r.cursor)
            try? store.putEntries(r.entries, session: ref, at: at)
            try? store.putTranscriptState(fresh, session: ref)
            return true
        }
        guard var st = store.transcriptState(session: ref) else { return false }
        let lowest = st.first
        let kept = r.entries.filter { e in lowest.map { e.seq >= $0 } ?? true }
        let didChange = !kept.isEmpty || !r.removed.isEmpty || (r.cursor != nil && r.cursor != st.cursor)
        if !kept.isEmpty {
            try? store.putEntries(kept, session: ref, at: at)
            // An entry changed in place (a tool call that ended, a text masked again): its full tool entry is fetched again.
            try? store.removeDetails(kept.map(\.seq), session: ref)
        }
        if !r.removed.isEmpty { try? store.removeEntries(r.removed, session: ref) }
        if let l = kept.last?.seq { st.last = max(st.last ?? l, l) }
        if st.first == nil { st.first = kept.first?.seq }
        if let c = r.cursor { st.cursor = c }
        st.fetchedAt = at
        st.gone = false
        try? store.putTranscriptState(st, session: ref)
        return didChange
    }

    /// `session` with the session's cursor: the session and its newest turns once the cursor differs, waiting up to `wait` seconds.
    func sessionChanges(_ ref: String, cursor: InboxCursor, wait: Int?) async -> InboxLiveRead {
        guard let s = store.session(ref) else { return InboxLiveRead(outcome: .skipped, changed: false) }
        let budget = wait == nil ? Self.callBudget : Self.liveBudget
        do {
            let r = try await call(s.inbox, InboxWire.capQuery, InboxQuery.session(s.sid, since: cursor, wait: wait),
                                   deadline: now().addingTimeInterval(budget), background: false, as: InboxSessionReply.self)
            let didChange = r.cursor != nil && r.cursor != cursor
            if didChange || r.cursor == nil { storeSessionReply(r, held: store.session(ref) ?? s, older: false) }
            reached(s.inbox)
            if didChange { changed([now()]) }
            return InboxLiveRead(outcome: .fetched, changed: didChange, sessionOnly: true)
        } catch {
            if Task.isCancelled { return InboxLiveRead(outcome: .unavailable, changed: false) }
            let o = failed(s.inbox, error)
            sessionsRefused(o, inbox: s.inbox)
            if o == .refused(InboxReason.unknownSession) { forgetSession(ref) }
            changed([now()])
            return InboxLiveRead(outcome: o, changed: false)
        }
    }

    // MARK: Presence

    /// The periodic report: it wakes when the next report is due (60 s after the last one, whatever made it), so the Inbox hears from
    /// a visible phone at least every 60 s.
    private func startPresenceTicks() {
        live.presenceTicks = Task {
            while !Task.isCancelled {
                let wait = self.presenceWait()
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                if Task.isCancelled { return }
                await self.presenceTick()
            }
        }
    }

    /// Seconds until the periodic report is due.
    func presenceWait() -> TimeInterval { live.presence.untilDue(now: now()) }

    /// The phone stopped being visible while waiting reads were held (given up now, or ending): the Inbox still holds them until their
    /// wait ends, and counts their end as presence. "Not visible" is reported again once they have surely ended (`maxWaitS` and 2 s
    /// after they started, and 1 s more), unless the app became visible again meanwhile. In the app this falls within the background
    /// grace period that follows leaving the foreground.
    private func scheduleTrailingPresence() {
        let t = now()
        let ends = live.slots.holds.map { $0.abandonedUntil ?? t.addingTimeInterval(TimeInterval(InboxWire.maxWaitS + 2)) }
        guard let last = ends.max(), last > t else { return }
        let wait = last.timeIntervalSince(t) + 1
        let g = live.presenceGeneration
        live.presenceTrail = Task {
            await self.pause(wait)
            if Task.isCancelled { return }
            await self.trailingPresence(generation: g)
        }
    }

    func trailingPresence(generation g: Int) async {
        guard live.presenceGeneration == g, !live.visible else { return }
        live.presenceTrail = nil
        await sendPresence()
    }

    /// The periodic report, when due.
    func presenceTick() async {
        guard live.presence.due(now: now()) else { return }
        await sendPresence()
    }

    /// Reports presence to every paired Inbox that has the feature: visible or not, and what is shown when it is a task or session of
    /// that Inbox (an overview otherwise). Best effort: a failure waits for the next report.
    func sendPresence() async {
        let plan = live.presence
        live.presence.sent(at: now())
        for p in store.peers() where p.features.contains(InboxWire.featPresence) {
            let q = InboxQuery.presence(visible: plan.visible, focus: Self.focusID(plan.focus, for: p), at: nowS)
            _ = try? await callData(p.aid, InboxWire.capQuery, q, deadline: now().addingTimeInterval(Self.callBudget), background: false)
        }
    }

    /// What presence names as shown for one Inbox: the session key or task id when `ref` (a local id) belongs to it, else "" (an overview).
    static func focusID(_ ref: String?, for p: InboxPeer) -> String {
        guard let ref else { return "" }
        let sp = InboxRefs.sessionPrefix(p.key), tp = InboxRefs.taskPrefix(p.key)
        if ref.hasPrefix(sp) { return String(ref.dropFirst(sp.count)) }
        if ref.hasPrefix(tp) { return String(ref.dropFirst(tp.count)) }
        return ""
    }
}
