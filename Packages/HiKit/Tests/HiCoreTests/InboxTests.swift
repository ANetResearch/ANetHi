import Foundation
import Testing
@testable import HiCore

// Phase 4 items 4.1 and 4.2 (design 6.2, 8.1): the phone as a pull device of an ANet Inbox. Wire and pairing, the policy of each surface
// (the Inbox's own arbitration vectors), the mapping onto tasks, approvals and questions, and the client against a fake Inbox.

// MARK: Wire and pairing

@Suite struct InboxWireTests {
    @Test func pairingProofMatchesTheInbox() {
        // Computed with the Inbox's Go `contract.PairProof` for these inputs.
        let dev = "bafyreiaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        let inb = "bafyreibbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
        #expect(InboxPairText.proof(code: "abcd-efgh 23", deviceAID: dev, inboxAID: inb) == "buOJzxnV9wnKC3vBJiYEfGImN9FCaqiZ4Lrlu7FACzA")
        #expect(InboxPairText.normalize("abcd-efgh 23") == "ABCDEFGH23")
    }

    @Test func pairingTextParsesLikeTheInbox() throws {
        let aid = "bafyreibbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
        let p = try InboxPairText.parse("  anet-inbox:1;aid=\(aid);code=abcd-EFGH23;name=ink-mac;exp=1796803600\n")
        #expect(p.aid == aid && p.code == "ABCDEFGH23" && p.name == "ink-mac" && p.exp == 1796803600)
        #expect(InboxPairText.matches("anet-inbox:1;aid=x"))
        #expect(!InboxPairText.matches("anethi://pair?v=1"))
        #expect(throws: InboxPairText.ParseError.notInboxText) { try InboxPairText.parse("anethi://pair?v=1&aid=\(aid)") }
        #expect(throws: InboxPairText.ParseError.invalid) { try InboxPairText.parse("anet-inbox:1;aid=\(aid);code=SHORT") }
        #expect(throws: InboxPairText.ParseError.invalid) { try InboxPairText.parse("anet-inbox:1;aid=xyz;code=ABCDEFGH23") }
        #expect(p.isExpired(now: Date(timeIntervalSince1970: 1796803601)))
        #expect(!p.isExpired(now: Date(timeIntervalSince1970: 1796803600)))
    }

    @Test func helloDeclaresContract13AndTheFeatures() throws {
        let q = InboxQuery.hello(name: "iPhone")
        let o = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(q)) as? [String: Any])
        #expect(o["op"] as? String == "hello" && o["contract"] as? String == "1.3" && o["name"] as? String == "iPhone")
        let f = Set(o["features"] as? [String] ?? [])
        #expect(f == ["ask", "result", "status", "task", "question", "multi", "pull", "session", "transcript", "resume", "live", "presence", "subtasks", "start"])
        #expect(o["id"] == nil && o["since"] == nil && o["session"] == nil && o["before"] == nil)       // nothing the operation does not take
    }

    @Test func messagesRoundTripWithSnakeCaseAndUnknownFields() throws {
        let json = #"{"id":"a-1","kind":"ask","at":1796800200,"reply_to":"t-9","thread":"claude:x","agent":"Claude Code","pri":2,"text":"Which channel?","extra":{"x":1},"ask":{"type":"choice","form":"question","risk":0,"expires":1796802000,"free":500,"options":["Stable","Pre-release","Skip"],"deny":2,"src":"hook:claude","future":true}}"#
        let m = try JSONDecoder().decode(InboxMessage.self, from: Data(json.utf8))
        #expect(m.replyTo == "t-9" && m.ask?.form == "question" && m.ask?.freeBytes == 500 && m.priority == 2 && m.ask?.isApproval == false)
        let back = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(m)) as? [String: Any])
        #expect(back["reply_to"] as? String == "t-9" && back["answer"] == nil)
        // A sync answer with one message the phone cannot read keeps the others and the cursor.
        let sync = #"{"messages":[{"id":"x"},\#(json)],"cursor":42,"more":false}"#
        let r = try JSONDecoder().decode(InboxSyncReply.self, from: Data(sync.utf8))
        #expect(r.messages.map(\.id) == ["a-1"] && r.unreadable == 1 && r.cursor == 42)
    }

    @Test func answersCarryViaAndNothingElseUnasked() throws {
        let m = InboxMessage(id: "m-1", kind: InboxKind.answer, at: 1, replyTo: "a-1", answer: InboxAnswer(choice: 0, scope: "once", via: "notification"))
        let o = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(m)) as? [String: Any])
        let a = try #require(o["answer"] as? [String: Any])
        #expect(a["via"] as? String == "notification" && a["choice"] as? Int == 0 && a["hold"] == nil && a["text"] == nil)
        #expect(InboxIDs.newMessageID().count == 18 && InboxIDs.newMessageID().hasPrefix("m-"))
    }
}

// MARK: Policy

@Suite struct InboxPolicyTests {
    struct Vectors: Decodable {
        struct Surface: Decodable { var max_risk: Int; var details: Bool }
        struct Verdict: Decodable, Equatable { var state: String; var choice: Int?; var choices: [Int]?; var values: [[String]]?; var text: String?; var scope: String?; var until: Int64? }
        struct Case: Decodable { var name: String; var ask: String; var surface: String; var answer: InboxAnswer; var verdict: Verdict?; var reason: String? }
        var now: Int64
        var surfaces: [String: Surface]
        var asks: [String: InboxAsk]
        var cases: [Case]
    }

    @Test func judgeAgreesWithEveryVectorOfTheInbox() throws {
        let v = try JSONDecoder().decode(Vectors.self, from: Data(inboxAnswerVectors.utf8))
        #expect(v.cases.count >= 40)
        for c in v.cases {
            let a = try #require(v.asks[c.ask], "\(c.name)")
            let s = try #require(v.surfaces[c.surface])
            switch InboxPolicy.judge(a, c.answer, maxRisk: s.max_risk, details: s.details, now: v.now) {
            case .success(let got):
                #expect(c.reason == nil, "\(c.name): accepted, expected \(c.reason ?? "")")
                if let want = c.verdict {
                    let g = Vectors.Verdict(state: got.state, choice: got.choice, choices: got.choices, values: got.values, text: got.text, scope: got.scope, until: got.until)
                    #expect(g == want, "\(c.name)")
                }
            case .failure(let why):
                #expect(why.reason == c.reason, "\(c.name): refused \(why.reason)")
            }
        }
    }

    static let low = InboxAsk(type: "approval", risk: 0, category: "read", expires: 2_000_000_000, options: ["Allow once", "Deny"], deny: 1, scopes: ["once", "task", "timed"])
    static let medium = InboxAsk(type: "approval", risk: 1, category: "exec", expires: 2_000_000_000, options: ["Allow once", "Deny"], deny: 1, scopes: ["once", "task"])
    static let high = InboxAsk(type: "approval", risk: 2, category: "delete", expires: 2_000_000_000, options: ["Allow once", "Deny"], deny: 1)
    static let p0 = InboxAsk(type: "approval", risk: 0, kind: "p0raw", expires: 2_000_000_000, options: ["Allow once", "Deny"], deny: 1, scopes: ["once", "task"])

    @Test func remoteSurfacesMayOnlyDenyHighRisk() {
        for s in InboxSurface.allCases where s.isRemote {
            for a in [Self.high, Self.p0] {
                let x = InboxPolicy.actions(a, on: s)
                #expect(!x.canAllow && x.opensApp && x.canDeny && x.scopes.isEmpty, "\(s)")
                // Even if a caller tried: refused by the same rule the Inbox applies.
                let r = InboxPolicy.judge(a, InboxAnswer(choice: 0, hold: true, via: s.rawValue), now: 1)
                #expect(r == .failure(InboxRefusal(InboxReason.remoteSurface)), "\(s)")
                #expect((try? InboxPolicy.judge(a, InboxAnswer(choice: 1, via: s.rawValue), now: 1).get())?.state == "denied")
            }
            for a in [Self.low, Self.medium] {
                let x = InboxPolicy.actions(a, on: s)
                #expect(x.canAllow && !x.allowNeedsHold && x.scopes == ["once"] && !x.opensApp)
                #expect(InboxPolicy.judge(a, InboxAnswer(choice: 0, scope: "task", via: s.rawValue), now: 1) == .failure(InboxRefusal(InboxReason.scopeNotAllowed)))
            }
        }
    }

    @Test func inTheAppHighRiskNeedsTheHoldAndOnlyOnce() {
        let x = InboxPolicy.actions(Self.high, on: .app)
        #expect(x.canAllow && x.allowNeedsHold && x.scopes == ["once"])
        #expect(InboxPolicy.judge(Self.high, InboxAnswer(choice: 0, via: "app"), now: 1) == .failure(InboxRefusal(InboxReason.needsHold)))
        #expect((try? InboxPolicy.judge(Self.high, InboxAnswer(choice: 0, hold: true, via: "app"), now: 1).get())?.state == "allowed")
        #expect(InboxPolicy.actions(Self.medium, on: .app).scopes == ["once", "task"])
        #expect(InboxPolicy.actions(Self.p0, on: .app).scopes == ["once"])
        // A surface the contract does not name counts as remote.
        #expect(InboxPolicy.isRemote(via: "car-display") && !InboxPolicy.isRemote(via: "app") && !InboxPolicy.isRemote(via: nil))
    }

    @Test func freeTextIsClippedAtACharacterBoundary() {
        #expect(InboxPolicy.clip("abcdef", bytes: 4) == "abcd")
        #expect(InboxPolicy.clip("中文好", bytes: 7) == "中文")
        #expect(InboxPolicy.clip("ok", bytes: 10) == "ok")
    }
}

extension Result where Success == InboxVerdict, Failure == InboxRefusal {
    static func == (l: Self, r: Self) -> Bool {
        switch (l, r) { case (.failure(let a), .failure(let b)): a == b; case (.success(let a), .success(let b)): a == b; default: false }
    }
}

// MARK: Mapping

@Suite struct InboxMappingTests {
    let texts = InboxTexts()

    @Test func agentAndHostMakeTheLabel() {
        #expect(InboxMapping.agentLabel(agent: "Claude Code", app: "claude-code", host: "ink-mac") == "Claude Code · ink-mac")
        #expect(InboxMapping.agentLabel(agent: nil, app: "anet-one", host: nil) == "ANet One")
        #expect(InboxMapping.agentLabel(agent: " ", app: nil, host: "ink-mac") == "ink-mac")
        #expect(InboxMapping.agentLabel(agent: nil, app: nil, host: nil) == nil)
    }

    @Test func milestonesStepsWaitingAndResume() {
        var steps: [TaskStep] = []
        steps = InboxMapping.apply(InboxStatus(state: "running", ev: "started"), to: steps, texts: texts)
        #expect(steps.isEmpty)
        steps = InboxMapping.apply(InboxStatus(state: "running", step: "Build", n: 1, of: 3, ev: "milestone"), to: steps, texts: texts)
        steps = InboxMapping.apply(InboxStatus(state: "running", step: "Compile 40%", ev: "step"), to: steps, texts: texts)
        #expect(steps == [TaskStep(title: "Compile 40%", state: .running)])          // progress replaces the line, it adds none
        steps = InboxMapping.apply(InboxStatus(state: "running", step: "Test", n: 2, of: 3, ev: "milestone"), to: steps, texts: texts)
        #expect(steps.map(\.state) == [.done, .running] && steps.last?.title == "Test (2/3)")
        steps = InboxMapping.apply(InboxStatus(state: "waiting", ev: "waiting", ask: "a-1"), to: steps, texts: texts)
        #expect(steps.last == TaskStep(title: texts.waiting, state: .waiting))
        steps = InboxMapping.apply(InboxStatus(state: "running", ev: "resumed"), to: steps, texts: texts)
        #expect(!steps.contains { $0.title == texts.waiting })
        #expect(InboxMapping.finish(steps, state: .failed).last?.state == .failed)
        // A 1.0 status without ev: a milestone, or waiting when its state is waiting.
        #expect(InboxMapping.apply(InboxStatus(state: "running", step: "Deploy"), to: [], texts: texts) == [TaskStep(title: "Deploy", state: .running)])
    }

    @Test func requestsBecomeApprovalsOrQuestions() throws {
        let now = Date(timeIntervalSince1970: 1_796_800_300)
        let appr = InboxMessage(id: "a-1", kind: "ask", at: 1_796_800_200, text: "Run rm -rf build", replyTo: "t-1", agent: "Claude Code",
                                ask: InboxAsk(type: "approval", risk: 0, kind: "p0raw", category: "delete", expires: 1_796_800_500, options: ["Allow once", "Deny"], deny: 1,
                                              reason: "Deletes files", detail: "build/ (31 files)"))
        let rec = try #require(InboxMapping.approval(appr, id: "inba_k_a-1", taskID: "inbt_k_t-1", now: now))
        #expect(rec.risk == 2 && rec.kind == .p0raw && rec.state == .waiting && ApprovalPolicy.requiresHold(rec))
        #expect(ApprovalPayloadInfo.decode(rec.payload) == ApprovalPayloadInfo(category: "delete", detail: "build/ (31 files)", reason: "Deletes files", preview: nil))
        var q = appr; q.ask = InboxAsk(type: "choice", risk: 0, expires: 1_796_800_500, options: ["A", "B", "Skip"], deny: 2, form: "question", free: 200)
        #expect(InboxMapping.approval(q, id: "x", taskID: nil, now: now) == nil)
        var old = appr; old.ask?.expires = 1_796_800_000
        #expect(InboxMapping.approval(old, id: "x", taskID: nil, now: now)?.state == .expired)
        #expect(InboxMapping.presentation(priority: 0) == .silent && InboxMapping.presentation(priority: 1) == .normal && InboxMapping.presentation(priority: 2) == .timeSensitive)
    }
}

// MARK: Client against a fake Inbox

/// Records what the client asked to notify.
final class NoticeLog: InboxNotifying, @unchecked Sendable {
    private let lock = NSLock()
    private var _posted: [InboxNotice] = []
    private var _withdrawn: [String] = []
    var posted: [InboxNotice] { lock.withLock { _posted } }
    var withdrawn: [String] { lock.withLock { _withdrawn } }
    func post(_ n: InboxNotice) async { lock.withLock { _posted.append(n) } }
    func withdraw(refs: [String]) async { lock.withLock { _withdrawn += refs } }
}

@MainActor
struct InboxRig {
    let inbox: FakeInbox
    let client: InboxANetClient
    let center: InboxCenter
    let hub: CommandHub
    let vault: Vault
    let notices = NoticeLog()

    init(auth: Bool = true) throws {
        let now = Int64(Date().timeIntervalSince1970)
        inbox = FakeInbox(now: now)
        vault = try Vault(directory: tmpDir())
        client = InboxANetClient(store: try InboxVault(vault: vault), transport: inbox)
        center = InboxCenter(client: client)
        (hub, _) = try mkHub(SpyClient(), auth: auth, vault: vault)
        hub.inbox = center
        let h = hub
        center.onChange = { _ in h.reload() }
    }

    func pair() async throws {
        let c = center
        await client.configure(notifier: notices, notifyPolicy: { (true, false) }, onChange: { days in c.clientChanged(days) })
        try await center.pair(await inbox.pairText)
    }

    @discardableResult
    func sync() async -> InboxSyncReport {
        let r = await client.sync(deadline: Date().addingTimeInterval(30), background: false)
        center.reload(); hub.reload()
        return r
    }
}

@MainActor @Suite(.serialized) struct InboxClientTests {
    static let ask1 = InboxAsk(type: "approval", risk: 1, category: "exec", expires: Int64(Date().timeIntervalSince1970) + 600, options: ["Allow once", "Deny"], deny: 1,
                               scopes: ["once", "task", "timed"], reason: "Runs a command", detail: "npm test")
    static let askHigh = InboxAsk(type: "approval", risk: 2, category: "delete", expires: Int64(Date().timeIntervalSince1970) + 600, options: ["Allow once", "Deny"], deny: 1)
    static let question = InboxAsk(type: "choice", risk: 0, expires: Int64(Date().timeIntervalSince1970) + 600, options: ["Stable", "Pre-release", "Skip"], deny: 2,
                                   form: "question", free: 40)

    @Test func pairingDeclaresHelloAndAdoptsWhatIsAlreadyOpen() async throws {
        let rig = try InboxRig()
        let t = await rig.inbox.startTask(title: "Update the firmware version")
        await rig.inbox.ask(t, text: "Run npm test", ask: Self.ask1)       // before the phone joined: not queued for it
        try await rig.pair()
        #expect(await rig.inbox.phonePaired)
        let calls = await rig.inbox.calls.map { "\($0.0) \($0.1)" }
        #expect(calls.prefix(2) == ["inbox.pair/1 ", "inbox.query/1 hello"])
        #expect(rig.center.isPaired && rig.center.peers.first?.info?.contract == "1.2")
        // Seeded from `tasks` and `pending`.
        let key = InboxIDs.key(rig.inbox.aid)
        #expect(rig.hub.task(InboxRefs.task(key, t))?.title == "Update the firmware version")
        #expect(rig.hub.pending.map(\.kind) == [.approval])
        #expect(rig.notices.posted.isEmpty)        // what was open before pairing is not announced
    }

    @Test func aBadCodeIsRefusedAndNothingIsPaired() async throws {
        let rig = try InboxRig()
        var text = await rig.inbox.pairText
        text.code = "ZZZZZZZZZZ"
        await #expect(throws: InboxANetClient.PairError.refused("bad_proof")) { try await rig.center.pair(text) }
        #expect(!rig.center.isPaired)
        var old = await rig.inbox.pairText
        old.exp = 1
        await #expect(throws: InboxANetClient.PairError.expired) { try await rig.center.pair(old) }
    }

    @Test func aTaskStreamsMilestonesTextsAndItsResult() async throws {
        let rig = try InboxRig()
        try await rig.pair()
        let t = await rig.inbox.startTask(title: "Update the firmware version and run the tests")
        await rig.inbox.milestone(t, "Bump the version", n: 1, of: 3)
        await rig.inbox.milestone(t, "Compiling 40%", progress: true)
        await rig.inbox.say(t, "The version is now 0.6.0.")
        let r1 = await rig.sync()
        #expect(r1.applied == 4 && r1.errors.isEmpty)
        let ref = InboxRefs.task(InboxIDs.key(rig.inbox.aid), t)
        let task = try #require(rig.hub.task(ref))
        #expect(task.state == .running && task.agent == "Claude Code · ink-mac" && task.steps == [TaskStep(title: "Compiling 40%", state: .running)])
        await rig.inbox.milestone(t, "Run the host tests", n: 2, of: 3)
        await rig.inbox.finish(t, text: "Done: version 0.6.0, 21 host tests passed.")
        await rig.sync()
        let done = try #require(rig.hub.task(ref))
        #expect(done.state == .done && done.steps.allSatisfy { $0.state == .done })
        let lines = rig.center.conversation(ref)
        #expect(lines.map(\.kind) == [.step, .step, .agent, .step, .result])
        #expect(lines.last?.text == "Done: version 0.6.0, 21 host tests passed.")
        #expect(rig.notices.posted.map(\.kind) == [.message, .result])          // milestones never notify
        // A second sync returns nothing new (the cursor acknowledged it); re-applying is harmless anyway.
        let r3 = await rig.sync()
        #expect(r3.applied == 0)
        #expect(await rig.inbox.queued(for: rig.inbox.phoneAID) == 0)
    }

    @Test func approvalsJoinTheTrayAndTheInboxDecides() async throws {
        let rig = try InboxRig()
        try await rig.pair()
        let t = await rig.inbox.startTask(title: "Release")
        let a1 = await rig.inbox.ask(t, text: "Run npm test", ask: Self.ask1)
        let q = await rig.inbox.ask(t, text: "Which release channel?", ask: Self.question)
        let hi = await rig.inbox.ask(t, text: "Delete the build directory", ask: Self.askHigh)
        await rig.sync()
        let key = InboxIDs.key(rig.inbox.aid)
        let r1 = InboxRefs.request(key, a1, approval: true), rq = InboxRefs.request(key, q, approval: false), rh = InboxRefs.request(key, hi, approval: true)
        // Approvals (highest risk first), then the question, never auto-approved.
        #expect(rig.hub.pending.map(\.id) == [rh, r1, rq])
        #expect(rig.hub.pending.map(\.kind) == [.approval, .approval, .clarify])
        #expect(rig.hub.pending.first?.agent == "Claude Code · ink-mac")
        #expect(rig.notices.posted.map(\.kind) == [.approval, .question, .approvalHigh])
        #expect(rig.notices.posted.allSatisfy { $0.summary == nil })         // previews off: no request text on the lock screen
        // In the app: allowed once, and the Inbox records it.
        let o = await rig.hub.resolve(r1, .allow, scope: .once, channel: .inApp)
        #expect(o == .applied(.allowed))
        #expect(await rig.inbox.isOpen(a1) == false)
        #expect(await rig.inbox.answers.last == InboxAnswer(choice: 0, scope: "once", via: "app"))
        #expect(rig.vault.approvalState(r1) == .allowed)
        #expect(rig.notices.withdrawn.contains(r1))
        // High risk in the app goes with the hold, once.
        #expect(await rig.hub.resolve(rh, .allow, scope: .task, channel: .inApp) == .refused(.scopeNotAllowed))
        #expect(await rig.hub.resolve(rh, .allow, scope: .once, channel: .inApp) == .applied(.allowed))
        #expect(await rig.inbox.answers.last?.hold == true)
        #expect(rig.hub.pending.map(\.id) == [rq])
    }

    @Test func aRemoteSurfaceNeverAllowsHighRiskAndSendsNothing() async throws {
        let rig = try InboxRig()
        try await rig.pair()
        let hi = await rig.inbox.ask(nil, text: "Send the original note outside", ask: Self.askHigh)
        await rig.sync()
        let ref = InboxRefs.request(InboxIDs.key(rig.inbox.aid), hi, approval: true)
        let before = await rig.inbox.calls.count
        #expect(await rig.hub.resolve(ref, .allow, scope: .once, channel: .remoteSurface) == .refused(.needsHold))
        #expect(await rig.client.answer(ref, .allow(scope: "once", until: nil), surface: .notification, hold: true) == .refused(InboxReason.remoteSurface))
        #expect(await rig.inbox.calls.count == before)                      // nothing reached the Inbox
        #expect(await rig.inbox.isOpen(hi))
        // Deny is possible from anywhere.
        #expect(await rig.client.answer(ref, .decline, surface: .notification) == .accepted)
        #expect(await rig.inbox.answers.last == InboxAnswer(choice: 1, via: "notification"))
        #expect(rig.vault.approvalState(ref) == .denied)
    }

    @Test func aNotificationAllowsMediumRiskOnceWithVia() async throws {
        let rig = try InboxRig()
        try await rig.pair()
        let a = await rig.inbox.ask(nil, text: "Run npm test", ask: Self.ask1)
        await rig.sync()
        let ref = InboxRefs.request(InboxIDs.key(rig.inbox.aid), a, approval: true)
        #expect(await rig.client.answer(ref, .allow(scope: "task", until: nil), surface: .notification) == .refused(InboxReason.scopeNotAllowed))
        #expect(await rig.hub.resolve(ref, .allow, scope: .once, channel: .remoteSurface) == .applied(.allowed))
        #expect(await rig.inbox.answers.last == InboxAnswer(choice: 0, scope: "once", via: "notification"))
    }

    @Test func aTransportFailureIsNeverShownAsApplied() async throws {
        let rig = try InboxRig()
        try await rig.pair()
        let a = await rig.inbox.ask(nil, text: "Run npm test", ask: Self.ask1)
        await rig.sync()
        let ref = InboxRefs.request(InboxIDs.key(rig.inbox.aid), a, approval: true)
        await rig.inbox.drop(next: 1)
        #expect(await rig.hub.resolve(ref, .allow, scope: .once, channel: .inApp) == .refused(.unavailable))
        #expect(rig.vault.approvalState(ref) == .waiting)
        #expect(rig.hub.pending.map(\.id) == [ref])
        // A sync lost the same way costs nothing: the messages come again with the next one.
        let t = await rig.inbox.startTask(title: "Later")
        await rig.inbox.drop(next: 1)
        let lost = await rig.sync()
        #expect(lost.applied == 0 && lost.errors.count == 1)
        await rig.sync()
        #expect(rig.hub.task(InboxRefs.task(InboxIDs.key(rig.inbox.aid), t)) != nil)
    }

    @Test func theFirstAnswerWinsAndTheLoserSeesWhoDecided() async throws {
        let rig = try InboxRig()
        try await rig.pair()
        let t = await rig.inbox.startTask(title: "Deploy")
        let a = await rig.inbox.ask(t, text: "Deploy to staging", ask: Self.ask1)
        await rig.sync()
        let key = InboxIDs.key(rig.inbox.aid)
        let ref = InboxRefs.request(key, a, approval: true)
        await rig.inbox.answerFromOtherDevice(a, choice: 1, device: "AA74")     // the card denies first
        // The phone answers before its next sync: refused `closed`, and the record shows the card's decision.
        let o = await rig.hub.resolve(ref, .allow, scope: .once, channel: .inApp)
        #expect(o == .applied(.denied))
        #expect(rig.vault.approvalState(ref) == .denied)
        await rig.sync()                                                       // the close arrives too: applied once
        let lines = rig.center.conversation(InboxRefs.task(key, t)).filter { $0.kind == .answer }
        #expect(lines.count == 1 && lines[0].text == "Denied · on AA74")
        #expect(rig.store.request(ref)?.decidedBy == "AA74")
    }

    @Test func questionsTakeFreeTextChoicesAndSkip() async throws {
        let rig = try InboxRig()
        try await rig.pair()
        let t = await rig.inbox.startTask(title: "Release")
        let q = await rig.inbox.ask(t, text: "Which release channel?", ask: Self.question)
        let multi = InboxAsk(type: "choice", risk: 0, expires: Int64(Date().timeIntervalSince1970) + 600, options: ["Docs", "Tests", "Release", "Skip"], deny: 3,
                             form: "multi", multi: InboxRange(min: 1, max: 2))
        let m = await rig.inbox.ask(t, text: "What should I update?", ask: multi)
        let qs = InboxAsk(type: "choice", risk: 0, expires: Int64(Date().timeIntervalSince1970) + 600, options: ["Answer", "Skip"], deny: 1, form: "questions",
                          questions: [InboxQuestion(text: "Which channel?", header: "Channel", options: [InboxQOption(label: "Stable"), InboxQOption(label: "Beta")]),
                                      InboxQuestion(text: "Notes?", header: "Notes", free: 30)])
        let s = await rig.inbox.ask(t, text: "Two questions", ask: qs)
        await rig.sync()
        let key = InboxIDs.key(rig.inbox.aid)
        let rq = InboxRefs.request(key, q, approval: false), rm = InboxRefs.request(key, m, approval: false), rs = InboxRefs.request(key, s, approval: false)
        #expect(rig.center.questions.map(\.id).sorted() == [rq, rm, rs].sorted())
        // Free text longer than the request allows is clipped before it leaves.
        let long = String(repeating: "x", count: 60)
        #expect(await rig.center.answer(rq, .choose(choice: nil, choices: nil, text: long, values: nil)) == .accepted)
        #expect(await rig.inbox.answers.last?.text?.utf8.count == 40)
        #expect(await rig.center.answer(rm, .choose(choice: nil, choices: [0, 1, 2], text: nil, values: nil)) == .refused(InboxReason.badValues))
        #expect(await rig.center.answer(rm, .choose(choice: nil, choices: [0, 1], text: nil, values: nil)) == .accepted)
        #expect(await rig.center.answer(rs, .choose(choice: 0, choices: nil, text: nil, values: [["Beta"], ["Ship it"]])) == .accepted)
        #expect(rig.center.questions.isEmpty && !rig.hub.pending.contains { $0.kind == .clarify })
        let answers = rig.center.conversation(InboxRefs.task(key, t)).filter { $0.kind == .answer }.map(\.text)
        #expect(answers.count == 3 && answers[1].hasPrefix("Docs, Tests"))
        // Skip is the option that declines.
        let q2 = await rig.inbox.ask(t, text: "Anything else?", ask: Self.question)
        await rig.sync()
        #expect(await rig.center.answer(InboxRefs.request(key, q2, approval: false), .decline, surface: .notification) == .accepted)
        #expect(await rig.inbox.answers.last == InboxAnswer(choice: 2, via: "notification"))
    }

    @Test func theOwnerTalksToATaskAndCancelsIt() async throws {
        let rig = try InboxRig()
        try await rig.pair()
        let t = await rig.inbox.startTask(title: "Release")
        await rig.sync()
        let ref = InboxRefs.task(InboxIDs.key(rig.inbox.aid), t)
        #expect(await rig.center.say(ref, "Also update the release notes.") == .input)
        #expect(await rig.inbox.inputs(t) == ["Also update the release notes."])
        let mine = rig.center.conversation(ref).last
        #expect(mine?.kind == .owner && mine?.confirmed == true)
        await rig.inbox.drop(next: 1)
        #expect(await rig.center.say(ref, "Lost") == .unavailable)
        #expect(rig.center.conversation(ref).last?.confirmed == false)            // shown as not confirmed, never as delivered
        #expect(await rig.center.cancel(ref))
        #expect(rig.hub.task(ref)?.state == .cancelled)
        await rig.sync()
        #expect(rig.hub.task(ref)?.state == .cancelled)
        #expect(await rig.center.say(ref, "Next") == .followUp)                    // the task ended: a follow-up starts
    }

    @Test func anExpiredRequestLeavesTheTrayAndIsNotAnsweredLocally() async throws {
        let rig = try InboxRig()
        try await rig.pair()
        var short = Self.ask1
        short.expires = Int64(Date().timeIntervalSince1970) + 1
        let a = await rig.inbox.ask(nil, text: "Quick one", ask: short)
        await rig.sync()
        let ref = InboxRefs.request(InboxIDs.key(rig.inbox.aid), a, approval: true)
        #expect(rig.hub.pending.map(\.id) == [ref])
        try await Task.sleep(for: .milliseconds(1200))
        rig.hub.reload()
        #expect(rig.hub.pending.isEmpty)
        #expect(rig.vault.approvalState(ref) == .expired)
        #expect(await rig.inbox.answers.isEmpty)                                    // the hub never sends a deny for an Inbox request
    }

    @Test func withoutTheInboxSideAnInboxApprovalIsNeitherListedNorDecided() async throws {
        let rig = try InboxRig()
        try await rig.pair()
        let a = await rig.inbox.ask(nil, text: "Run npm test", ask: Self.ask1)
        await rig.sync()
        let ref = InboxRefs.request(InboxIDs.key(rig.inbox.aid), a, approval: true)
        rig.hub.inbox = nil
        rig.hub.reload()
        #expect(rig.hub.pending.isEmpty)
        #expect(await rig.hub.resolve(ref, .allow, scope: .once, channel: .inApp) == .refused(.unavailable))
        #expect(await rig.hub.resolve(ref, .deny, scope: .once, channel: .inApp) == .refused(.unavailable))
        #expect(rig.vault.approvalState(ref) == .waiting)
        #expect(await rig.inbox.isOpen(a))
    }

    // MARK: Adoption (4.3: ANet Local added the phone to the device group; no `inbox.pair/1`)

    @Test func adoptionSaysHelloAndTakesWhatIsOpenWithoutPairing() async throws {
        let rig = try InboxRig()
        _ = await rig.inbox.ask(nil, text: "Run npm test", ask: Self.ask1)                     // open before the phone joined
        await rig.inbox.addDevice(aid: rig.inbox.phoneAID, name: "iPhone", kind: "phone",
                                  features: ["ask", "result", "status", "task", "question", "multi", "pull"])
        let peer = try await rig.center.adopt(aid: rig.inbox.aid, name: "林的 MacBook Pro")
        #expect(peer.aid == rig.inbox.aid && peer.name == "林的 MacBook Pro")
        let ops = await rig.inbox.calls.map(\.1)
        #expect(!ops.contains("pair") && ops.first == "hello")
        #expect(rig.center.isPaired)
        rig.hub.reload()
        #expect(rig.hub.pending.count == 1)
    }

    @Test func aRefusedHelloGivesTheAdoptionUp() async throws {
        let rig = try InboxRig()                                                                 // the Inbox does not know the phone
        await #expect(throws: InboxANetClient.PairError.refused(InboxReason.notOwner)) {
            try await rig.center.adopt(aid: rig.inbox.aid, name: "ink-mac")
        }
        #expect(!rig.center.isPaired)
        #expect(rig.client.store.peers().isEmpty)
    }

    @Test func aHelloWithoutAnswerKeepsTheAdoptedInbox() async throws {
        let rig = try InboxRig()
        await rig.inbox.addDevice(aid: rig.inbox.phoneAID, name: "iPhone", kind: "phone", features: ["ask", "pull"])
        await rig.inbox.drop(next: 1)                                                            // `hello` times out
        let peer = try await rig.center.adopt(aid: rig.inbox.aid, name: "ink-mac")
        #expect(peer.lastError == "hello" && rig.center.isPaired)
        _ = await rig.inbox.ask(nil, text: "Run npm test", ask: Self.ask1)
        let r = await rig.sync()                                                                 // the next sync works without it
        #expect(r.applied >= 1)
    }

    @Test func removingAnInboxForgetsItsItems() async throws {
        let rig = try InboxRig()
        try await rig.pair()
        let t = await rig.inbox.startTask(title: "Release")
        _ = await rig.inbox.ask(t, text: "Run npm test", ask: Self.ask1)
        await rig.sync()
        #expect(!rig.hub.pending.isEmpty)
        await rig.center.remove(rig.inbox.aid)
        rig.hub.reload()
        #expect(!rig.center.isPaired && rig.hub.pending.isEmpty)
        #expect(rig.hub.task(InboxRefs.task(InboxIDs.key(rig.inbox.aid), t)) == nil)
    }

    @Test func previewsPutTheRequestTextInTheNoticeOnlyWhenSwitchedOn() async throws {
        let rig = try InboxRig()
        try await rig.pair()
        await rig.client.configure(notifyPolicy: { (true, true) })
        _ = await rig.inbox.ask(nil, text: "Run npm test", ask: Self.ask1)
        await rig.inbox.ask(nil, text: "Quiet one", ask: Self.ask1, pri: 0)
        await rig.client.configure(notifyPolicy: { (true, true) })
        await rig.sync()
        #expect(rig.notices.posted.map(\.summary) == ["Run npm test"])            // priority 0 is stored only
        await rig.client.configure(notifyPolicy: { (false, true) })               // switched off (or the app is in front)
        _ = await rig.inbox.ask(nil, text: "Another", ask: Self.ask1)
        await rig.sync()
        #expect(rig.notices.posted.count == 1)
    }
}

extension Vault {
    func approvalState(_ id: String) -> ApprovalRecord.State? { ((try? approval(id: id)) ?? nil)?.state }
}

extension InboxRig { var store: InboxVault { client.store } }
