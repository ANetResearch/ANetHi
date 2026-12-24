import Foundation
import Testing
import HiCore
@testable import ANetHi

// WP-C C1 (spec 7.4): the runtime against FakeNodeControl and FakeHarnessEngine. No system background task is involved:
// performRefresh / wake / expire are plain async or synchronous functions.

@MainActor
private func makeSettings(enabled: Bool = true, remind: Bool = false, paired: Bool = false) -> HarnessSettings {
    let name = "harness.test.\(UUID().uuidString)"
    let s = HarnessSettings(defaults: UserDefaults(suiteName: name)!)
    s.enabled = enabled; s.remind = remind; s.pairedCache = paired
    return s
}

private struct Rig {
    var node: FakeNodeControl
    var engine = FakeHarnessEngine()
    var scheduler = RecordingScheduler()
    var notifier = RecordingNotifier()
    var settings: HarnessSettings
    var runtime: HarnessRuntime

    @MainActor init(paired: Bool = true, enabled: Bool = true, remind: Bool = false, state: NodeState = .ready,
                    env: RuntimeEnvironment = .neutral, drainDelay: TimeInterval? = nil) {
        let fake = FakeNodeControl(status: NodeStatus(aid: DebugHarnessParts.ownerAID, state: state), peers: DebugHarnessParts.peers(paired: paired))
        node = fake
        settings = makeSettings(enabled: enabled, remind: remind)
        let seen: any ANetNodeControl = drainDelay.map { DelayedNode(fake, drainDelay: $0) } ?? fake
        runtime = HarnessRuntime(node: seen, engine: engine, scheduler: scheduler, notifier: notifier, env: env, settings: settings)
    }
    func inbound(_ n: Int) { for t in DebugHarnessParts.sampleInbound(n) { node.enqueueInbound(t) } }
}

@Suite @MainActor struct HarnessRuntimeTests {
    @Test func wakeOrderIsRecoverDrainRouteWakeRespondSchedule() async {
        let r = Rig(remind: true); await r.runtime.start(); r.inbound(3)
        let s = await r.runtime.wake(reason: .refresh, deadline: .after(30))
        #expect(s.skip == nil)
        #expect(s.drain?.tasksReceived == 3)
        #expect(r.engine.calls.first == "recover")
        #expect(r.engine.calls.last == "wake:refresh")
        #expect(r.engine.submitted.map(\.requestID) == ["ix:in1", "ix:in2", "ix:in3"])
        #expect(r.node.responded.count == 3)
        #expect(r.scheduler.refreshes.count == 1)
    }

    @Test func peerTasksAreTaintedUnlessOwner() async {
        let r = Rig(); await r.runtime.start(); r.inbound(3)
        _ = await r.runtime.wake(reason: .refresh, deadline: .after(30))
        #expect(r.engine.submitted.map(\.tainted) == [false, true, true])
        #expect(r.engine.submitted.allSatisfy { $0.trustCap <= 1 })
    }

    @Test func deadlineStopsThreeSecondsEarly() async {
        let r = Rig(); await r.runtime.start()
        _ = await r.runtime.wake(reason: .refresh, deadline: .after(30))
        let rem = r.node.drainCalls.first?.deadline.remaining ?? 0
        #expect(rem > 24 && rem <= 27.1)
    }

    @Test func nothingRunsInsideTheSafetyMargin() async {
        let r = Rig(); await r.runtime.start()
        let s = await r.runtime.wake(reason: .refresh, deadline: .after(2))      // 2 s - 3 s margin < 0
        #expect(s.stoppedByDeadline)
        #expect(r.node.drainCalls.isEmpty)
        #expect(!r.engine.calls.contains { $0.hasPrefix("wake:") })
        #expect(r.scheduler.refreshes.count == 1)                                  // the next wake is still scheduled
    }

    @Test func refreshWithUnderTenSecondsLeftStartsNoProviderTurn() async {
        let r = Rig(); await r.runtime.start()
        let s = await r.runtime.wake(reason: .refresh, deadline: .after(12))     // 9 s of work time
        #expect(s.drain != nil)
        #expect(s.stoppedByDeadline)
        #expect(!r.engine.calls.contains("wake:refresh"))
        let s2 = await r.runtime.wake(reason: .processing, deadline: .after(12))
        #expect(r.engine.calls.contains("wake:processing"))
        #expect(!s2.stoppedByDeadline)
    }

    @Test func unpairedSchedulesNothing() async {
        let r = Rig(paired: false); await r.runtime.start()
        let s = await r.runtime.wake(reason: .refresh, deadline: .after(30))
        #expect(s.skip == .unpaired)
        #expect(r.scheduler.refreshes.isEmpty)
        #expect(r.node.drainCalls.isEmpty)
    }

    @Test func unpairedPhoneJoinsInTheForegroundOnly() async {
        for state in [NodeState.notSetUp, .joining(.pinHub), .offline(since: Date()), .failed(code: "register")] {
            let fg = Rig(paired: false, state: state); await fg.runtime.start()
            let s = await fg.runtime.wake(reason: .foreground, deadline: .none)
            #expect(s.skip == .unpaired)
            #expect(fg.node.drainCalls.count == 1)                                  // the join; nothing scheduled
            #expect(fg.scheduler.refreshes.isEmpty)
            let bg = Rig(paired: false, state: state); await bg.runtime.start()
            _ = await bg.runtime.wake(reason: .refresh, deadline: .after(30))
            #expect(bg.node.drainCalls.isEmpty)
        }
        let ready = Rig(paired: false, state: .ready); await ready.runtime.start()
        _ = await ready.runtime.wake(reason: .foreground, deadline: .none)
        #expect(ready.node.drainCalls.isEmpty)                                       // registered: nothing to do until something is paired
    }

    @Test func disabledDoesNothingAtAll() async {
        let r = Rig(enabled: false); await r.runtime.start()
        let s = await r.runtime.wake(reason: .refresh, deadline: .after(30))
        #expect(s.skip == .disabled)
        #expect(r.scheduler.refreshes.isEmpty && r.node.drainCalls.isEmpty && r.engine.calls.isEmpty)
    }

    @Test func lockedPhoneRecordsItSchedulesAndReturns() async {
        let env = RuntimeEnvironment(protectedDataAvailable: { false }, isForeground: { false }, backgroundRefreshAvailable: { true }, now: { Date() })
        let r = Rig(env: env); r.settings.pairedCache = true; await r.runtime.start()
        let s = await r.runtime.wake(reason: .refresh, deadline: .after(30))
        #expect(s.skip == .locked)
        #expect(await r.runtime.residency.protectedDataAvailable == false)
        #expect(r.node.drainCalls.isEmpty && r.engine.calls.isEmpty)
        #expect(r.scheduler.refreshes.count == 1)
    }

    @Test func backgroundWakeDoesNotJoinTheHub() async {
        for state in [NodeState.notSetUp, .joining(.solvePow), .awaitingAdmission] {
            let r = Rig(state: state); await r.runtime.start()
            let s = await r.runtime.wake(reason: .refresh, deadline: .after(30))
            #expect(s.skip == .needsForegroundJoin)
            #expect(r.node.drainCalls.isEmpty)
            #expect(r.scheduler.refreshes.count == 1)
        }
        let fg = Rig(state: .notSetUp); await fg.runtime.start()
        _ = await fg.runtime.wake(reason: .foreground, deadline: .none)
        #expect(fg.node.drainCalls.count == 1)                                      // the foreground may join
    }

    @Test func backoffAfterThreeEmptyDrains() async {
        #expect(HarnessRuntime.refreshInterval(emptyDrains: 0) == 900)
        #expect(HarnessRuntime.refreshInterval(emptyDrains: 2) == 900)
        #expect(HarnessRuntime.refreshInterval(emptyDrains: 3) == 1800)
        #expect(HarnessRuntime.refreshInterval(emptyDrains: 4) == 3600)
        #expect(HarnessRuntime.refreshInterval(emptyDrains: 40) == HarnessSchedule.emptyDrainBackoffCap)
        let r = Rig(); await r.runtime.start()
        for _ in 0..<3 { _ = await r.runtime.wake(reason: .refresh, deadline: .after(30)) }
        let gaps = r.scheduler.refreshes.map { $0.timeIntervalSinceNow }
        #expect(gaps.count == 3)
        #expect(gaps[0] < 905 && gaps[1] < 905)
        #expect(gaps[2] > 1790 && gaps[2] < 1805)
        r.inbound(1)
        _ = await r.runtime.wake(reason: .refresh, deadline: .after(30))             // a hit resets it
        #expect((r.scheduler.refreshes.last?.timeIntervalSinceNow ?? 0) < 905)
    }

    @Test func foregroundPollsDoNotCountAsEmptyBackgroundDrains() async {
        let r = Rig(); await r.runtime.start()
        for _ in 0..<5 { _ = await r.runtime.poll() }
        #expect(r.settings.emptyDrains == 0)
        #expect(r.scheduler.refreshes.isEmpty)                                        // a poll tick schedules nothing
    }

    @Test func notificationOnlyWhenRemindIsOnAndMailWasFound() async {
        let off = Rig(remind: false); await off.runtime.start(); off.inbound(2)
        _ = await off.runtime.wake(reason: .refresh, deadline: .after(30))
        #expect(off.notifier.waiting.isEmpty)

        let on = Rig(remind: true); await on.runtime.start()
        _ = await on.runtime.wake(reason: .refresh, deadline: .after(30))             // empty
        #expect(on.notifier.waiting.isEmpty)
        on.inbound(2)
        _ = await on.runtime.wake(reason: .refresh, deadline: .after(30))
        #expect(on.notifier.waiting == [2])

        let fgEnv = RuntimeEnvironment(protectedDataAvailable: { true }, isForeground: { true }, backgroundRefreshAvailable: { true }, now: { Date() })
        let fg = Rig(remind: true, env: fgEnv); await fg.runtime.start(); fg.inbound(2)
        _ = await fg.runtime.wake(reason: .refresh, deadline: .after(30))
        #expect(fg.notifier.waiting.isEmpty)                                          // never while the app is on screen
    }

    @Test func intentWakeNeverNotifies() async {
        let r = Rig(remind: true); await r.runtime.start(); r.inbound(2)
        _ = await r.runtime.wake(reason: .intent, deadline: .after(30))
        #expect(r.notifier.waiting.isEmpty)
        #expect(r.node.drainCalls.first?.reason == .intent)
    }

    @Test func continuedWakeNeverDrainsTheMailbox() async {
        let r = Rig(); await r.runtime.start(); r.inbound(2)
        let s = await r.runtime.wake(reason: .continued, deadline: .after(60))
        #expect(s.drain == nil)
        #expect(r.node.drainCalls.isEmpty)
        #expect(r.engine.calls.contains("wake:continued"))
    }

    @Test func backlogAboveFiftyAsksForProcessing() async {
        let r = Rig(); await r.runtime.start()
        r.node.setStatus(NodeStatus(aid: "x", state: .ready, outboxPending: 30, inboundHeld: 25))
        let s = await r.runtime.wake(reason: .refresh, deadline: .after(30))
        #expect(s.scheduledProcessing)
        #expect(r.scheduler.processingRequests == 1)
    }

    @Test func schedulerRefusalMarksBackgroundUnavailableWithoutFailing() async {
        let r = Rig(); r.scheduler.succeeds = false; await r.runtime.start()
        let s = await r.runtime.wake(reason: .refresh, deadline: .after(30))
        #expect(s.nextRefresh == nil)
        #expect(await r.runtime.residency.backgroundRefreshAvailable == false)
    }

    // MARK: Single flight, expiration

    @Test func concurrentWakesJoinOneDrain() async {
        let r = Rig(drainDelay: 0.3); let base = r.node
        await r.runtime.start()
        async let a = r.runtime.wake(reason: .refresh, deadline: .after(20))
        try? await Task.sleep(for: .milliseconds(80))
        async let b = r.runtime.wake(reason: .intent, deadline: .after(40))
        let (sa, sb) = await (a, b)
        #expect(base.drainCalls.count == 1)
        #expect(sb.joinedExisting && !sa.joinedExisting)
        #expect(await r.runtime.coordinator.joins == 1)
    }

    @Test func joinExtendsTheDeadlineToTheLaterOne() {
        let b = WakeBudget(.after(10))
        b.extend(to: .after(40)); b.extend(to: .after(5))
        #expect(b.deadline.remaining > 35)
        #expect(b.workDeadline.remaining < b.deadline.remaining - 2.9)
    }

    @Test func expirationQuiescesOnceAndCompletesOnce() async {
        let r = Rig(drainDelay: 0.4)
        await r.runtime.start()
        let handle = RecordingTaskHandle(identifier: BackgroundTaskCoordinator.refreshID)
        let fin = TaskFinisher(handle)
        async let w = r.runtime.wake(reason: .refresh, deadline: .after(30))
        try? await Task.sleep(for: .milliseconds(120))
        let first = r.runtime.expireNow(), second = r.runtime.expireNow()
        fin.finish(success: false)
        _ = await w
        fin.finish(success: true)                                                        // the normal path arriving late
        try? await Task.sleep(for: .milliseconds(150))
        #expect(first && !second)
        #expect(r.engine.calls.filter { $0 == "quiesce" }.count == 1)
        #expect(handle.completed == [false])
    }

    @Test func expireWithNothingInFlightIsANoOp() async {
        let r = Rig(); await r.runtime.start()
        #expect(r.runtime.expireNow() == false)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(!r.engine.calls.contains("quiesce"))
    }

    // MARK: Refresh handler and coordinator

    @Test func refreshHandlerCompletesExactlyOnce() async {
        let r = Rig(); await r.runtime.start(); r.inbound(1)
        let bg = BackgroundTaskCoordinator(runtime: { r.runtime })
        let h = RecordingTaskHandle(identifier: BackgroundTaskCoordinator.refreshID)
        bg.handleRefresh(h)
        for _ in 0..<100 where h.completed.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
        h.fireExpiration()                                                               // late expiry after normal completion
        try? await Task.sleep(for: .milliseconds(100))
        #expect(h.completed == [true])
    }

    @Test func aWakeWithoutARuntimeStillFinishesTheTaskOnce() async {
        let bg = BackgroundTaskCoordinator(runtime: { nil })
        let h = RecordingTaskHandle(identifier: BackgroundTaskCoordinator.refreshID)
        bg.handleRefresh(h)
        for _ in 0..<100 where h.completed.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(h.completed == [false])
        await bg.keepChainAlive(settings: makeSettings(enabled: false))                  // disabled: nothing to keep alive, nothing thrown
    }

    @Test func performRefreshIsAPlainAsyncFunction() async {
        let r = Rig(); await r.runtime.start(); r.inbound(3)
        let bg = BackgroundTaskCoordinator(runtime: { r.runtime })
        let ok = await bg.performRefresh(deadline: .after(30))
        #expect(ok)
        #expect(r.node.responded.count == 3)
    }

    @Test func identifiersGlobMatchesThePlist() {
        let permitted = ["chat.anet.hi.harness.refresh", "chat.anet.hi.harness.processing", "chat.anet.hi.run.*"]
        #expect(BackgroundTaskCoordinator.identifiersMatchPlist(permitted).ok)
        #expect(BackgroundTaskCoordinator.glob("chat.anet.hi.run.*", matches: "chat.anet.hi.run.hrun_ab12"))
        #expect(!BackgroundTaskCoordinator.glob("chat.anet.hi.run.*", matches: "chat.anet.hi.harness.refresh"))
        #expect(!BackgroundTaskCoordinator.identifiersMatchPlist(["chat.anet.hi.harness.refresh"]).ok)
        let real = Bundle.main.infoDictionary?["BGTaskSchedulerPermittedIdentifiers"] as? [String] ?? []
        #expect(BackgroundTaskCoordinator.identifiersMatchPlist(real).ok, "plist: \(real)")
    }

    @Test func unregisteredCoordinatorSchedulesNothing() async {
        let bg = BackgroundTaskCoordinator(runtime: { nil })
        #expect(await bg.scheduleRefresh(earliest: Date()) == false)
        #expect(bg.registerLaunchHandlers(settings: makeSettings(enabled: false)) == false)
        #expect(bg.isRegistered == false)
    }

    // MARK: Poll loop

    @Test func pollLoopCadenceFollowsPollSchedule() async {
        let r = Rig(); await r.runtime.start()
        #expect(PollSchedule.interval(active: true) == 2 && PollSchedule.interval(active: false) == 20)
        #expect(PollSchedule.interval(active: true, consecutiveErrors: 1) == 5)
        #expect(PollSchedule.interval(active: false, consecutiveErrors: 9) == 120)
        let loop = PollLoop(runtime: r.runtime, isActive: { true }, sleep: { _ in })
        let first = await loop.tick(), second = await loop.tick()
        #expect(first.mode == .full(.foreground))
        #expect(second.mode == .poll)
        #expect(r.engine.calls.filter { $0 == "recover" }.count == 1)
        await loop.stop()
    }

    @Test func pollLoopBacksOffOnErrorsAndNeverBeatsTheMinimum() async {
        let r = Rig(); r.node.scriptedReport = { var d = DrainReport(); d.finishedCleanly = false; d.errors = ["net"]; return d }()
        await r.runtime.start()
        let loop = PollLoop(runtime: r.runtime, isActive: { true }, sleep: { _ in })
        _ = await loop.tick(); _ = await loop.tick()
        #expect(await loop.consecutiveErrors == 2)
        #expect(PollSchedule.interval(active: true, consecutiveErrors: 2) == 30)
        #expect(PollSchedule.interval(active: true) >= PollSchedule.minimum)
    }

    final class FakeChannel: ForegroundChannel, @unchecked Sendable {
        let doorbell: AsyncStream<Void>
        let bell: AsyncStream<Void>.Continuation
        private let lock = NSLock()
        private var _opened = 0, _closed = 0
        var opened: Int { lock.withLock { _opened } }
        var closed: Int { lock.withLock { _closed } }
        let isLive = true
        init() { (doorbell, bell) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1)) }
        func open() async { lock.withLock { _opened += 1 } }
        private var _marked = 0
        var marked: Int { lock.withLock { _marked } }
        func markClosing() { lock.withLock { _marked += 1 } }
        func close() async { lock.withLock { _closed += 1 } }
    }

    static func eventually(_ cond: () async -> Bool) async -> Bool {
        for _ in 0..<250 { if await cond() { return true }; try? await Task.sleep(for: .milliseconds(20)) }
        return await cond()
    }

    @Test func withAnInboxPairedTheLoopWaitsTenSecondsForTheDoorbell() async {
        let r = Rig(); await r.runtime.start()
        let ch = FakeChannel()
        let loop = PollLoop(runtime: r.runtime, isActive: { true }, sleep: { _ in }, channel: ch, inboxPaired: { true })
        await loop.start()
        #expect(await Self.eventually { await loop.lastBellTimeout == 10 })
        await loop.stop()
        let plain = PollLoop(runtime: r.runtime, isActive: { true }, sleep: { _ in }, channel: FakeChannel())
        await plain.start()
        #expect(await Self.eventually { await plain.lastBellTimeout == PollLoop.pushIdle })
        await plain.stop()
    }

    @Test func aLiveForegroundChannelDrivesTheLoop() async {
        let r = Rig(); await r.runtime.start()
        let ch = FakeChannel()
        let loop = PollLoop(runtime: r.runtime, isActive: { true }, sleep: { _ in }, channel: ch)
        await loop.start()
        #expect(await Self.eventually { await loop.ticks == 1 })
        #expect(ch.opened == 1)
        try? await Task.sleep(for: .milliseconds(200))
        #expect(await loop.ticks == 1)                                   // live: no timer tick, it waits for the doorbell
        ch.bell.yield()
        #expect(await Self.eventually { await loop.ticks == 2 })
        await loop.stop()
        #expect(ch.marked == 1)                                          // synchronous, before the close completes
        #expect(await Self.eventually { ch.closed == 1 })
    }

    // MARK: Router, bridge

    @Test func redeliveredTaskIsOneRunAndOneResponse() async {
        let r = Rig(); await r.runtime.start()
        let t = DebugHarnessParts.sampleInbound(1)[0]
        try? await r.runtime.router.accept(t)
        try? await r.runtime.router.accept(t)
        #expect(r.engine.submitted.count == 1)
        _ = await r.runtime.bridge.reconcile()
        _ = await r.runtime.bridge.reconcile()
        #expect(r.node.responded.count == 1)
    }

    @Test func routerThrowsWhenTheKernelCannotCommit() async {
        struct Boom: Error {}
        let r = Rig(); r.engine.submitError = Boom(); await r.runtime.start()
        r.inbound(1)
        let s = await r.runtime.wake(reason: .refresh, deadline: .after(30))
        #expect(s.drain?.acked == 0)                                                     // the node must not ack what the kernel did not take
        #expect(s.drain?.finishedCleanly == false)
        #expect(r.node.responded.isEmpty)
    }

    @Test func parkedRunIsNotAnsweredToThePeer() async {
        let r = Rig(); r.engine.scriptedOutcome = .parked(approvalID: "ap1"); await r.runtime.start(); r.inbound(1)
        _ = await r.runtime.wake(reason: .refresh, deadline: .after(30))
        #expect(r.node.responded.isEmpty)
        r.engine.finish(requestID: "ix:in1", .done(text: "later"))
        try? await Task.sleep(for: .milliseconds(100))
        _ = await r.runtime.bridge.reconcile()
        #expect(r.node.responded.count == 1)
    }

    @Test func postCrashReconcileAnswersWhatTheKernelAlreadyFinished() async {
        let r = Rig(); await r.runtime.start()
        r.engine.autoComplete = false
        try? await r.node.injectInbound(DebugHarnessParts.sampleInbound(1)[0])           // handed, no answer yet
        r.engine.finish(requestID: "ix:in1", .failed(reason: "boom"))                    // finished while nobody was listening
        #expect(r.node.responded.isEmpty || r.node.responded.count == 1)
        _ = await r.runtime.bridge.reconcile()
        #expect(r.node.responded.count == 1)
        if case .failed(let why) = r.node.responded.first?.result { #expect(why == "boom") } else { Issue.record("expected failed") }
    }

    @Test func nodeBackedClientActsUnpairedUntilPaired() async {
        let r = Rig()
        let c = NodeBackedANetClient(node: r.node, events: r.runtime.bridge.events, settings: makeSettings(paired: false))
        #expect(c.isPaired == false)
        do { _ = try await c.submit(TaskSubmission(taskID: "t", text: "x")); Issue.record("should throw") }
        catch { #expect(error as? ANetError == .notPaired) }
    }

    @Test func defaultIsOffUnderTestsAndOnTheSimulator() {
        // Owner decision 2026-12-04: on by default on a phone (HubDefaultsTests covers the device rule); a test launch is never on.
        let s = HarnessSettings(defaults: UserDefaults(suiteName: "harness.test.\(UUID().uuidString)")!)
        #expect(HarnessSettings.defaultEnabled == false)
        #expect(s.remind == false)
    }

    // MARK: WakeHost (.background only)

    @Test func inactiveDoesNothingBackgroundStartsOneGrace() async {
        let r = Rig(); await r.runtime.start(); r.settings.pairedCache = true
        let time = FakeBackgroundTime(remaining: 30)
        let host = WakeHost(runtime: r.runtime, poll: PollLoop(runtime: r.runtime), time: time, settings: r.settings)
        await host.scenePhaseChanged(.active)?.value
        // The poll loop's first (full foreground) wake runs on its own task: let it finish before the scene goes to the
        // background, otherwise it races the grace drain for the last entry of drainCalls.
        for _ in 0..<200 where r.node.drainCalls.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(host.scenePhaseChanged(.inactive) == nil)
        #expect(time.begun.isEmpty && !r.engine.calls.contains("quiesce"))
        let t = host.scenePhaseChanged(.background)
        await t?.value
        #expect(time.begun.count == 1)
        #expect(r.engine.calls.filter { $0 == "quiesce" }.count == 1)
        #expect(r.node.drainCalls.last?.reason == .grace)
        #expect(r.scheduler.refreshes.count >= 1)
        #expect(time.ended == [1])
        #expect(host.lastGraceBudget == 25)
    }

    @Test func graceBudgetIsTheSmallerOfTwentyFiveAndRemainingMinusThree() {
        #expect(WakeHost.graceBudget(remaining: 30) == 25)
        #expect(WakeHost.graceBudget(remaining: 10) == 7)
        #expect(WakeHost.graceBudget(remaining: 2) == 0)
        #expect(WakeHost.graceBudget(remaining: .greatestFiniteMagnitude) == 25)
    }

    @Test func graceExpirationQuiescesOnceAndEndsTheTaskOnce() async {
        let r = Rig(drainDelay: 0.4); r.settings.pairedCache = true
        await r.runtime.start()
        let time = FakeBackgroundTime(remaining: 10)
        let host = WakeHost(runtime: r.runtime, poll: PollLoop(runtime: r.runtime), time: time, settings: r.settings)
        host.scenePhaseChanged(.active)
        let t = host.scenePhaseChanged(.background)
        try? await Task.sleep(for: .milliseconds(150))
        time.expirations.first?()                                                        // the system's expiration handler
        await t?.value
        try? await Task.sleep(for: .milliseconds(100))
        #expect(host.lastGraceBudget == 7)
        #expect(r.engine.calls.filter { $0 == "quiesce" }.count == 1)
        #expect(time.ended == [1])
        #expect(host.remainingAtExpiry == 10)
    }

    @Test func disabledOrUnpairedHostNeverBeginsABackgroundTask() async {
        let off = Rig(enabled: false)
        let time = FakeBackgroundTime(remaining: 30)
        let h1 = WakeHost(runtime: off.runtime, poll: PollLoop(runtime: off.runtime), time: time, settings: off.settings)
        #expect(h1.scenePhaseChanged(.background) == nil)
        let on = Rig(paired: false)
        let h2 = WakeHost(runtime: on.runtime, poll: PollLoop(runtime: on.runtime), time: time, settings: on.settings)
        #expect(h2.scenePhaseChanged(.background) == nil)
        #expect(time.begun.isEmpty)
    }

    // MARK: Continued runs

    @Test func continuedRunReportsKernelProgressAndCompletesOnce() async {
        let r = Rig(); await r.runtime.start()
        r.engine.autoComplete = false
        _ = try? await r.engine.submit(HarnessInput(requestID: "u:1", origin: .user, text: "go", trustCap: 1, tainted: false))
        let c = ContinuedRunController(runtime: { r.runtime })
        let h = RecordingTaskHandle(identifier: ContinuedRunController.identifier(for: "run1"))
        c.begin(runID: "run1", handle: h)
        #expect(c.state == .running(runID: "run1"))
        r.engine.finish(requestID: "u:1", .done(text: "ok"))
        for _ in 0..<100 where h.completed.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(h.completed == [true])
        #expect(h.progress.completedUnitCount == h.progress.totalUnitCount)
        #expect(c.state == .finished(runID: "run1", success: true))
        h.fireExpiration()                                                               // too late: must not complete twice
        try? await Task.sleep(for: .milliseconds(80))
        #expect(h.completed == [true])
    }

    @Test func continuedExpiryPausesNeverFails() async {
        let r = Rig(); await r.runtime.start()
        r.engine.autoComplete = false
        _ = try? await r.engine.submit(HarnessInput(requestID: "u:2", origin: .user, text: "go", trustCap: 1, tainted: false))
        let c = ContinuedRunController(runtime: { r.runtime })
        let raised = PlaceLog(); c.raise = { raised.add($0) }
        let h = RecordingTaskHandle(identifier: ContinuedRunController.identifier(for: "run1"))
        c.begin(runID: "run1", handle: h)
        h.fireExpiration()
        try? await Task.sleep(for: .milliseconds(200))
        #expect(c.state == .paused(runID: "run1"))
        #expect(h.completed == [false])
        #expect(raised.events == [.continuedTaskStarted, .continuedTaskExpired])
    }

    @Test func continuedIdentifierMatchesTheWildcard() {
        let id = ContinuedRunController.identifier(for: "hrun_ab12")
        #expect(id == "chat.anet.hi.run.hrun_ab12")
        #expect(BackgroundTaskCoordinator.glob("chat.anet.hi.run.*", matches: id))
    }

    @Test func notifierTextsAreGenericAndHaveNoEmoji() {
        let t = HarnessHost.notifierTexts
        for s in [t.waitingOne(), t.waitingMany(2), t.approval(), t.due()] {
            #expect(!s.isEmpty && !s.contains("!"))
            #expect(s.unicodeScalars.allSatisfy { !$0.properties.isEmojiPresentation })
        }
        #expect(t.waitingMany(2).contains("2"))
    }
}


@Suite(.serialized) @MainActor struct HarnessHostAssemblyTests {
    @Test func aFailedAssemblyIsRetriedByALaterWake() {
        let saved = HarnessHost.assembly, savedInterval = HarnessHost.assemblyRetryInterval
        defer { HarnessHost.assembly = saved; HarnessHost.assemblyRetryInterval = savedInterval }
        let calls = LockedCounter()
        HarnessHost.assembly = { calls.bump(); return nil }
        HarnessHost.assemblyRetryInterval = 0
        let host = HarnessHost(settings: makeSettings())
        #expect(host.runtime() == nil)
        #expect(host.runtime() == nil)
        #expect(calls.value == 2, "the second wake tried again")
        HarnessHost.assemblyRetryInterval = 3600
        #expect(host.runtime() == nil)
        #expect(calls.value == 2, "but not on every call")
    }
}

private nonisolated final class PlaceLog: @unchecked Sendable {
    private let lock = NSLock(); private var e: [PlaceEvent] = []
    func add(_ x: PlaceEvent) { lock.withLock { e.append(x) } }
    var events: [PlaceEvent] { lock.withLock { e } }
}

private nonisolated final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock(); private var n = 0
    func bump() { lock.withLock { n += 1 } }
    var value: Int { lock.withLock { n } }
}
