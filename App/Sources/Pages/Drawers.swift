import struct ANetLocalClient.PairingOffer      // ANet Local's pairing code (phase 4.3); scoped: the package has its own `MemoryItem`
import HiCore
import HiDesign
import Observation
import SwiftUI

// MARK: - Calendar Drawer（规格 8.1：`ShDrawer(.6)` + `ShCalendar`；有笔记的日子 4 pt 点；选日 → Memory 滚到那天）

struct CalendarDrawer: View {
    let session: NoteSession
    @State private var model = PageMemoryModel()
    @State private var selection: Date?

    init(session: NoteSession) {
        self.session = session
        _selection = State(initialValue: session.now)
    }

    private var marked: Set<DateComponents> {
        Set(model.index.days.keys.map { session.calendar.dateComponents([.year, .month, .day], from: $0) })
    }

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(spacing: 0) {
            ShDrawerHeader { ShDrawerTitle(V4.menu("calendar")) }
            ShCalendar(selection: $selection, markedDays: marked, calendar: session.calendar)
                .padding(.horizontal, HomeMetrics.contentInset)
            Spacer(minLength: 0)
        }
        .task { await model.load(session) }
        .onChange(of: selection) { _, d in
            guard let d else { return }
            let day = session.calendar.startOfDay(for: d)
            guard model.index.days[day] != nil else { Haptics.select(); return }      // 没有笔记的日子：不动
            Haptics.tap()
            session.menu.dismissDrawer { session.navigate(.memory(day: day)) }
        }
    }
}

// MARK: - Search Drawer（`ShDrawer(.95)` + `ShCommand`；最后一行永远是 Ask Hi）

@MainActor @Observable
final class PageSearchModel {
    var hits: [MemoryHit] = []
    var searching = false
    var settled = false

    func run(_ text: String, session: NoteSession) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { hits = []; searching = false; settled = false; return }
        let q = MemoryQuery.parse(trimmed, now: session.now, calendar: session.calendar)
        searching = true
        var found: [MemoryHit]
        if !q.terms.isEmpty {
            found = await session.search(q.terms, range: q.range, limit: 60)
        } else if q.isSearch {
            // 只有日期 / 类型词：没有关键词可走 FTS，取范围内最近的记忆
            let vault = session.store.vault
            let upper = q.range?.upperBound, lower = q.range?.lowerBound
            let items = await Task.detached { () -> [MemoryItem] in
                let rows = (try? vault.recent(limit: 3000, before: upper.map { $0.addingTimeInterval(1) })) ?? []
                return rows.filter { lower == nil || $0.capturedAt >= lower! }
            }.value
            found = items.map { MemoryHit(id: $0.id, at: $0.capturedAt, kind: $0.kind, text: $0.userText ?? $0.title ?? $0.contentText ?? "") }
        } else {
            found = await session.search(trimmed, limit: 60)
        }
        if !q.kinds.isEmpty {
            let allowed = Set(q.kinds.map { (k: MemoryQuery.Kind) -> MemoryItem.Kind in
                switch k { case .voice: .voice; case .shot: .screenshot; case .link: .link }
            })
            found = found.filter { allowed.contains($0.kind) }
        }
        guard !Task.isCancelled else { return }
        hits = Array(found.prefix(60))
        searching = false
        settled = true
    }
}

struct SearchDrawer: View {
    let session: NoteSession
    @State private var query: String
    @State private var model = PageSearchModel()

    init(session: NoteSession, initialQuery: String) {
        self.session = session
        _query = State(initialValue: initialQuery)
    }

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let _ = LanguageModel.shared.current
        let cal = session.calendar
        let byDay = Dictionary(grouping: model.hits) { cal.startOfDay(for: $0.at) }
        ShCommand(query: $query, placeholder: V4.pages("search.placeholder")) {
            ForEach(byDay.keys.sorted(by: >), id: \.self) { day in
                ShCommandGroup(heading: PageFormat.dayLabel(day, now: session.now, calendar: cal)) {
                    ForEach(byDay[day] ?? []) { h in
                        ShCommandItem(icon: PageFormat.kindIcon(h.kind), title: h.text.isEmpty ? PageFormat.kindName(h.kind) : String(h.text.prefix(80)).replacingOccurrences(of: "\n", with: " "),
                                      trailing: PageFormat.time(h.at)) { open(h) }
                    }
                }
            }
            if model.settled && model.hits.isEmpty { ShCommandEmpty(V4.pages("search.empty")) }
            if !trimmed.isEmpty {
                ShCommandSeparator()
                ShCommandItem(icon: .quote, title: V4.pages("search.ask", trimmed)) { ask(trimmed) }
            }
        }
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(120))          // 去抖
            guard !Task.isCancelled else { return }
            await model.run(query, session: session)
        }
        .onChange(of: model.hits.count) { _, n in
            if n > 0 { AccessibilityNotification.Announcement(V4.pages("search.results", n)).post() }
        }
    }

    /// 选中结果：关 Search → 去 Memory（Notes）→ 展开那一天 → 打开 Peek。
    private func open(_ h: MemoryHit) {
        let menu = session.menu
        menu.dismissDrawer {
            menu.openNow(.memory)      // also closes this Search screen and returns Memory to Notes (ia-spec 3.1)
            menu.memoryDay = h.at
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                menu.present(.peek(h.id))
            }
        }
    }

    /// Ask instead：关 Search → 回首页 → 当作 Ask 发出（`.ask` 路由由 HomeStage 消费）。
    private func ask(_ q: String) {
        let menu = session.menu
        menu.dismissDrawer {
            if menu.destination != .home { menu.openNow(.home) }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                session.navigate(.ask(q))
            }
        }
    }
}

// MARK: - Pair Drawer（规格 3.4：粘贴 / 扫描邀请 -> 一次确认 -> 等电脑；替换 DEBUG 的 123456）

/// 配对。一次只做一件事：第 1 步粘贴或扫描邀请，第 2 步一次确认（名字、地址、Hub、是否核对过），第 3 步等电脑（手机的名片、两条命令、握手探测状态）。
/// 打开 `anethi://` 链接只会预填这里，从不自动配对（规格 3.2a 第 2 条）。
struct PairDrawer: View {
    let session: NoteSession
    @State private var model = NodeModel.shared
    @State private var step: Step = .invite
    @State private var text = ""
    @State private var invalid = false
    @State private var invite: PairInvite?
    @State private var busy = false
    @State private var failed = false
    @State private var authDenied = false
    @State private var scanDenied = false
    @State private var card: OwnCard?
    @State private var watching: Task<Void, Never>?
    @State private var inboxText: InboxPairText?
    @State private var inboxError: String?
    /// ANet Local on the owner's computer (`anet-local://pair?…`), with the Inbox that joins with the same code (phase 4.3).
    @State private var localOffer: PairingOffer?
    @State private var localError: String?
    @State private var localResult: (computer: String, inbox: String, why: LocalPairingFlow.NotJoined)?
    /// The invite step was opened to pair an Inbox with its own text (after it did not join with the computer).
    @State private var inboxHint = false
    @FocusState private var focused: Bool

    enum Step { case invite, scan, confirm, waiting, inbox, local, localDone }
    private static var swap: AnyTransition { .blurFade(blur: Motion.td.blur2, dy: Motion.td.d4) }

    init(session: NoteSession) {
        self.session = session
        // `anethi://pair?…` (ia-spec 3.9, lane ia-h3): the link's code fills the field (cleared when the drawer appears); nothing pairs
        // until the owner confirms.
        if let code = PairPrefill.peek() { _text = State(initialValue: code) }
        #if DEBUG
        if ["pair-drawer", "pair-error-shake", "inbox-pair"].contains(DebugScenes.launch.scene) { V4NodeScenes.ensureFakeNode() }
        if DebugScenes.launch.scene == "inbox-pair", let p = try? InboxPairText.parse(InboxScenes.pairText) {
            _text = State(initialValue: InboxScenes.pairText); _inboxText = State(initialValue: p); _step = State(initialValue: .inbox)
        }
        if let scene = DebugScenes.launch.scene, scene.hasPrefix("local-pair"), let o = try? PairingOffer(uri: LocalPairScenes.uri(inbox: scene != "local-pair-old")) {
            V4NodeScenes.ensureFakeNode()
            _text = State(initialValue: LocalPairScenes.uri(inbox: scene != "local-pair-old")); _localOffer = State(initialValue: o)
            _step = State(initialValue: .local)
            if scene == "local-pair-notjoined", let i = o.inbox {
                _localResult = State(initialValue: (LocalPairing.computerName(o), i.name, .notMember)); _step = State(initialValue: .localDone)
            }
            if scene == "local-pair-hint" {                  // after "Pair the Inbox": the invite step with the hint
                _text = State(initialValue: ""); _localOffer = State(initialValue: nil); _inboxHint = State(initialValue: true); _step = State(initialValue: .invite)
            }
        }
        if DebugScenes.launch.scene == "pair-error-shake" { _text = State(initialValue: "anethi://pair?v=1&aid=x&chk=bad"); _invalid = State(initialValue: true) }
        #endif
    }

    var body: some View {
        let _ = LanguageModel.shared.current
        Group {
            if !model.isAvailable { off }
            else {
                switch step {
                case .invite: inviteStep.transition(Self.swap)
                case .scan: scanStep.transition(Self.swap)
                case .confirm: confirmStep.transition(Self.swap)
                case .waiting: waitingStep.transition(Self.swap)
                case .inbox: inboxStep.transition(Self.swap)
                case .local: localStep.transition(Self.swap)
                case .localDone: localDoneStep.transition(Self.swap)
                }
            }
        }
        .onAppear { PairPrefill.clear(); debugStart() }
        .onDisappear { watching?.cancel() }
    }

    private func go(_ s: Step) { Motion.animate(Motion.td.smoothOut(Motion.td.fast)) { step = s } }

    // MARK: 0. 节点没开

    private var off: some View {
        VStack(spacing: 0) {
            ShDrawerHeader { ShDrawerTitle(V4.node("pair.title")); ShDrawerDescription(V4.node("pair.desc")) }
            ShAlert(V4.node("pair.off.t"), message: V4.node("pair.off.d"), icon: .info)
                .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 8)
            Spacer(minLength: 0)
            ShDrawerFooter {
                ShButton(V4.node("pair.off.go"), variant: .default, fill: true) { HarnessHost.shared.enable(hub: session.hub) }
            }
        }
    }

    // MARK: 1. 粘贴或扫描

    private var inviteStep: some View {
        VStack(spacing: 0) {
            ShDrawerHeader { ShDrawerTitle(V4.node("pair.title")); ShDrawerDescription(V4.node("pair.desc")) }
            VStack(alignment: .leading, spacing: 12) {
                if inboxHint {
                    Text(V4.node("local.inbox.hint")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
                }
                ShInput(V4.node("pair.paste"), text: $text, invalid: invalid, focus: $focused)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .onChange(of: text) { _, _ in invalid = false }
                    .onSubmit { read() }
                if invalid { ShFieldError(V4.node("pair.invalid")) }
                ShButton(V4.node("pair.scan"), icon: .scan, variant: .outline) { scanDenied = false; go(.scan) }
            }
            .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 8)
            Spacer(minLength: 0)
            ShDrawerFooter {
                ShButton(V4.node("pair.next"), variant: .default, fill: true) { read() }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var scanStep: some View {
        VStack(spacing: 0) {
            ShDrawerHeader { ShDrawerTitle(V4.node("pair.scan")); ShDrawerDescription(V4.node("pair.desc")) }
            Group {
                if scanDenied {
                    ShAlert(V4.node("pair.scan.denied"), icon: .info)
                } else {
                    QRScannerView(onCode: { code in text = code; read(); if step == .scan { go(.invite) } }, onUnavailable: { scanDenied = true })
                        .frame(maxWidth: .infinity).frame(height: 280)
                        .clipShape(.rect(cornerRadius: ShRadius.xl))
                }
            }
            .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 8)
            Spacer(minLength: 0)
            ShDrawerFooter { ShButton(V4.node("pair.back"), variant: .outline, fill: true) { go(.invite) } }
        }
    }

    private func read() {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.lowercased().hasPrefix(PairingOffer.scheme + ":") {
            // ANet Local's pairing code; from 0.3.2 it may also name the computer's ANet Inbox.
            guard let o = try? PairingOffer(uri: raw) else { invalid = true; Haptics.error(); return }
            localOffer = o; localError = nil; invalid = false
            focused = false
            go(.local)
            return
        }
        if InboxPairText.matches(raw) {
            guard let p = try? InboxPairText.parse(raw) else { invalid = true; Haptics.error(); return }
            inboxText = p; invalid = false; inboxError = nil
            focused = false
            go(.inbox)
            return
        }
        guard let inv = try? PairInvite.parse(raw, hub: model.status.hubURL ?? HubDefaults.url(), hubAID: model.status.hubAID) else { invalid = true; Haptics.error(); return }
        invite = inv; invalid = false
        focused = false
        go(.confirm)
    }

    // MARK: 2c. ANet Local on the owner's computer, and its Inbox with the same code (phase 4.3)

    private var localStep: some View {
        let o = localOffer
        let computer = o.map(LocalPairing.computerName) ?? ""
        let inbox = o?.inbox
        return VStack(spacing: 0) {
            ShDrawerHeader {
                ShDrawerTitle(V4.node("local.pair.title", computer))
                ShDrawerDescription(V4.node(inbox == nil ? "local.pair.desc" : "local.pair.desc.inbox"))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let o {
                        ShField(V4.node("local.pair.computer")) {
                            HiTextStack(.callout, above: .caption) {
                                Text(computer).hiType(.callout, script: .of(computer)).foregroundStyle(Color.sh.foreground)
                                let place = LocalPairing.computerPlace(o)
                                if !place.isEmpty { Text(place).hiType(.caption).foregroundStyle(Color.sh.mutedForeground) }
                            }
                        }
                        if let inbox {
                            ShField(V4.node("local.pair.inbox")) {
                                HiTextStack(.callout, above: .caption) {
                                    Text(inbox.name).hiType(.callout, script: .of(inbox.name)).foregroundStyle(Color.sh.foreground)
                                    Text(V4.node("local.pair.inbox.d")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        let until = V4.node("inbox.pair.expires", PageFormat.time(o.expiresAt))
                        Text(until).hiType(.caption, script: .of(until)).foregroundStyle(Color.sh.mutedForeground)
                        if inbox != nil {
                            Text(V4.node("inbox.pair.note")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if let localError { ShFieldError(localError) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 4).padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
            ShDrawerFooter {
                ShButton(V4.menu("pair"), variant: .default, loading: busy, fill: true) { confirmLocal() }
                ShButton(V4.node("pair.back"), variant: .ghost, fill: true) { go(.invite) }.disabled(busy)
            }
        }
    }

    private func confirmLocal() {
        guard let o = localOffer, !busy else { return }
        busy = true; localError = nil
        Task {
            let out = await LocalPairing.flow().run(o)
            busy = false
            switch out {
            case .failed(let f):
                Haptics.error()
                localError = V4.node(f.rawValue)
            case .paired(let computer, let inbox):
                session.hub?.reload()
                await LocalComputers.shared.reload()           // Settings lists the computer at once
                switch inbox {
                case .none:
                    Haptics.success()
                    PresenceWiring.toast(V4.node("local.pair.done", computer))
                    session.menu.drawer = nil
                case .adopted:
                    Haptics.success()
                    PresenceWiring.toast(V4.node("local.pair.done.inbox", computer))
                    session.menu.drawer = nil
                case .notJoined(let name, let why):
                    localResult = (computer, name, why)
                    go(.localDone)
                }
            }
        }
    }

    /// The computer is paired; its Inbox did not join. The way to add it: the Inbox's own pairing text (`anet-inbox pair`).
    private var localDoneStep: some View {
        let r = localResult
        let key: String = switch r?.why ?? .notMember {
        case .notMember: "local.inbox.notmember"
        case .noAddress: "local.inbox.noaddress"
        case .refused: "local.inbox.refused"
        case .unreachable: "local.inbox.unreachable"
        }
        return VStack(spacing: 0) {
            ShDrawerHeader {
                ShDrawerTitle(V4.node("local.pair.done", r?.computer ?? ""))
                ShDrawerDescription(V4.node("local.pair.done.d"))
            }
            ScrollView {
                // The Inbox is not named here: its own name is usually the computer's, which the title already says is paired.
                ShAlert(V4.node("local.inbox.notjoined"), message: V4.node(key), icon: .info)
                    .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 4).padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
            ShDrawerFooter {
                ShButton(V4.node("local.inbox.pair"), variant: .default, fill: true) {
                    text = ""; invalid = false; localOffer = nil; inboxHint = true
                    go(.invite)
                }
                ShButton(V4.node("local.done"), variant: .ghost, fill: true) { session.menu.drawer = nil }
            }
        }
    }

    // MARK: 2b. An ANet Inbox (phase 4.1): its own pairing (`inbox.pair/1` with the proof of the code; the code never travels)

    private var inboxStep: some View {
        let p = inboxText
        let name = p.map { $0.name.isEmpty ? V4.node("inbox.settings.title") : $0.name } ?? V4.node("inbox.settings.title")
        return VStack(spacing: 0) {
            ShDrawerHeader {
                ShDrawerTitle(V4.node("inbox.pair.title"))
                ShDrawerDescription(V4.node("inbox.pair.desc", name))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let p {
                        ShField(V4.node("inbox.pair.address")) { AddressText(aid: p.aid, copyLabel: V4.node("node.copy")) }
                        if p.exp > 0 {
                            let until = V4.node("inbox.pair.expires", PageFormat.time(Date(timeIntervalSince1970: TimeInterval(p.exp))))
                            Text(until).hiType(.caption, script: .of(until)).foregroundStyle(Color.sh.mutedForeground)
                        }
                    }
                    Text(V4.node("inbox.pair.note")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
                    if let inboxError { ShFieldError(inboxError) }
                }
                .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 4).padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
            ShDrawerFooter {
                ShButton(V4.menu("pair"), variant: .default, loading: busy, fill: true) { confirmInbox() }
                ShButton(V4.node("pair.back"), variant: .ghost, fill: true) { go(.invite) }.disabled(busy)
            }
        }
    }

    private func confirmInbox() {
        guard let p = inboxText, !busy else { return }
        guard let c = InboxWiring.center else { inboxError = V4.node("inbox.pair.noreach"); Haptics.error(); return }
        busy = true; inboxError = nil
        Task {
            do {
                let peer = try await c.pair(p)
                busy = false
                Haptics.success()
                session.hub?.reload()
                PresenceWiring.toast(V4.node("inbox.pair.done", peer.name))
                session.menu.drawer = nil
            } catch let e as InboxANetClient.PairError {
                busy = false; Haptics.error()
                inboxError = Self.inboxMessage(e)
            } catch {
                busy = false; Haptics.error()
                inboxError = V4.node("inbox.pair.noreach")
            }
        }
    }

    static func inboxMessage(_ e: InboxANetClient.PairError) -> String {
        switch e {
        case .expired: V4.node("inbox.pair.expired")
        case .refused("bad_proof"): V4.node("inbox.pair.code")
        case .refused("no_window"): V4.node("inbox.pair.closed")
        case .refused: V4.node("inbox.pair.refused")
        case .unavailable("not_joined"): V4.node("inbox.pair.nojoin")
        case .timedOut, .unavailable: V4.node("inbox.pair.noreach")
        }
    }

    // MARK: 2. 一次确认

    private var confirmStep: some View {
        let inv = invite
        let name = inv?.name ?? V4.node("pair.computer")
        let first = model.owner == nil
        return VStack(spacing: 0) {
            ShDrawerHeader {
                ShDrawerTitle(first ? V4.node("pair.confirm", name) : V4.node("pair.confirm.trust", name))
                ShDrawerDescription(V4.node("pair.compare"))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let inv {
                        ShField(V4.node("node.address")) { AddressText(aid: inv.peerAID, copyLabel: V4.node("node.copy")) }
                        ShField(V4.node("pair.hub"), value: inv.hubURL.host() ?? inv.hubURL.absoluteString,
                                description: inv.hubAID == nil ? V4.node("pair.unverified") : V4.node("pair.pinned"))
                    }
                    Text(V4.node("pair.probe.note")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
                    if failed { ShFieldError(V4.node(authDenied ? "pair.auth" : "pair.error")) }
                }
                .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 4).padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
            ShDrawerFooter {
                ShButton(V4.menu("pair"), variant: .default, loading: busy, fill: true) { confirm() }
                ShButton(V4.node("pair.back"), variant: .ghost, fill: true) { go(.invite) }.disabled(busy)
            }
        }
    }

    private func confirm() {
        guard let inv = invite, !busy else { return }
        busy = true; failed = false; authDenied = false
        let needsAuth = model.owner == nil
        let reason = V4.node("pair.confirm", inv.name ?? V4.node("pair.computer"))
        Task {
            if needsAuth, !(await Self.authorize(reason)) { busy = false; failed = true; authDenied = true; Haptics.error(); return }
            do {
                _ = try await model.pair(inv)
                await session.hub?.refreshAgents()
                busy = false
                go(.waiting)
                watch(inv)
            } catch {
                busy = false; failed = true; Haptics.error()
            }
        }
    }

    /// Spec 3.2a item 3: adding the first peer needs the device owner, same path as approvals. The simulator has no enrolled passcode.
    private static func authorize(_ reason: String) async -> Bool {
        #if DEBUG && targetEnvironment(simulator)
        return true
        #else
        guard DeviceAuth.isAvailable else { return false }
        return await DeviceAuth.system(reason)
        #endif
    }

    // MARK: 3. 等电脑

    private var peer: PeerInfo? { invite.flatMap { model.peer(aid: $0.peerAID) } }

    private var waitingStep: some View {
        let p = peer
        let notYet = p?.pairing == .awaitingTrust || p?.pairing == .refused
        return VStack(spacing: 0) {
            ShDrawerHeader {
                ShDrawerTitle(V4.node("pair.wait"))
                ShDrawerDescription(model.stateSentence)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if failed { ShFieldError(V4.node("pair.error")) }
                    if notYet {
                        ShAlert(V4.node("pair.notyet"), icon: .circleAlert)
                    } else {
                        HStack(spacing: 8) {
                            ShSpinner()
                            Text(V4.node("bg.checking")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                        }
                    }
                    if let card {
                        CommandRow(caption: V4.node("pair.cmd.trust"), command: card.trustCommand)
                        CommandRow(caption: V4.node("pair.cmd.admit"), command: card.admitCommand)
                        Text(V4.node("pair.noresp")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
                        VStack(alignment: .leading, spacing: 8) {
                            PageLabel(V4.node("node.card"))
                            HStack(alignment: .top, spacing: 12) {
                                QRCodeView(text: card.uri, side: 132)
                                Spacer(minLength: 0)
                                CopyButton(text: card.uri, label: V4.node("node.copy"))
                            }
                        }
                    }
                }
                .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 4).padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
            ShDrawerFooter {
                if notYet { ShButton(V4.node("pair.retry"), variant: .default, loading: busy, fill: true) { retry() } }
                ShButton(V4.node("pair.skip"), variant: notYet ? .ghost : .outline, fill: true) { finish(toast: false) }
            }
        }
        .task { card = await model.ownCard() }
    }

    private func retry() {
        guard let inv = invite, !busy else { return }
        busy = true; failed = false; authDenied = false
        Task {
            do { _ = try await model.recheck(inv) } catch { failed = true }
            busy = false
        }
    }

    /// Follows the hello probe: drain every few seconds until the computer accepts. Stops when the drawer goes away.
    private func watch(_ inv: PairInvite) {
        watching?.cancel()
        watching = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                await model.checkNow()
                if model.peer(aid: inv.peerAID)?.pairing == .active { finish(toast: true); return }
            }
        }
    }

    private func finish(toast: Bool) {
        watching?.cancel()
        let name = peer?.name ?? invite?.name ?? V4.node("pair.computer")
        session.menu.dismissDrawer()
        Task { await session.hub?.refreshAgents() }
        if toast { Haptics.success(); session.model.toaster.show(V4.node("pair.ok", name), kind: .success) }
    }

    private func debugStart() {
        #if DEBUG
        let l = DebugScenes.launch
        guard model.isAvailable, let sc = l.scene else { return }
        func demoInvite() -> PairInvite? {
            PairInvite(peerAID: DebugHarnessParts.ownerAID, hubURL: URL(string: "https://hub.example.org")!, hubAID: sc == "pair-confirm-unverified" ? nil : "b" + String(repeating: "h", count: 58), name: "Office computer")
        }
        switch sc {
        case "pair-confirm", "pair-confirm-unverified": invite = demoInvite(); step = .confirm
        case "pair-waiting", "pair-notyet": invite = demoInvite(); step = .waiting
        default: break
        }
        #endif
    }
}

// MARK: - Licences Drawer（P1：`ShTable` 两列；lieflat 只是风格参考）

struct LicencesDrawer: View {
    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(spacing: 0) {
            ShDrawerHeader { ShDrawerTitle(V4.pages("about.licences")) }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ShTable(caption: V4.pages("lic.source"), columns: [ShTableColumn(title: V4.pages("lic.col.notice")), ShTableColumn(title: V4.pages("lic.col.licence"), alignment: .trailing)]) {
                        ShTableRow(["Lucide", "ISC"])
                        ShTableRow(["Geist", "SIL OFL 1.1"])
                        ShTableRow(["shadcn/ui", "MIT"])
                        ShTableRow(["morphicons", "MIT"])
                        ShTableRow(["transitions.dev", V4.pages("lic.params")])
                        ShTableRow(["lieflat-charts", V4.pages("lic.style") + " · PolyForm NC 1.0.0"])
                        ShTableRow(["Gemma 3", V4.pages("lic.gemma.terms")])
                    }
                    .padding(.horizontal, HomeMetrics.contentInset)
                    // Gemma Terms of Use 3.1：随模型的 Notice 与使用限制要让用户看到（全文在 bundle 的 HiIntent/ 目录里，见 THIRD-PARTY-NOTICES.md）。
                    Text(V4.pages("lic.gemma.note")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 12).padding(.bottom, 32)
                }
            }
            .scrollIndicators(.hidden)
        }
    }
}
