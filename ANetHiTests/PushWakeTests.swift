import Foundation
import Testing
import HiCore
import UIKit
import UserNotifications
@testable import ANetHi

// design 18 section 7.3 item 3: one bounded wake per push, answered exactly once, quiesced before the process is suspended.

nonisolated final class Answers: @unchecked Sendable {
    private let lock = NSLock(); private var a: [PushWakeResult] = []; private var e = 0
    func add(_ r: PushWakeResult) { lock.withLock { a.append(r) } }
    func expired() { lock.withLock { e += 1 } }
    var all: [PushWakeResult] { lock.withLock { a } }
    var expirations: Int { lock.withLock { e } }
}

@MainActor
private func settings() -> HarnessSettings {
    let s = HarnessSettings(defaults: UserDefaults(suiteName: "pushwake.test.\(UUID().uuidString)")!)
    s.enabled = true; return s
}

@Suite @MainActor struct PushWakeTests {
    @Test func payloadIsAWakeOnlyWithContentAvailable() {
        #expect(PushWake.isWake(["aps": ["content-available": 1]]))
        #expect(PushWake.isWake(["aps": ["content-available": NSNumber(value: 1)]]))
        #expect(!PushWake.isWake(["aps": ["content-available": 0]]))
        #expect(!PushWake.isWake(["aps": ["alert": ["loc-key": "ANET_PUSH_BODY"], "mutable-content": 1]]))
        #expect(!PushWake.isWake([:]))
        #expect(!PushWake.isWake(["aps": "x"]))
    }

    @Test func resultMapping() {
        func s(_ skip: WakeSummary.Skip? = nil, fetched: Int = 0, clean: Bool = true, tasks: Int = 0, turns: Int = 0, finished: Int = 0) -> WakeSummary {
            var w = WakeSummary(mode: .full(.notification)); w.skip = skip
            var d = DrainReport(); d.fetched = fetched; d.tasksReceived = tasks; d.finishedCleanly = clean
            w.drain = skip == nil ? d : nil
            w.mailFound = fetched > 0 || tasks > 0
            if turns > 0 || finished > 0 { var e = WakeReport(); e.ranTurns = turns; e.finishedRuns = finished; w.engine = e }
            return w
        }
        #expect(PushWake.result(for: nil) == .noData)                       // no runtime
        #expect(PushWake.result(for: s(.disabled)) == .noData && PushWake.result(for: s(.unpaired)) == .noData && PushWake.result(for: s(.needsForegroundJoin)) == .noData)
        #expect(PushWake.result(for: s(.locked)) == .failed)
        #expect(PushWake.result(for: s()) == .noData)
        #expect(PushWake.result(for: s(fetched: 2, tasks: 1)) == .newData)
        #expect(PushWake.result(for: s(turns: 3)) == .newData)              // a run advanced even though no mail came
        #expect(PushWake.result(for: s(finished: 1)) == .newData)
        #expect(PushWake.result(for: s(clean: false)) == .failed)           // the hub could not be reached
        #expect(PushWake.result(for: s(fetched: 1, clean: false)) == .newData)   // partial but something arrived
    }

    @Test func aRealWakeDrainsRoutesAndAnswersNewData() async {
        let node = FakeNodeControl(status: NodeStatus(aid: DebugHarnessParts.ownerAID, state: .ready), peers: DebugHarnessParts.peers(paired: true))
        for t in DebugHarnessParts.sampleInbound(2) { node.enqueueInbound(t) }
        let engine = FakeHarnessEngine()
        let rt = HarnessRuntime(node: node, engine: engine, scheduler: RecordingScheduler(), notifier: RecordingNotifier(), settings: settings())
        await rt.start()
        let a = Answers()
        await PushWake.run(wake: { await rt.wake(reason: .notification, deadline: $0) }, expire: { rt.expireNow(); a.expired() },
                           settle: { await rt.engine.quiesce() }, finish: { a.add($0) }).value
        #expect(a.all == [.newData])
        #expect(engine.submitted.map(\.requestID) == ["ix:in1", "ix:in2"])               // routed through the InboundTaskRouter
        #expect(node.drainCalls.first?.reason == .manual)                                  // .notification drains as a manual check
        let iWake = engine.calls.firstIndex(of: "wake:notification"), iQuiesce = engine.calls.lastIndex(of: "quiesce")
        #expect(engine.calls.first == "recover" && iWake != nil && iQuiesce != nil && iWake! < iQuiesce!)   // recover, turns, then quiesce before suspension
        // the work's deadline is the budget less the 3 s safety margin: 25 - 3
        let rem = node.drainCalls.first?.deadline.remaining ?? 0
        #expect(rem > 20 && rem <= 22.1)
        #expect(a.expirations == 0)
    }

    @Test func nothingWaitingAnswersNoDataAndNoRuntimeAnswersNoData() async {
        let node = FakeNodeControl(status: NodeStatus(aid: DebugHarnessParts.ownerAID, state: .ready), peers: DebugHarnessParts.peers(paired: true))
        let rt = HarnessRuntime(node: node, engine: FakeHarnessEngine(), scheduler: RecordingScheduler(), notifier: RecordingNotifier(), settings: settings())
        await rt.start()
        let a = Answers()
        await PushWake.run(wake: { await rt.wake(reason: .notification, deadline: $0) }, expire: {}, settle: {}, finish: { a.add($0) }).value
        #expect(a.all == [.noData])
        let b = Answers()
        await PushWake.run(wake: { _ in nil }, expire: {}, settle: {}, finish: { b.add($0) }).value
        #expect(b.all == [.noData])
    }

    @Test func aWakeThatOutlivesItsBudgetIsCutAndAnsweredOnce() async {
        let a = Answers()
        let settled = Answers()
        let t0 = Date()
        let task = PushWake.run(budget: 0.3, grace: 0.1,
                                wake: { _ in try? await Task.sleep(for: .seconds(1.2)); return nil },      // a hub that answers after the system gave up
                                expire: { a.expired() }, settle: { settled.add(.noData) }, finish: { a.add($0) })
        try? await Task.sleep(for: .milliseconds(700))
        #expect(a.all == [.failed])                                                        // answered at budget + grace, not at 1.2 s
        #expect(Date().timeIntervalSince(t0) < 1.1)
        #expect(a.expirations == 1)
        await task.value
        #expect(a.all == [.failed] && a.expirations == 1)                                  // the late end does not answer a second time
    }

    @Test func expiringTheRuntimeQuiescesOnce() async {
        // the system's expiration handler and our own timer may both fire: one quiesce, one answer
        let node = FakeNodeControl(status: NodeStatus(aid: DebugHarnessParts.ownerAID, state: .ready), peers: DebugHarnessParts.peers(paired: true))
        let engine = FakeHarnessEngine()
        let rt = HarnessRuntime(node: DelayedNode(node, drainDelay: 0.6), engine: engine, scheduler: RecordingScheduler(), notifier: RecordingNotifier(), settings: settings())
        await rt.start()
        let a = Answers()
        let task = PushWake.run(wake: { await rt.wake(reason: .notification, deadline: $0) }, expire: { rt.expireNow(); a.expired() },
                                settle: {}, finish: { a.add($0) })
        try? await Task.sleep(for: .milliseconds(150))
        #expect(rt.expireNow())                                                            // the system's handler: flips the flag, starts the quiesce
        #expect(!rt.expireNow())                                                           // a second one finds it done
        await task.value
        try? await Task.sleep(for: .milliseconds(50))
        #expect(engine.calls.filter { $0 == "quiesce" }.count == 1)
        #expect(a.all.count == 1)
    }

    @Test func aSecondPushJoinsTheWakeInFlight() async {
        let fake = FakeNodeControl(status: NodeStatus(aid: DebugHarnessParts.ownerAID, state: .ready), peers: DebugHarnessParts.peers(paired: true))
        let slow = DelayedNode(fake, drainDelay: 0.3)
        let rt = HarnessRuntime(node: slow, engine: FakeHarnessEngine(), scheduler: RecordingScheduler(), notifier: RecordingNotifier(), settings: settings())
        await rt.start()
        let a = Answers()
        let t1 = PushWake.run(wake: { await rt.wake(reason: .notification, deadline: $0) }, expire: {}, settle: {}, finish: { a.add($0) })
        try? await Task.sleep(for: .milliseconds(50))
        let t2 = PushWake.run(wake: { await rt.wake(reason: .notification, deadline: $0) }, expire: {}, settle: {}, finish: { a.add($0) })
        await t1.value; await t2.value
        #expect(a.all.count == 2)                                                           // each push is answered once...
        #expect(fake.drainCalls.count == 1)                                                 // ...from one drain
    }

    @Test func harnessOffOrUnpairedAnswersNoData() async {
        let off = HarnessSettings(defaults: UserDefaults(suiteName: "pushwake.off.\(UUID().uuidString)")!)
        off.enabled = false
        let node = FakeNodeControl(status: NodeStatus(aid: DebugHarnessParts.ownerAID, state: .ready), peers: [])
        let rt = HarnessRuntime(node: node, engine: FakeHarnessEngine(), scheduler: RecordingScheduler(), notifier: RecordingNotifier(), settings: off)
        let a = Answers()
        await PushWake.run(wake: { await rt.wake(reason: .notification, deadline: $0) }, expire: {}, settle: {}, finish: { a.add($0) }).value
        #expect(a.all == [.noData])
        let on = settings()
        let rt2 = HarnessRuntime(node: node, engine: FakeHarnessEngine(), scheduler: RecordingScheduler(), notifier: RecordingNotifier(), settings: on)
        let b = Answers()
        await PushWake.run(wake: { await rt2.wake(reason: .notification, deadline: $0) }, expire: {}, settle: {}, finish: { b.add($0) }).value
        #expect(b.all == [.noData])
        #expect(node.drainCalls.isEmpty)                                                    // unpaired: never touches the network
    }
}

/// A notification while the app is open: a relay push wakes and is not shown, a reminder the person set is shown, the harness's own notices
/// are not shown (the app shows what is waiting). Local notifications never start a push wake.
@Suite struct ForegroundNoticeTests {
    @Test func classifyAndPresent() {
        #expect(ForegroundNotice.classify(identifier: "8F3A-UUID", isRemote: true) == .push)
        #expect(ForegroundNotice.classify(identifier: SystemReminderScheduler.prefix + "n1", isRemote: false) == .reminder)
        #expect(ForegroundNotice.classify(identifier: LocalNotifier.Id.waiting, isRemote: false) == .harness)
        #expect(ForegroundNotice.classify(identifier: LocalNotifier.Id.floor, isRemote: false) == .harness)
        #expect(ForegroundNotice.classify(identifier: "something.else", isRemote: false) == .other)
        #expect(ForegroundNotice.push.presentation.isEmpty && ForegroundNotice.harness.presentation.isEmpty)
        #expect(ForegroundNotice.reminder.presentation.contains(.banner) && ForegroundNotice.reminder.presentation.contains(.sound))
    }
}

/// The system must be able to reach the wake handler through SwiftUI's delegate adaptor: UIKit asks the process's delegate (SwiftUI's own
/// object) whether it answers the selector, and the adaptor forwards to `ANetHiAppDelegate`. A signature drift (Swift 6 isolation or
/// `@Sendable` on the completion handler) would make the method a non-witness, silently invisible to UIKit.
@Suite @MainActor struct WakeHandlerReachabilityTests {
    @Test func uikitSeesTheRemoteNotificationHandlers() {
        let fetch = #selector(UIApplicationDelegate.application(_:didReceiveRemoteNotification:fetchCompletionHandler:))
        let token = #selector(UIApplicationDelegate.application(_:didRegisterForRemoteNotificationsWithDeviceToken:))
        #expect(ANetHiAppDelegate().responds(to: fetch) && ANetHiAppDelegate().responds(to: token))
        let installed = UIApplication.shared.delegate as? NSObject
        #expect(installed?.responds(to: fetch) == true, "the process delegate (\(String(describing: installed.map { type(of: $0) }))) does not answer the wake")
        #expect(installed?.responds(to: token) == true)
    }
}
