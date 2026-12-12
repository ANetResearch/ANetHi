import Foundation
import Observation

/// What `CommandHub` asks of the Inbox side: whether an approval belongs to an Inbox, deciding it there (the Inbox arbitrates; the hub's
/// own rules for the hold, remote surfaces and Face ID still apply first), and the questions of the pending tray.
@MainActor
public protocol InboxDeciding: AnyObject {
    func owns(_ approvalID: String) -> Bool
    /// The scopes an allowing answer may take from `channel` (the request's own, `once` only for high risk and away from the app).
    func scopes(for approvalID: String, channel: ApprovalChannel) -> [ApprovalScope]
    func decide(_ approvalID: String, allow: Bool, scope: ApprovalScope, channel: ApprovalChannel, until: Date?) async -> ApprovalOutcome
    /// Open questions (pending tray kind `clarify`).
    func pendingQuestions() -> [PendingItem]
    func agentName(forRequest id: String) -> String?
    /// Asks the task's Inbox to cancel an agent task; true when it took the request.
    func cancelTask(_ taskRef: String) async -> Bool
}

/// The main-actor face of `InboxANetClient` for the UI and `CommandHub`: the paired Inboxes, the open questions, answering, the task
/// conversations. Reads go straight to the Vault (synchronous, small); calls go through the client actor.
@MainActor @Observable
public final class InboxCenter: InboxDeciding {
    @ObservationIgnored public let client: InboxANetClient
    @ObservationIgnored public var clock: @Sendable () -> Date
    public private(set) var peers: [InboxPeer] = []
    public private(set) var questions: [InboxRequest] = []
    /// Grows with every change the UI should redraw for.
    public private(set) var revision = 0
    /// Days whose stream must be projected again (the app wires `NoteStore.refresh(days:)` and the hub's reload here).
    @ObservationIgnored public var onChange: (([Date]) -> Void)?
    /// Told when the first Inbox is paired or adopted and when the last one is removed (the app's push registration follows it).
    @ObservationIgnored public var onPairedChange: ((Bool) -> Void)?
    @ObservationIgnored private var wasPaired: Bool?

    public init(client: InboxANetClient, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.client = client; self.clock = clock
        reload()
    }

    public var store: InboxVault { client.store }
    public var isPaired: Bool { !peers.isEmpty }

    /// Re-reads the paired Inboxes and the open questions.
    public func reload() {
        peers = store.peers()
        let now = clock()
        questions = store.openRequests().filter { !$0.isApproval && $0.expiresAt > now }
        revision &+= 1
        let paired = !peers.isEmpty
        if let was = wasPaired, was != paired { onPairedChange?(paired) }
        wasPaired = paired
    }

    /// The client reports a change (any thread): reload on the main actor and pass the days on.
    public nonisolated func clientChanged(_ days: [Date]) {
        Task { @MainActor in self.reload(); self.onChange?(days) }
    }

    // MARK: InboxDeciding

    public func owns(_ approvalID: String) -> Bool { InboxRefs.isInbox(request: approvalID) && store.request(approvalID) != nil }

    public func scopes(for approvalID: String, channel: ApprovalChannel) -> [ApprovalScope] {
        guard let a = store.request(approvalID)?.ask else { return [.once] }
        let s = InboxPolicy.actions(a, on: channel == .inApp ? .app : .notification).scopes
        return s.compactMap(ApprovalScope.init(rawValue:))
    }

    public func decide(_ approvalID: String, allow: Bool, scope: ApprovalScope, channel: ApprovalChannel, until: Date?) async -> ApprovalOutcome {
        guard let r = store.request(approvalID), let a = r.ask else { return .refused(.notFound) }
        let surface: InboxSurface = channel == .inApp ? .app : .notification
        let response: InboxResponse = allow ? .allow(scope: scope.rawValue, until: until.map { Int64($0.timeIntervalSince1970) }) : .decline
        // In the app a high-risk allow arrives here only after the press and hold (the button is the hold).
        let out = await client.answer(approvalID, response, surface: surface, hold: channel == .inApp && a.isHighRisk, deviceAuth: scope == .timed)
        reload()
        return Self.outcome(out, record: (try? store.vault.approval(id: approvalID)) ?? nil, allow: allow)
    }

    /// `InboxAnswerOutcome` in `CommandHub`'s terms. A refusal for the surface reads as "needs the hold in the app".
    nonisolated static func outcome(_ o: InboxAnswerOutcome, record: ApprovalRecord?, allow: Bool) -> ApprovalOutcome {
        switch o {
        case .accepted: return .applied(allow ? .allowed : .denied)
        case .closed: return record.map { .applied($0.state) } ?? .refused(.notWaiting)
        case .unavailable: return .refused(.unavailable)
        case .refused(let r):
            switch r {
            case InboxReason.remoteSurface, InboxReason.needsHold: return .refused(.needsHold)
            case InboxReason.scopeNotAllowed: return .refused(.scopeNotAllowed)
            case InboxReason.expired: return .refused(.expired)
            case InboxReason.closed: return .refused(.notWaiting)
            case InboxReason.unknown: return .refused(.notFound)
            default: return .refused(.unavailable)
            }
        }
    }

    public func cancelTask(_ taskRef: String) async -> Bool { await cancel(taskRef) }

    public func pendingQuestions() -> [PendingItem] {
        let now = clock()
        return questions.filter { $0.expiresAt > now }.map { q in
            PendingItem(id: q.id, kind: .clarify, title: InboxMapping.summary(q.message), agent: agentName(forRequest: q.id), risk: q.ask?.isHighRisk == true ? 2 : (q.ask?.risk ?? 0),
                        since: q.createdAt, expiresAt: q.expiresAt)
        }
    }

    public func agentName(forRequest id: String) -> String? {
        guard let r = store.request(id) else { return nil }
        if let t = r.taskRef, let a = ((try? store.vault.task(id: t)) ?? nil)?.agent { return a }
        return InboxMapping.agentLabel(agent: r.message.agent, app: r.message.task?.app, host: r.message.task?.host)
    }

    // MARK: UI

    public func request(_ id: String) -> InboxRequest? { store.request(id) }
    /// The agent tasks of the paired Inboxes, the most recently changed first.
    public func taskRefs() -> [String] {
        ((try? store.vault.tasks(states: [.sent, .running, .done, .failed, .cancelled])) ?? [])
            .filter { InboxRefs.isInbox(task: $0.id) }.sorted { $0.updatedAt > $1.updatedAt }.map(\.id)
    }
    public func conversation(_ taskRef: String) -> [InboxLogEntry] { store.conversation(taskRef) }
    public func peer(forTask taskRef: String) -> InboxPeer? { peers.first { taskRef.hasPrefix(InboxRefs.taskPrefix($0.key)) } }

    /// Answers a question (or declines it) from the app. `hold`: the owner pressed and held (a high-risk question).
    public func answer(_ ref: String, _ response: InboxResponse, surface: InboxSurface = .app, hold: Bool = false) async -> InboxAnswerOutcome {
        let o = await client.answer(ref, response, surface: surface, hold: hold && surface == .app)
        reload()
        return o
    }

    public func say(_ taskRef: String, _ text: String, resume: Bool = false) async -> InboxSayOutcome {
        let o = await client.say(taskRef, text, resume: resume)
        reload()
        return o
    }

    public func cancel(_ taskRef: String) async -> Bool {
        let ok = await client.cancel(taskRef)
        reload()
        return ok
    }

    public func refresh(_ taskRef: String) async { await client.refresh(taskRef); reload() }

    @discardableResult
    public func pair(_ text: InboxPairText) async throws -> InboxPeer {
        let p = try await client.pair(text)
        reload()
        return p
    }

    /// Adopts an Inbox that ANet Local added this phone to (phase 4.3); see `InboxANetClient.adopt`.
    @discardableResult
    public func adopt(aid: String, name: String) async throws -> InboxPeer {
        defer { reload() }
        return try await client.adopt(aid: aid, name: name)
    }

    public func remove(_ aid: String) async { await client.remove(aid); reload() }

    // MARK: Sessions (contract 1.2)

    /// The sessions of the paired Inboxes, the most recently updated first.
    public func sessions() -> [InboxSession] {
        let paired = Set(peers.map(\.aid))
        return store.sessions().filter { paired.contains($0.inbox) }
    }
    public func session(_ ref: String) -> InboxSession? { store.session(ref) }
    /// A session's turns, oldest first.
    public func turns(_ ref: String) -> [InboxTurn] { store.turns(session: ref) }
    /// The local tasks that are turns of a session: lists show their session instead.
    public func turnTaskRefs() -> Set<String> { store.turnTaskRefs() }
    /// The session a task belongs to, if any.
    public func session(forTask taskRef: String) -> InboxSession? { store.turn(taskRef).flatMap { store.session($0.session) } }
    public func peer(forSession s: InboxSession) -> InboxPeer? { peers.first { $0.aid == s.inbox } }
    /// The cached transcript of a session, oldest first, and where the cache stands.
    public func transcript(_ ref: String) -> [InboxTranscriptEntry] { store.entries(session: ref) }
    public func transcriptState(_ ref: String) -> InboxTranscriptState? { store.transcriptState(session: ref) }
    public func cachedEntry(_ ref: String, seq: Int64) -> InboxEntryDetail? { store.detail(session: ref, seq: seq) }

    /// The computer of an Inbox is not reachable: its last call failed. Since when: the last successful contact (or the pairing).
    public func unreachableSince(_ aid: String) -> Date? {
        guard let p = peers.first(where: { $0.aid == aid }), p.lastError != nil else { return nil }
        return p.syncedAt ?? p.pairedAt
    }

    /// Fetches the recent sessions of every paired Inbox (the Inbox list is shown).
    public func refreshSessions() async { await client.refreshSessions(); reload() }
    @discardableResult
    public func openSession(_ ref: String, older: Bool = false) async -> InboxFetchOutcome {
        let o = await client.openSession(ref, older: older)
        reload()
        return o
    }
    @discardableResult
    public func fetchTranscript(_ ref: String, _ page: InboxTranscriptRequest) async -> InboxFetchOutcome {
        let o = await client.transcript(ref, page)
        reload()
        return o
    }
    public func entry(_ ref: String, seq: Int64) async -> (InboxEntryDetail?, InboxFetchOutcome) {
        let o = await client.entry(ref, seq: seq)
        reload()
        return o
    }
    /// The conversation of `ref` is on screen (nil: it left).
    public func watch(_ ref: String?) async { await client.watch(ref) }
}
