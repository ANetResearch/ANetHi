import Foundation
import Observation

/// 写进库里的批注文字（落盘时的语言）。App 以当前语言提供；HiCore 里只带英文默认。
public struct CommandTexts: Sendable {
    public var queuedNote = "Not on ANet yet · queued, will send once paired"
    public var resultNote: @Sendable (_ agent: String) -> String = { "From \($0) Agent · saved to memory" }
    public var suggestAlways = "You always allow this kind of request · allow it for this task?"
    public var handedNote = "Handed to the network"
    public var deliveredNote = "Delivered"
    public var notAcceptingNote = "Your computer has not accepted this phone yet."
    public var failedNote = "Didn't finish · retry or hand it to another agent"
    public var authReason = "Confirm autopilot for this task"
    public init() {}
    public static let english = CommandTexts()
}

/// 指令中心（design ux-v2 §5.13–§5.15 / §11）：任务草稿 → 下发/排队 → 进度 → 审批 → 结果写回。
/// 真相在 Vault（`tasks` / `approvals` 表）；`pending` 是派生出来的待办夹内容，与页眉 `待办 N` 同源。
///
/// 铁律：未配对时 `submit` 只会到 `.queued`（`SubmitResolution`）；任何审批 `EXPIRED` 视同拒绝，永不自动批准；
/// 高风险 / P0 审批只能在 App 内、只能「允许一次」。
@MainActor @Observable
public final class CommandHub: CommandCenter {
    // MARK: 可观察状态
    public private(set) var pending: [PendingItem] = []
    public private(set) var agents: [AgentInfo] = []
    /// The computer new task drafts go to (the Send to chip of Home, ia-spec 3.5): an agent's name. Nil, or a name no paired agent has:
    /// the first agent, as before.
    public var preferredAgent: String?
    public private(set) var isPaired: Bool
    /// 每次数据变化 +1：视图用它在不重读整个流的情况下刷新（例如信任档位、步骤）。
    public private(set) var revision = 0

    // MARK: 配置
    @ObservationIgnored public let vault: Vault
    @ObservationIgnored public private(set) var client: any ANetClient
    @ObservationIgnored public var texts: CommandTexts
    @ObservationIgnored public var authenticator: Authenticator
    @ObservationIgnored public var clock: @Sendable () -> Date
    /// 某些日子的流需要重新投影（任务/审批/结果落在这些日子）。AppModel 在这里接 `noteStore.refresh(days:)`。
    @ObservationIgnored public var onChange: (([Date]) -> Void)?

    @ObservationIgnored var approvalObserver: (any ApprovalDecisionObserver)?     // ApprovalHooks.swift
    /// The ANet Inbox side (design 6.2): approvals that came from an Inbox are decided there, and its questions join the pending tray.
    /// ANetHi's own automatic approval (`ApprovalPolicy.autoScope`) never applies to them, so that one policy (the Inbox's) decides.
    @ObservationIgnored public weak var inbox: (any InboxDeciding)?
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var remoteToLocal: [RemoteTaskID: String] = [:]

    public init(vault: Vault, client: any ANetClient = UnpairedANetClient(), texts: CommandTexts = .english,
                authenticator: @escaping Authenticator = DeviceAuth.system, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.vault = vault; self.client = client; self.texts = texts; self.authenticator = authenticator; self.clock = clock
        self.isPaired = client.isPaired
        reload()
    }

    // MARK: 生命周期

    /// 开始消费 Agent 事件、周期性处理审批过期。可重复调用。
    public func start() {
        guard eventTask == nil else { return }
        reload()
        let stream = client.events
        eventTask = Task { [weak self] in
            for await e in stream { self?.handle(e) }
        }
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                self?.reload()
            }
        }
        Task { [weak self] in await self?.refreshAgents() }
    }

    public func stop() {
        eventTask?.cancel(); eventTask = nil
        tickTask?.cancel(); tickTask = nil
    }

    /// 换客户端（配对成功 / 演示开关）。
    public func setClient(_ c: any ANetClient) {
        stop()
        client = c; isPaired = c.isPaired; agents = []
        start()
    }

    public func refreshAgents() async {
        agents = (try? await client.agents()) ?? []
        isPaired = client.isPaired
    }

    // MARK: 读取（视图用）

    public func task(_ id: String) -> TaskRecord? { (try? vault.task(id: id)) ?? nil }
    public func approval(_ id: String) -> ApprovalRecord? { (try? vault.approval(id: id)) ?? nil }
    public func agentName(forTask id: String) -> String? { task(id)?.agent }
    public func memoryTitles(_ ids: [String]) -> [String] {
        let items = (try? vault.memories(ids: ids)) ?? []
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.compactMap { byID[$0] }.map { $0.title.isEmpty ? ($0.userText ?? "") : $0.title }
    }
    /// 草稿来源记忆的附件数（`将发送 本条文字 + N 个附件`）。
    public func attachmentCount(forMemory id: String?) -> Int {
        guard let id, let m = (try? vault.memories(ids: [id]))?.first else { return 0 }
        return m.assets.filter { $0.role == .original }.count
    }
    /// 草稿文字里本机规则检出的敏感处数（`隐私 已脱敏 N 处`；只用规则层，同步、不出本机）。
    public func redactionCount(_ text: String) -> Int { RegexDetector().detectSync(text).count }

    public func grant(forTask id: String) -> TrustGrant? {
        guard let s = (try? vault.value(for: "trust.grant." + id)) ?? nil else { return nil }
        return Vault.unjson(s, as: TrustGrant.self)
    }

    /// T3 过期后回落为 T1。
    public func effectiveTrust(of t: TaskRecord) -> TrustLevel {
        guard t.trustLevel == .autopilot else { return t.trustLevel }
        guard let g = grant(forTask: t.id), g.isActive(at: clock()) else { return .askEveryStep }
        return .autopilot
    }

    // MARK: 草稿

    public func draftTask(from memoryID: String?, text: String) -> TaskDraft {
        let now = clock()
        let draft = TaskDraft(sourceMemoryID: memoryID, text: text, agent: isPaired ? draftAgent : nil, trust: TrustLevel.askEveryStep.rawValue,
                              dueAt: DueDateDetector.detect(in: text, now: now))
        save(TaskRecord(id: draft.id, sourceMemoryID: memoryID, title: text, agent: draft.agent, trust: draft.trust, dueAt: draft.dueAt,
                        state: .draft, createdAt: now))
        reload()
        return draft
    }

    /// The agent of a new draft: the preferred one while it is paired, else the first.
    private var draftAgent: String? {
        if let p = preferredAgent, agents.contains(where: { $0.name == p }) { return p }
        return agents.first?.name
    }

    public func setText(_ id: String, _ text: String) { mutate(id) { $0.title = text; $0.dueAt = DueDateDetector.detect(in: text, now: clock()) ?? $0.dueAt } }
    public func setAgent(_ id: String, _ agent: String?) { mutate(id) { $0.agent = agent } }

    /// 降档零摩擦、升 T2 由 UI 先确认；升 T3 走 `grantAutopilot`（Face ID）。
    @discardableResult
    public func setTrust(_ id: String, _ level: TrustLevel) -> Bool {
        guard let t = task(id), t.state == .draft || t.isOpen else { return false }
        if TrustChange.from(t.trustLevel, to: level) == .strong { return false }
        mutate(id) { $0.trust = level.rawValue }
        if level != .autopilot { try? vault.setValue("", for: "trust.grant." + id) }
        return true
    }

    /// 升 T3：Face ID（失败/不可用 → false）+ 范围 + 到期（夹到 ≤24h）。无永久 T3。
    public func grantAutopilot(taskID: String, categories: [ActionCategory], duration: TimeInterval) async -> Bool {
        guard let t = task(taskID), !categories.isEmpty else { return false }
        guard await authenticator(texts.authReason) else { return false }
        let now = clock()
        let g = TrustGrant(taskID: taskID, agent: t.agent, categories: categories, expiresAt: TrustGrant.clampedExpiry(from: now, duration: duration))
        try? vault.setValue(Vault.json(g), for: "trust.grant." + taskID)
        mutate(taskID) { $0.trust = TrustLevel.autopilot.rawValue }
        return true
    }

    /// `收回`：立即回到 T1。
    public func revokeAutopilot(taskID: String) {
        try? vault.setValue("", for: "trust.grant." + taskID)
        mutate(taskID) { $0.trust = TrustLevel.askEveryStep.rawValue }
    }

    /// 草稿上的 `取消`：软删除草稿记录。
    public func discardDraft(_ id: String) {
        mutate(id) { if $0.state == .draft || $0.state == .queued { $0.deletedAt = clock() } }
        reload()
    }

    // MARK: 下发

    /// 未配对 → `.queued`，**永不**出现 `.sent` / `.running`。
    /// 草稿记录已存在时以记录为准（视图上的编辑都经 hub 写入记录：文字/Agent/信任）；不存在才用传入的 `draft`。
    public func submit(_ draft: TaskDraft) async -> TaskState {
        let now = clock()
        var rec = task(draft.id) ?? TaskRecord(id: draft.id, sourceMemoryID: draft.sourceMemoryID, title: draft.text, agent: draft.agent,
                                               trust: draft.trust, dueAt: draft.dueAt, createdAt: now)
        rec.deletedAt = nil
        return await dispatch(rec)
    }

    private func dispatch(_ record: TaskRecord) async -> TaskState {
        var rec = record
        let paired = client.isPaired
        isPaired = paired
        rec.steps = []
        if !paired || HiLock.isOn {      // 「锁定 Hi」(T0)：只采集，不下指令；留在 QUEUED 等解锁后由用户确认。
            rec.state = SubmitResolution.resolve(paired: false, error: nil).taskState
            save(rec); noteOnce(rec.id, texts.queuedNote); reload()
            return rec.state
        }
        // 先落 `.sent`（事件可能先于 submit 返回到达），失败再改回。
        rec.state = .sent
        save(rec)
        let sub = TaskSubmission(taskID: rec.id, text: rec.title, agent: rec.agent, trust: effectiveTrust(of: rec).rawValue, dueAt: rec.dueAt,
                                 memoryRefs: rec.sourceMemoryID.map { [$0] } ?? [])
        var thrown: ANetError?
        do {
            let remote = try await client.submit(sub)
            remoteToLocal[remote] = rec.id
        } catch let e as ANetError { thrown = e } catch { thrown = .unavailable }
        let res = SubmitResolution.resolve(paired: true, error: thrown)
        if res != .sent, var cur = task(rec.id) {
            cur.state = res.taskState
            save(cur)
            if res == .queued { noteOnce(cur.id, texts.queuedNote) } else { noteOnce(cur.id, texts.failedNote) }
        }
        reload()
        return task(rec.id)?.state ?? res.taskState
    }

    /// 配对后：一条条或全部下发（必须由用户确认触发，不静默发送，P7）。
    public func sendQueued(_ ids: [String]) async {
        for id in ids {
            guard let t = task(id), t.state == .queued else { continue }
            _ = await dispatch(t)
        }
    }
    public func sendAllQueued() async { await sendQueued(queuedTasks.map(\.id)) }
    public var queuedTasks: [TaskRecord] { ((try? vault.tasks(states: [.queued])) ?? []).sorted { $0.createdAt < $1.createdAt } }

    /// `编辑`：QUEUED 回到草稿，可改文字/Agent/信任。
    public func editQueued(_ id: String) { mutate(id) { if $0.state == .queued { $0.state = .draft } }; reload() }
    /// `撤回`：QUEUED 软删除（`最近删除` 可找回）。
    public func withdraw(_ id: String) { mutate(id) { if $0.state == .queued { $0.deletedAt = clock() } }; reload() }

    public func cancel(taskID: String) async {
        guard let t = task(taskID), t.canCancel else { return }
        if InboxRefs.isInbox(task: taskID) {          // an agent task of an ANet Inbox: its Inbox cancels it
            if let inbox, await inbox.cancelTask(taskID) { touch([t.createdAt]) }
            reload()
            return
        }
        try? await client.cancel(taskID)
        denyWaitingApprovals(of: taskID)
        mutate(taskID) { $0.state = .cancelled; $0.steps = $0.steps.map { var s = $0; if s.state == .running || s.state == .waiting { s.state = .failed }; return s } }
        reload()
    }

    @discardableResult
    public func retry(taskID: String) async -> TaskState {
        guard let t = task(taskID), t.state == .failed || t.state == .cancelled, !InboxRefs.isInbox(task: taskID) else { return task(taskID)?.state ?? .failed }
        return await dispatch(t)
    }

    /// `改派`：失败的任务回到草稿并清空 Agent，由用户再选。
    public func reassign(taskID: String) {
        guard !InboxRefs.isInbox(task: taskID) else { return }
        mutate(taskID) { if $0.state == .failed || $0.state == .cancelled { $0.state = .draft; $0.agent = nil; $0.steps = [] } }
        reload()
    }

    // MARK: 审批

    public func decide(_ approvalID: String, _ d: ApprovalDecision, scope: ApprovalScope) async {
        _ = await resolve(approvalID, d, scope: scope, channel: .inApp)
    }

    /// 完整决议。`channel == .remoteSurface`（锁屏 / Live Activity / 通知）不能批准高风险。
    /// `.timed` 需要本机确认（Face ID）；`.task` 把任务升到 T2。
    @discardableResult
    public func resolve(_ approvalID: String, _ d: ApprovalDecision, scope: ApprovalScope, channel: ApprovalChannel = .inApp,
                        timedFor duration: TimeInterval = 3600) async -> ApprovalOutcome {
        guard var a = approval(approvalID) else { return .refused(.notFound) }
        guard a.state == .waiting else { return .refused(.notWaiting) }
        if d == .allow, HiLock.isOn { return .refused(.unavailable) }     // 「锁定 Hi」：不批准任何东西
        let now = clock()
        if a.expiresAt <= now { expire(a, now: now); reload(); return .refused(.expired) }
        if InboxRefs.isInbox(request: approvalID) {
            // Only its Inbox decides it: without the Inbox side (the node switched off) nothing is recorded as decided.
            guard let inbox, inbox.owns(approvalID) else { return .refused(.unavailable) }
            return await resolveInbox(a, d, scope: scope, channel: channel, timedFor: duration, inbox: inbox)
        }

        if d == .deny {
            a.state = .denied; a.scope = .once; a.decidedAt = now
            try? vault.upsert(a)
            try? await client.decide(a.id, .deny)
            afterDecision(a)
            await approvalObserver?.approvalDecided(id: a.id, allow: false, scope: .once)
            return .applied(.denied)
        }

        if ApprovalPolicy.requiresHold(a) && channel != .inApp { return .refused(.needsHold) }
        guard ApprovalPolicy.allowedScopes(a).contains(scope) else { return .refused(.scopeNotAllowed) }
        if scope == .timed {
            guard await authenticator(texts.authReason) else { return .refused(.authFailed) }
        }
        // 先让 Agent 收到允许；传输失败就不记为已允许。
        do { try await client.decide(a.id, .allow) } catch { return .refused(.unavailable) }
        // 等待期间可能已被取消 / 过期：重读一遍。
        guard var cur = approval(approvalID), cur.state == .waiting else { return .applied(approval(approvalID)?.state ?? .allowed) }
        cur.state = .allowed; cur.scope = scope; cur.decidedAt = clock()
        try? vault.upsert(cur)
        a = cur
        if let t = task(a.taskID) {
            switch scope {
            case .task: if t.trustLevel < .trustedForTask { mutate(t.id) { $0.trust = TrustLevel.trustedForTask.rawValue } }
            case .timed:
                let cat = ApprovalPayloadInfo.decode(a.payload).category.flatMap(ActionCategory.init(rawValue:))
                let g = TrustGrant(taskID: t.id, agent: t.agent, categories: cat.map { [$0] } ?? [],
                                   expiresAt: TrustGrant.clampedExpiry(from: now, duration: duration))
                try? vault.setValue(Vault.json(g), for: "trust.grant." + t.id)
                mutate(t.id) { $0.trust = TrustLevel.autopilot.rawValue }
            case .once, .session: break        // `session` exists for an Inbox's requests only (decided there)
            }
        }
        afterDecision(a)
        maybeSuggest(after: a)
        await approvalObserver?.approvalDecided(id: a.id, allow: true, scope: scope)
        return .applied(.allowed)
    }

    /// An approval from an ANet Inbox: the same local rules first (hold in the app for high risk, nothing high-risk from a remote surface,
    /// the scopes the request allows, Face ID for `timed`), then the Inbox decides. Its outcome is what the record shows; a transport failure
    /// leaves the request waiting. No trust level or autopilot grant is written here: scope grants live in the Inbox.
    private func resolveInbox(_ a: ApprovalRecord, _ d: ApprovalDecision, scope: ApprovalScope, channel: ApprovalChannel, timedFor duration: TimeInterval,
                              inbox: any InboxDeciding) async -> ApprovalOutcome {
        if d == .allow {
            if ApprovalPolicy.requiresHold(a) && channel != .inApp { return .refused(.needsHold) }
            guard inbox.scopes(for: a.id, channel: channel).contains(scope) else { return .refused(.scopeNotAllowed) }
            if scope == .timed { guard await authenticator(texts.authReason) else { return .refused(.authFailed) } }
        }
        let until = scope == .timed ? clock().addingTimeInterval(min(duration, TrustGrant.maxDuration)) : nil
        let out = await inbox.decide(a.id, allow: d == .allow, scope: d == .allow ? scope : .once, channel: channel, until: until)
        afterDecision(approval(a.id) ?? a)
        return out
    }

    private func afterDecision(_ a: ApprovalRecord) {
        reload()
        touch([a.createdAt])
    }

    private func expire(_ a: ApprovalRecord, now: Date) {
        var e = a; e.state = .expired; e.decidedAt = now
        try? vault.upsert(e)
        if InboxRefs.isInbox(request: e.id) { return }        // the Inbox expires its own requests as denials
        let id = e.id
        Task { [client] in try? await client.decide(id, .deny) }   // Agent 收到 denied:expired
    }

    private func denyWaitingApprovals(of taskID: String) {
        let now = clock()
        for var a in ((try? vault.approvals(states: [.waiting])) ?? []) where a.taskID == taskID {
            a.state = .denied; a.decidedAt = now; try? vault.upsert(a)
            Task { [client, id = a.id] in try? await client.decide(id, .deny) }
        }
    }

    private func category(_ a: ApprovalRecord) -> String { ApprovalPayloadInfo.decode(a.payload).category ?? "other" }

    /// 连续 3 次同类「允许一次」→ 一次性批注建议（不弹窗、不重复）。
    private func maybeSuggest(after a: ApprovalRecord) {
        guard a.state == .allowed, a.scope == .once, !ApprovalPolicy.requiresHold(a) else { return }
        let cat = category(a)
        let key = "suggest.always." + cat
        if let shown = (try? vault.value(for: key)) ?? nil, !shown.isEmpty { return }
        let decided = ((try? vault.approvals()) ?? [])
            .filter { $0.state != .waiting && category($0) == cat }
            .sorted { ($0.decidedAt ?? $0.createdAt) < ($1.decidedAt ?? $1.createdAt) }
        guard OneOffSuggestion.shouldSuggest(decided: decided) else { return }
        try? vault.setValue("1", for: key)
        note(ref: a.id, kind: .suggest, text: texts.suggestAlways)
        touch([a.createdAt])
    }

    // MARK: 事件

    func handle(_ e: ANetEvent) {
        switch e {
        case .step(let rid, let title, let state):
            guard let id = local(rid), var t = task(id) else { return }
            if let i = t.steps.firstIndex(where: { $0.title == title }) { t.steps[i].state = state } else { t.steps.append(TaskStep(title: title, state: state)) }
            if t.state == .sent { t.state = .running }
            save(t)
        case .approvalRequested(var a):
            guard let id = local(a.taskID), let t = task(id) else { return }
            a.taskID = id; a.state = .waiting
            try? vault.upsert(a)
            if t.state == .sent { var u = t; u.state = .running; save(u) }
            touch([a.createdAt])
            if let scope = ApprovalPolicy.autoScope(task: t, approval: a, grant: grant(forTask: id), now: clock()) {
                Task { [weak self] in await self?.autoAllow(a.id, scope: scope) }
            }
        case .finished(let rid, let memID):
            guard let id = local(rid), var t = task(id) else { return }
            t.state = .done; t.resultMemoryID = memID
            t.steps = t.steps.map { var s = $0; if s.state == .running || s.state == .waiting { s.state = .done }; return s }
            save(t)
            if let memID, let m = (try? vault.memories(ids: [memID]))?.first {
                note(ref: memID, memoryID: memID, kind: .info, text: texts.resultNote(t.agent ?? m.sourceApp ?? ""))
                touch([m.capturedAt])
            }
        case .failed(let rid, let reason):
            guard let id = local(rid), var t = task(id) else { return }
            if reason.hasPrefix("denied") || reason == "cancelled" {
                t.state = .cancelled
            } else {
                t.state = .failed
                note(ref: id, kind: .info, text: texts.failedNote)     // 不暴露原始 error 字符串
            }
            t.steps = t.steps.map { var s = $0; if s.state == .running || s.state == .waiting { s.state = .failed }; return s }
            save(t)
        case .inbound(let t):
            Task { [weak self] in await self?.registerInbound(t, agentName: t.fromName) }
        case .delivery(let rid, let state):
            // Delivery of an outbound task (spec 5.4). Rows only gain a step line; the task state is untouched.
            guard let id = local(rid), var t = task(id) else { return }
            let (title, step): (String, TaskStep.State) = switch state {
            case .handedToHub: (texts.handedNote, .done)
            case .delivered: (texts.deliveredNote, .done)
            case .refused(let reason): (reason == "not_accepting" ? texts.notAcceptingNote : texts.failedNote, .failed)
            }
            if let i = t.steps.firstIndex(where: { $0.title == title }) { t.steps[i].state = step } else { t.steps.append(TaskStep(title: title, state: step)) }
            save(t)
        }
        reload()
    }

    private func autoAllow(_ approvalID: String, scope: ApprovalScope) async {
        guard var a = approval(approvalID), a.state == .waiting else { return }
        do { try await client.decide(a.id, .allow) } catch { return }
        guard let cur = approval(approvalID), cur.state == .waiting else { return }
        a = cur; a.state = .allowed; a.scope = scope; a.decidedAt = clock()
        try? vault.upsert(a)
        afterDecision(a)
        await approvalObserver?.approvalDecided(id: a.id, allow: true, scope: scope)
    }

    private func local(_ remote: RemoteTaskID) -> String? { remoteToLocal[remote] ?? (task(remote) != nil ? remote : nil) }

    // MARK: 派生 / 持久化

    /// 过期 → 重算待办夹。
    public func reload() {
        let now = clock()
        var dirty: [Date] = []
        for a in (try? vault.approvals(states: [.waiting])) ?? [] where ApprovalPolicy.isExpired(a, now: now) {
            expire(a, now: now); dirty.append(a.createdAt)
        }
        let items = computePending()
        if items != pending { pending = items }
        revision &+= 1
        if !dirty.isEmpty { touch(dirty) }
    }

    /// 待批 > 待澄清（ANet Inbox 的提问，最早到期在前）> QUEUED。待批按风险降序、更早到期在前（`最紧迫`在首位）。
    func computePending() -> [PendingItem] {
        // An Inbox's approvals are listed only while the Inbox side is attached (they cannot be decided without it).
        let waiting = ((try? vault.approvals(states: [.waiting])) ?? []).filter { inbox != nil || !InboxRefs.isInbox(request: $0.id) }.sorted {
            $0.risk != $1.risk ? $0.risk > $1.risk : $0.expiresAt < $1.expiresAt
        }
        var out: [PendingItem] = waiting.map { a in
            PendingItem(id: a.id, kind: .approval, title: a.summary, agent: agentName(forTask: a.taskID) ?? inbox?.agentName(forRequest: a.id),
                        risk: ApprovalPolicy.requiresHold(a) ? max(2, a.risk) : a.risk, since: a.createdAt, expiresAt: a.expiresAt)
        }
        out += (inbox?.pendingQuestions() ?? []).sorted { $0.expiresAt ?? $0.since < $1.expiresAt ?? $1.since }
        out += queuedTasks.map { PendingItem(id: $0.id, kind: .queued, title: $0.title, agent: $0.agent, risk: 0, since: $0.createdAt) }
        return out
    }

    private func mutate(_ id: String, _ body: (inout TaskRecord) -> Void) {
        guard var t = task(id) else { return }
        body(&t)
        save(t)
    }

    func save(_ t: TaskRecord) {
        var t = t
        t.updatedAt = clock()
        try? vault.upsert(t)
        touch([t.createdAt])
    }

    private func touch(_ days: [Date]) {
        revision &+= 1
        onChange?(days)
    }

    private func note(ref: String, memoryID: String? = nil, kind: AnnotationRecord.Kind, text: String) {
        try? vault.upsert(AnnotationRecord(memoryID: memoryID, entryRef: ref, kind: kind, text: text, createdAt: clock()))
    }

    /// 同一条只写一次的批注（QUEUED 说明等）。
    private func noteOnce(_ ref: String, _ text: String) {
        let existing = ((try? vault.annotations(forRefs: [ref])) ?? [:])[ref] ?? []
        guard !existing.contains(where: { $0.text == text }) else { return }
        note(ref: ref, kind: .info, text: text)
    }
}
