import Foundation
import Testing
import HiCore
import UserNotifications
@testable import ANetHi

// Phase 4 items 4.1 and 4.2 in the app: every wake pulls what the paired ANet Inboxes queued (a content-free push wake is one of them),
// and the notifications follow the remote-surface rule: their categories never offer Allow for high risk. Item 4.4: an Inbox's own wake
// call asks for that sync and nothing else, within the same limits.

/// Records the syncs the runtime asks for. `during` runs inside a sync (a wake that arrives while the sync's calls drain the mailbox).
private final class SpyInbox: InboxPulling, @unchecked Sendable {
    let paired: Bool
    let applied: Int
    private let lock = NSLock()
    private var _calls: [(deadline: Date, background: Bool, only: Set<String>?)] = []
    var during: (@Sendable (Int) -> Void)?
    init(paired: Bool = true, applied: Int = 2) { self.paired = paired; self.applied = applied }
    var isPaired: Bool { paired }
    var calls: [(deadline: Date, background: Bool, only: Set<String>?)] { lock.withLock { _calls } }
    func sync(deadline: Date, background: Bool, only: Set<String>?) async -> InboxSyncReport {
        let n = lock.withLock { _calls.append((deadline, background, only)); return _calls.count }
        during?(n)
        var r = InboxSyncReport()
        r.inboxes = 1; r.applied = applied; r.notified = applied > 0 ? 1 : 0
        return r
    }
}

/// A clock the tests move.
private nonisolated final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var t = Date()
    var now: Date { lock.withLock { t } }
    func advance(_ s: TimeInterval) { lock.withLock { t = t.addingTimeInterval(s) } }
}

private struct InboxRig {
    let rt: HarnessRuntime
    let settings: HarnessSettings
    let node: FakeNodeControl
    let notifier: RecordingNotifier
    let clock: TestClock
}

@MainActor
private func rig(inbox: SpyInbox, nodePaired: Bool = false, remind: Bool = false) -> InboxRig {
    let s = HarnessSettings(defaults: UserDefaults(suiteName: "harness.inbox.\(UUID().uuidString)")!)
    s.enabled = true
    s.remind = remind
    let node = FakeNodeControl(status: NodeStatus(aid: DebugHarnessParts.ownerAID, state: .ready), peers: DebugHarnessParts.peers(paired: nodePaired))
    let clock = TestClock(), notifier = RecordingNotifier()
    var env = RuntimeEnvironment.neutral
    env.now = { clock.now }
    let rt = HarnessRuntime(node: node, engine: FakeHarnessEngine(), scheduler: RecordingScheduler(), notifier: notifier, env: env,
                            settings: s, inbox: inbox)
    return InboxRig(rt: rt, settings: s, node: node, notifier: notifier, clock: clock)
}

@MainActor
private func runtime(inbox: SpyInbox, nodePaired: Bool = false) -> (HarnessRuntime, HarnessSettings) {
    let r = rig(inbox: inbox, nodePaired: nodePaired)
    return (r.rt, r.settings)
}

private nonisolated let inboxA = "bafyreih4w3kq2mqn7xg5rj6tqzv3yb2lq4c7a5xk3ufdm6s2ov5hpe4ziy"
private nonisolated let inboxB = "bafyreidm3c7aqp2tq5x4lwn6hy2gk7m4zr5ub3vj6sefa2wqk6ul7xcnde"

@Suite @MainActor struct InboxRuntimeTests {
    @Test func aPairedInboxAloneKeepsThePhoneAwakeAndIsSyncedInTheBackground() async {
        let inbox = SpyInbox()
        let (rt, settings) = runtime(inbox: inbox)
        let s = await rt.wake(reason: .refresh, deadline: .after(30))
        #expect(s.skip == nil)
        #expect(settings.pairedCache)                               // a background refresh stays scheduled
        #expect(inbox.calls.count == 1 && inbox.calls[0].background)
        #expect(inbox.calls[0].deadline.timeIntervalSinceNow <= 27.1)   // inside the wake's budget
        #expect(s.inbox?.applied == 2 && s.mailFound && s.notified)
    }

    @Test func aPushWakeSyncsLikeAnyOtherWake() async {
        // Item 4.4 delivers a content-free push; `PushWakeHost` turns it into `wake(.notification)`, which syncs here.
        let inbox = SpyInbox()
        let (rt, _) = runtime(inbox: inbox)
        _ = await rt.wake(reason: .notification, deadline: .after(25))
        #expect(inbox.calls.count == 1 && inbox.calls[0].background)
    }

    @Test func foregroundPollsAreSpacedAndGraceDoesNotSync() async {
        let inbox = SpyInbox()
        let (rt, _) = runtime(inbox: inbox)
        _ = await rt.wake(reason: .foreground, deadline: .none)
        _ = await rt.poll()
        _ = await rt.poll()
        #expect(inbox.calls.count == 1 && !inbox.calls[0].background)
        #expect(inbox.calls[0].deadline.timeIntervalSinceNow <= HarnessRuntime.inboxWakeWindow)
        _ = await rt.grace(deadline: .after(20))
        #expect(inbox.calls.count == 1)
    }

    @Test func anInboxWakeAsksForTheSyncAndNothingElse() async {
        // A refresh wake whose drain held only a wake: the sync runs and answers it; no reminder, no mail, no task.
        let inbox = SpyInbox(applied: 0)
        let r = rig(inbox: inbox, remind: true)
        r.node.queueInboxWake(from: inboxA, n: 7)
        let s = await r.rt.wake(reason: .refresh, deadline: .after(30))
        #expect(s.drain?.inboxWakes == 1 && s.drain?.tasksReceived == 0)
        #expect(inbox.calls.count == 1 && inbox.calls[0].only == nil && inbox.calls[0].background)
        #expect(s.inboxWakes == 1)
        #expect(!s.mailFound && !s.notified)
        #expect(r.notifier.waiting.isEmpty && r.notifier.approvals == 0)
        #expect(r.settings.emptyDrains == 1)                           // a wake alone is no mail: the refresh backoff counts it as empty
        #expect(await r.node.takeInboxWakes().isEmpty)
    }

    @Test func aWakeThatArrivesDuringTheSyncGetsOnePassOfThatInboxInTheSameWindow() async {
        let inbox = SpyInbox()
        let r = rig(inbox: inbox)
        let node = r.node
        inbox.during = { n in if n == 1 { node.receiveInboxWake(from: inboxB, n: 2) } }
        let s = await r.rt.wake(reason: .notification, deadline: .after(30))
        #expect(inbox.calls.count == 2)
        #expect(inbox.calls[1].only == [inboxB])
        #expect(inbox.calls[1].deadline == inbox.calls[0].deadline)       // the same window: the per-wake budget is not extended
        #expect(inbox.calls[0].deadline.timeIntervalSinceNow <= HarnessRuntime.inboxWakeWindow)
        #expect(s.inboxWakes == 1 && s.inbox?.applied == 4)
    }

    @Test func withoutTimeForAnotherPassALateWakeWaitsForTheNextSync() async {
        let inbox = SpyInbox()
        let r = rig(inbox: inbox)
        let node = r.node, clock = r.clock
        // The sync used up the window: less than `inboxPassMinimum` is left when the wake comes in.
        inbox.during = { n in if n == 1 { node.receiveInboxWake(from: inboxB, n: 5); clock.advance(HarnessRuntime.inboxWakeWindow - 2) } }
        let first = await r.rt.wake(reason: .refresh, deadline: .after(30))
        #expect(inbox.calls.count == 1 && first.inboxWakes == 0)
        let second = await r.rt.wake(reason: .refresh, deadline: .after(30))
        #expect(inbox.calls.count == 2 && inbox.calls[1].only == nil)
        #expect(second.inboxWakes == 1)
    }

    @Test func theForegroundKeepsItsSpacingForWakes() async {
        let inbox = SpyInbox()
        let r = rig(inbox: inbox)
        let node = r.node
        inbox.during = { n in if n == 1 { node.receiveInboxWake(from: inboxA, n: 3) } }
        _ = await r.rt.wake(reason: .foreground, deadline: .none)
        #expect(inbox.calls.count == 1)                                  // no second pass in the foreground
        r.node.queueInboxWake(from: inboxA, n: 4)
        _ = await r.rt.poll()
        #expect(inbox.calls.count == 1)                                  // inside the 6 s spacing: the wakes wait
        r.clock.advance(HarnessRuntime.inboxPollSpacing + 0.5)
        let s = await r.rt.poll()
        #expect(inbox.calls.count == 2 && !inbox.calls[1].background && inbox.calls[1].only == nil)
        #expect(s.inboxWakes == 1)
    }

    @Test func aWakeInGraceIsAnsweredByTheNextSync() async {
        let inbox = SpyInbox()
        let r = rig(inbox: inbox)
        r.node.queueInboxWake(from: inboxA, n: 1)
        _ = await r.rt.grace(deadline: .after(20))
        #expect(inbox.calls.isEmpty)
        let s = await r.rt.wake(reason: .notification, deadline: .after(25))
        #expect(inbox.calls.count == 1 && s.inboxWakes == 1)
    }

    @Test func aWakeNeverExceedsTheWakesBudget() async {
        // A wake with little time left syncs within it, and leaves no room for a second pass.
        let inbox = SpyInbox()
        let r = rig(inbox: inbox)
        let node = r.node
        inbox.during = { n in if n == 1 { node.receiveInboxWake(from: inboxB, n: 2) } }
        let started = Date()
        _ = await r.rt.wake(reason: .notification, deadline: .after(8))
        #expect(inbox.calls.count == 1)
        #expect(inbox.calls[0].deadline.timeIntervalSince(started) <= 8)
    }

    @Test func withAnInboxTheReminderIsTheInboxNoticeAlone() async {
        // Silent wakes only while an Inbox is paired (`PushCenter.topics`): the wake's sync posts the Inbox's own notice, and the runtime
        // adds no generic one, whether iOS or the relay woke the phone.
        for reason in [WakeReason.refresh, .notification] {
            let inbox = SpyInbox(applied: 1)
            let r = rig(inbox: inbox, remind: true)
            r.node.queueInboxWake(from: inboxA, n: 1)
            let s = await r.rt.wake(reason: reason, deadline: .after(30))
            #expect(s.inbox?.notified == 1 && s.notified)
            #expect(r.notifier.waiting.isEmpty && r.notifier.approvals == 0)
        }
    }

    @Test func withoutAPairedInboxNothingIsSynced() async {
        let inbox = SpyInbox(paired: false)
        let (rt, _) = runtime(inbox: inbox, nodePaired: true)
        _ = await rt.wake(reason: .refresh, deadline: .after(30))
        #expect(inbox.calls.isEmpty)
        let (rt2, _) = runtime(inbox: SpyInbox(paired: false))
        #expect(await rt2.wake(reason: .refresh, deadline: .after(30)).skip == .unpaired)
    }
}

@Suite struct InboxNotificationTests {
    static func notice(_ kind: InboxNotice.Kind, risk: Int = 1, text: Bool = false) -> InboxNotice {
        InboxNotice(ref: "inba_k_a-1", kind: kind, agent: "Claude Code · ink-mac", risk: risk, urgent: false, summary: nil, acceptsText: text)
    }

    @Test func highRiskNeverOffersAllow() {
        let cats = Dictionary(uniqueKeysWithValues: InboxNotifier.categories().map { ($0.identifier, $0.actions.map(\.identifier)) })
        #expect(cats[InboxNotifier.Category.approval] == [InboxNotifier.Action.allow, InboxNotifier.Action.deny])
        #expect(cats[InboxNotifier.Category.approvalHigh] == [InboxNotifier.Action.deny])
        #expect(cats.filter { $0.value.contains(InboxNotifier.Action.allow) }.keys.sorted() == [InboxNotifier.Category.approval])
        #expect(InboxNotifier.category(Self.notice(.approvalHigh, risk: 2)) == InboxNotifier.Category.approvalHigh)
        #expect(InboxNotifier.category(Self.notice(.approval, risk: 2)) == InboxNotifier.Category.approvalHigh)
        // ANet Hi 0.3.1 (design "Audible push" 4.3.6): Allow only with previews on and the whole request shown, as for a ring.
        #expect(InboxNotifier.category(Self.notice(.approval)) == InboxNotifier.Category.approvalHigh)
        var whole = Self.notice(.approval); whole.summary = "Bash: npm test"; whole.complete = true
        #expect(InboxNotifier.category(whole) == InboxNotifier.Category.approval)
        #expect(InboxNotifier.category(Self.notice(.question, text: true)) == InboxNotifier.Category.questionText)
        #expect(InboxNotifier.category(Self.notice(.result)) == InboxNotifier.Category.task)
    }

    @Test func answeringActionsNeedTheDeviceUnlocked() {
        for c in InboxNotifier.categories() {
            for a in c.actions { #expect(a.options.contains(.authenticationRequired), "\(a.identifier)") }
        }
    }

    @Test func theTextIsGeneric() {
        for k in [InboxNotice.Kind.approval, .approvalHigh, .question, .result, .message] {
            let body = InboxNotifier.body(Self.notice(k))
            #expect(!body.contains("Claude") && !body.contains("ink-mac") && !body.isEmpty)
        }
    }

    @Test func inboxNoticesAreNotShownInTheForeground() {
        #expect(ForegroundNotice.classify(identifier: InboxNotifier.prefix + "inba_k_a-1", isRemote: false) == .harness)
        #expect(InboxNotifier.ref(InboxNotifier.prefix + "inbq_k_a-2") == "inbq_k_a-2")
        #expect(InboxNotifier.ref("chat.anet.hi.notify.waiting") == nil)
    }
}
