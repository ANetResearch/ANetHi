import Foundation
import Testing
@testable import HiCore

// WP4：指令 / 审批 / 信任（design ux-v2 §5.13–§5.15、§11）。

/// 记录收到的决定；可选择是否配对。
final class SpyClient: ANetClient, @unchecked Sendable {
    let paired: Bool
    let events: AsyncStream<ANetEvent>
    let cont: AsyncStream<ANetEvent>.Continuation
    private let lock = NSLock()
    private var _decisions: [(String, ApprovalDecision)] = []
    private var _submitted: [TaskSubmission] = []
    var failDecide = false
    init(paired: Bool = true) {
        self.paired = paired
        (events, cont) = AsyncStream<ANetEvent>.makeStream(bufferingPolicy: .unbounded)
    }
    var isPaired: Bool { paired }
    var decisions: [(String, ApprovalDecision)] { lock.withLock { _decisions } }
    var submitted: [TaskSubmission] { lock.withLock { _submitted } }
    func agents() async throws -> [AgentInfo] { [AgentInfo(id: "a", name: "Mail")] }
    func submit(_ task: TaskSubmission) async throws -> RemoteTaskID {
        if !paired { throw ANetError.notPaired }
        lock.withLock { _submitted.append(task) }
        return task.taskID
    }
    func cancel(_ id: RemoteTaskID) async throws {}
    func decide(_ approval: ApprovalID, _ decision: ApprovalDecision) async throws {
        if failDecide { throw ANetError.unavailable }
        lock.withLock { _decisions.append((approval, decision)) }
    }
}

@MainActor
func waitUntil(timeout: Double = 5, _ cond: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end { if cond() { return true }; try? await Task.sleep(for: .milliseconds(5)) }
    return cond()
}

@MainActor
func mkHub(_ client: any ANetClient = UnpairedANetClient(), auth: Bool = true, now: Date? = nil, vault: Vault? = nil) throws -> (CommandHub, Vault) {
    let v = try vault ?? Vault(directory: tmpDir())
    let hub = CommandHub(vault: v, client: client, authenticator: { _ in auth }, clock: { now ?? Date() })
    return (hub, v)
}

@MainActor
func seedTask(_ v: Vault, id: String = "task_t1", state: TaskRecord.State = .running, trust: Int = 1, agent: String? = "Mail", at: Date = Date()) throws -> TaskRecord {
    let t = TaskRecord(id: id, title: "把 demo 发给小林", agent: agent, trust: trust, state: state, createdAt: at)
    try v.upsert(t)
    return t
}

@MainActor
func seedApproval(_ v: Vault, id: String = "appr_1", task: String = "task_t1", risk: Int = 1, kind: ApprovalRecord.Kind = .normal,
                  category: String? = "send", at: Date = Date(), expires: Date? = nil, state: ApprovalRecord.State = .waiting) throws -> ApprovalRecord {
    let a = ApprovalRecord(id: id, taskID: task, summary: "Send mail", risk: risk, kind: kind,
                           payload: ApprovalPayloadInfo(category: category).encoded(), state: state, expiresAt: expires, createdAt: at)
    try v.upsert(a)
    return a
}

@Suite @MainActor struct AgentTests {
    // MARK: 未配对

    @Test func unpairedSubmitQueuesAndNeverSentOrRunning() async throws {
        let (hub, v) = try mkHub()
        let d = hub.draftTask(from: nil, text: "周五前把 demo 发给小林")
        #expect(try v.task(id: d.id)?.state == .draft)
        let state = await hub.submit(d)
        #expect(state == .queued)
        let t = try #require(try v.task(id: d.id))
        #expect(t.state == .queued)
        #expect(t.steps.isEmpty)
        #expect(!hub.isPaired)
        // 说明批注一次且只一次
        _ = await hub.submit(d)
        let notes = try v.annotations(forRefs: [d.id])[d.id] ?? []
        #expect(notes.count == 1)
        // 待办夹含该 QUEUED
        #expect(hub.pending.map(\.kind) == [.queued])
        #expect(hub.pending.first?.id == d.id)
    }

    @Test func submitResolutionMatrix() {
        #expect(SubmitResolution.resolve(paired: false, error: nil) == .queued)
        #expect(SubmitResolution.resolve(paired: false, error: .notPaired).taskState == .queued)
        #expect(SubmitResolution.resolve(paired: true, error: .notPaired) == .queued)
        #expect(SubmitResolution.resolve(paired: true, error: .unavailable) == .queued)
        #expect(SubmitResolution.resolve(paired: true, error: nil) == .sent)
        #expect(SubmitResolution.resolve(paired: true, error: .rejected("x")) == .failed("x"))
        // 未配对的所有输入都不能得到 sent/running
        for e in [nil, ANetError.notPaired, .unavailable, .rejected("r")] {
            let s = SubmitResolution.resolve(paired: false, error: e).taskState
            #expect(s != .sent && s != .running)
        }
    }

    @Test func unpairedClientThrowsNotPaired() async {
        let c = UnpairedANetClient()
        #expect(!c.isPaired)
        await #expect(throws: ANetError.notPaired) { try await c.submit(TaskSubmission(taskID: "t", text: "x")) }
        #expect((try? await c.agents())?.isEmpty == true)
    }

    @Test func pendingCountMatchesNoteStoreAndTray() async throws {
        let (hub, v) = try mkHub()
        _ = try seedTask(v)
        _ = try seedApproval(v, id: "appr_a", risk: 1)
        _ = try seedApproval(v, id: "appr_b", risk: 2)
        let d = hub.draftTask(from: nil, text: "订会议室")
        _ = await hub.submit(d)
        hub.reload()
        let store = try mkStore(v, now: Date())
        _ = await store.window(around: Date(), filter: .all)
        #expect(hub.pending.count == store.pendingCount)
        #expect(hub.pending.count == 3)
        // 最紧迫（高风险）在前，待批在 QUEUED 之前
        #expect(hub.pending.map(\.id) == ["appr_b", "appr_a", d.id])
        #expect(hub.pending.map(\.kind) == [.approval, .approval, .queued])
    }

    // MARK: 演示脚本

    @Test func demoScriptRunsDraftToResult() async throws {
        let v = try Vault(directory: tmpDir())
        let demo = DemoANetClient(vault: v, stepDelay: .zero)
        let (hub, _) = try mkHub(demo, vault: v)
        hub.start()
        await hub.refreshAgents()
        #expect(hub.agents.count == 2)
        let d = hub.draftTask(from: nil, text: "周五前把 demo 发给小林")
        #expect(d.agent == "Mail")
        #expect(try v.task(id: d.id)?.state == .draft)
        _ = await hub.submit(d)
        #expect(await waitUntil { hub.pending.contains { $0.kind == .approval } })
        let t1 = try #require(try v.task(id: d.id))
        #expect(t1.state == .running)
        #expect(t1.steps.last?.state == .waiting)
        let appr = try #require(hub.pending.first)
        let out = await hub.resolve(appr.id, .allow, scope: .once)
        #expect(out == .applied(.allowed))
        #expect(await waitUntil { (try? v.task(id: d.id))?.state == .done })
        let done = try #require(try v.task(id: d.id))
        #expect(done.steps.allSatisfy { $0.state == .done })
        let rid = try #require(done.resultMemoryID)
        let mem = try #require(try v.memories(ids: [rid]).first)
        #expect(mem.kind == .agentResult)
        #expect(mem.status == .ready)
        let notes = try v.annotations(forRefs: [rid])[rid] ?? []
        #expect(notes.contains { $0.text.contains("saved to memory") })
        #expect(try v.approval(id: appr.id)?.state == .allowed)
        #expect(hub.pending.isEmpty)
    }

    @Test func demoDenyEndsCancelled() async throws {
        let v = try Vault(directory: tmpDir())
        let (hub, _) = try mkHub(DemoANetClient(vault: v, stepDelay: .zero), vault: v)
        hub.start()
        let d = hub.draftTask(from: nil, text: "给小林发邮件")
        _ = await hub.submit(d)
        #expect(await waitUntil { !hub.pending.isEmpty })
        await hub.decide(hub.pending[0].id, .deny, scope: .once)
        #expect(await waitUntil { (try? v.task(id: d.id))?.state == .cancelled })
        #expect(try v.approval(id: "x") == nil)
        #expect(try v.approvals(states: [.denied]).count == 1)
    }

    @Test func demoHighRiskAndP0Scenarios() async throws {
        for (sc, kind) in [(DemoANetClient.Scenario.highRisk, ApprovalRecord.Kind.normal), (.p0raw, .p0raw)] {
            let v = try Vault(directory: tmpDir())
            let (hub, _) = try mkHub(DemoANetClient(vault: v, scenario: sc, stepDelay: .zero), vault: v)
            hub.start()
            let d = hub.draftTask(from: nil, text: "x")
            _ = await hub.submit(d)
            #expect(await waitUntil { !hub.pending.isEmpty })
            let a = try #require(try v.approval(id: hub.pending[0].id))
            #expect(a.kind == kind)
            #expect(ApprovalPolicy.requiresHold(a))
            #expect(hub.pending[0].risk == 2)
        }
    }

    // MARK: 审批规则

    @Test func expiredIsDeniedAndAgentTold() async throws {
        let spy = SpyClient()
        let now = Date()
        let (hub, v) = try mkHub(spy, now: now)
        _ = try seedTask(v)
        _ = try seedApproval(v, id: "appr_old", expires: now.addingTimeInterval(-1))
        _ = try seedApproval(v, id: "appr_ok", expires: now.addingTimeInterval(3600))
        hub.reload()
        #expect(try v.approval(id: "appr_old")?.state == .expired)
        #expect(hub.pending.map(\.id) == ["appr_ok"])
        #expect(await waitUntil { spy.decisions.contains { $0.0 == "appr_old" && $0.1 == .deny } })
        // 到期后再批准一律拒绝
        let out = await hub.resolve("appr_old", .allow, scope: .once)
        #expect(out == .refused(.notWaiting))
        // 到点但尚未被 reload 扫到的也不能批准，并落为 expired
        _ = try seedApproval(v, id: "appr_edge", expires: now.addingTimeInterval(-0.01))
        let out2 = await hub.resolve("appr_edge", .allow, scope: .once)
        #expect(out2 == .refused(.expired))
        #expect(try v.approval(id: "appr_edge")?.state == .expired)
        #expect(!spy.decisions.contains { $0.0 == "appr_edge" && $0.1 == .allow })
    }

    @Test func expiredNeverAutoApproved() throws {
        let v = try Vault(directory: tmpDir())
        let a = try seedApproval(v, expires: Date().addingTimeInterval(-5))
        let t = try seedTask(v, trust: 2)
        #expect(ApprovalPolicy.autoScope(task: t, approval: a, grant: nil, now: Date()) == nil)
        #expect(ApprovalPolicy.isExpired(a, now: Date()))
    }

    @Test func highRiskOnlyInAppAndOnlyOnce() async throws {
        let spy = SpyClient()
        let (hub, v) = try mkHub(spy)
        _ = try seedTask(v)
        _ = try seedApproval(v, id: "appr_hi", risk: 2)
        #expect(await hub.resolve("appr_hi", .allow, scope: .once, channel: .remoteSurface) == .refused(.needsHold))
        #expect(await hub.resolve("appr_hi", .allow, scope: .task) == .refused(.scopeNotAllowed))
        #expect(await hub.resolve("appr_hi", .allow, scope: .timed) == .refused(.scopeNotAllowed))
        #expect(try v.approval(id: "appr_hi")?.state == .waiting)
        #expect(spy.decisions.isEmpty)
        // 拒绝在任何表面都可以
        #expect(await hub.resolve("appr_hi", .deny, scope: .once, channel: .remoteSurface) == .applied(.denied))
        // P0 同理
        _ = try seedApproval(v, id: "appr_p0", risk: 1, kind: .p0raw)
        #expect(await hub.resolve("appr_p0", .allow, scope: .task) == .refused(.scopeNotAllowed))
        #expect(await hub.resolve("appr_p0", .allow, scope: .once) == .applied(.allowed))
        #expect(ApprovalPolicy.allowedScopes(try #require(try v.approval(id: "appr_p0"))) == [.once])
    }

    @Test func lowRiskRemoteSurfaceMayAllowOnce() async throws {
        let (hub, v) = try mkHub(SpyClient())
        _ = try seedTask(v)
        _ = try seedApproval(v, id: "appr_lo", risk: 0)
        #expect(await hub.resolve("appr_lo", .allow, scope: .once, channel: .remoteSurface) == .applied(.allowed))
    }

    @Test func p0IsSeparateFromNormalApproval() async throws {
        let (hub, v) = try mkHub(SpyClient())
        _ = try seedTask(v)
        _ = try seedApproval(v, id: "appr_n", risk: 1)
        _ = try seedApproval(v, id: "appr_p", risk: 2, kind: .p0raw)
        hub.reload()
        #expect(hub.pending.count == 2)
        // 批准普通审批不会连带 P0
        _ = await hub.resolve("appr_n", .allow, scope: .once)
        #expect(try v.approval(id: "appr_p")?.state == .waiting)
        #expect(hub.pending.map(\.id) == ["appr_p"])
    }

    @Test func transportFailureDoesNotRecordAllowed() async throws {
        let spy = SpyClient(); spy.failDecide = true
        let (hub, v) = try mkHub(spy)
        _ = try seedTask(v)
        _ = try seedApproval(v, id: "appr_x", risk: 0)
        #expect(await hub.resolve("appr_x", .allow, scope: .once) == .refused(.unavailable))
        #expect(try v.approval(id: "appr_x")?.state == .waiting)
    }

    @Test func approvalPayloadRoundTrip() {
        let p = ApprovalPayloadInfo(category: "send", detail: "14 lines", reason: "Sends outside", preview: "hi")
        #expect(ApprovalPayloadInfo.decode(p.encoded()) == p)
        #expect(ApprovalPayloadInfo.decode("not json") == ApprovalPayloadInfo())
    }

    // MARK: 信任

    @Test func trustChangeRules() {
        #expect(TrustChange.from(.autopilot, to: .lookOnly) == .free)
        #expect(TrustChange.from(.trustedForTask, to: .askEveryStep) == .free)
        #expect(TrustChange.from(.askEveryStep, to: .askEveryStep) == .free)
        #expect(TrustChange.from(.askEveryStep, to: .trustedForTask) == .confirm)
        #expect(TrustChange.from(.lookOnly, to: .autopilot) == .strong)
        #expect(!TrustLevel.askEveryStep.showsMeter)
        #expect(TrustLevel.lookOnly.showsMeter && TrustLevel.autopilot.showsMeter)
    }

    @Test func t3NeedsAuthScopeAndExpiry() async throws {
        let now = Date()
        let (denied, v1) = try mkHub(auth: false, now: now)
        _ = try seedTask(v1, state: .draft)
        // Face ID 失败 → 不升档
        #expect(await denied.grantAutopilot(taskID: "task_t1", categories: [.send], duration: 3600) == false)
        #expect(try v1.task(id: "task_t1")?.trust == 1)
        // setTrust 不能绕过 Face ID 升 T3
        #expect(denied.setTrust("task_t1", .autopilot) == false)

        let (ok, v2) = try mkHub(auth: true, now: now)
        _ = try seedTask(v2, state: .draft)
        // 没有范围 → 拒绝
        #expect(await ok.grantAutopilot(taskID: "task_t1", categories: [], duration: 3600) == false)
        // 到期被夹到 ≤24h
        #expect(await ok.grantAutopilot(taskID: "task_t1", categories: [.send, .calendar], duration: 100 * 3600))
        let g = try #require(ok.grant(forTask: "task_t1"))
        #expect(g.expiresAt <= now.addingTimeInterval(24 * 3600 + 1))
        #expect(g.categories == [.send, .calendar])
        #expect(try v2.task(id: "task_t1")?.trust == 3)
        #expect(ok.effectiveTrust(of: try #require(try v2.task(id: "task_t1"))) == .autopilot)
        // 收回 → T1
        ok.revokeAutopilot(taskID: "task_t1")
        #expect(try v2.task(id: "task_t1")?.trust == 1)
        #expect(ok.grant(forTask: "task_t1") == nil)
    }

    @Test func t3ExpiryFallsBackToT1() async throws {
        let t0 = Date()
        let box = ClockBox(t0)
        let v = try Vault(directory: tmpDir())
        let hub = CommandHub(vault: v, client: SpyClient(), authenticator: { _ in true }, clock: { box.now })
        _ = try seedTask(v, state: .draft)
        #expect(await hub.grantAutopilot(taskID: "task_t1", categories: [.send], duration: 3600))
        #expect(hub.effectiveTrust(of: try #require(try v.task(id: "task_t1"))) == .autopilot)
        box.now = t0.addingTimeInterval(3601)
        #expect(hub.effectiveTrust(of: try #require(try v.task(id: "task_t1"))) == .askEveryStep)
    }

    @Test func grantScopeCovers() {
        let now = Date()
        let g = TrustGrant(taskID: "t", agent: "Mail", categories: [.send], expiresAt: now.addingTimeInterval(60))
        #expect(g.covers(agent: "Mail", category: "send", at: now))
        #expect(!g.covers(agent: "Calendar", category: "send", at: now))
        #expect(!g.covers(agent: "Mail", category: "files", at: now))
        #expect(!g.covers(agent: "Mail", category: nil, at: now))
        #expect(!g.covers(agent: "Mail", category: "send", at: now.addingTimeInterval(61)))
        // 永不自动：付款/删除不在类别枚举里
        #expect(ActionCategory(rawValue: "payment") == nil && ActionCategory(rawValue: "delete") == nil)
    }

    @Test func timedAllowNeedsAuth() async throws {
        let (hub, v) = try mkHub(SpyClient(), auth: false)
        _ = try seedTask(v)
        _ = try seedApproval(v, id: "appr_t", risk: 1)
        #expect(await hub.resolve("appr_t", .allow, scope: .timed) == .refused(.authFailed))
        #expect(try v.approval(id: "appr_t")?.state == .waiting)

        let (hub2, v2) = try mkHub(SpyClient(), auth: true)
        _ = try seedTask(v2)
        _ = try seedApproval(v2, id: "appr_t", risk: 1)
        #expect(await hub2.resolve("appr_t", .allow, scope: .timed, timedFor: 99 * 3600) == .applied(.allowed))
        let g = try #require(hub2.grant(forTask: "task_t1"))
        #expect(g.expiresAt <= Date().addingTimeInterval(24 * 3600 + 5))
        #expect(try v2.task(id: "task_t1")?.trust == 3)
    }

    @Test func allowForTaskUpgradesToT2AndAutoAllowsLater() async throws {
        let spy = SpyClient()
        let (hub, v) = try mkHub(spy)
        _ = try seedTask(v)
        _ = try seedApproval(v, id: "appr_1", risk: 1)
        #expect(await hub.resolve("appr_1", .allow, scope: .task) == .applied(.allowed))
        #expect(try v.task(id: "task_t1")?.trust == 2)
        #expect(try v.approval(id: "appr_1")?.scope == .task)
        hub.start()
        // 下一条普通审批自动放行；高风险仍等人
        spy.cont.yield(.approvalRequested(ApprovalRecord(id: "appr_2", taskID: "task_t1", summary: "again", risk: 1,
                                                          payload: ApprovalPayloadInfo(category: "send").encoded())))
        #expect(await waitUntil { (try? v.approval(id: "appr_2"))?.state == .allowed })
        #expect(try v.approval(id: "appr_2")?.scope == .task)
        spy.cont.yield(.approvalRequested(ApprovalRecord(id: "appr_3", taskID: "task_t1", summary: "pay", risk: 2,
                                                          payload: ApprovalPayloadInfo(category: "send").encoded())))
        #expect(await waitUntil { (try? v.approval(id: "appr_3")) != nil })
        try await Task.sleep(for: .milliseconds(50))
        #expect(try v.approval(id: "appr_3")?.state == .waiting)
        #expect(hub.pending.map(\.id) == ["appr_3"])
    }

    @Test func t3AutoAllowOnlyInsideGrantedCategory() async throws {
        let now = Date()
        let task = TaskRecord(id: "task_t1", title: "x", agent: "Mail", trust: 3, state: .running)
        let g = TrustGrant(taskID: "task_t1", agent: "Mail", categories: [.send], expiresAt: now.addingTimeInterval(600))
        func appr(_ cat: String, risk: Int = 1) -> ApprovalRecord { ApprovalRecord(taskID: "task_t1", summary: "s", risk: risk, payload: ApprovalPayloadInfo(category: cat).encoded()) }
        #expect(ApprovalPolicy.autoScope(task: task, approval: appr("send"), grant: g, now: now) == .timed)
        #expect(ApprovalPolicy.autoScope(task: task, approval: appr("files"), grant: g, now: now) == nil)
        #expect(ApprovalPolicy.autoScope(task: task, approval: appr("send", risk: 2), grant: g, now: now) == nil)
        #expect(ApprovalPolicy.autoScope(task: task, approval: appr("send"), grant: nil, now: now) == nil)
        var t1 = task; t1.trust = 1
        #expect(ApprovalPolicy.autoScope(task: t1, approval: appr("send"), grant: g, now: now) == nil)
    }

    // MARK: 一次性建议

    @Test func oneOffSuggestionPure() {
        func a(_ s: ApprovalRecord.State, _ sc: ApprovalScope = .once, risk: Int = 1) -> ApprovalRecord {
            ApprovalRecord(taskID: "t", summary: "s", risk: risk, state: s, scope: sc)
        }
        #expect(!OneOffSuggestion.shouldSuggest(decided: [a(.allowed), a(.allowed)]))
        #expect(OneOffSuggestion.shouldSuggest(decided: [a(.allowed), a(.allowed), a(.allowed)]))
        #expect(!OneOffSuggestion.shouldSuggest(decided: [a(.allowed), a(.denied), a(.allowed)]))
        #expect(!OneOffSuggestion.shouldSuggest(decided: [a(.allowed), a(.allowed, .task), a(.allowed)]))
        #expect(!OneOffSuggestion.shouldSuggest(decided: [a(.allowed, risk: 2), a(.allowed, risk: 2), a(.allowed, risk: 2)]))
        // 只看最近 3 次
        #expect(OneOffSuggestion.shouldSuggest(decided: [a(.denied), a(.allowed), a(.allowed), a(.allowed)]))
    }

    @Test func threeAllowOnceGivesOneSuggestionOnlyOnce() async throws {
        let (hub, v) = try mkHub(SpyClient())
        _ = try seedTask(v)
        let base = Date().addingTimeInterval(-600)
        for i in 1...4 { _ = try seedApproval(v, id: "appr_\(i)", risk: 1, category: "send", at: base.addingTimeInterval(Double(i))) }
        _ = await hub.resolve("appr_1", .allow, scope: .once)
        _ = await hub.resolve("appr_2", .allow, scope: .once)
        func suggestions() throws -> Int {
            try (1...4).reduce(0) { $0 + ((try v.annotations(forRefs: ["appr_\($1)"])["appr_\($1)"] ?? []).filter { $0.kind == .suggest }.count) }
        }
        #expect(try suggestions() == 0)
        _ = await hub.resolve("appr_3", .allow, scope: .once)
        #expect(try suggestions() == 1)
        _ = await hub.resolve("appr_4", .allow, scope: .once)
        #expect(try suggestions() == 1)     // 不重复
    }

    @Test func otherCategoryDoesNotCount() async throws {
        let (hub, v) = try mkHub(SpyClient())
        _ = try seedTask(v)
        let base = Date().addingTimeInterval(-600)
        _ = try seedApproval(v, id: "appr_1", category: "send", at: base.addingTimeInterval(1))
        _ = try seedApproval(v, id: "appr_2", category: "calendar", at: base.addingTimeInterval(2))
        _ = try seedApproval(v, id: "appr_3", category: "send", at: base.addingTimeInterval(3))
        for i in 1...3 { _ = await hub.resolve("appr_\(i)", .allow, scope: .once) }
        let all = try (1...3).flatMap { try v.annotations(forRefs: ["appr_\($0)"])["appr_\($0)"] ?? [] }
        #expect(all.filter { $0.kind == .suggest }.isEmpty)
    }

    // MARK: 取消 / 重试 / 草稿

    @Test func cancelDeniesWaitingApprovalsAndRetryResubmits() async throws {
        let spy = SpyClient()
        let (hub, v) = try mkHub(spy)
        _ = try seedTask(v, state: .running)
        _ = try seedApproval(v, id: "appr_w")
        await hub.cancel(taskID: "task_t1")
        #expect(try v.task(id: "task_t1")?.state == .cancelled)
        #expect(try v.approval(id: "appr_w")?.state == .denied)
        #expect(hub.pending.isEmpty)
        let st = await hub.retry(taskID: "task_t1")
        #expect(st == .sent)
        #expect(spy.submitted.count == 1)
    }

    @Test func failedEventAnnotatesWithoutRawReason() async throws {
        let spy = SpyClient()
        let (hub, v) = try mkHub(spy)
        _ = try seedTask(v, state: .running)
        hub.start()
        spy.cont.yield(.failed(taskID: "task_t1", reason: "ECONNRESET at 0x4f"))
        #expect(await waitUntil { (try? v.task(id: "task_t1"))?.state == .failed })
        let notes = try v.annotations(forRefs: ["task_t1"])["task_t1"] ?? []
        #expect(notes.count == 1 && !notes[0].text.contains("ECONN"))
        hub.reassign(taskID: "task_t1")
        #expect(try v.task(id: "task_t1")?.state == .draft)
        #expect(try v.task(id: "task_t1")?.agent == nil)
    }

    @Test func draftEditsQueuedEditWithdrawAndDiscard() async throws {
        let (hub, v) = try mkHub()
        let d = hub.draftTask(from: nil, text: "订会议室")
        hub.setAgent(d.id, "Mail")
        #expect(hub.setTrust(d.id, .trustedForTask))
        _ = await hub.submit(d)
        let q = try #require(try v.task(id: d.id))
        #expect(q.state == .queued && q.agent == "Mail" && q.trust == 2)
        hub.editQueued(d.id)
        #expect(try v.task(id: d.id)?.state == .draft)
        _ = await hub.submit(d)
        hub.withdraw(d.id)
        #expect(try v.task(id: d.id)?.deletedAt != nil)
        #expect(hub.pending.isEmpty)
        let d2 = hub.draftTask(from: nil, text: "x")
        hub.discardDraft(d2.id)
        #expect(try v.task(id: d2.id)?.deletedAt != nil)
    }

    @Test func pairedSubmitThenSendQueued() async throws {
        // 先未配对排队；配对（换客户端）后需要用户确认才下发
        let v = try Vault(directory: tmpDir())
        let (hub, _) = try mkHub(vault: v)
        let d = hub.draftTask(from: nil, text: "订会议室")
        #expect(await hub.submit(d) == .queued)
        let spy = SpyClient()
        hub.setClient(spy)
        #expect(spy.submitted.isEmpty)              // 配对本身不发送
        #expect(hub.pending.map(\.kind) == [.queued])
        await hub.sendAllQueued()
        #expect(spy.submitted.map(\.taskID) == [d.id])
        #expect(try v.task(id: d.id)?.state == .sent)
        hub.stop()
    }

    @Test func dueDateDetection() {
        let cal = Calendar(identifier: .gregorian)
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 9))!
        #expect(DueDateDetector.detect(in: "no date here", now: now, calendar: cal) == nil)
        #expect(DueDateDetector.detect(in: "meet on December 5, 2026", now: now, calendar: cal) != nil)
        #expect(DueDateDetector.detect(in: "it was December 5, 2020", now: now, calendar: cal) == nil)
    }
}

final class ClockBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _now: Date
    init(_ d: Date) { _now = d }
    var now: Date { get { lock.withLock { _now } } set { lock.withLock { _now = newValue } } }
}
