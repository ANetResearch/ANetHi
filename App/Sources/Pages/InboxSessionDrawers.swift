import HiCore
import HiDesign
import SwiftUI

// ANet Inbox contract 1.2 in the app: a Claude Code session in the Tasks page (one row per session, its turns folded in), the session
// drawer (its turns: the owner's prompt, the steps, Claude's result, the tool now running; a composer that continues an ended session
// when the Inbox allows it), and the conversation drawer (the compact transcript: newest page first, older on scroll, tool rows
// collapsed and opened one at a time, subagent work folded under its task; thinking never appears). Fetching follows the client's
// rules (`InboxSessionClient.swift`): the conversation is fetched only while it is on screen, in the foreground.

/// Words shared by the session row and the drawers.
@MainActor
enum InboxSessionText {
    /// The computer the session runs on: the Inbox's name.
    static func computer(_ s: InboxSession) -> String {
        InboxWiring.center?.peers.first { $0.aid == s.inbox }?.name ?? InboxMapping.nonEmptyText(s.info.host) ?? V4.node("inbox.settings.title")
    }

    /// `ink-mac · anet-card-yaka`
    static func place(_ s: InboxSession) -> String {
        [computer(s), InboxMapping.nonEmptyText(s.info.label)].compactMap { $0 }.joined(separator: " · ")
    }

    static func title(_ s: InboxSession) -> String {
        InboxMapping.nonEmptyText(s.info.title) ?? InboxMapping.nonEmptyText(s.info.last?.prompt) ?? V4.node("inbox.untitled")
    }

    /// Working, Waiting for you, Idle, Ended.
    static func state(_ s: InboxSession) -> String {
        switch s.state {
        case .working: V4.node("inbox.session.working")
        case .waiting: V4.node("inbox.waiting")
        case .idle: V4.node("inbox.session.idle")
        case .ended: V4.node("inbox.session.ended")
        }
    }

    static func icon(_ s: InboxSession) -> LucideIcon {
        switch s.state {
        case .working: .loaderCircle
        case .waiting: .hourglass
        case .idle: .pause
        case .ended: .circleCheck
        }
    }

    static func badge(_ s: InboxSession, unreachable: Bool) -> ShBadgeVariant {
        if unreachable { return .outline }
        switch s.state {
        case .working: return .secondary
        case .waiting: return .destructive
        case .idle, .ended: return .outline
        }
    }

    /// `ink-mac not reachable since 14:02` when the Inbox's last call failed; nil while it answers.
    static func unreachable(_ s: InboxSession, now: Date) -> String? {
        guard let since = InboxWiring.center?.unreachableSince(s.inbox) else { return nil }
        return V4.node("inbox.session.unreachable", computer(s), moment(since, now: now))
    }

    /// A time today, else the day and the time.
    static func moment(_ d: Date, now: Date) -> String {
        Calendar.current.isDate(d, inSameDayAs: now) ? PageFormat.time(d) : PageFormat.dayShort(d) + " " + PageFormat.time(d)
    }

    /// What the owner is told after a text to a session.
    static func say(_ o: InboxSayOutcome, computer: String) -> String? {
        switch o {
        case .input: nil
        case .followUp: V4.node("inbox.session.queued", computer)
        case .resumed: V4.node("inbox.session.resumed", computer)
        case .unavailable: V4.node("inbox.unreachable")
        case .refused(let r): refusal(r, computer: computer)
        }
    }

    /// One formal line for each refusal of contract 1.2 (a query or a text); nil for a code without its own line.
    static func refusal(_ code: String, computer: String) -> String {
        switch code {
        case InboxReason.resumeOff: V4.node("inbox.session.resume.off", computer)
        case InboxReason.sessionBusy: V4.node("inbox.session.busy", computer)
        case InboxReason.unknownSession: V4.node("inbox.session.unknown", computer)
        case InboxReason.noAgent: V4.node("inbox.session.noagent", computer)
        case InboxReason.sessionsOff: V4.node("inbox.session.sessionsoff", computer)
        case InboxReason.badOp: V4.node("inbox.session.unsupported")
        case InboxReason.transcriptOff: V4.node("inbox.session.off", computer)
        case InboxReason.transcriptGone: V4.node("inbox.conv.gone", computer)
        case InboxReason.unknown: V4.node("inbox.conv.unknownentry", computer)
        default: V4.node("inbox.task.refused")
        }
    }

    /// A line as shown: the owner's command (`anet-inbox policy set …`) is not broken at its hyphen. The catalog keeps the exact text.
    static func shown(_ line: String) -> String { line.replacingOccurrences(of: "anet-inbox", with: "anet\u{2011}inbox") }

    /// The refusals of a fetch that the screens explain (the others leave what is held as it is).
    static let explainedCodes: Set<String> = [InboxReason.sessionsOff, InboxReason.badOp, InboxReason.unknownSession, InboxReason.transcriptOff,
                                         InboxReason.transcriptGone, InboxReason.unknown]
    static func explained(_ o: InboxFetchOutcome?) -> String? {
        if case .refused(let r)? = o, explainedCodes.contains(r) { return r }
        return nil
    }
}

// MARK: - A session in the Tasks page

struct InboxSessionRow: View {
    let record: InboxSession
    let now: Date
    let action: () -> Void

    var body: some View {
        let away = InboxSessionText.unreachable(record, now: now)
        let line = away.map { [$0, InboxMapping.nonEmptyText(record.info.label)].compactMap { $0 }.joined(separator: " · ") }
            ?? [InboxSessionText.place(record), InboxSessionText.moment(record.updatedAt, now: now)].joined(separator: " · ")
        let preview = previewLine
        ShItem(variant: .outline, size: .sm, action: action) {
            ShItemMedia(.icon(away == nil ? InboxSessionText.icon(record) : .cloudOff))
            ShItemContent {
                ShItemTitle(InboxSessionText.title(record))
                ShItemDescription(line, lines: 2)
                if let preview { ShItemDescription(preview, lines: 2) }
            }
            ShItemActions {
                ShBadge(InboxSessionText.state(record), variant: InboxSessionText.badge(record, unreachable: away != nil))
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// While a turn runs: the tool now running, else the step; otherwise Claude's last reply, else the last prompt.
    private var previewLine: String? {
        let last = record.info.last
        if record.state == .working, let t = InboxMapping.nonEmptyText(last?.tool) ?? InboxMapping.nonEmptyText(last?.step) { return t }
        return InboxMapping.nonEmptyText(last?.reply) ?? InboxMapping.nonEmptyText(last?.prompt)
    }
}

// MARK: - The session drawer: its turns

struct InboxSessionDrawer: View {
    let session: NoteSession
    let ref: String
    /// Shown inside the task screen (ia-spec 3.3): no header, request list or composer of its own (the screen has them); `extra`
    /// follows the turns.
    var embedded = false
    var extra: AnyView? = nil
    @State private var record: InboxSession?
    @State private var blocks: [TurnBlock] = []
    @State private var open: [InboxRequest] = []
    @State private var loadingOlder = false
    @State private var draft = ""
    @State private var sending = false
    @State private var note: String?
    /// Why the Inbox refused to describe the session (`sessions_off`, `bad_op`, `unknown_session`).
    @State private var refused: String?
    @FocusState private var composing: Bool

    struct TurnBlock: Identifiable {
        let turn: InboxTurn
        let steps: [TaskStep]
        /// The turn's conversation besides its prompt and result: the agent's and the owner's messages, requests and decisions.
        let lines: [InboxLogEntry]
        let result: String?
        let resultState: String?
        var id: String { turn.id }
    }

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(spacing: 0) {
            if let s = record {
                // The header stays: the title, where and how the session is, and the way to its conversation. The turns open at the
                // newest, next to the composer, with what waits for the owner under them.
                if !embedded {
                    ShDrawerHeader {
                        ShDrawerTitle(InboxSessionText.title(s)).lineLimit(3)
                        ShDrawerDescription(statusLine(s))
                        conversationEntry(s).padding(.top, 4)
                    }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if s.moreTurns {
                            ShButton(V4.node("inbox.session.earlier"), icon: .chevronUp, variant: .ghost, size: .sm, loading: loadingOlder) { older() }
                                .padding(.leading, -12)
                        }
                        ForEach(blocks) { b in turnView(b, s, latest: b.id == blocks.last?.id) }
                        if !open.isEmpty && !embedded { requests }
                        if embedded, let r = refused, r != InboxReason.transcriptOff { conversationEntry(s) }
                        if let extra { extra }
                    }
                    .padding(.horizontal, HomeMetrics.contentInset).padding(.bottom, 16)
                }
                .scrollIndicators(.hidden)
                .defaultScrollAnchor(.bottom)
                if !embedded { footer(s) }
            } else {
                ShEmpty {
                    ShEmptyHeader {
                        ShEmptyMedia(.icon(.listTodo))
                        ShEmptyTitle(V4.pages("tasks.empty.t"))
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
        .task(id: "\(session.hub?.revision ?? 0)-\(InboxWiring.center?.revision ?? 0)") { load() }
        .task {
            let o = await InboxWiring.center?.openSession(ref)
            refused = InboxSessionText.explained(o)
            load()
        }
        #if DEBUG
        .task {
            guard DebugScenes.arg("-HiFocus") == "1" else { return }
            try? await Task.sleep(for: .milliseconds(300))
            composing = true
        }
        #endif
    }

    private func load() {
        guard let c = InboxWiring.center else { return }
        record = c.session(ref)
        let now = session.now
        var reqs: [InboxRequest] = []
        blocks = c.turns(ref).map { t in
            let task = session.hub?.task(t.id)
            let log = c.conversation(t.id)
            let waiting = c.store.requests(taskRef: t.id).filter { $0.state == .open && $0.expiresAt > now }
            reqs += waiting
            let pending = Set(waiting.map(\.id))
            // The steps without the waiting line (what waits is listed under the turns); a request still open is listed there too.
            let steps = ((task?.steps.isEmpty == false ? task?.steps : nil) ?? (t.info.steps ?? []).map { TaskStep(title: $0, state: .done) }).filter { $0.state != .waiting }
            let result = log.last { $0.kind == .result }
            let lines = log.filter { $0.kind != .result && $0.kind != .step && !($0.kind == .request && pending.contains($0.detail ?? "")) }
            return TurnBlock(turn: t, steps: steps, lines: lines,
                             result: result?.text ?? InboxMapping.nonEmptyText(t.info.result), resultState: result?.detail ?? t.info.state)
        }
        open = reqs
    }

    /// `Claude Code · ink-mac · anet-card-yaka · Working`; while the computer is away, since when, and the time of what is shown.
    private func statusLine(_ s: InboxSession) -> String {
        let agent = InboxMapping.nonEmptyText(s.info.agent) ?? "Claude Code"
        if let away = InboxSessionText.unreachable(s, now: session.now) {
            var parts = [agent, away]
            if let f = s.fetchedAt { parts.append(V4.node("inbox.session.asof", InboxSessionText.moment(f, now: session.now))) }
            return parts.joined(separator: " · ")
        }
        return [agent, InboxSessionText.place(s), InboxSessionText.state(s)].joined(separator: " · ")
    }

    /// "Show conversation" when the Inbox shares it; otherwise one line on who can turn it on.
    @ViewBuilder private func conversationEntry(_ s: InboxSession) -> some View {
        if let r = refused, r != InboxReason.transcriptOff {
            Text(InboxSessionText.shown(InboxSessionText.refusal(r, computer: InboxSessionText.computer(s)))).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                .fixedSize(horizontal: false, vertical: true)
        } else if s.transcriptAllowed {
            ShButton(V4.node("inbox.session.show"), icon: .quote, variant: .outline, size: .sm) { session.menu.openFullConversation(ref, inPlace: true) }
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text(InboxSessionText.shown(V4.node("inbox.session.off", InboxSessionText.computer(s)))).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var requests: some View {
        VStack(alignment: .leading, spacing: 8) {
            PageLabel(V4.node("inbox.waiting"))
            ShItemGroup(spacing: 6) {
                ForEach(open) { r in
                    ShItem(variant: .outline, size: .sm, action: { openRequest(r) }) {
                        ShItemMedia(.icon(r.isApproval ? .shieldAlert : .circleHelp))
                        ShItemContent {
                            ShItemTitle(InboxMapping.summary(r.message))
                            ShItemDescription(r.isApproval ? V4.node("inbox.req.approval") : V4.node("inbox.q.kind"))
                        }
                        ShItemActions { Icon(.chevronRight, size: 16).foregroundStyle(Color.sh.mutedForeground) }
                    }
                }
            }
        }
    }

    private func openRequest(_ r: InboxRequest) {
        session.menu.openRequest(r.id, isQuestion: !r.isApproval)
    }

    // MARK: A turn

    private func turnView(_ b: TurnBlock, _ s: InboxSession, latest: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                PageLabel(head(b))
                Spacer(minLength: 0)
            }
            .overlay(alignment: .top) { ShSeparator().offset(y: -12) }
            if b.turn.isSystem {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Icon(.info, size: 16).foregroundStyle(Color.sh.mutedForeground)
                    let t = InboxMapping.nonEmptyText(b.turn.info.title) ?? V4.node("inbox.session.system")
                    Text(t).hiType(.caption, script: .of(t)).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
                }
            } else if let p = InboxMapping.nonEmptyText(b.turn.info.prompt) ?? InboxMapping.nonEmptyText(b.turn.info.title) {
                HiTextStack(.caption, above: .callout) {
                    Text(V4.node("inbox.me")).hiType(.caption, strong: true).foregroundStyle(Color.sh.mutedForeground)
                    Text(p).hiType(.callout, script: .of(p)).foregroundStyle(Color.sh.foreground).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            if !b.steps.isEmpty {
                ShItemGroup(spacing: 2) {
                    ForEach(Array(b.steps.enumerated()), id: \.offset) { _, st in
                        ShItem(variant: .default, size: .xs) {
                            ShItemMedia(.icon(TaskDrawer.icon(st.state)))
                            ShItemContent { ShItemTitle(st.title) }
                        }
                    }
                }
            }
            ForEach(b.lines) { e in line(e, agent: s.info.agent) }
            if latest, s.state == .working, let tool = InboxMapping.nonEmptyText(s.info.last?.tool) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    ShSpinner(size: 16)
                    Text(verbatim: tool).hiType(.caption, mono: true).foregroundStyle(Color.sh.mutedForeground).lineLimit(2)
                }
                .accessibilityElement(children: .combine)
            }
            if let r = b.result {
                HiTextStack(.caption, above: .body) {
                    PageLabel(resultHead(b, s))
                    MarkdownTextBlocks(text: r)
                        .padding(.leading, 16)
                        .overlay(alignment: .leading) { ShSeparator(vertical: true) }
                }
            }
        }
        .padding(.top, 12)
    }

    /// `Turn 3 · 14:02 · 4 min`
    private func head(_ b: TurnBlock) -> String {
        var parts: [String] = []
        if b.turn.n > 0 { parts.append(V4.node("inbox.session.turn", b.turn.n)) }
        if let st = b.turn.startedAt {
            parts.append(InboxSessionText.moment(st, now: session.now))
            if let end = b.turn.endedAt, end > st { parts.append(PageFormat.compact(end.timeIntervalSince(st))) }
        }
        return parts.isEmpty ? V4.node("inbox.session.turn.untitled") : parts.joined(separator: " · ")
    }

    private func resultHead(_ b: TurnBlock, _ s: InboxSession) -> String {
        let who = InboxMapping.nonEmptyText(s.info.agent) ?? "Claude Code"
        switch b.resultState {
        case "failed": return who + " · " + V4.pages("task.failed")
        case "cancelled": return who + " · " + V4.pages("task.cancelled")
        default: return who
        }
    }

    private func line(_ e: InboxLogEntry, agent: String?) -> some View {
        let who: String = switch e.kind {
        case .agent: agent ?? V4.node("inbox.agent")
        case .owner: e.detail.map { V4.node("inbox.me.on", $0) } ?? V4.node("inbox.me")
        case .request: V4.node("inbox.request")
        case .answer: V4.node("inbox.answer")
        default: V4.node("inbox.notice")
        }
        let head = who + " · " + PageFormat.time(e.at)
        let words: HiType = e.kind == .agent ? .body : (e.kind == .owner ? .callout : .caption)
        return HiTextStack(.caption, above: words) {
            Text(head).hiType(.caption, strong: e.kind == .agent || e.kind == .owner, script: .of(head)).foregroundStyle(Color.sh.mutedForeground)
            switch e.kind {
            case .agent: MarkdownTextBlocks(text: e.text)
            case .owner:
                HiTextStack(.callout, above: .caption) {
                    Text(e.text).hiType(.callout, script: .of(e.text)).foregroundStyle(Color.sh.foreground).fixedSize(horizontal: false, vertical: true)
                    if e.confirmed == false { Text(V4.node("inbox.task.unconfirmed")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground) }
                }
            default:
                Text(e.text).hiType(.caption, script: .of(e.text)).foregroundStyle(Color.sh.foreground).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func older() {
        guard !loadingOlder, let c = InboxWiring.center else { return }
        loadingOlder = true
        Task { await c.openSession(ref, older: true); loadingOlder = false; load() }
    }

    // MARK: Composer

    /// Working or waiting: a message to the running turn. Idle or ended: "Continue on <computer>" when the Inbox allows it (`resume`);
    /// an idle session that does not allow it still takes a message for its next turn; an ended one says why it cannot continue.
    @ViewBuilder private func footer(_ s: InboxSession) -> some View {
        let computer = InboxSessionText.computer(s)
        let resume = !s.isActive && s.resumable
        if s.state == .ended && !s.resumable {
            ShDrawerFooter {
                Text(InboxSessionText.shown(V4.node("inbox.session.ended.noresume", computer))).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }
        } else if s.latestTaskRef != nil || !blocks.isEmpty {
            ShDrawerFooter {
                ShInput(V4.node(resume ? "inbox.session.say.resume" : "inbox.task.say"), text: $draft, axis: .vertical, lines: 1...4, focus: $composing)
                if let note { Text(InboxSessionText.shown(note)).hiType(.caption, script: .of(note)).foregroundStyle(Color.sh.mutedForeground).frame(maxWidth: .infinity, alignment: .leading) }
                ShButton(resume ? V4.node("inbox.session.continue", computer) : V4.node("inbox.action.send"), icon: resume ? .play : .send,
                         variant: .default, loading: sending, fill: true) { send(resume: resume, computer: computer) }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func send(resume: Bool, computer: String) {
        guard !sending, let c = InboxWiring.center, let target = record?.latestTaskRef ?? blocks.last?.id else { return }
        let text = draft
        sending = true; note = nil
        Task {
            let o = await c.say(target, text, resume: resume)
            sending = false
            switch o {
            case .input, .followUp, .resumed: draft = ""; Haptics.success()
            default: Haptics.error()
            }
            note = InboxSessionText.say(o, computer: computer)
            load()
            if case .resumed = o { await c.openSession(ref); load() }
        }
    }
}

// MARK: - The conversation drawer: the compact transcript

struct InboxTranscriptDrawer: View {
    let session: NoteSession
    let ref: String
    @State private var record: InboxSession?
    @State private var rows: [InboxTranscriptRow] = []
    @State private var cache: InboxTranscriptState?
    @State private var outcome: InboxFetchOutcome?
    @State private var loading = true
    @State private var loadingOlder = false
    /// The first page is in: the top of the list may fetch the page before it as it comes into view.
    @State private var ready = false
    @State private var expanded: Set<Int64> = []
    @State private var details: [Int64: InboxEntryDetail] = [:]
    @State private var detailOutcome: [Int64: InboxFetchOutcome] = [:]
    @State private var fetching: Set<Int64> = []

    /// Shown as the pushed Full conversation (ia-spec 3.3): no header and no Back of its own (the screen has them).
    let embedded: Bool

    init(session: NoteSession, ref: String, embedded: Bool = false) {
        self.session = session; self.ref = ref; self.embedded = embedded
        #if DEBUG
        // `inbox-transcript-edit`: the last Edit opened, with its diff (the scene's evidence of an opened tool entry).
        if DebugScenes.launch.scene == "inbox-transcript-edit", let c = InboxWiring.center,
           let e = c.transcript(ref).last(where: { $0.tool?.name == "Edit" }), let d = c.cachedEntry(ref, seq: e.seq) {
            _expanded = State(initialValue: [e.seq]); _details = State(initialValue: [e.seq: d])
        }
        #endif
    }

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(spacing: 0) {
            if !embedded {
                ShDrawerHeader {
                    ShDrawerTitle(record.map(InboxSessionText.title) ?? V4.node("inbox.task.conversation")).lineLimit(2)
                    ShDrawerDescription(statusLine)
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    notices
                    if cache?.moreOlder == true {
                        ShButton(V4.node("inbox.conv.earlier"), icon: .chevronUp, variant: .ghost, size: .sm, loading: loadingOlder) { older() }
                            .padding(.leading, -12)
                            .onAppear { if ready { older() } }
                    }
                    ForEach(rows) { r in row(r) }
                    if loading && rows.isEmpty { ShSpinner().frame(maxWidth: .infinity).padding(.top, 24) }
                }
                .padding(.horizontal, HomeMetrics.contentInset).padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.bottom)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            if !embedded {
                ShDrawerFooter {
                    ShButton(V4.node("inbox.conv.back"), icon: .chevronLeft, variant: .ghost, fill: true) { session.menu.drawer = .session(ref) }      // always the session of this transcript; lane ia-h1 makes it `back()`
                }
            }
        }
        .task(id: "\(InboxWiring.center?.revision ?? 0)") { load() }
        .task {
            load()
            outcome = await InboxWiring.center?.fetchTranscript(ref, .newest)
            loading = false
            load()
            try? await Task.sleep(for: .milliseconds(600))
            ready = true
        }
        .onAppear { Task { await InboxWiring.center?.watch(ref) } }
        .onDisappear { Task { await InboxWiring.center?.watch(nil) } }
    }

    private func load() {
        guard let c = InboxWiring.center else { return }
        record = c.session(ref)
        cache = c.transcriptState(ref)
        rows = InboxTranscriptLayout.rows(c.transcript(ref))
    }

    private var computer: String { record.map(InboxSessionText.computer) ?? "" }

    /// `ink-mac · anet-card-yaka`; when the computer is away or the last fetch did not answer, the time of what is shown.
    private var statusLine: String {
        guard let s = record else { return "" }
        let away = InboxSessionText.unreachable(s, now: session.now)
        if away != nil || outcome == .unavailable, let f = cache?.fetchedAt {
            return [away ?? InboxSessionText.place(s), V4.node("inbox.session.asof", InboxSessionText.moment(f, now: session.now))].joined(separator: " · ")
        }
        return [V4.node("inbox.task.conversation"), InboxSessionText.place(s)].joined(separator: " · ")
    }

    @ViewBuilder private var notices: some View {
        if let r = InboxSessionText.explained(outcome), r != InboxReason.transcriptOff, r != InboxReason.transcriptGone {
            Text(InboxSessionText.shown(InboxSessionText.refusal(r, computer: computer))).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
        } else if outcome == .refused(InboxReason.transcriptOff) || (record?.transcriptAllowed == false && rows.isEmpty) {
            Text(InboxSessionText.shown(V4.node("inbox.session.off", computer))).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
        } else if cache?.gone == true || outcome == .refused(InboxReason.transcriptGone) {
            Text(V4.node("inbox.conv.gone", computer)).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
        } else if !loading && rows.isEmpty {
            Text(V4.node(outcome == .unavailable ? "inbox.conv.unreachable" : "inbox.conv.empty", computer)).hiType(.caption)
                .foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func older() {
        guard !loadingOlder, cache?.moreOlder == true, let c = InboxWiring.center else { return }
        loadingOlder = true
        Task { _ = await c.fetchTranscript(ref, .older); loadingOlder = false; load() }
    }

    // MARK: Rows

    @ViewBuilder private func row(_ r: InboxTranscriptRow) -> some View {
        if let n = r.turn {
            PageLabel(V4.node("inbox.session.turn", n))
                .padding(.top, 8)
                .overlay(alignment: .top) { ShSeparator().offset(y: -4) }
        } else if let e = r.entry {
            switch e.role {
            case InboxTranscriptEntry.user:
                let t = e.text ?? ""
                HiTextStack(.caption, above: .callout) {
                    Text(head(V4.node("inbox.me"), e)).hiType(.caption, strong: true).foregroundStyle(Color.sh.mutedForeground)
                    Text(t).hiType(.callout, script: .of(t)).foregroundStyle(Color.sh.foreground).fixedSize(horizontal: false, vertical: true)
                    if e.cut == true { Text(V4.node("inbox.conv.cut")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground) }
                }
                .accessibilityElement(children: .combine)
            case InboxTranscriptEntry.agent:
                HiTextStack(.caption, above: .body) {
                    Text(head(InboxMapping.nonEmptyText(record?.info.agent) ?? "Claude Code", e)).hiType(.caption, strong: true).foregroundStyle(Color.sh.mutedForeground)
                    MarkdownTextBlocks(text: e.text ?? "")
                    if e.cut == true { Text(V4.node("inbox.conv.cut")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground) }
                }
            case InboxTranscriptEntry.event:
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Icon(.info, size: 16).foregroundStyle(Color.sh.mutedForeground)
                    let t = e.text ?? ""
                    Text(t).hiType(.caption, script: .of(t)).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            default:
                tool(e, children: r.children)
            }
        } else if !r.children.isEmpty {
            group(nil, children: r.children)
        }
    }

    private func head(_ who: String, _ e: InboxTranscriptEntry) -> String {
        guard let at = e.at else { return who }
        return who + " · " + PageFormat.time(Date(timeIntervalSince1970: TimeInterval(at)))
    }

    /// One tool call, collapsed to its name, label and state; opened, its entry (input, diff, output) and the subagent's work under it.
    private func tool(_ e: InboxTranscriptEntry, children: [InboxTranscriptEntry]) -> some View {
        let isOpen = expanded.contains(e.seq)
        return VStack(alignment: .leading, spacing: 12) {
            toolRow(e, count: children.count, open: isOpen)
            if isOpen {
                VStack(alignment: .leading, spacing: 16) {
                    if !children.isEmpty { subwork(children) }
                    detail(e)
                }
                .padding(.leading, 16)
                .overlay(alignment: .leading) { ShSeparator(vertical: true) }
            }
        }
    }

    private func toolRow(_ e: InboxTranscriptEntry, count: Int, open: Bool) -> some View {
        let call = e.tool ?? InboxToolCall(name: V4.node("inbox.conv.tool"))
        return ShItem(variant: .outline, size: .xs, action: { toggle(e) }) {
            ShItemMedia(.icon(Self.icon(call.state)))
            ShItemContent {
                ShItemTitle(call.name)
                if let l = InboxMapping.nonEmptyText(call.label) { ShItemDescription(l, lines: 1) }
            }
            ShItemActions {
                if count > 0 { ShBadge(V4.node("inbox.conv.steps", count), variant: .outline) }
                if let st = call.state, st != "done" { ShBadge(Self.stateWord(st), variant: st == "running" ? .secondary : .outline) }
                Icon(open ? .chevronDown : .chevronRight, size: 16).foregroundStyle(Color.sh.mutedForeground)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(V4.node(open ? "inbox.conv.a11y.close" : "inbox.conv.a11y.open"))
    }

    /// Subagent entries whose Task or Agent call is not on the pages held: shown together.
    private func group(_ parent: InboxTranscriptEntry?, children: [InboxTranscriptEntry]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Icon(.bot, size: 16).foregroundStyle(Color.sh.mutedForeground)
                PageLabel(V4.node("inbox.conv.subagent"))
            }
            subwork(children).padding(.leading, 16).overlay(alignment: .leading) { ShSeparator(vertical: true) }
        }
    }

    private func subwork(_ children: [InboxTranscriptEntry]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(children) { c in
                if c.role == InboxTranscriptEntry.toolRole {
                    let isOpen = expanded.contains(c.seq)
                    VStack(alignment: .leading, spacing: 12) {
                        toolRow(c, count: 0, open: isOpen)
                        if isOpen { detail(c) }
                    }
                } else {
                    let t = c.text ?? ""
                    Text(t).hiType(.caption, script: .of(t)).foregroundStyle(Color.sh.foreground).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder private func detail(_ e: InboxTranscriptEntry) -> some View {
        if fetching.contains(e.seq) && details[e.seq] == nil {
            ShSpinner()
        } else if let d = details[e.seq] {
            VStack(alignment: .leading, spacing: 16) {
                // A part the Inbox shortened says so under it (`diff_cut`, `input_cut`, `output_cut`); a cut part is shown as it is
                // (a JSON input cut short is not valid JSON any more).
                if let diff = InboxMapping.nonEmptyText(d.diff) {
                    part("inbox.conv.diff", cut: d.diffCut == true) { InboxDiffBlock(diff: diff) }
                }
                if let input = InboxMapping.nonEmptyText(d.input) {
                    part("inbox.conv.input", cut: d.inputCut == true) { InboxCodeBlock(text: d.inputCut == true ? input : InboxEntryDetail.readable(input)) }
                }
                if let out = InboxMapping.nonEmptyText(d.output) {
                    part("inbox.conv.output", cut: d.outputCut == true) { InboxCodeBlock(text: d.outputCut == true ? out : InboxEntryDetail.readable(out)) }
                } else {
                    Text(V4.node("inbox.conv.nooutput")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
                }
            }
        } else if let o = detailOutcome[e.seq] {
            let line = InboxSessionText.explained(o).map { InboxSessionText.refusal($0, computer: computer) } ?? V4.node("inbox.conv.unreachable", computer)
            Text(InboxSessionText.shown(line)).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func part(_ label: String, cut: Bool, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            PageLabel(V4.node(label))
            content()
            if cut { Text(V4.node("inbox.conv.cut")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground) }
        }
    }

    private func toggle(_ e: InboxTranscriptEntry) {
        Motion.animate(Motion.td.smoothOut(Motion.td.fast)) {
            if expanded.contains(e.seq) { expanded.remove(e.seq) } else { expanded.insert(e.seq) }
        }
        guard expanded.contains(e.seq), details[e.seq] == nil, !fetching.contains(e.seq), let c = InboxWiring.center else { return }
        fetching.insert(e.seq)
        Task {
            let (d, o) = await c.entry(ref, seq: e.seq)
            fetching.remove(e.seq)
            if let d { details[e.seq] = d } else { detailOutcome[e.seq] = o }
        }
    }

    static func icon(_ state: String?) -> LucideIcon {
        switch state ?? "" {
        case "running": .loaderCircle
        case "error": .circleAlert
        case "denied": .circleX
        default: .circleCheck
        }
    }

    static func stateWord(_ state: String) -> String {
        switch state {
        case "running": V4.node("inbox.tool.running")
        case "error": V4.node("inbox.tool.error")
        case "denied": V4.node("inbox.tool.denied")
        default: V4.node("inbox.tool.done")
        }
    }
}

// MARK: - Code and diffs

/// A tool's input or output: monospaced, scrolled sideways, selectable.
struct InboxCodeBlock: View {
    let text: String
    var body: some View {
        ScrollView(.horizontal) {
            Text(verbatim: text)
                .hiType(.meta)
                .foregroundStyle(Color.sh.foreground)
                .fixedSize(horizontal: true, vertical: true)
                .textSelection(.enabled)
                .padding(12)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.sh.muted, in: .rect(cornerRadius: ShRadius.md))
        .accessibilityElement(children: .combine)
        .accessibilityValue(text)
    }
}

/// A unified diff: added lines in the success ink, removed lines in the destructive ink, hunk headers muted; the signs stay, so the
/// change reads without colour.
struct InboxDiffBlock: View {
    let diff: String
    var body: some View {
        ScrollView(.horizontal) {
            Text(Self.attributed(diff))
                .hiType(.meta)
                .fixedSize(horizontal: true, vertical: true)
                .textSelection(.enabled)
                .padding(12)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.sh.muted, in: .rect(cornerRadius: ShRadius.md))
        .accessibilityElement(children: .combine)
        .accessibilityValue(diff)
    }

    static func attributed(_ diff: String) -> AttributedString {
        var out = AttributedString()
        for (i, line) in diff.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            var a = AttributedString((i > 0 ? "\n" : "") + line)
            a.foregroundColor = color(line)
            out += a
        }
        return out
    }

    private static func color(_ line: Substring) -> Color {
        if line.hasPrefix("+++") || line.hasPrefix("---") { return Color.sh.mutedForeground }
        if line.hasPrefix("+") { return Color.sh.success }
        if line.hasPrefix("-") { return Color.sh.destructive }
        if line.hasPrefix("@@") { return Color.sh.mutedForeground }
        return Color.sh.foreground
    }
}
