import Foundation
import Testing
import Observation
import HiCore      // deliberately NOT @testable: only the public surface pinned by spec section 1.4 is visible

// WP0 acceptance 8.1 item 4. Every protocol requirement and public member of the frozen contract is assigned to a typed
// constant or called with its labels, so any later signature change fails to compile. Do not edit to make a change pass:
// change goes through docs/design/harness/requests-wp0.md.

private func pinNode<T: ANetNodeControl>(_: T.Type) {
    let _: (T) -> () async -> NodeStatus = T.status
    let _: KeyPath<T, AsyncStream<NodeStatus>> = \T.statusUpdates
    let _: (T) -> (URL, String?) async throws -> Void = T.configureHub
    let _: (T) -> () async throws -> OwnCard = T.ownCard
    let _: (T) -> (PairInvite) async throws -> PeerInfo = T.pair
    let _: (T) -> () async -> [PeerInfo] = T.peers
    let _: (T) -> (String) async throws -> Void = T.removePeer
    let _: (T) -> (InboundPolicyMode) async throws -> Void = T.setPolicy
    let _: (T) -> ((any InboundTaskSink)?) async -> Void = T.setSink
    let _: (T) -> (String, InboundResult) async throws -> Void = T.respond
    let _: (T) -> () async -> [String] = T.unrespondedInbound
    let _: (T) -> (DrainReason, Deadline) async -> DrainReport = T.drain
    let _: (T) -> () async throws -> Void = T.forgetHub
    // labels
    _ = { (n: T) async throws in
        try await n.configureHub(URL(fileURLWithPath: "/"), expectedHubAID: nil)
        try await n.respond(to: "x", .done(text: ""))
        try await n.removePeer(aid: "x")
        _ = await n.drain(reason: .manual, deadline: .none)
    }
}

private func pinSink<T: InboundTaskSink>(_: T.Type) {
    let _: (T) -> (InboundTask) async throws -> Void = T.accept
}

private func pinEngine<T: HarnessEngine>(_: T.Type) {
    let _: (T) -> () async -> Void = T.recover
    let _: (T) -> (HarnessInput) async throws -> HarnessRunID = T.submit
    let _: (T) -> (WakeReason, Deadline) async -> WakeReport = T.wake
    let _: (T) -> () async -> Void = T.quiesce
    let _: (T) -> (String, Bool, ApprovalRecord.Scope) async -> Void = T.deliverApproval
    let _: (T) -> (HarnessRunID) async -> Void = T.abort
    let _: (T) -> (String) async -> HarnessOutcome? = T.outcome
    let _: KeyPath<T, AsyncStream<HarnessEvent>> = \T.events
    _ = { (e: T) async throws in
        await e.deliverApproval(approvalID: "a", allow: true, scope: .once)
        _ = await e.outcome(for: "r")
        _ = await e.wake(.launch, deadline: .none)
        _ = await e.nextWake as Date?
    }
}

private func pinObserver<T: ApprovalDecisionObserver>(_: T.Type) {
    let _: (T) -> (String, Bool, ApprovalRecord.Scope) async -> Void = T.approvalDecided
    _ = { (o: T) async in await o.approvalDecided(id: "a", allow: true, scope: .once) }
}

@Suite struct ContractFreezeTests {
    @Test func protocolsAndTypesArePinned() async throws {
        pinNode(FakeNodeControl.self); pinSink(NodeFakesTests.Sink.self); pinEngine(FakeHarnessEngine.self); pinObserver(ApprovalHooksTests.Obs.self)

        // Value types: keypaths pin names and types.
        let _: [PartialKeyPath<NodeStatus>] = [\NodeStatus.aid as KeyPath<NodeStatus, String?>, \NodeStatus.hubURL as KeyPath<NodeStatus, URL?>,
            \NodeStatus.hubAID as KeyPath<NodeStatus, String?>, \NodeStatus.state as KeyPath<NodeStatus, NodeState>,
            \NodeStatus.lastPollAt as KeyPath<NodeStatus, Date?>, \NodeStatus.lastNoticeAt as KeyPath<NodeStatus, Date?>,
            \NodeStatus.keysValidThrough as KeyPath<NodeStatus, Date?>, \NodeStatus.outboxPending as KeyPath<NodeStatus, Int>,
            \NodeStatus.inboundHeld as KeyPath<NodeStatus, Int>, \NodeStatus.policy as KeyPath<NodeStatus, InboundPolicyMode>,
            \NodeStatus.clockOffsetMs as KeyPath<NodeStatus, Int?>]
        let _: [PartialKeyPath<PeerInfo>] = [\PeerInfo.id as KeyPath<PeerInfo, String>, \PeerInfo.aid as KeyPath<PeerInfo, String>,
            \PeerInfo.name as KeyPath<PeerInfo, String>, \PeerInfo.role as KeyPath<PeerInfo, PeerRole>,
            \PeerInfo.pairing as KeyPath<PeerInfo, PairingState>, \PeerInfo.addedAt as KeyPath<PeerInfo, Date>, \PeerInfo.lastSeenAt as KeyPath<PeerInfo, Date?>]
        let _: [PartialKeyPath<PairInvite>] = [\PairInvite.peerAID as KeyPath<PairInvite, String>, \PairInvite.hubURL as KeyPath<PairInvite, URL>,
            \PairInvite.hubAID as KeyPath<PairInvite, String?>, \PairInvite.name as KeyPath<PairInvite, String?>, \PairInvite.uri as KeyPath<PairInvite, String>]
        let _: (String) throws -> PairInvite = PairInvite.parse
        let _: [PartialKeyPath<OwnCard>] = [\OwnCard.aid as KeyPath<OwnCard, String>, \OwnCard.hubURL as KeyPath<OwnCard, URL>, \OwnCard.hubAID as KeyPath<OwnCard, String>,
            \OwnCard.name as KeyPath<OwnCard, String>, \OwnCard.uri as KeyPath<OwnCard, String>, \OwnCard.trustCommand as KeyPath<OwnCard, String>,
            \OwnCard.admitCommand as KeyPath<OwnCard, String>]
        let _: [PartialKeyPath<InboundTask>] = [\InboundTask.id as KeyPath<InboundTask, String>, \InboundTask.fromAID as KeyPath<InboundTask, String>,
            \InboundTask.fromName as KeyPath<InboundTask, String>, \InboundTask.role as KeyPath<InboundTask, PeerRole>,
            \InboundTask.text as KeyPath<InboundTask, String>, \InboundTask.receivedAt as KeyPath<InboundTask, Date>]
        let _: [PartialKeyPath<DrainReport>] = [\DrainReport.fetched as KeyPath<DrainReport, Int>, \DrainReport.opened as KeyPath<DrainReport, Int>,
            \DrainReport.acked as KeyPath<DrainReport, Int>, \DrainReport.refused as KeyPath<DrainReport, Int>, \DrainReport.held as KeyPath<DrainReport, Int>,
            \DrainReport.tasksReceived as KeyPath<DrainReport, Int>, \DrainReport.errors as KeyPath<DrainReport, [String]>,
            \DrainReport.finishedCleanly as KeyPath<DrainReport, Bool>]
        let _: (TimeInterval) -> Deadline = Deadline.after
        let d: Deadline = .none; let _: Date = d.at; let _: TimeInterval = d.remaining
        let _: [PartialKeyPath<HarnessInput>] = [\HarnessInput.requestID as KeyPath<HarnessInput, String>, \HarnessInput.origin as KeyPath<HarnessInput, HarnessOrigin>,
            \HarnessInput.text as KeyPath<HarnessInput, String>, \HarnessInput.trustCap as KeyPath<HarnessInput, Int>, \HarnessInput.tainted as KeyPath<HarnessInput, Bool>]
        let _: KeyPath<HarnessRunID, String> = \HarnessRunID.raw
        let _: [PartialKeyPath<WakeReport>] = [\WakeReport.ranTurns as KeyPath<WakeReport, Int>, \WakeReport.finishedRuns as KeyPath<WakeReport, Int>,
            \WakeReport.stillParked as KeyPath<WakeReport, Int>, \WakeReport.nextWake as KeyPath<WakeReport, Date?>, \WakeReport.stoppedByDeadline as KeyPath<WakeReport, Bool>]
        let _: [PartialKeyPath<ResidencyStatus>] = [\ResidencyStatus.phase as KeyPath<ResidencyStatus, HarnessPhase>,
            \ResidencyStatus.lastDrainAt as KeyPath<ResidencyStatus, Date?>, \ResidencyStatus.lastDrainReport as KeyPath<ResidencyStatus, DrainReport?>,
            \ResidencyStatus.backgroundRefreshAvailable as KeyPath<ResidencyStatus, Bool>, \ResidencyStatus.protectedDataAvailable as KeyPath<ResidencyStatus, Bool>]
        let _: [Double] = [HarnessSchedule.refreshEarliest, HarnessSchedule.emptyDrainBackoffCap, HarnessSchedule.refillFloor, HarnessSchedule.graceBudget]
        let _: Int = HarnessSchedule.processingBacklogThreshold
        let _: [Double] = [PollSchedule.active, PollSchedule.idle, PollSchedule.minimum]

        // Enums: exhaustive switches fail to compile when a case is added or renamed, constructors pin payload labels.
        func role(_ r: PeerRole) -> Int { switch r { case .owner: 0; case .trust: 1; case .allow: 2; case .deny: 3 } }
        func policy(_ r: InboundPolicyMode) -> Int { switch r { case .closed: 0; case .approve: 1 } }
        func pairing(_ r: PairingState) -> Int { switch r { case .invited: 0; case .awaitingTrust: 1; case .active: 2; case .refused: 3 } }
        func join(_ r: JoinStep) -> Int { switch r { case .pinHub: 0; case .probe: 1; case .solvePow: 2; case .register: 3; case .publishKeys: 4 } }
        func nodeState(_ s: NodeState) -> Int {
            switch s { case .notSetUp: 0; case .joining(let j): join(j); case .awaitingAdmission: 1; case .ready: 2
            case .offline(since: let d): d.hashValue; case .clockSkew(seconds: let n): n; case .failed(code: let c): c.count }
        }
        func result(_ r: InboundResult) -> String {
            switch r { case .done(text: let t): t; case .failed(reason: let t): t; case .needsInput(question: let t): t; case .rejected(reason: let t): t }
        }
        func drainReason(_ r: DrainReason) -> Int { switch r { case .launch, .foreground, .grace, .refresh, .processing, .continued, .intent, .manual: 0 } }
        func origin(_ o: HarnessOrigin) -> Int { switch o { case .user, .wake, .share, .intent: 0; case .peer(aid: let a, role: let r): a.count + role(r) } }
        func outcome(_ o: HarnessOutcome) -> String {
            switch o { case .done(text: let t): t; case .failed(reason: let t): t; case .needsInput(question: let t): t; case .parked(approvalID: let t): t }
        }
        func event(_ e: HarnessEvent) -> Int {
            switch e {
            case .runStarted(let r, requestID: let q): r.raw.count + q.count
            case .progress(let r, done: let a, planned: let b): r.raw.count + a + b
            case .toolStarted(let r, name: let n): r.raw.count + n.count
            case .parked(let r, approvalID: let a): r.raw.count + a.count
            case .runEnded(let r, requestID: let q, let o): r.raw.count + q.count + outcome(o).count
            }
        }
        func phase(_ p: HarnessPhase) -> Int { switch p { case .foreground, .grace, .continued, .refresh, .processing, .intent, .suspended: 0 } }
        func wake(_ p: WakeReason) -> Int { switch p { case .launch, .foreground, .refresh, .processing, .continued, .intent, .notification, .schedule: 0 } }
        func delivery(_ d: DeliveryState) -> Int { switch d { case .handedToHub: 0; case .delivered: 1; case .refused(reason: let r): r.count } }
        func anetEvent(_ e: ANetEvent) -> Int {
            switch e {
            case .step(taskID: let a, title: let b, state: let s): a.count + b.count + (s == .done ? 1 : 0)
            case .approvalRequested(let a): a.id.count
            case .finished(taskID: let a, resultMemoryID: let m): a.count + (m?.count ?? 0)
            case .failed(taskID: let a, reason: let b): a.count + b.count
            case .inbound(let t): t.id.count
            case .delivery(taskID: let a, let d): a.count + delivery(d)
            }
        }
        func state(_ s: NodeState) -> Int { nodeState(s) }
        _ = (role, policy, pairing, nodeState, result, drainReason, origin, event, phase, wake, anetEvent, state)

        // Raw values frozen where they are persisted or logged.
        #expect(PeerRole.owner.rawValue == "owner" && InboundPolicyMode.approve.rawValue == "approve" && PairingState.awaitingTrust.rawValue == "awaitingTrust")
        #expect(DrainReason.intent.rawValue == "intent" && WakeReason.notification.rawValue == "notification" && HarnessPhase.suspended.rawValue == "suspended")
    }
}

// Doc 31 section 7.2 (revision 2): the cards contract shared by cards-core and cards-home. Pinned the same way.
@MainActor private func pinCardStore<T: CardStore>(_: T.Type) {
    let _: KeyPath<T, [HiCard]> = \T.today
    let _: KeyPath<T, [CardDay]> = \T.days
    let _: KeyPath<T, Int> = \T.attemptsToday
    let _: KeyPath<T, Int> = \T.dailyCap
    let _: KeyPath<T, CardAvailability> = \T.availability
    let _: KeyPath<T, Bool> = \T.needsPrivacyNote
    let _: KeyPath<T, Bool> = \T.canPaint
    // Labels and arity (unapplied references to main-actor methods are not sendable, so they are called in a closure).
    let calls: @MainActor (T) -> Void = { s in s.paintAgain("card_x"); s.remove("card_x"); s.restore("card_x"); s.privacyNoteShown() }
    _ = calls
}

@MainActor @Observable private final class PinCardStore: CardStore {
    var today: [HiCard] = []
    var days: [CardDay] = []
    var attemptsToday = 0
    var dailyCap = 6
    var availability: CardAvailability = .ready
    var needsPrivacyNote = false
    func paintAgain(_ id: String) {}
    func remove(_ id: String) {}
    func restore(_ id: String) {}
    func privacyNoteShown() {}
}

@Suite struct CardContractFreezeTests {
    @MainActor @Test func cardContractsArePinned() {
        pinCardStore(PinCardStore.self)
        func kind(_ k: CardKind) -> Int { switch k { case .remind: 0; case .talk: 1; case .idea: 2; case .note: 3 } }
        func palette(_ p: CardPalette) -> Int { switch p { case .dawn: 0; case .honey: 1; case .sage: 2; case .harbor: 3; case .dusk: 4; case .rose: 5; case .ink: 6; case .autumn: 7 } }
        func state(_ s: CardState) -> Int { switch s { case .painting: 0; case .ready: 1; case .failed: 2 } }
        func availability(_ a: CardAvailability) -> Int {
            switch a { case .ready: 0; case .off: 1; case .needsCloud: 2; case .noKey: 3; case .keyRejected: 4; case .locked: 5; case .cap: 6 }
        }
        func target(_ t: CardTarget) -> String { switch t { case .entry(let s): s; case .chat(let s): s; case .run(let s): s } }
        _ = (kind, palette, state, availability, target)
        #expect(CardKind.allCases.map(\.rawValue) == ["remind", "talk", "idea", "note"])
        #expect(CardPalette.allCases.map(\.rawValue) == ["dawn", "honey", "sage", "harbor", "dusk", "rose", "ink", "autumn"])
        #expect([CardState.painting, .ready, .failed].map(\.rawValue) == ["painting", "ready", "failed"])
        #expect(CardAvailability.allCases.map(\.rawValue) == ["ready", "off", "needsCloud", "noKey", "keyRejected", "locked", "cap"])

        let now = Date(timeIntervalSince1970: 0)
        let card = HiCard(id: "card_0", itemID: "chat_1", title: "Afternoon tea", kind: .talk, palette: .rose, state: .ready, imageURL: nil, createdAt: now)
        let _: [PartialKeyPath<HiCard>] = [\HiCard.id as KeyPath<HiCard, String>, \HiCard.itemID as KeyPath<HiCard, String>,
            \HiCard.title as KeyPath<HiCard, String>, \HiCard.kind as KeyPath<HiCard, CardKind>, \HiCard.palette as KeyPath<HiCard, CardPalette>,
            \HiCard.state as KeyPath<HiCard, CardState>, \HiCard.imageURL as KeyPath<HiCard, URL?>, \HiCard.createdAt as KeyPath<HiCard, Date>,
            \HiCard.target as KeyPath<HiCard, CardTarget>]
        #expect(card.target == .chat("chat_1"))
        #expect(HiCard(id: "c", itemID: "loc_1", title: "t", kind: .talk, palette: .ink, state: .painting, imageURL: nil, createdAt: now).target == .run("loc_1"))
        #expect(HiCard(id: "c", itemID: "mem_chat_1", title: "t", kind: .talk, palette: .ink, state: .failed, imageURL: nil, createdAt: now).target == .entry("mem_chat_1"))
        let day = CardDay(id: "1970-01-01", date: now, cards: [card])
        let _: [PartialKeyPath<CardDay>] = [\CardDay.id as KeyPath<CardDay, String>, \CardDay.date as KeyPath<CardDay, Date>, \CardDay.cards as KeyPath<CardDay, [HiCard]>]
        #expect(day.cards.count == 1)

        let holder: CardStores = CardStores.shared
        let _: ReferenceWritableKeyPath<CardStores, (any CardStore)?> = \CardStores.current
        _ = (holder, CardStores())
        #expect(PinCardStore().canPaint)
    }
}
