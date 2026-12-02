#if DEBUG
import Foundation
import HiAgent
import HiCore
import HiLLM

/// Debug scene `harness-selftest` (spec 7.4): `wake(.refresh)` against `FakeNodeControl` with 3 inbound tasks and a scripted
/// faux kernel. Prints greppable lines like the IME self-test: `HARNESSTEST PASS <name>` / `HARNESSTEST FAIL <name>: why`,
/// then one `HARNESSTEST PASS` or `HARNESSTEST FAIL` summary line.
///
/// Launch: `-HiScene harness-selftest` or `-HiHarnessSelfTest 1`.
nonisolated enum HarnessSelfTest {
    static var requested: Bool { HarnessSettings.launchArgument("-HiHarnessSelfTest") != nil }

    struct Check { var name: String; var ok: Bool; var detail: String }

    @discardableResult
    static func run() async -> Bool {
        var checks: [Check] = []
        func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
            checks.append(Check(name: name, ok: ok, detail: ok ? "" : detail()))
            print(ok ? "HARNESSTEST PASS \(name)" : "HARNESSTEST FAIL \(name): \(detail())")
        }

        let suite = "chat.anet.hi.harness.selftest"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        let settings = HarnessSettings(defaults: defaults)
        settings.enabled = true; settings.remind = true

        // --- 1. refresh wake with three inbound tasks ---
        let node = FakeNodeControl(status: NodeStatus(aid: DebugHarnessParts.ownerAID, state: .ready), peers: DebugHarnessParts.peers(paired: true))
        let engine = FakeHarnessEngine()
        let scheduler = RecordingScheduler(), notifier = RecordingNotifier()
        let rt = HarnessRuntime(node: node, engine: engine, scheduler: scheduler, notifier: notifier, settings: settings)
        await rt.start()
        for t in DebugHarnessParts.sampleInbound(3) { node.enqueueInbound(t) }
        let s = await rt.wake(reason: .refresh, deadline: .after(30))

        check("wake.notSkipped", s.skip == nil, "skip=\(String(describing: s.skip))")
        check("drain.received3", s.drain?.tasksReceived == 3, "report=\(String(describing: s.drain))")
        check("drain.reasonRefresh", node.drainCalls.first?.reason == .refresh, "\(node.drainCalls.map(\.reason))")
        let early = node.drainCalls.first?.deadline.remaining ?? 0
        check("drain.deadline3sEarly", early > 24 && early <= 27.1, "remaining=\(early)")
        check("engine.recoverFirst", engine.calls.first == "recover", "\(engine.calls)")
        check("engine.wakeAfterSubmits", engine.calls.last == "wake:refresh", "\(engine.calls)")
        check("engine.requestIDs", engine.submitted.map(\.requestID) == ["ix:in1", "ix:in2", "ix:in3"], "\(engine.submitted.map(\.requestID))")
        check("engine.taint", engine.submitted.map(\.tainted) == [false, true, true], "\(engine.submitted.map(\.tainted))")
        check("node.respondedAll", node.responded.count == 3, "responded=\(node.responded.count)")
        check("node.respondedDone", node.responded.allSatisfy { if case .done = $0.result { true } else { false } })
        check("schedule.oneRefresh", scheduler.refreshes.count == 1, "\(scheduler.refreshes)")
        if let at = scheduler.refreshes.first { check("schedule.15min", abs(at.timeIntervalSinceNow - 900) < 5, "\(at.timeIntervalSinceNow)") }
        check("notify.genericCount", notifier.waiting == [3], "\(notifier.waiting)")

        // --- 2. expiration: quiesce once, completion once ---
        let slow = DelayedNode(FakeNodeControl(status: NodeStatus(state: .ready), peers: DebugHarnessParts.peers(paired: true)), drainDelay: 0.4)
        let engine2 = FakeHarnessEngine()
        let rt2 = HarnessRuntime(node: slow, engine: engine2, scheduler: RecordingScheduler(), notifier: RecordingNotifier(), settings: settings)
        let handle = RecordingTaskHandle(identifier: BackgroundTaskCoordinator.refreshID)
        let finisher = TaskFinisher(handle)
        async let wake2 = rt2.wake(reason: .refresh, deadline: .after(30))
        try? await Task.sleep(for: .milliseconds(150))
        rt2.expireNow(); rt2.expireNow()
        finisher.finish(success: false)
        _ = await wake2
        finisher.finish(success: true)
        try? await Task.sleep(for: .milliseconds(100))
        check("expire.quiesceOnce", engine2.calls.filter { $0 == "quiesce" }.count == 1, "\(engine2.calls)")
        check("expire.completedOnce", handle.completed == [false], "\(handle.completed)")

        // --- 3. unpaired and disabled schedule nothing ---
        let sched3 = RecordingScheduler()
        let rt3 = HarnessRuntime(node: FakeNodeControl(), engine: FakeHarnessEngine(), scheduler: sched3, notifier: RecordingNotifier(), settings: settings)
        let s3 = await rt3.wake(reason: .refresh, deadline: .after(30))
        check("unpaired.noSchedule", s3.skip == .unpaired && sched3.refreshes.isEmpty, "\(s3.skip as Any) \(sched3.refreshes)")

        // --- 4. every submittable BG identifier is in the plist ---
        let permitted = Bundle.main.infoDictionary?["BGTaskSchedulerPermittedIdentifiers"] as? [String] ?? []
        let m = BackgroundTaskCoordinator.identifiersMatchPlist(permitted)
        check("plist.identifiers", m.ok, "missing=\(m.missing) permitted=\(permitted)")

        // --- 5. the REAL kernel (HarnessKernel over SQLite) with the faux model, driven by the real runtime (spec 8.4 C3) ---
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("anethi-harness-selftest-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        do {
            try FileManager.default.createDirectory(at: tmp.appendingPathComponent("h"), withIntermediateDirectories: true)
            let vault = try Vault(directory: tmp.appendingPathComponent("vault", isDirectory: true))
            let hub = await MainActor.run { CommandHub(vault: vault, client: UnpairedANetClient(), texts: CommandTexts.english) }
            let kernel = try HiKernelFactory.make(directory: tmp.appendingPathComponent("h"), vault: vault, host: CommandHubHost(hub: hub),
                                                  auth: { LLMConfig.deepSeek(apiKey: "faux-not-a-real-key") }, transport: FauxModelTransport.make())
            let node5 = FakeNodeControl(status: NodeStatus(aid: DebugHarnessParts.ownerAID, state: .ready), peers: DebugHarnessParts.peers(paired: true))
            let rt5 = HarnessRuntime(node: node5, engine: kernel, scheduler: RecordingScheduler(), notifier: RecordingNotifier(), settings: settings)
            await rt5.start()
            for t in DebugHarnessParts.sampleInbound(2) { node5.enqueueInbound(t) }
            let s5 = await rt5.wake(reason: .refresh, deadline: .after(30))
            for _ in 0..<80 where node5.responded.count < 2 { try? await Task.sleep(for: .milliseconds(250)); _ = await rt5.wake(reason: .foreground, deadline: .after(10)) }
            check("kernel.real.received2", s5.drain?.tasksReceived == 2, "report=\(String(describing: s5.drain))")
            check("kernel.real.respondedAll", node5.responded.count == 2, "responded=\(node5.responded.count)")
            check("kernel.real.fauxAnswer", node5.responded.allSatisfy { if case .done(let t) = $0.result { t.contains("Faux model") } else { false } },
                  "\(node5.responded.map(\.result))")
            let again = try? await kernel.submit(HarnessInput(requestID: "ix:in1", origin: .peer(aid: DebugHarnessParts.ownerAID, role: .owner), text: "again", trustCap: 1, tainted: false))
            check("kernel.real.idempotentSubmit", again != nil && node5.responded.count == 2, "again=\(String(describing: again))")
            check("kernel.real.outcome", await kernel.outcome(for: "ix:in1") != nil)
        } catch {
            check("kernel.real.setup", false, "\(error)")
        }

        defaults.removePersistentDomain(forName: suite)
        let ok = checks.allSatisfy(\.ok)
        print(ok ? "HARNESSTEST PASS" : "HARNESSTEST FAIL (\(checks.filter { !$0.ok }.map(\.name).joined(separator: ", ")))")
        return ok
    }
}

/// `-HiSimulateWake refresh|processing|continued|expire` (spec 4.1a item 4, 7.4): calls the same handler functions the system
/// would, on the simulator or a device, without lldb. Only the scheduling itself is device-only. Runs against whatever
/// `HarnessHost.assembly` gives (fakes in C1). Prints `SIMWAKE ...` lines.
nonisolated enum HarnessSimulation {
    static var requested: String? { HarnessSettings.launchArgument("-HiSimulateWake") }

    @MainActor
    static func runIfRequested(controller: ContinuedRunController) async {
        guard let kind = requested else { return }
        let host = HarnessHost.shared
        guard let rt = host.runtime() else { print("SIMWAKE \(kind) FAIL no runtime (harness disabled or no assembly)"); return }
        await rt.start()
        let bg = host.backgroundTasks
        switch kind {
        case "refresh":
            let h = RecordingTaskHandle(identifier: BackgroundTaskCoordinator.refreshID)
            bg.handleRefresh(h)
            await waitForCompletion(h)
            print("SIMWAKE refresh \(h.completed.count == 1 ? "PASS" : "FAIL") completed=\(h.completed)")
        case "processing":
            let h = RecordingTaskHandle(identifier: BackgroundTaskCoordinator.processingID)
            bg.handleProcessing(h)
            await waitForCompletion(h)
            print("SIMWAKE processing \(h.completed.count == 1 ? "PASS" : "FAIL") completed=\(h.completed)")
        case "expire":
            let h = RecordingTaskHandle(identifier: BackgroundTaskCoordinator.refreshID)
            bg.handleRefresh(h)
            h.fireExpiration()
            await waitForCompletion(h)
            try? await Task.sleep(for: .milliseconds(300))
            print("SIMWAKE expire \(h.completed == [false] ? "PASS" : "FAIL") completed=\(h.completed)")
        case "continued":
            let h = RecordingTaskHandle(identifier: ContinuedRunController.identifier(for: "run1"))
            if let parts = host.parts, let eng = parts.engine as? FakeHarnessEngine {
                eng.autoComplete = false
                _ = try? await eng.submit(HarnessInput(requestID: "sim:1", origin: .user, text: "simulated run", trustCap: 1, tainted: false))
                controller.begin(runID: "run1", handle: h)
                eng.finish(requestID: "sim:1", .done(text: "ok"))
                try? await Task.sleep(for: .milliseconds(500))
            }
            print("SIMWAKE continued \(h.completed == [true] ? "PASS" : "FAIL") completed=\(h.completed) state=\(controller.state)")
        default:
            print("SIMWAKE \(kind) FAIL unknown kind (refresh|processing|continued|expire)")
        }
    }

    private static func waitForCompletion(_ h: RecordingTaskHandle) async {
        for _ in 0..<100 where h.completed.isEmpty { try? await Task.sleep(for: .milliseconds(50)) }
    }
}
#endif
