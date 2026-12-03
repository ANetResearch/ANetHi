import Foundation
import Testing
import HiAgentCore
import HiCore
@testable import HiAgent

private func tool(_ name: String, in set: [any HiTool]) -> any HiTool { set.first { $0.name == name }! }

/// Unpaired, but `decide` succeeds: `CommandHub.resolve` forwards every decision to the client first, and a local-harness approval
/// has no remote agent to tell (see requests-b.md).
struct LocalDecideClient: ANetClient {
    var isPaired: Bool { false }
    func agents() async throws -> [AgentInfo] { [] }
    func submit(_ task: TaskSubmission) async throws -> RemoteTaskID { throw ANetError.notPaired }
    func cancel(_ id: RemoteTaskID) async throws {}
    func decide(_ approval: ApprovalID, _ decision: ApprovalDecision) async throws {}
    var events: AsyncStream<ANetEvent> { AsyncStream { $0.finish() } }
}

@MainActor
final class HubRig {
    let vault: Vault
    let hub: CommandHub
    let host: CommandHubHost
    let clock: TestClock
    let db: HarnessDatabase
    let signals: SignalStore
    let wakes: WakeScheduler
    init() throws {
        vault = try Vault(directory: FileManager.default.temporaryDirectory.appendingPathComponent("hv-\(UUID())"))
        clock = TestClock()
        let c = clock
        hub = CommandHub(vault: vault, client: LocalDecideClient(), authenticator: { _ in true }, clock: { c.now })
        host = CommandHubHost(hub: hub)
        db = try HarnessDatabase(url: nil)
        signals = SignalStore(database: db, clock: { c.now })
        wakes = WakeScheduler(database: db, clock: { c.now })
    }
    func ctx(cap: Int = 3, tainted: Bool = false, runID: String = "run1") -> RunContext {
        RunContext(runID: runID, sessionID: "sess_" + runID, requestID: "r", origin: .user, trustCap: cap, tainted: tainted, goal: "do the thing")
    }
    func env(_ ctx: RunContext) -> HiToolEnv { HiToolEnv(vault: vault, host: host, signals: signals, wakes: wakes, clock: { [clock] in clock.now }, run: ctx) }
    func tools(_ ctx: RunContext) -> [any HiTool] { HiToolSet.make(env(ctx)) }
}

@Suite struct PolicyMatrixTests {
    @MainActor @Test func authorizeMatrix() throws {
        let rig = try HubRig()
        let ts = rig.tools(rig.ctx())
        func v(_ name: String, trust: TrustLevel = .askEveryStep, tainted: Bool = false, locked: Bool = false) -> PolicyVerdict {
            PolicyEngine.authorize(tool: tool(name, in: ts), args: [:], effectiveTrust: trust, tainted: tainted, locked: locked)
        }
        for r in ["memory_search", "memory_read", "check_approvals", "ask"] {
            #expect(v(r, trust: .lookOnly) == .allow, "\(r) readable at T0")
            #expect(v(r, tainted: true) == .allow, "\(r) readable when tainted")
            #expect(v(r, locked: true) == .allow, "\(r) readable when locked")
        }
        for w in ["capture_note", "create_task", "schedule_wake", "send_task", "request_approval"] {
            #expect(v(w, trust: .lookOnly) == .block(reason: "Tool \(w) not found"), "\(w) hidden at T0")
            #expect(v(w, locked: true) == .block(reason: "Hi is locked"), "\(w) blocked when locked")
        }
        for w in ["capture_note", "create_task", "schedule_wake"] {
            #expect(v(w) == .allow); #expect(v(w, trust: .autopilot) == .allow)
            if case .needsApproval = v(w, tainted: true) {} else { Issue.record("\(w) tainted must ask") }
        }
        if case .needsApproval(let s) = v("send_task") { #expect(s.category == "send"); #expect(s.risk == 1) } else { Issue.record("send_task must ask") }
        if case .needsApproval = v("send_task", trust: .autopilot) {} else { Issue.record("send_task asks at every level (autoScope decides later)") }
        #expect(v("request_approval") == .allow, "request_approval parks by itself")
        #expect(v("request_approval", tainted: true) == .allow)
    }

    @MainActor @Test func toolContractMatchesDoc12() throws {
        let rig = try HubRig()
        let ts = rig.tools(rig.ctx())
        #expect(Set(ts.map(\.name)) == ["memory_search", "memory_read", "capture_note", "ask", "create_task", "send_task", "check_approvals", "request_approval", "schedule_wake"])
        for t in ts {
            #expect(t.parameters.raw["additionalProperties"] == false, "\(t.name) schema is closed")
            #expect(t.name.allSatisfy { $0.isLowercase || $0 == "_" })
        }
        #expect(tool("send_task", in: ts).replay == .never, "send_task replay is .never by default")
        #expect(tool("send_task", in: ts).annotations.openWorld)
        let safe = ts.filter { $0.name != "send_task" }
        #expect(safe.allSatisfy { $0.replay == .safe })
        #expect(tool("memory_search", in: ts).minTrust == .lookOnly); #expect(tool("capture_note", in: ts).minTrust == .askEveryStep)
        var env = rig.env(rig.ctx()); env.sendTaskReplaySafe = true
        #expect(tool("send_task", in: HiToolSet.make(env)).replay == .safe, "opt-in flag")
    }

    @MainActor @Test func gateParksOnApprovalThenAllowsAfterHumanDecision() async throws {
        let rig = try HubRig(); let ctx = rig.ctx()
        let draft = rig.hub.draftTask(from: nil, text: "email the report")
        let call = BeforeToolCallContext(assistantMessage: AssistantMessage(), toolCall: ToolCall(id: "c1", name: "send_task", arguments: ["task_id": .string(draft.id)]),
                                         args: ["task_id": .string(draft.id)], context: AgentContext())
        let gate = PolicyEngine.gate(ctx: ctx, tools: rig.tools(ctx), host: rig.host, signals: rig.signals, clock: { rig.clock.now }, effectiveTrust: { .askEveryStep })
        guard case .park(.signal(let keys, let until, _)) = await gate(call) else { Issue.record("expected park"); return }
        #expect(keys.count == 1 && keys[0].hasPrefix("approval:appr_"))
        #expect(until == rig.clock.now.addingTimeInterval(24 * 3600))
        let id = String(keys[0].dropFirst("approval:".count))
        let rec = try #require(rig.hub.approval(id))
        #expect(rec.state == .waiting); #expect(rec.taskID == "hrun_run1"); #expect(rec.risk == 1)
        #expect(ApprovalPayloadInfo.decode(rec.payload).category == "send")
        #expect(rig.hub.task("hrun_run1") != nil, "pseudo task exists")
        // asking again does not duplicate or move the deadline
        rig.clock.advance(100)
        guard case .park(.signal(_, let until2, _)) = await gate(call) else { Issue.record("expected park again"); return }
        #expect(until2 == until)
        #expect(try rig.vault.approvals(states: [ApprovalRecord.State.waiting]).count == 1)
        // the human allows; the observer path delivers the signal
        rig.hub.setApprovalObserver(SignalObserver(signals: rig.signals))
        _ = await rig.hub.resolve(id, .allow, scope: .once)
        guard case .allow = await gate(call) else { Issue.record("expected allow"); return }
    }

    @MainActor @Test func peerOriginRunsHaveNoAskTool() throws {
        let rig = try HubRig()
        var ctx = rig.ctx(); ctx.origin = .peer(aid: "Epeer", role: .trust)
        let names = Set(rig.tools(ctx).map(\.name))
        #expect(!names.contains("ask")); #expect(names.contains("memory_search"))
    }

    @MainActor @Test func aDecisionDoesNotLeakToALaterCallWithTheSameArguments() async throws {
        let rig = try HubRig(); let ctx = rig.ctx()
        let draft = rig.hub.draftTask(from: nil, text: "email the report")
        func call(_ cid: String) -> BeforeToolCallContext { BeforeToolCallContext(assistantMessage: AssistantMessage(), toolCall: ToolCall(id: cid, name: "send_task", arguments: ["task_id": .string(draft.id)]), args: ["task_id": .string(draft.id)], context: AgentContext()) }
        let gate = PolicyEngine.gate(ctx: ctx, tools: rig.tools(ctx), host: rig.host, signals: rig.signals, clock: { rig.clock.now }, effectiveTrust: { .askEveryStep })
        rig.hub.setApprovalObserver(SignalObserver(signals: rig.signals))
        guard case .park(.signal(let k1, _, _)) = await gate(call("c1")) else { Issue.record("park"); return }
        _ = await rig.hub.resolve(String(k1[0].dropFirst(9)), .allow, scope: .once)
        guard case .allow = await gate(call("c1")) else { Issue.record("the same call is allowed after the decision"); return }
        guard case .park(.signal(let k2, _, _)) = await gate(call("c2")) else { Issue.record("a later identical call must ask again"); return }
        #expect(k2 != k1)
    }

    @MainActor @Test func denialAndExpiryBlock() async throws {
        let rig = try HubRig(); let ctx = rig.ctx()
        let d1 = rig.hub.draftTask(from: nil, text: "a"), d2 = rig.hub.draftTask(from: nil, text: "b")
        func call(_ id: String) -> BeforeToolCallContext { BeforeToolCallContext(assistantMessage: AssistantMessage(), toolCall: ToolCall(id: id, name: "send_task", arguments: ["task_id": .string(id)]), args: ["task_id": .string(id)], context: AgentContext()) }
        let gate = PolicyEngine.gate(ctx: ctx, tools: rig.tools(ctx), host: rig.host, signals: rig.signals, clock: { rig.clock.now }, effectiveTrust: { .askEveryStep })
        rig.hub.setApprovalObserver(SignalObserver(signals: rig.signals))
        guard case .park(.signal(let k1, _, _)) = await gate(call(d1.id)) else { Issue.record("park"); return }
        _ = await rig.hub.resolve(String(k1[0].dropFirst(9)), .deny, scope: .once)
        if case .block(let r, _) = await gate(call(d1.id)) { #expect(r == "Not approved by user") } else { Issue.record("denied must block") }
        guard case .park = await gate(call(d2.id)) else { Issue.record("park 2"); return }
        rig.clock.advance(24 * 3600 + 1)
        if case .block(let r, _) = await gate(call(d2.id)) { #expect(r == "No approval in time", "expired is denied, never auto-approved") } else { Issue.record("expired must block") }
    }

    @MainActor @Test func holdToConfirmApprovalsAreNeverAutoAllowed() async throws {
        let rig = try HubRig(); let ctx = rig.ctx()
        let t = rig.tools(ctx)
        // T2 pseudo task, high-risk request_approval: parks even though a task-level trust exists
        await rig.host.ensureRunTask(runID: "run1", goal: "g", trust: .trustedForTask)
        let out = try await tool("request_approval", in: t).execute(ToolInvocation(toolCallId: "c", arguments: ["summary": "wipe", "category": "files", "risk": 2], idempotencyKey: "hi:" + String(repeating: "a", count: 64)))
        guard case .park = out else { Issue.record("risk 2 must park"); return }
        let low = try await tool("request_approval", in: t).execute(ToolInvocation(toolCallId: "c2", arguments: ["summary": "ok", "category": "files", "risk": 0], idempotencyKey: "hi:" + String(repeating: "b", count: 64)))
        guard case .result(let r) = low else { Issue.record("T2 + task scope must auto-resolve"); return }
        #expect(r.content.joinedText == "allowed(task)")
        let rec = try #require(try rig.vault.approvals().first { $0.summary == "ok" })
        #expect(rec.state == .allowed && rec.scope == .task, "auto decision is recorded")
    }
}

struct SignalObserver: ApprovalDecisionObserver {
    let signals: SignalStore
    func approvalDecided(id: String, allow: Bool, scope: ApprovalRecord.Scope) async {
        _ = try? signals.deliver(key: "approval:" + id, kind: "approval", value: ["allow": .bool(allow), "scope": .string(scope.rawValue)])
    }
}

@Suite struct HiToolTests {
    func run(_ t: any HiTool, _ args: JSONObject, key: String = "hi:" + String(repeating: "c", count: 64), id: String = "call1", wake: WakeInfo? = nil) async throws -> ToolOutcome {
        try await t.execute(ToolInvocation(toolCallId: id, arguments: args, idempotencyKey: key, wake: wake))
    }
    func text(_ o: ToolOutcome) -> String { if case .result(let r) = o { r.content.joinedText } else { "<park>" } }

    @MainActor @Test func captureNoteIsIdempotentAndAgentGenerated() async throws {
        let rig = try HubRig(); let t = tool("capture_note", in: rig.tools(rig.ctx()))
        let a = text(try await run(t, ["text": "buy milk", "title": "milk"]))
        let b = text(try await run(t, ["text": "buy milk", "title": "milk"]))
        #expect(a == b); #expect(a.hasPrefix("saved: mem_"))
        let id = String(a.dropFirst("saved: ".count))
        #expect(id == "mem_" + String(String(repeating: "c", count: 64).prefix(24)))
        let m = try #require(try rig.vault.get(id: id))
        #expect(m.entry == .agent); #expect(m.userText == nil, "agent text is never an instruction"); #expect(m.contentText == "buy milk")
        #expect(try rig.vault.recent().filter { $0.id == id }.count == 1)
    }

    @MainActor @Test func searchAndReadReturnTextOnlyAndNoAssetPaths() async throws {
        let rig = try HubRig(); let c = rig.ctx()
        try rig.vault.upsert(MemoryItem(id: "m1", kind: .photo, capturedAt: rig.clock.now, entry: .camera, title: "Invoice", userText: "pay the invoice from Acme",
                                        assets: [.init(role: .original, path: "2026-12-01/secret-name.jpg", mime: "image/jpeg", bytes: 10)]))
        let s = text(try await run(tool("memory_search", in: rig.tools(c)), ["query": "invoice Acme"]))
        #expect(s.contains("[1]") && s.contains("Invoice")); #expect(!s.contains("secret-name"))
        let r = text(try await run(tool("memory_read", in: rig.tools(c)), ["id": "m1"]))
        #expect(r.contains("pay the invoice")); #expect(!r.contains("secret-name")); #expect(!r.contains(".jpg"))
        #expect(text(try await run(tool("memory_read", in: rig.tools(c)), ["id": "nope"])) == "No memory with that id.")
        #expect(text(try await run(tool("memory_search", in: rig.tools(c)), ["query": "zzzzqqq"])) == "No memories matched.")
    }

    @MainActor @Test func createTaskDraftsNeverSends() async throws {
        let rig = try HubRig(); let t = tool("create_task", in: rig.tools(rig.ctx()))
        let a = text(try await run(t, ["text": "ask the hotel agent"]))
        let b = text(try await run(t, ["text": "ask the hotel agent"]))
        #expect(a == b)
        let id = String(a.dropFirst("draft: ".count))
        #expect(rig.hub.task(id)?.state == .draft); #expect(try rig.vault.tasks(states: [TaskRecord.State.draft]).filter { $0.id == id }.count == 1)
    }

    @MainActor @Test func sendTaskWhileUnpairedQueuesNeverSent() async throws {
        let rig = try HubRig(); let t = tool("send_task", in: rig.tools(rig.ctx()))
        let d = rig.hub.draftTask(from: nil, text: "x")
        #expect(text(try await run(t, ["task_id": .string(d.id)])) == "queued")
        #expect(rig.hub.task(d.id)?.state == .queued)
        if case .result(let r) = try await run(t, ["task_id": "missing"]) { #expect(r.isError) } else { Issue.record("expected result") }
    }

    @MainActor @Test func scheduleWakeIsIdempotentAndValidatesTime() async throws {
        let rig = try HubRig(); let t = tool("schedule_wake", in: rig.tools(rig.ctx()))
        let at = ISO8601DateFormatter().string(from: rig.clock.now.addingTimeInterval(3600))
        let a = text(try await run(t, ["at": .string(at), "reason": "check mail"])), b = text(try await run(t, ["at": .string(at), "reason": "check mail"]))
        #expect(a == b); #expect(try rig.wakes.pending().count == 1)
        #expect(rig.wakes.next == ISO8601DateFormatter().date(from: at))
        if case .result(let r) = try await run(t, ["at": "2000-01-01T00:00:00Z", "reason": "past"], key: "hi:" + String(repeating: "d", count: 64)) { #expect(r.isError) } else { Issue.record("expected result") }
    }

    @MainActor @Test func askParksThenReturnsTheAnswer() async throws {
        let rig = try HubRig(); let t = tool("ask", in: rig.tools(rig.ctx()))
        guard case .park(.signal(let keys, let until, let cp)) = try await run(t, ["question": "which one?", "timeout_minutes": 5], id: "ask1") else { Issue.record("expected park"); return }
        #expect(keys == ["ask:ask1"]); #expect(until == rig.clock.now.addingTimeInterval(300)); #expect(cp?.objectValue?["question"]?.stringValue == "which one?")
        #expect(text(try await run(t, ["question": "which one?"], id: "ask1", wake: WakeInfo(.signal(key: "ask:ask1", value: ["answer": "the blue one"])))) == "the blue one")
        #expect(text(try await run(t, ["question": "q"], id: "ask1", wake: WakeInfo(.expired))).contains("did not answer"))
    }

    @MainActor @Test func checkApprovalsListsWaiting() async throws {
        let rig = try HubRig()
        try rig.vault.upsert(ApprovalRecord(id: "a1", taskID: "t", summary: "Send it", expiresAt: rig.clock.now.addingTimeInterval(60), createdAt: rig.clock.now))
        let s = text(try await run(tool("check_approvals", in: rig.tools(rig.ctx())), [:]))
        #expect(s.contains("a1") && s.contains("Send it") && s.contains("waiting"))
    }
}

/// Spec 8.3 acceptance: `HarnessKernel` shows the same observable event ordering as `FakeHarnessEngine`, and a real approval round trip works end to end.
@Suite struct KernelContractTests {
    static func shape(_ events: [HarnessEvent]) -> [String] {
        // Collapse progress/toolStarted: the fake emits exactly one progress, the kernel one per turn.
        var out: [String] = []
        for e in events {
            let n: String
            switch e { case .runStarted: n = "started"; case .progress, .toolStarted: n = "progress"; case .parked: n = "parked"; case .runEnded: n = "ended" }
            if n == "progress", out.last == "progress" { continue }
            out.append(n)
        }
        return out
    }

    func drain(_ s: AsyncStream<HarnessEvent>, until stop: @escaping @Sendable (HarnessEvent) -> Bool) async -> [HarnessEvent] {
        var out: [HarnessEvent] = []
        for await e in s { out.append(e); if stop(e) { break } }
        return out
    }

    @Test func completedRunHasTheSameEventOrderAsTheFake() async throws {
        let fake = FakeHarnessEngine()
        _ = try await fake.submit(HarnessInput(requestID: "r1", origin: .user, text: "hi", trustCap: 1, tainted: false))
        let fakeEvents = await drain(fake.events) { if case .runEnded = $0 { true } else { false } }

        let rig = try Rig(tools: [], responder: { _ in .text("ok") })
        _ = try await rig.submit("hi")
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        await rig.settleEvents()
        #expect(Self.shape(rig.eventList) == Self.shape(fakeEvents))
        #expect(Self.shape(rig.eventList) == ["started", "progress", "ended"])
        #expect(await rig.kernel.outcome(for: "r1") == (await fake.outcome(for: "r1")).map { _ in .done(text: "ok") })
        // idempotent submit: same id, no second runStarted
        let again = try await rig.submit("hi")
        #expect(again.raw == rig.run().id)
        await rig.settleEvents()
        #expect(rig.eventList.filter { if case .runStarted = $0 { true } else { false } }.count == 1)
        // unknown request: nil, like the fake
        #expect(await rig.kernel.outcome(for: "nope") == nil); #expect(await fake.outcome(for: "nope") == nil)
        // an unfinished run has no outcome
        let rig2 = try Rig(tools: [], responder: { _ in .text("ok") })
        _ = try await rig2.submit("hi", id: "u1")
        #expect(await rig2.kernel.outcome(for: "u1") == nil)
    }

    @Test func parkedRunHasTheSameEventOrderAsTheFake() async throws {
        let fake = FakeHarnessEngine(); fake.scriptedOutcome = .parked(approvalID: "a1")
        _ = try await fake.submit(HarnessInput(requestID: "r1", origin: .user, text: "hi", trustCap: 1, tainted: false))
        let fakeEvents = await drain(fake.events) { if case .parked = $0 { true } else { false } }
        let log = EffectLog(), gates = Box(0)
        let rig = try Rig(tools: [.effect("fx", replay: .safe, log: log)], responder: standardResponder(tool: "fx"))
        rig.gate = ParkTests.parkingGate(approval: "a1", counter: gates); try rig.build()
        _ = try await rig.submit("hi")
        _ = await rig.kernel.wake(.foreground, deadline: .none)
        await rig.settleEvents()
        let k = Self.shape(rig.eventList)
        #expect(k.first == "started"); #expect(k.last == "parked"); #expect(!k.contains("ended"))
        #expect(Self.shape(fakeEvents) == ["started", "parked"])
        guard case .parked(_, let a)? = rig.eventList.last else { Issue.record("last is not parked"); return }
        #expect(a == "a1")
        #expect(await rig.kernel.outcome(for: "r1") == nil, "a parked run has no final outcome yet")
    }

    @MainActor @Test func endToEndSendTaskNeedsApprovalAndTaskScopeAutoAllowsTheNext() async throws {
        let rig = try HubRig()
        let log = Box(0)
        let hubHost = rig.host
        let signals = rig.signals, wakes = rig.wakes
        let clock = rig.clock
        let vault = rig.vault
        let responder: @Sendable (TranscriptContext) -> FauxStep = { ctx in
            let results = ctx.messages.compactMap { m -> String? in if case .toolResult(let r) = m { r.content.joinedText } else { nil } }
            switch results.count {
            case 0: return .toolCall("create_task", ["text": "first"])
            case 1: return .toolCall("send_task", ["task_id": .string(String(results[0].dropFirst("draft: ".count)))])
            case 2: return .toolCall("create_task", ["text": "second"])
            case 3: return .toolCall("send_task", ["task_id": .string(String(results[2].dropFirst("draft: ".count)))])
            default: return .text("both queued")
            }
        }
        let provider = FauxProvider(responder: responder)
        let services = KernelServices(
            tools: { ctx in HiToolSet.make(HiToolEnv(vault: vault, host: hubHost, signals: signals, wakes: wakes, clock: { clock.now }, run: ctx)) },
            gate: { ctx in
                PolicyEngine.gate(ctx: ctx, tools: HiToolSet.make(HiToolEnv(vault: vault, host: hubHost, signals: signals, wakes: wakes, clock: { clock.now }, run: ctx)),
                                  host: hubHost, signals: signals, clock: { clock.now }, effectiveTrust: { await HiKernelFactory.effective(ctx, host: hubHost) })
            },
            stream: { _ in provider.streamFn },
            effectiveTrust: { ctx in await HiKernelFactory.effective(ctx, host: hubHost) },
            runEnded: { ctx, _ in await hubHost.retireRunTask(runID: ctx.runID, now: clock.now) })
        var cfg = HarnessKernelConfig(model: ModelInfo(id: "faux-1", provider: "faux")); cfg.autoStart = false
        let kernel = HarnessKernel(database: rig.db, services: services, config: cfg, clock: { clock.now })
        rig.hub.setApprovalObserver(ApprovalBridge(engine: kernel))
        _ = log

        _ = try await kernel.submit(HarnessInput(requestID: "e2e", origin: .user, text: "send two tasks", trustCap: 3, tainted: false))
        let r1 = await kernel.wake(.foreground, deadline: .none)
        #expect(r1.stillParked == 1)
        let first = try #require(try rig.vault.approvals(states: [ApprovalRecord.State.waiting]).first)
        #expect(rig.hub.task("hrun_" + (try kernel.journal.run(requestID: "e2e")!.id)) != nil)
        #expect(try rig.vault.tasks(states: [TaskRecord.State.queued]).isEmpty, "nothing was sent before the human decided")
        // the human taps "allow for this task"
        let outcome = await rig.hub.resolve(first.id, .allow, scope: .task)
        #expect(outcome.isApplied)
        let r2 = await kernel.wake(.notification, deadline: .none)
        #expect(r2.finishedRuns == 1, "the second send_task was auto-allowed: T2 task scope, no second park")
        #expect(await kernel.outcome(for: "e2e") == .done(text: "both queued"))
        #expect(try rig.vault.tasks(states: [TaskRecord.State.queued]).count == 2)
        #expect(try rig.vault.approvals(states: [ApprovalRecord.State.waiting]).isEmpty)
        let all = try rig.vault.approvals()
        #expect(all.count == 2); #expect(all.filter { $0.state == .allowed }.count == 2)
        // the run is over: the pseudo task is retired
        #expect(rig.hub.task("hrun_" + (try kernel.journal.run(requestID: "e2e")!.id))?.deletedAt != nil)
    }
}

/// Names that the app layer reasons about (the local agent's run card and `cancelTask`) stay in step with the tool set.
@Suite struct ToolNameContractTests {
    @MainActor @Test func everyToolHasAHumanStepNameAndEffectFreeMeansNoEffect() throws {
        let rig = try HubRig()
        for t in rig.tools(rig.ctx()) {
            #expect(RunStepNames.keys[t.name] != nil, "\(t.name) has no step name")
            let effectFree = HiToolSet.effectFreeTools.contains(t.name)
            if t.annotations.readOnly { #expect(effectFree, "\(t.name) is read-only but not listed effect-free") }
            if effectFree && !t.annotations.readOnly { #expect(["request_approval"].contains(t.name)) }
        }
    }

    @Test func approvalPhrasesAreNotRawToolNames() {
        #expect(HiToolSet.phrase(for: "capture_note") == "save a note to memory")
        #expect(HiToolSet.phrase(for: "weird_tool") == "run weird tool")
    }
}
