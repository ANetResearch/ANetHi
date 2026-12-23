import Foundation
import HiCore
import HiDesign
import HiIntent
import Observation
import SwiftUI

/// Home (ia-spec 3.2), top to bottom: the answer card, Needs you (at most 3 cards, oldest first, then *All requests ({n})*), Working
/// (every task in Needs you or Working, with "Not sent: …" for tasks queued on the phone, which are not counted), Recent (Done and
/// Failed of the last 7 days, then *All tasks*), and the composer. The stage, the card shelf and the scroll-up history are gone from
/// Home (Memory and Search cover them); the Stage driver still runs: the answer card reads Hi's answer from it, and what the Stage
/// reported (Hi's notices, the live words while recording, the trace of a send with its *Undo*) is shown above the composer
/// (`HomeStageStrip`).
struct HomeList: View {
    let session: NoteSession
    @State private var driver: StageDriver
    @State private var list = TaskListModel()
    @State private var requests = RequestListModel()
    /// Records opened from the answer card (a conversation answer); the list itself is not on Home any more.
    @State private var history = HomeHistory()
    @State private var lastDrawer: HomeDrawer?
    @State private var sendingAll = false
    @Environment(\.dynamicTypeSize) private var dts
    @Environment(\.scenePhase) private var phase
    private var compose: HomeCompose { .shared }

    init(session: NoteSession) {
        self.session = session
        _driver = State(initialValue: StageDriver(session: session))
    }

    /// Needs you shows at most this many cards, oldest first; *All requests ({n})* has every one (3.2).
    static let needsYouCards = 3

    var body: some View {
        let _ = LanguageModel.shared.current
        let rows = TaskRowsBuilder.rows(session: session, model: list)
        let pending = RequestListModel.items(session)
        // The keyboard-synchronised layout of Home (doc 32): the composer's gap is read from the reader's geometry.
        GeometryReader { g in
            let keyboardUp = HomeMetrics.keyboardUp(overlap: ShWindow.bounds.height - g.frame(in: .global).maxY)
            VStack(spacing: 0) {
                header
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        ForEach(HomeSection.allCases, id: \.self) { section in
                            switch section {
                            case .answer: AnswerCard(session: session)
                            case .proposal: if let p = compose.proposal { proposalCard(p) }
                            case .needsYou: needsYou(pending)
                            case .working: working(rows)
                            case .recent: recent(rows)
                            }
                        }
                    }
                    .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 4).padding(.bottom, 24)
                    // A tap on Home's blank space (or a drag down) puts the keyboard away, as on the Stage (spec 10 item 1).
                    .frame(maxWidth: .infinity, minHeight: max(0, g.size.height - HomeMetrics.topBarHeight - 120), alignment: .topLeading)
                    .keyboardDismissArea(session: session)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                HomeStageStrip(session: session, driver: driver, emptyHome: rows.isEmpty && pending.isEmpty && compose.lastAnswer == nil)
                    .keyboardDismissArea(session: session)
                HomeComposer(session: session, driver: driver, keyboardUp: keyboardUp)
            }
            .frame(width: g.size.width, height: g.size.height)
            .onChange(of: g.size.width, initial: true) { _, w in StageMeasure.set(width: w - 2 * HomeMetrics.contentInset, size: dts) }
            .onChange(of: dts) { _, d in StageMeasure.set(width: g.size.width - 2 * HomeMetrics.contentInset, size: d) }
        }
        .background(Color.sh.background)
        .previewCard(session: session)
        .shDrawer(isPresented: drawerPresented, detents: .mediumLarge) { drawerHost }
        .task {
            driver.start()
            compose.refreshProjects(session)
            consumeRoute()
        }
        .task(id: TaskListModel.refreshKey(session)) {
            await list.load(session)
            await requests.load(session, items: RequestListModel.items(session))
        }
        .task { await InboxWiring.center?.refreshSessions() }      // contract 1.2: the list shown fetches the recent sessions
        .onChange(of: session.route) { _, _ in consumeRoute() }
        // The answer card keeps the last answer when an approval or a recording takes the Stage (3.2: until closed or replaced).
        .onChange(of: session.stage.occupant, initial: true) { _, _ in compose.noteAnswer(session.stage, now: session.now) }
        .onChange(of: session.stage.waiting) { _, _ in compose.noteAnswer(session.stage, now: session.now) }
        // Projects opened on the computer meanwhile, when the app comes back.
        .onChange(of: phase) { _, p in if p == .active { compose.refreshProjects(session) } }
        .accessibilityIdentifier("home.list")
    }

    // MARK: Header: the tab title, Search, Settings (3.1)

    private var header: some View {
        HStack(spacing: 4) {
            Text(V4.shell("tab.home")).hiType(.title, strong: true).foregroundStyle(Color.sh.foreground).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            ShButton(icon: .search, variant: .ghost, size: .icon) { session.menu.openSearch() }
                .accessibilityLabel(V4.tasks("nav.search"))
                .accessibilityIdentifier("home.search")
            ShButton(icon: .settings, variant: .ghost, size: .icon) { session.menu.open(route: .settings) }
                .accessibilityLabel(V4.tasks("nav.settings"))
                .accessibilityIdentifier("home.settings")
        }
        .frame(height: HomeMetrics.topBarHeight)
        .padding(.leading, HomeMetrics.contentInset).padding(.trailing, 8)
    }

    // MARK: Needs you

    @ViewBuilder private func needsYou(_ pending: [PendingItem]) -> some View {
        let count = RequestListModel.count(session)
        if count > 0 {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    PageLabel(V4.tasks("home.needsYou"))
                    Spacer(minLength: 0)
                    Text(verbatim: "\(count)").hiType(.caption, strong: true).foregroundStyle(Color.sh.mutedForeground).monospacedDigit()
                }
                ForEach(Array(pending.prefix(Self.needsYouCards))) { item in
                    RequestCard(session: session, item: item, info: requests.info[item.id]) {
                        Task { await requests.load(session, items: RequestListModel.items(session)) }
                    }
                }
                ShItem(variant: .default, size: .xs, action: { session.menu.open(route: .requests) }) {
                    ShItemContent { ShItemTitle(V4.tasks("home.allRequests", count)) }
                    ShItemActions { Icon(.chevronRight, size: 16).foregroundStyle(Color.sh.mutedForeground) }
                }
                .accessibilityIdentifier("home.allRequests")
            }
        }
    }

    // MARK: Working

    @ViewBuilder private func working(_ rows: [HiTaskRow]) -> some View {
        let active = rows.filter { $0.state == .working || $0.state == .needsYou }
        let notSent = active.filter { $0.notSent != nil }.count
        let queued = active.filter(\.queued).count
        if !active.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if notSent > 0, !session.isPaired {
                    VStack(alignment: .trailing, spacing: 8) {
                        ShAlert(notSent == 1 ? V4.tasks("home.notSent.one") : V4.tasks("home.notSent", notSent), icon: .circleDashed)
                        ShButton(V4.tasks("home.notSent.action"), variant: .outline, size: .sm) { session.menu.present(.pair) }
                    }
                } else if queued > 0, !HiLock.isOn {
                    // Paired with tasks still queued: they go out when the owner says so (P7), never by themselves.
                    VStack(alignment: .trailing, spacing: 8) {
                        ShAlert(queued == 1 ? V4.tasks("home.queued.one") : V4.tasks("home.queued", queued), icon: .circleDashed)
                        ShButton(V4.tasks("home.queued.action"), variant: .outline, size: .sm, loading: sendingAll) { sendAll() }
                            .accessibilityIdentifier("home.sendAll")
                    }
                }
                TaskRowSection(session: session, title: V4.tasks("home.working"), rows: active)
            }
        }
    }

    /// *Send all*: the tasks queued on the phone go to their computers (`CommandHub.sendAllQueued`).
    private func sendAll() {
        guard !sendingAll, let hub = session.hub else { return }
        sendingAll = true
        HiHaptics.impactLight()
        Task {
            await hub.sendAllQueued()
            session.refreshToday()
            await list.load(session)
            sendingAll = false
        }
    }

    // MARK: Recent

    @ViewBuilder private func recent(_ rows: [HiTaskRow]) -> some View {
        let now = session.now
        // The order of the rows (pinned first, then newest first); every Done and Failed task of the last 7 days (3.2).
        let ended = rows.filter { TaskListGroup.of(state: $0.state, date: $0.date, now: now) == .recent }
        VStack(alignment: .leading, spacing: 8) {
            if !ended.isEmpty {
                TaskRowSection(session: session, title: V4.tasks("home.recent"), rows: ended)
            }
            if !rows.isEmpty {
                ShItem(variant: .default, size: .xs, action: { session.menu.open(route: .allTasks) }) {
                    ShItemContent { ShItemTitle(V4.tasks("home.allTasks")) }
                    ShItemActions { Icon(.chevronRight, size: 16).foregroundStyle(Color.sh.mutedForeground) }
                }
                .accessibilityIdentifier("home.allTasks")
            }
        }
    }

    // MARK: Hi proposes a computer (3.5)

    private func proposalCard(_ p: HomeCompose.Proposal) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(V4.tasks("composer.needsComputer")).hiType(.callout).foregroundStyle(Color.sh.foreground)
            HStack(spacing: 8) {
                ShButton(V4.tasks("composer.sendToComputer", p.computer.computerName ?? ""), variant: .default, size: .sm) {
                    compose.proposal = nil
                    if let id = ComputerStart.send(session, to: p.computer, text: p.text, project: nil) {
                        session.clearDraft()
                        session.menu.openTask(id)
                    }
                }
                .accessibilityIdentifier("home.proposal.send")
                Spacer(minLength: 0)
                ShButton(icon: .x, variant: .ghost, size: .iconSm) { compose.proposal = nil }
                    .accessibilityLabel(V4.tasks("answer.close"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .shCard()
    }

    // MARK: The answer's drawers (Peek of an Ask, the record of a conversation answer, their sources)

    private var drawerPresented: Binding<Bool> {
        Binding(get: { session.stage.topDrawer != nil }, set: { if !$0 { session.stage.closeAllDrawers() } })
    }

    @ViewBuilder private var drawerHost: some View {
        let stage = session.stage
        let d = stage.topDrawer ?? lastDrawer
        VStack(spacing: 0) {
            if stage.drawers.count > 1 {
                HStack {
                    ShButton(icon: .chevronLeft, variant: .ghost, size: .iconSm) { stage.closeDrawer() }.accessibilityLabel(V4.home("drawer.back"))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
            }
            ScrollView {
                Group {
                    switch d {
                    case .peek(let id)?: EntryPeekDrawer(session: session, entryID: id)
                    case .peekList(let ids)?: PeekList(session: session, ids: ids)
                    case .source(let a, let i)?: SourceDrawerContent(session: session, askID: a, index: i)
                    case .sent(let a)?: SentDrawerContent(session: session, askID: a)
                    case .record(let id)?: RecordPeek(session: session, id: id, history: history)
                    case nil: Color.clear
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
        }
        .previewCard(session: session)
        .hiLanguage()
        .onChange(of: stage.topDrawer) { _, new in if let new { lastDrawer = new } }
        .onAppear { lastDrawer = stage.topDrawer }
    }

    // MARK: Routes that belong to Home (`.peek .ask .note`, contract of WP0)

    private func consumeRoute() {
        guard let r = session.route else { return }
        switch r {
        case .peek(let id), .note(let id):
            session.stage.open(.peek(entryID: id))
            session.routeHandled()
        case .ask(let q):
            driver.userSent(pulse: false)
            session.ask(q)
            session.routeHandled()
        default: break
        }
    }
}

/// The sections of Home, top to bottom (3.2); the composer follows them.
enum HomeSection: CaseIterable, Hashable {
    case answer, proposal, needsYou, working, recent
}

/// The composer's choices that outlive one view (3.5): where a message goes, the project, and Hi's proposal of a computer.
@MainActor @Observable
final class HomeCompose {
    static let shared = HomeCompose()

    struct Proposal: Equatable {
        var text: String
        var computer: SendTarget
    }

    var targetMenuOpen = false
    var projectMenuOpen = false
    private(set) var chosen: SendTarget?
    var projects: [TaskLink.Project] = []
    var project: TaskLink.Project?
    var proposal: Proposal?
    /// The answer the owner closed: the card stays away until another answer replaces it.
    var closedAnswer: String?
    /// The last answer of Hi the card showed, and when it first appeared ("Hi · {time}").
    private(set) var lastAnswer: StageAnswer?
    private(set) var lastAnswerAt: Date?

    /// The answer the Stage driver holds: on the Stage, or waiting behind an approval or a recording.
    static func answer(in stage: StageState) -> StageAnswer? {
        if case .answer(let a) = stage.occupant { return a }
        for o in stage.waiting {
            if case .answer(let a) = o { return a }
        }
        return nil
    }

    /// Keeps the answer the driver holds now; a new answer replaces the last one.
    func noteAnswer(_ stage: StageState, now: Date) {
        guard let a = Self.answer(in: stage), a.entryID != nil else { return }
        if a.entryID != lastAnswer?.entryID { lastAnswerAt = now }
        if a != lastAnswer { lastAnswer = a }
    }

    /// The chip's target: the choice of this launch, else the last one kept (Hi when that computer is gone).
    func target(_ session: NoteSession) -> SendTarget {
        if let c = chosen {
            if case .computer(let id, _, _) = c {
                let still = SendTargets.computers(session).contains { if case .computer(let i, _, _) = $0 { return i == id }; return false }
                return still ? c : .hi
            }
            return c
        }
        return SendTargets.stored(session)
    }

    func choose(_ t: SendTarget, _ session: NoteSession) {
        HiHaptics.selection()
        chosen = t
        SendTargets.store(t)
        syncPreferredAgent(session)
        targetMenuOpen = false
        project = nil
        projects = []
        proposal = nil
        refreshProjects(session)
    }

    /// Drafts the router makes for a computer (a photo or a file sent to it) go to the computer the chip names, when the hub knows it.
    func syncPreferredAgent(_ session: NoteSession) {
        guard let hub = session.hub else { return }
        if case .computer(_, let name, _) = target(session) { hub.preferredAgent = name } else { hub.preferredAgent = nil }
    }

    /// Attachments cannot go to a computer that takes new tasks only over contract 1.3 (`task.op:"new"` carries text): the reason,
    /// shown above the composer, and Send does nothing. Nil when they can go (no attachments, or the hub knows the computer).
    func attachmentsBlocked(_ session: NoteSession) -> String? {
        guard !session.attachments.isEmpty, case .computer(_, let name, _) = target(session) else { return nil }
        return ComputerStart.hubHasAgent(session, name) ? nil : V4.tasks("composer.noAttachments", name)
    }

    /// A computer that offers its projects (contract 1.3, D8) gets the second chip.
    func refreshProjects(_ session: NoteSession) {
        guard case .computer(let id, _, let inbox) = target(session), inbox else { projects = []; return }
        Task { projects = await TaskLink.projects(id) }
    }

    /// With Hi chosen, work that needs a computer is proposed instead of sent: "This needs a computer. [Send to …]".
    func proposalIfNeeded(_ session: NoteSession) -> Proposal? {
        guard session.attachments.isEmpty, !session.trimmedDraft.isEmpty else { return nil }
        let shown = session.router.peek(session.contextInput()).shown
        guard shown.mode == .task, shown.place == .computer, let c = SendTargets.computers(session).first else { return nil }
        return Proposal(text: session.trimmedDraft, computer: c)
    }

    static func label(_ t: SendTarget) -> String {
        switch t {
        case .note: V4.tasks("composer.to.note")
        case .hi: V4.tasks("composer.to.hi")
        case .computer(_, let name, _): name
        }
    }
}
