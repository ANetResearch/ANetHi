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
        case .input: nil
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

    @ViewBuilder private func form(_ a: InboxAsk) -> some View {
        switch a.form ?? "" {
        case InboxAsk.formQuestions:
            ForEach(Array((a.questions ?? []).enumerated()), id: \.offset) { i, q in question(i, q) }
        case InboxAsk.formMulti:
            if let m = a.multi {
                Text(V4.node("inbox.q.pick", m.min, m.max)).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
            }
            options(a, multi: true)
            if a.freeBytes > 0 { free }
        default:
            options(a, multi: false)
            if a.freeBytes > 0 { free }
        }
    }

    private func options(_ a: InboxAsk, multi: Bool) -> some View {
        ShItemGroup(spacing: 6) {
            ForEach(a.options.indices.filter { $0 != a.deny }, id: \.self) { i in
                let on = multi ? chosen.contains(i) : choice == i
                ShItem(variant: .outline, size: .sm, action: { pick(i, multi: multi) }) {
                    ShItemMedia(.icon(on ? .circleCheck : .circleDashed))
                    ShItemContent { ShItemTitle(a.options[i]) }
                }
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private var free: some View {
        ShField(V4.node("inbox.answer.label")) {
            ShInput(V4.node("inbox.answer.placeholder"), text: $text, axis: .vertical, lines: 2...5)
        }
    }

    private func question(_ i: Int, _ q: InboxQuestion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let h = InboxMapping.nonEmptyText(q.header) { PageLabel(h) }
            Text(q.text).hiType(.callout, script: .of(q.text)).foregroundStyle(Color.sh.foreground).fixedSize(horizontal: false, vertical: true)
            let labels = (q.options ?? []).map(\.label)
            if !labels.isEmpty {
                ShItemGroup(spacing: 6) {
                    ForEach(q.options ?? [], id: \.label) { o in
                        let on = picked[i]?.contains(o.label) ?? false
                        ShItem(variant: .outline, size: .sm, action: { pick(question: i, o.label, multi: q.multi == true) }) {
                            ShItemMedia(.icon(on ? .circleCheck : .circleDashed))
                            ShItemContent {
                                ShItemTitle(o.label)
                                if let d = InboxMapping.nonEmptyText(o.desc) { ShItemDescription(d) }
                            }
                        }
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            if (q.free ?? 0) > 0 {
                ShInput(V4.node("inbox.answer.placeholder"), text: Binding(get: { typed[i] ?? "" }, set: { typed[i] = $0 }), axis: .vertical, lines: 1...4)
            }
        }
    }

    private func pick(_ i: Int, multi: Bool) {
        error = nil
        if multi { if chosen.contains(i) { chosen.remove(i) } else { chosen.insert(i) } }
        else { choice = choice == i ? nil : i }
    }

    private func pick(question i: Int, _ label: String, multi: Bool) {
        error = nil
        var s = picked[i] ?? []
        if s.contains(label) { s.remove(label) } else { if !multi { s = [] }; s.insert(label) }
        picked[i] = s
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

    @ViewBuilder private func footer(_ a: InboxAsk) -> some View {
        let r = response(a)
        ShDrawerFooter {
            if a.isHighRisk {
                // Raw private content or risk 2: the in-app press and hold, like an approval.
                HoldToApproveButton(title: V4.pages("approve.hold"), menu: session.menu) { if let r { send(r, hold: true) } }
                    .disabled(r == nil)
            } else {
                ShButton(V4.node("inbox.action.send"), variant: .default, loading: busy, fill: true) { if let r { send(r, hold: false) } }
                    .disabled(r == nil)
            }
            ShButton(V4.node("inbox.action.skip"), variant: .ghost, fill: true) { send(.decline, hold: false) }.disabled(busy)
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
    @State private var task: TaskRecord?
    @State private var lines: [InboxLogEntry] = []
    @State private var open: [InboxRequest] = []
    @State private var draft = ""
    @State private var sending = false
    @State private var note: String?
    @State private var stepsOpen = false
    private static let end = "inbox.task.end"

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(spacing: 0) {
            if let t = task {
                ShDrawerHeader {
                    ShDrawerTitle(t.title)
                    ShDrawerDescription(statusLine(t))
                }
                // Like a conversation: the newest at the bottom, next to the composer, and what waits for the owner right above it.
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            if !t.steps.isEmpty { steps(t) }
                            if !lines.isEmpty { conversation(t) }
                            if !open.isEmpty { requests }
                            Color.clear.frame(height: 1).id(Self.end)
                        }
                        .padding(.horizontal, HomeMetrics.contentInset).padding(.bottom, 16)
                    }
                    .scrollIndicators(.hidden)
                    .onAppear { proxy.scrollTo(Self.end, anchor: .bottom) }
                    .onChange(of: lines.count + open.count) { _, _ in proxy.scrollTo(Self.end, anchor: .bottom) }
                }
                footer(t)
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
        if r.isApproval { session.menu.drawer = nil; session.menu.go(.approvals) }
        else { session.menu.drawer = .question(r.id) }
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

    private func entry(_ e: InboxLogEntry, agent: String?) -> some View {
        let head = who(e, agent: agent) + " · " + PageFormat.time(e.at)
        return VStack(alignment: .leading, spacing: 4) {
            Text(head).hiType(.caption, strong: e.kind == .agent || e.kind == .owner, script: .of(head)).foregroundStyle(Color.sh.mutedForeground)
            switch e.kind {
            case .result, .agent:
                MarkdownTextBlocks(text: e.text)
            case .owner:
                Text(e.text).hiType(.callout, script: .of(e.text)).foregroundStyle(Color.sh.foreground).fixedSize(horizontal: false, vertical: true)
                if e.confirmed == false {
                    Text(V4.node("inbox.task.unconfirmed")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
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
                    ShInput(V4.node("inbox.task.say"), text: $draft, axis: .vertical, lines: 1...4)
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
            if o == .input || o == .followUp { draft = "" }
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
