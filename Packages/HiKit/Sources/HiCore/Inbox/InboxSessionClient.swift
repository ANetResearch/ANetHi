import Foundation

// Contract 1.2 on the phone: the sessions of an Inbox with their turns, the compact transcript fetched on demand with its tool entries,
// and texts that continue an ended session (`resume`). Fetch rules (design "Device behaviour"):
// - `sessions` (state `recent`) at pairing and whenever the Inbox list is shown: this gives history;
// - `session` when a session opens, older turns on request;
// - `transcript` only when the owner opens the conversation, in the foreground: the newest page, older pages on scroll, and
//   `after=last` at the foreground tick (`sync(background: false)`, every 6 s) while the session works and its conversation is on screen;
// - never in a background wake: `sync(background: true)` reaches none of these, and `transcript` and `entry` refuse a background call.
// What was fetched is cached in the Vault with its fetch time (30 days), purged when the Inbox answers `transcript_off` or
// `sessions_off`. The contract in effect is the lower of the phone's and the Inbox's (`InboxWire.servesSessions`).
// Contract 1.3 (feature `live`): the answers carry the cursor of the list, of the session and of its transcript. The cache of a
// transcript follows its cursor (the changes after it, `InboxLive.swift`); a first page read with a cursor replaces what was held, so
// the cache never holds a gap or entries older than its cursor. While a task is on screen in the foreground its session is followed
// with waiting reads instead of the tick's polls.

/// How a fetch of contract 1.2 ended.
public enum InboxFetchOutcome: Sendable, Equatable {
    case fetched
    /// The Inbox refused: `unknown_session`, `transcript_off`, `transcript_gone`, `sessions_off`, `bad_op`, `unknown_request` (no
    /// such entry), or another code.
    case refused(String)
    /// No answer, or the node cannot call now: what the phone holds is shown as of its fetch time.
    case unavailable
    /// Nothing to ask: the Inbox does not serve 1.2, the session is not known here, there is nothing older, or the call would have
    /// run in the background.
    case skipped
}

/// Which page of a transcript to fetch.
public enum InboxTranscriptRequest: Sendable, Equatable {
    /// The newest page (opening the conversation).
    case newest
    /// The page before the oldest entry held (scrolling up).
    case older
    /// The entries after the newest one held (the foreground tick while the session works).
    case newer
}

extension InboxANetClient {
    // MARK: Sessions

    /// `sessions` (state `recent`) of every paired Inbox that serves contract 1.2, or of one. Best effort; the last outcome is returned.
    @discardableResult
    public func refreshSessions(only aid: String? = nil) async -> InboxFetchOutcome {
        var out: InboxFetchOutcome = .skipped
        for p in store.peers() where (aid == nil || p.aid == aid) && InboxWire.servesSessions(p.info) {
            do {
                // Contract 1.3: the list's cursor goes with the query and comes back with the answer (the list as a whole, as before).
                let live = p.features.contains(InboxWire.featLive)
                let q: InboxQuery = live ? InboxQuery.sessions(since: p.listCursor) : InboxQuery.sessions()
                let r = try await call(p.aid, InboxWire.capQuery, q, deadline: now().addingTimeInterval(Self.callBudget), background: false,
                                       as: InboxSessionsReply.self)
                for s in r.sessions { upsertSession(p.aid, s, more: nil) }
                if live, let c = r.cursor, var x = store.peer(p.aid) { x.listCursor = c; try? store.put(x) }
                reached(p.aid)
                out = .fetched
            } catch {
                let o = failed(p.aid, error)
                sessionsRefused(o, inbox: p.aid)
                if out != .fetched { out = o }
            }
        }
        if out != .skipped { changed([now()]) }
        return out
    }

    /// `session`: the session and its newest turns (`older`: the turns before the oldest one held).
    @discardableResult
    public func openSession(_ ref: String, older: Bool = false) async -> InboxFetchOutcome {
        guard let s = store.session(ref), let p = store.peer(s.inbox), InboxWire.servesSessions(p.info) else { return .skipped }
        var before: Int?
        if older {
            guard s.moreTurns, let oldest = store.turns(session: ref).map(\.n).filter({ $0 > 0 }).min() else { return .skipped }
            before = oldest
        }
        do {
            let r = try await call(s.inbox, InboxWire.capQuery, InboxQuery.session(s.sid, before: before), deadline: now().addingTimeInterval(Self.callBudget),
                                   background: false, as: InboxSessionReply.self)
            storeSessionReply(r, held: s, older: older)
            reached(s.inbox)
            changed([now()])
            return .fetched
        } catch {
            let o = failed(s.inbox, error)
            if o == .refused(InboxReason.unknownSession) { forgetSession(ref) }
            sessionsRefused(o, inbox: s.inbox)
            changed([now()])
            return o
        }
    }

    /// Records an answer of `session`: the session, its turns and (contract 1.3) its cursor. `older`: a page of older turns, whose
    /// cursor is not the newest state.
    func storeSessionReply(_ r: InboxSessionReply, held s: InboxSession, older: Bool) {
        // An older page says whether still older turns exist; the newest page says it only when the phone holds nothing older.
        let heldOlder = store.turns(session: s.id).contains { t in t.n > 0 && t.n < (r.turns.compactMap(\.n).min() ?? 0) }
        upsertSession(s.inbox, r.session.id == s.sid ? r.session : s.info, more: older ? r.more : (heldOlder ? s.moreTurns : r.more))
        for t in r.turns { noteTurn(s.inbox, sid: s.sid, t, fetched: true) }
        if !older, let c = r.cursor, var x = store.session(s.id) { x.cursor = c; try? store.put(x) }
    }

    // MARK: Transcript

    /// Fetches a page of the session's compact transcript and caches it. `background`: the caller runs in a background wake; nothing is
    /// fetched then (a transcript is fetched in the foreground only).
    @discardableResult
    public func transcript(_ ref: String, _ page: InboxTranscriptRequest, background: Bool = false, deadline: Date? = nil) async -> InboxFetchOutcome {
        guard !background else { return .skipped }
        guard let s = store.session(ref), let p = store.peer(s.inbox), InboxWire.servesSessions(p.info) else { return .skipped }
        let asked = store.transcriptState(session: ref)
        // Contract 1.3: a cache with a cursor is brought up to date with the changes after it (the Inbox answers a cursor it cannot
        // follow with the newest page and `reset`).
        let live = p.features.contains(InboxWire.featLive)
        if live, page != .older, let cur = asked?.cursor, asked?.gone != true {
            return await transcriptChanges(ref, cursor: cur, wait: nil, deadline: deadline).outcome
        }
        let q: InboxQuery
        switch page {
        case .newest:
            q = .transcript(s.sid)
        case .older:
            guard let first = asked?.first, asked?.moreOlder == true else { return .skipped }
            q = .transcript(s.sid, before: first)
        case .newer:
            guard let last = asked?.last else { return await transcript(ref, .newest, deadline: deadline) }
            q = .transcript(s.sid, after: last)
        }
        let end = min(deadline ?? .distantFuture, now().addingTimeInterval(Self.callBudget))
        do {
            let r = try await call(s.inbox, InboxWire.capQuery, q, deadline: end, background: false, as: InboxTranscriptPage.self)
            let at = now()
            // Read again: another page of the same session may have been stored while this call waited.
            let held = store.transcriptState(session: ref)
            var st = held ?? InboxTranscriptState(fetchedAt: at)
            switch page {
            case .newest:
                // The cache continues only when it overlaps the newest page; otherwise it starts again from this page (older pages are
                // fetched again on scroll), so it never holds a gap. A page with a cursor (contract 1.3) always starts the cache again:
                // what was held may have changed or gone since, and the changes after the cursor are all the cache will learn.
                if r.cursor == nil, let hl = held?.last, let pf = r.first, hl >= pf, let hf = held?.first {
                    st.first = min(hf, pf); st.moreOlder = hf < pf ? (held?.moreOlder ?? r.more) : r.more
                } else {
                    try? store.purgeTranscripts(session: ref)
                    st = InboxTranscriptState(first: r.first, moreOlder: r.more, fetchedAt: at)
                }
                st.last = max(st.last ?? Int64.min, r.last ?? Int64.min)
                if st.last == Int64.min { st.last = nil }
                if let c = r.cursor { st.cursor = c }
            case .older:
                st.first = min(st.first ?? Int64.max, r.first ?? Int64.max)
                st.moreOlder = r.more && !r.entries.isEmpty
            case .newer:
                if let l = r.last, !r.entries.isEmpty { st.last = max(st.last ?? l, l) }
                if st.first == nil { st.first = r.first }
            }
            st.fetchedAt = at; st.gone = false
            try? store.putEntries(r.entries, session: ref, at: at)
            try? store.putTranscriptState(st, session: ref)
            if s.info.transcript != true { var t = s; t.info.transcript = true; try? store.put(t) }
            reached(s.inbox)
            changed([at])
            return .fetched
        } catch {
            let o = failed(s.inbox, error)
            transcriptRefused(o, ref: ref, inbox: s.inbox)
            changed([now()])
            return o
        }
    }

    /// One tool entry in full (`entry`): its input, its diff, its output when the Inbox shares outputs. A cached entry whose tool has
    /// finished is not fetched again.
    public func entry(_ ref: String, seq: Int64, background: Bool = false) async -> (InboxEntryDetail?, InboxFetchOutcome) {
        let cached = store.detail(session: ref, seq: seq)
        let running = store.entries(session: ref).first { $0.seq == seq }?.tool?.state == "running"
        if let cached, !running { return (cached, .fetched) }
        guard !background else { return (cached, .skipped) }
        guard let s = store.session(ref), let p = store.peer(s.inbox), InboxWire.servesSessions(p.info) else { return (cached, .skipped) }
        do {
            let data = try await callData(s.inbox, InboxWire.capQuery, InboxQuery.entry(s.sid, seq: seq), deadline: now().addingTimeInterval(Self.callBudget), background: false)
            guard let d = InboxEntryDetail.parse(data, seq: seq) else { return (cached, .refused("bad_answer")) }
            try? store.putDetail(d, session: ref, at: now())
            reached(s.inbox)
            return (d, .fetched)
        } catch {
            let o = failed(s.inbox, error)
            transcriptRefused(o, ref: ref, inbox: s.inbox)
            changed([now()])
            return (o == .refused(InboxReason.transcriptOff) || o == .refused(InboxReason.sessionsOff) ? nil : cached, o)
        }
    }

    /// The conversation of `ref` is on screen (nil: none is). The foreground sync polls it while its session works.
    public func watch(_ ref: String?) {
        if watched != ref { watchedWasWorking = false }
        watched = ref
    }

    /// The session whose conversation is on screen (tests).
    public var watchedSession: String? { watched }

    /// At the foreground tick: the entries after the newest one held, while the watched session works (and once more when its turn has
    /// just ended, for the last reply). True when a transcript call was made.
    func pollWatched(deadline: Date, background: Bool) async -> Bool {
        // Followed with waiting reads (contract 1.3, feature `live`): the tick has nothing to add.
        if let ref = watched, liveCovers(ref) { return false }
        guard !background, let ref = watched, let s = store.session(ref), s.transcriptAllowed,
              let st = store.transcriptState(session: ref), st.last != nil, !st.gone else { return false }
        let working = s.state == .working
        defer { watchedWasWorking = working }
        guard working || watchedWasWorking else { return false }
        _ = await transcript(ref, .newer, deadline: deadline.addingTimeInterval(-1))
        return true
    }

    // MARK: Resume

    /// The Inbox continued the session of turn `tid` with a new turn (contract 1.2): the session works again, and the new turn, when
    /// its id came back, carries the owner's text as its prompt.
    func resumed(_ inbox: String, after tid: String, newTurn: String?, prompt: String) {
        let key = InboxIDs.key(inbox)
        guard let old = store.turn(InboxRefs.task(key, tid)), var s = store.session(old.session) else { return }
        s.info.state = InboxSessionInfo.working
        s.info.resumable = false
        s.info.updated = nowS
        var last = s.info.last ?? InboxSessionLast()
        last.prompt = InboxMapping.preview(prompt); last.reply = nil; last.tool = nil; last.step = nil; last.at = nowS
        s.info.last = last
        if let nt = newTurn {
            let n = max(s.info.turns ?? 0, old.n) + 1
            s.info.task = nt; s.info.turns = n
            let t = InboxTurn(id: InboxRefs.task(key, nt), session: s.id,
                              info: InboxTurnInfo(task: nt, n: n, prompt: prompt, origin: "owner", state: "running", started: nowS))
            try? store.put(t)
        }
        try? store.put(s)
    }

    // MARK: Keeping sessions and turns

    /// Records a session the Inbox described. `more`: older turns exist (nil: keep what was known).
    func upsertSession(_ aid: String, _ info: InboxSessionInfo, more: Bool?) {
        let key = InboxIDs.key(aid)
        let ref = InboxRefs.session(key, info.id)
        let old = store.session(ref)
        var s = old ?? InboxSession(id: ref, inbox: aid, info: info)
        s.info = info
        if s.info.title == nil { s.info.title = old?.info.title }
        if let more { s.moreTurns = more } else if old == nil { s.moreTurns = (info.turns ?? 0) > 1 }
        s.fetchedAt = now()
        try? store.put(s)
        // The latest turn belongs to the session: its task row, when the phone has one, is listed under the session.
        if let tid = info.task {
            let tref = InboxRefs.task(key, tid)
            var t = store.turn(tref) ?? InboxTurn(id: tref, session: ref, info: InboxTurnInfo(task: tid, n: info.turns))
            t.session = ref
            if t.info.n == nil { t.info.n = info.turns }
            if t.info.started == nil { t.info.started = info.last?.at ?? info.updated }
            if s.state == .idle || s.state == .ended {
                if t.info.state == nil || t.info.state == "running" { t.info.state = "done" }
                if t.info.ended == nil { t.info.ended = info.updated }
                if t.info.result == nil, let r = info.last?.reply { t.info.result = r }
            }
            try? store.put(t)
        }
        // A session that is idle or ended has no open turn: a task row still shown as running ends here.
        if s.state == .idle || s.state == .ended { closeOpenTurns(ref, before: s.updatedAt) }
    }

    /// Records a turn of session `sid` (from `session`, or a task listed with its session).
    func noteTurn(_ aid: String, sid: String, _ info: InboxTurnInfo, fetched: Bool = false) {
        let key = InboxIDs.key(aid)
        let sref = InboxRefs.session(key, sid)
        let tref = InboxRefs.task(key, info.task)
        var t = store.turn(tref) ?? InboxTurn(id: tref, session: sref, info: info)
        t.session = sref
        if fetched {
            // The Inbox's account replaces what the messages built, except a prompt or result it did not repeat.
            let prompt = t.info.prompt, result = t.info.result
            t.info = info
            if t.info.prompt == nil { t.info.prompt = prompt }
            if t.info.result == nil { t.info.result = result }
        } else {
            if t.info.n == nil { t.info.n = info.n }
            if t.info.title == nil { t.info.title = info.title }
            if t.info.started == nil { t.info.started = info.started }
        }
        try? store.put(t)
        // The task row (a turn received with the sync) follows a turn that has ended.
        let state = InboxMapping.taskState(turn: info.state, ended: info.ended)
        if state != .running {
            mutateTask(tref) { r in
                if r.state == .sent || r.state == .running { r.state = state; r.steps = InboxMapping.finish(r.steps, state: state) }
            }
        }
        if store.session(sref) == nil {
            try? store.put(InboxSession(id: sref, inbox: aid, info: InboxSessionInfo(id: sid, title: info.origin == "system" ? nil : info.title,
                                                                                    state: InboxSessionInfo.working, started: info.started, updated: info.started,
                                                                                    turns: info.n, task: info.task)))
        }
    }

    /// Moves the session of a message's turn on (contract 1.2; the message carries the task object's `session`, or its turn is known).
    func noteSession(_ m: InboxMessage, inbox: String) {
        let key = InboxIDs.key(inbox)
        let tid: String?
        switch m.kind {
        case InboxKind.close:
            tid = m.replyTo.flatMap { store.request(inbox: inbox, askID: $0)?.taskRef }.map { String($0.dropFirst(InboxRefs.taskPrefix(key).count)) }
        case InboxKind.answer, InboxKind.read:
            tid = nil
        default:
            tid = m.replyTo
        }
        guard let tid else { return }
        let tref = InboxRefs.task(key, tid)
        let known = store.turn(tref)
        let sid: String? = m.task?.session ?? known.flatMap { store.session($0.session)?.sid }
        guard let sid else { return }
        let sref = InboxRefs.session(key, sid)
        var s = store.session(sref) ?? InboxSession(id: sref, inbox: inbox, info: InboxMapping.newSession(sid, from: m))
        s.info = InboxMapping.session(s.info, after: m, taskID: tid)
        var t = known ?? InboxTurn(id: tref, session: sref, info: InboxTurnInfo(task: tid))
        t.session = sref
        t.info = InboxMapping.turn(t.info, after: m)
        try? store.put(t)
        try? store.put(s)
    }

    /// Task rows of the session's turns that still run, last changed before `before`, end as done.
    private func closeOpenTurns(_ sref: String, before: Date) {
        for t in store.turns(session: sref) {
            mutateTaskIf(t.id) { r in
                guard r.state == .sent || r.state == .running, r.updatedAt <= before.addingTimeInterval(1) else { return false }
                r.state = .done; r.steps = InboxMapping.finish(r.steps, state: .done)
                return true
            }
        }
    }

    private func mutateTaskIf(_ ref: String, _ body: (inout TaskRecord) -> Bool) {
        guard var t = (try? vault.task(id: ref)) ?? nil, body(&t) else { return }
        try? vault.upsert(t)
    }

    /// The Inbox no longer knows the session: it goes from this phone with its cached transcript (its turns' task rows stay).
    func forgetSession(_ ref: String) {
        try? store.purgeTranscripts(session: ref)
        if var s = store.session(ref) { s.info.transcript = false; s.info.resumable = false; try? store.put(s) }
    }

    /// `transcript_off`: every cached page of that Inbox goes, and its sessions no longer offer the conversation. `transcript_gone`:
    /// the cache stays (labelled with its fetch time) and the session says the file is gone.
    func transcriptRefused(_ o: InboxFetchOutcome, ref: String, inbox: String) {
        sessionsRefused(o, inbox: inbox)
        switch o {
        case .refused(InboxReason.transcriptOff):
            try? store.purgeTranscripts(inbox: inbox)
            for var s in store.sessions(inbox: inbox) where s.info.transcript != false { s.info.transcript = false; try? store.put(s) }
        case .refused(InboxReason.transcriptGone):
            var st = store.transcriptState(session: ref) ?? InboxTranscriptState(fetchedAt: now())
            st.gone = true
            try? store.putTranscriptState(st, session: ref)
        case .refused(InboxReason.unknownSession):
            forgetSession(ref)
        default:
            break
        }
    }

    /// `sessions_off` (the switch `sessions` is off for this phone): as `transcript_off`, every cached page of that Inbox goes and its
    /// sessions no longer offer the conversation; what the messages built stays.
    func sessionsRefused(_ o: InboxFetchOutcome, inbox: String) {
        guard o == .refused(InboxReason.sessionsOff) else { return }
        try? store.purgeTranscripts(inbox: inbox)
        for var s in store.sessions(inbox: inbox) where s.info.transcript != false || s.info.resumable == true {
            s.info.transcript = false; s.info.resumable = false; try? store.put(s)
        }
    }

    // MARK: Reachability

    /// A call of contract 1.2 reached the Inbox. A `hello` that is still owed stays marked (the next sync clears it, as before).
    func reached(_ aid: String) {
        guard var p = store.peer(aid) else { return }
        if p.lastError != "hello" { p.lastError = nil }
        p.syncedAt = now()
        try? store.put(p)
    }

    /// A call failed: a transport failure marks the Inbox unreachable (the "not reachable since" line); a refusal does not. Nor does a
    /// call the phone gave up (its task was cancelled: the screen went away, the app left the foreground), which the transport reports
    /// as `timedOut`.
    func failed(_ aid: String, _ e: Error) -> InboxFetchOutcome {
        switch e as? InboxCallError {
        case .refused(let r)?: return .refused(r)
        default:
            if !Task.isCancelled, var p = store.peer(aid) { p.lastError = Self.code(e); try? store.put(p) }
            return .unavailable
        }
    }
}
