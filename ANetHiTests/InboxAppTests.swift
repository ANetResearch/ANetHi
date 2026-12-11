import Foundation
import Testing
import HiCore
import UserNotifications
@testable import ANetHi

// Phase 4 items 4.1 and 4.2 in the app: every wake pulls what the paired ANet Inboxes queued (a content-free push wake, item 4.4, is one
// of them), and the notifications follow the remote-surface rule: their categories never offer Allow for high risk.

/// Records the syncs the runtime asks for.
private final class SpyInbox: InboxPulling, @unchecked Sendable {
    let paired: Bool
    private let lock = NSLock()
    private var _calls: [(deadline: Date, background: Bool)] = []
    init(paired: Bool = true) { self.paired = paired }
    var isPaired: Bool { paired }
    var calls: [(deadline: Date, background: Bool)] { lock.withLock { _calls } }
    func sync(deadline: Date, background: Bool) async -> InboxSyncReport {
        lock.withLock { _calls.append((deadline, background)) }
        var r = InboxSyncReport()
        r.inboxes = 1; r.applied = 2; r.notified = 1
        return r
    }
}

@MainActor
private func runtime(inbox: SpyInbox, nodePaired: Bool = false) -> (HarnessRuntime, HarnessSettings) {
    let s = HarnessSettings(defaults: UserDefaults(suiteName: "harness.inbox.\(UUID().uuidString)")!)
    s.enabled = true
    let node = FakeNodeControl(status: NodeStatus(aid: DebugHarnessParts.ownerAID, state: .ready), peers: DebugHarnessParts.peers(paired: nodePaired))
    let rt = HarnessRuntime(node: node, engine: FakeHarnessEngine(), scheduler: RecordingScheduler(), notifier: RecordingNotifier(), env: .neutral,
                            settings: s, inbox: inbox)
    return (rt, s)
}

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
        #expect(InboxNotifier.category(Self.notice(.approval)) == InboxNotifier.Category.approval)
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
