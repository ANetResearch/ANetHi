import HiCore
import HiDesign
import SwiftUI

// ANet Inbox in the app (phase 4.1, design 6.2): a question in the Approvals page and its drawer, an agent task with its conversation,
// and the paired Inboxes in Settings. Approvals of an Inbox use the ordinary approval rows (`PendingRow`); the hub decides them there.

/// What the owner is told after an answer that did not go through.
@MainActor
enum InboxFeedback {
    static func message(_ o: InboxAnswerOutcome) -> String? {
        switch o {
        case .accepted: nil
        case .closed(let by): by.map { V4.node("inbox.closed.by", $0) } ?? V4.node("inbox.closed")
        case .unavailable: V4.node("inbox.unreachable")
        case .refused(let r):
            switch r {
            case InboxANetClient.locked: V4.node("inbox.locked")
            case InboxReason.expired: V4.node("inbox.expired.d")
            case InboxReason.closed: V4.node("inbox.closed")
            default: V4.node("inbox.refused")
            }
        }
    }

    static func say(_ o: InboxSayOutcome) -> String? {
        switch o {
        case .input, .resumed: nil
        case .followUp: V4.node("inbox.task.followup")
        case .unavailable: V4.node("inbox.unreachable")
        case .refused: V4.node("inbox.task.refused")
        }
    }
}

// MARK: - A question in the Approvals page

struct InboxQuestionRow: View {
    let session: NoteSession
    let item: PendingItem
    @State private var busy = false

    var body: some View {
        ShItem(variant: .outline, size: .default) {
            ShItemContent {
                Text(MarkdownPlain.line(item.title)).hiType(.callout, script: .of(item.title)).foregroundStyle(Color.sh.foreground).fixedSize(horizontal: false, vertical: true)
                Text(detail).hiType(.caption, script: .of(detail)).foregroundStyle(Color.sh.mutedForeground)
                HStack(spacing: 8) {
                    ShButton(V4.node("inbox.q.answer"), variant: .default, size: .sm) { session.menu.present(.question(item.id)) }
                    ShButton(V4.node("inbox.action.skip"), variant: .ghost, size: .sm, loading: busy) { skip() }
                }
                .padding(.top, 8)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var detail: String {
        var parts: [String] = []
        if let a = item.agent { parts.append(a) }
        parts.append(V4.node("inbox.q.kind"))
        if let exp = item.expiresAt { parts.append(V4.pages("approvals.expires", PageFormat.compact(exp.timeIntervalSince(session.now)))) }
        return parts.joined(separator: " · ")
    }

    private func skip() {
        guard !busy, let c = InboxWiring.center else { return }
        busy = true
        Task {
            let o = await c.answer(item.id, .decline)
            busy = false
            if let m = InboxFeedback.message(o) { PresenceWiring.toast(m) }
            session.refreshToday()
        }
    }
}

// MARK: - The question drawer

struct InboxQuestionDrawer: View {
    let session: NoteSession
    let requestID: String
    @State private var choice: Int?
    @State private var chosen: Set<Int> = []
    @State private var text = ""
    @State private var picked: [Int: Set<String>] = [:]
    @State private var typed: [Int: String] = [:]
    @State private var busy = false
    @State private var error: String?
    @FocusState private var focused: Bool

    init(session: NoteSession, requestID: String) {
        self.session = session; self.requestID = requestID
        #if DEBUG
        // `inbox-form`: answers already picked (the first option of the first question, two of the second), to show selected segments.
        if DebugScenes.launch.scene == "inbox-form", let qs = InboxWiring.center?.request(requestID)?.ask?.questions, qs.count >= 2 {
            let one = (qs[0].options ?? []).prefix(1).map(\.label)
            let two = (qs[1].options ?? []).enumerated().filter { $0.offset != 1 }.map(\.element.label)
            _picked = State(initialValue: [0: Set(one), 1: Set(two)])
        }
        #endif
    }

    var body: some View {
        let _ = LanguageModel.shared.current
        let _ = InboxWiring.center?.revision
        let req = InboxWiring.center?.request(requestID)
        VStack(spacing: 0) {
            if let r = req, let a = r.ask {
                ShDrawerHeader {
                    ShDrawerTitle(InboxMapping.summary(r.message))
                    ShDrawerDescription(statusLine(r))
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if let d = InboxMapping.nonEmptyText(a.detail) ?? InboxMapping.nonEmptyText(a.reason) {
                            Text(d).hiType(.caption, script: .of(d)).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
                        }
                        if r.state == .open { form(a) } else { ShAlert(closedLine(r), icon: .checkCheck) }
                        if let error { ShFieldError(error) }
                    }
                    .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 4).padding(.bottom, 16)
                }
                .scrollIndicators(.hidden)
                if r.state == .open { footer(a) }
            } else {
                ShEmpty {
                    ShEmptyHeader {
                        ShEmptyMedia(.icon(.checkCheck))
                        ShEmptyTitle(V4.pages("approvals.none"))
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
        #if DEBUG
        .task {
            // `-HiFocus 1`: the keyboard comes up on the answer field (keyboard-up evidence of the scenes).
            guard DebugScenes.arg("-HiFocus") == "1" else { return }
            try? await Task.sleep(for: .milliseconds(300))
            focused = true
        }
        #endif
    }

    private func statusLine(_ r: InboxRequest) -> String {
        var parts: [String] = []
        if let a = InboxWiring.center?.agentName(forRequest: r.id) { parts.append(a) }
        if r.state == .open { parts.append(V4.pages("approvals.expires", PageFormat.compact(r.expiresAt.timeIntervalSince(session.now)))) }
        return parts.joined(separator: " · ")
    }

    private func closedLine(_ r: InboxRequest) -> String {
        switch r.state {
        case .expired: V4.node("inbox.expired")
        case .cancelled: V4.node("inbox.withdrawn")
        default: r.decidedBy.map { V4.node("inbox.closed.by", $0) } ?? V4.node("inbox.closed")
        }
    }

    // MARK: Forms

    /// Single choice and multiple choice use the app's toggle groups (`ShToggleGroup`, `ShToggleGroupMulti`, as in Settings and the
    /// Agents page): selected segments are filled. The free-text answer of a one-question form sits in the footer, above the actions.
    @ViewBuilder private func form(_ a: InboxAsk) -> some View {
        switch a.form ?? "" {
        case InboxAsk.formQuestions:
            ForEach(Array((a.questions ?? []).enumerated()), id: \.offset) { i, q in question(i, q) }
        case InboxAsk.formMulti:
            if let m = a.multi {
                Text(V4.node("inbox.q.pick", m.min, m.max)).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
            }
            ShToggleGroupMulti(selection: Binding(get: { chosen }, set: { chosen = $0; error = nil }),
                               items: items(a) { chosen.contains($0) }, variant: .outline, size: .default)
        default:
            ShToggleGroup(selection: Binding(get: { choice ?? -1 }, set: { choice = $0; error = nil }),
                          items: items(a) { choice == $0 }, variant: .outline, size: .default)
        }
    }

    /// The options a person can choose (the declining option is the Skip action), a check mark in front of each selected one.
    private func items(_ a: InboxAsk, selected: (Int) -> Bool) -> [(Int, String, LucideIcon?)] {
        a.options.indices.filter { $0 != a.deny }.map { ($0, a.options[$0], Self.mark(selected($0))) }
    }

    /// The fill of a selected segment alone is faint, so a selected answer also carries a check mark. An unselected one keeps the
    /// same empty space: choosing never moves a label or turns the row into a column.
    private static func mark(_ on: Bool) -> LucideIcon { on ? .check : unchecked }
    private static let unchecked = LucideIcon(name: "inbox.unchecked", subpaths: [])

    /// One question takes free text: the field of the footer. Several questions keep their own fields in the form.
    private static func takesText(_ a: InboxAsk) -> Bool { a.form != InboxAsk.formQuestions && a.freeBytes > 0 }

    private func question(_ i: Int, _ q: InboxQuestion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HiTextStack(.caption, above: .callout) {
                if let h = InboxMapping.nonEmptyText(q.header) { PageLabel(h) }
                Text(q.text).hiType(.callout, script: .of(q.text)).foregroundStyle(Color.sh.foreground).fixedSize(horizontal: false, vertical: true)
            }
            let opts = q.options ?? []
            if !opts.isEmpty {
                let items: [(String, String, LucideIcon?)] = opts.map { ($0.label, $0.label, Self.mark(picked[i]?.contains($0.label) ?? false)) }
                if q.multi == true {
                    ShToggleGroupMulti(selection: Binding(get: { picked[i] ?? [] }, set: { picked[i] = $0; error = nil }), items: items, variant: .outline, size: .default)
                } else {
                    ShToggleGroup(selection: Binding(get: { picked[i]?.first ?? "" }, set: { picked[i] = [$0]; error = nil }), items: items, variant: .outline, size: .default)
                }
                // What each option means, below the group (as the Agents page explains its trust levels).
                ForEach(opts.filter { InboxMapping.nonEmptyText($0.desc) != nil }, id: \.label) { o in
                    let d = InboxMapping.nonEmptyText(o.desc) ?? ""
                    HiTextStack(.caption, above: .caption) {
                        Text(o.label).hiType(.caption, strong: true, script: .of(o.label)).foregroundStyle(Color.sh.foreground)
                        Text(d).hiType(.caption, script: .of(d)).foregroundStyle(Color.sh.mutedForeground)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                }
            }
            if (q.free ?? 0) > 0 {
                ShInput(V4.node("inbox.answer.placeholder"), text: Binding(get: { typed[i] ?? "" }, set: { typed[i] = $0 }), axis: .vertical, lines: 1...4)
            }
        }
    }

    // MARK: Answer

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The answer the form holds, or nil while it is incomplete.
    private func response(_ a: InboxAsk) -> InboxResponse? {
        switch a.form ?? "" {
        case InboxAsk.formQuestions:
            let qs = a.questions ?? []
            var values: [[String]] = []
            for (i, q) in qs.enumerated() {
                let order = (q.options ?? []).map(\.label)
                var v = order.filter { picked[i]?.contains($0) ?? false }
                let t = (typed[i] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty, (q.free ?? 0) > 0 { v = q.multi == true ? v + [t] : [t] }
                if v.isEmpty { return nil }
                values.append(v)
            }
            return .choose(choice: nil, choices: nil, text: nil, values: values)
        case InboxAsk.formMulti:
            let list = chosen.sorted()
            if list.isEmpty { return a.freeBytes > 0 && !trimmed.isEmpty ? .choose(choice: nil, choices: nil, text: trimmed, values: nil) : nil }
            if let m = a.multi, list.count < m.min || list.count > m.max { return nil }
            return .choose(choice: nil, choices: list, text: trimmed.isEmpty ? nil : trimmed, values: nil)
        default:
            if choice == nil && (a.freeBytes == 0 || trimmed.isEmpty) { return nil }
            return .choose(choice: choice, choices: nil, text: trimmed.isEmpty ? nil : trimmed, values: nil)
        }
    }

    /// The field and the actions stay in view whatever the form's length, the text size or the keyboard (the sheet keeps its footer
    /// above the keyboard; the options scroll).
    @ViewBuilder private func footer(_ a: InboxAsk) -> some View {
        let r = response(a)
        ShDrawerFooter {
            if Self.takesText(a) {
                ShInput(V4.node("inbox.answer.label"), text: $text, axis: .vertical, lines: 1...4, focus: $focused)
            }
            HStack(spacing: 8) {
                if a.isHighRisk {
                    // Raw private content or risk 2: the in-app press and hold, like an approval.
                    HoldToApproveButton(title: V4.pages("approve.hold"), menu: session.menu) { if let r { send(r, hold: true) } }
                        .disabled(r == nil)
                } else {
                    ShButton(V4.node("inbox.action.send"), variant: .default, loading: busy, fill: true) { if let r { send(r, hold: false) } }
                        .disabled(r == nil)
                }
                ShButton(V4.node("inbox.action.skip"), variant: .ghost) { send(.decline, hold: false) }.disabled(busy)
            }
        }
    }

    private func send(_ r: InboxResponse, hold: Bool) {
        guard !busy, let c = InboxWiring.center else { return }
        busy = true; error = nil
        Task {
            let o = await c.answer(requestID, r, hold: hold)
            busy = false
            session.refreshToday()
            switch o {
            case .accepted:
                Haptics.success()
                PresenceWiring.toast(V4.node(r == .decline ? "inbox.q.skipped" : "inbox.q.sent"))
                session.menu.drawer = nil
            case .closed:
                if let m = InboxFeedback.message(o) { PresenceWiring.toast(m) }
                session.menu.drawer = nil
            default:
                Haptics.error()
                error = InboxFeedback.message(o)
            }
        }
    }
}

// MARK: - An agent task of an Inbox

struct InboxTaskDrawer: View {
    let session: NoteSession
    let taskID: String
    /// Shown inside the task screen (ia-spec 3.3): no header, request list or composer of its own (the screen has them); `extra`
    /// follows the conversation.
    var embedded = false
    var extra: AnyView? = nil
    @State private var task: TaskRecord?
    @State private var lines: [InboxLogEntry] = []
    @State private var open: [InboxRequest] = []
    @State private var draft = ""
    @State private var sending = false
    @State private var note: String?
    @State private var stepsOpen = false
    /// Set by `send()`: the next change of the conversation scrolls to the owner's message at the bottom.
    @State private var followSent = false
    @FocusState private var composing: Bool
    private static let end = "inbox.task.end"

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(spacing: 0) {
            if let t = task {
                // Opens at the top: the title, what waits for the owner, then the steps, then the conversation (oldest first, the newest
                // next to the composer). The title scrolls with the rest, so large text sizes still reach every part above the composer.
                // Only the owner's own message scrolls the drawer, to show it.
                ScrollViewReader { proxy in
                    ScrollView {
                        if !embedded {
                            ShDrawerHeader {
                                ShDrawerTitle(t.title)
                                ShDrawerDescription(statusLine(t))
                            }
                        }
                        VStack(alignment: .leading, spacing: 24) {
                            // A turn of a Claude Code session (contract 1.2): the session shows it with the turns around it.
                            if let s = InboxWiring.center?.session(forTask: taskID) {
                                ShButton(V4.node("inbox.session.open"), icon: .chevronRight, variant: .outline, size: .sm) { session.menu.openTask(s.id, inPlace: true) }
                            }
                            if !open.isEmpty && !embedded { requests }
                            if !t.steps.isEmpty { steps(t) }
                            if !lines.isEmpty { conversation(t) }
                            if let extra { extra }
                            Color.clear.frame(height: 1).id(Self.end)
                        }
                        .padding(.horizontal, HomeMetrics.contentInset).padding(.bottom, 16)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: lines.count) { old, new in
                        guard followSent, new > old else { return }
                        followSent = false
                        withAnimation(Motion.td.smoothOut(Motion.td.fast)) { proxy.scrollTo(Self.end, anchor: .bottom) }
                    }
                }
                if !embedded { footer(t) }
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
        .task { await InboxWiring.center?.refresh(taskID); load() }
        #if DEBUG
        .task {
            // `-HiFocus 1`: the keyboard comes up on the composer (keyboard-up evidence of the scenes).
            guard DebugScenes.arg("-HiFocus") == "1" else { return }
            try? await Task.sleep(for: .milliseconds(300))
            composing = true
        }
        #endif
    }

    private func load() {
        guard let c = InboxWiring.center else { task = session.hub?.task(taskID); return }
        task = session.hub?.task(taskID)
        lines = c.conversation(taskID)
        let now = session.now
        open = c.store.requests(taskRef: taskID).filter { $0.state == .open && $0.expiresAt > now }
    }

    private func statusLine(_ t: TaskRecord) -> String {
        [t.agent.flatMap { $0.isEmpty ? nil : $0 }, V4.pages(t.v4StateKey)].compactMap { $0 }.joined(separator: " · ")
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

    private func steps(_ t: TaskRecord) -> some View {
        ShCollapsible(isOpen: $stepsOpen) {
            PageLabel(V4.pages("task.steps"))
        } content: {
            ShItemGroup(spacing: 4) {
                ForEach(Array(t.steps.enumerated()), id: \.offset) { _, s in
                    ShItem(variant: .default, size: .xs) {
                        ShItemMedia(.icon(TaskDrawer.icon(s.state)))
                        ShItemContent { ShItemTitle(s.title) }
                    }
                }
            }
        }
    }

    private func conversation(_ t: TaskRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            PageLabel(V4.node("inbox.task.conversation"))
            ForEach(lines) { e in entry(e, agent: t.agent) }
        }
    }

    /// The head line (`caption`) over the entry's words, at the stack gap of caption over their role: the agent's Markdown (`body`),
    /// the owner's message (`callout`, with its delivery line under it), a step or a notice (`caption`).
    private func entry(_ e: InboxLogEntry, agent: String?) -> some View {
        let head = who(e, agent: agent) + " · " + PageFormat.time(e.at)
        let words: HiType = switch e.kind { case .result, .agent: .body; case .owner: .callout; default: .caption }
        return HiTextStack(.caption, above: words) {
            Text(head).hiType(.caption, strong: e.kind == .agent || e.kind == .owner, script: .of(head)).foregroundStyle(Color.sh.mutedForeground)
            switch e.kind {
            case .result, .agent:
                MarkdownTextBlocks(text: e.text)
            case .owner:
                HiTextStack(.callout, above: .caption) {
                    Text(e.text).hiType(.callout, script: .of(e.text)).foregroundStyle(Color.sh.foreground).fixedSize(horizontal: false, vertical: true)
                    if e.confirmed == false {
                        Text(V4.node("inbox.task.unconfirmed")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                    }
                }
            default:
                Text(e.text).hiType(.caption, script: .of(e.text)).foregroundStyle(Color.sh.foreground).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func who(_ e: InboxLogEntry, agent: String?) -> String {
        switch e.kind {
        case .agent: agent ?? V4.node("inbox.agent")
        case .owner: e.detail.map { V4.node("inbox.me.on", $0) } ?? V4.node("inbox.me")
        case .step: V4.node("inbox.step")
        case .result: V4.pages("task.result")
        case .request: V4.node("inbox.request")
        case .answer: V4.node("inbox.answer")
        case .notice: V4.node("inbox.notice")
        }
    }

    @ViewBuilder private func footer(_ t: TaskRecord) -> some View {
        let takesTexts = InboxWiring.center?.peer(forTask: t.id)?.takesTaskTexts ?? false
        if takesTexts || t.canCancel {
            ShDrawerFooter {
                if takesTexts {
                    ShInput(V4.node("inbox.task.say"), text: $draft, axis: .vertical, lines: 1...4, focus: $composing)
                    if let note { Text(note).hiType(.caption, script: .of(note)).foregroundStyle(Color.sh.mutedForeground).frame(maxWidth: .infinity, alignment: .leading) }
                }
                HStack(spacing: 8) {
                    if takesTexts {
                        ShButton(V4.node("inbox.action.send"), icon: .send, variant: .default, loading: sending, fill: true) { send() }
                            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if t.canCancel {
                        ShButton(V4.pages("task.cancel"), variant: .ghost, fill: !takesTexts) {
                            Task { await session.hub?.cancel(taskID: t.id); load() }
                        }
                        .disabled(sending)
                    }
                }
            }
        }
    }

    private func send() {
        guard !sending, let c = InboxWiring.center else { return }
        let text = draft
        sending = true; note = nil
        Task {
            let o = await c.say(taskID, text)
            sending = false
            if o == .input || o == .followUp { draft = ""; followSent = true }
            note = InboxFeedback.say(o)
            load()
        }
    }
}

// MARK: - Settings: the paired Inboxes

struct InboxSettingsGroup: View {
    let session: NoteSession
    @State private var armed: String?

    var body: some View {
        let center = InboxWiring.center
        let peers = center?.peers ?? []
        SettingsGroup(V4.node("inbox.settings.title")) {
            ForEach(peers) { p in
                ShItem(variant: .default, size: .xs) {
                    ShItemMedia(.icon(.inbox))
                    ShItemContent {
                        ShItemTitle(p.name)
                        ShItemDescription(status(p))
                    }
                    ShItemActions {
                        ShButton(V4.node(armed == p.aid ? "inbox.settings.remove.confirm" : "inbox.settings.remove"), variant: .ghost, size: .sm) { remove(p) }
                    }
                }
                ShSeparator()
            }
            ShItem(variant: .default, size: .xs, action: { session.menu.present(.pair) }) {
                ShItemContent {
                    ShItemTitle(V4.node(peers.isEmpty ? "inbox.settings.pair" : "inbox.settings.pair.more"))
                    ShItemDescription(V4.node("inbox.settings.notify"))
                }
                ShItemActions { Icon(.chevronRight, size: 16).foregroundStyle(Color.sh.mutedForeground) }
            }
        }
    }

    private func status(_ p: InboxPeer) -> String {
        if p.lastError != nil { return V4.node("inbox.settings.error") }
        guard let at = p.syncedAt else { return V4.node("inbox.settings.never") }
        return V4.node("inbox.settings.synced", PageFormat.relative(at, now: session.now))
    }

    private func remove(_ p: InboxPeer) {
        guard armed == p.aid else {
            armed = p.aid
            Task { @MainActor in try? await Task.sleep(for: .seconds(5)); if armed == p.aid { armed = nil } }
            return
        }
        armed = nil
        Task { await InboxWiring.center?.remove(p.aid); session.hub?.reload(); session.refreshToday() }
    }
}
