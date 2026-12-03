import BackgroundTasks
import Foundation
import HiCore

/// The slice of `BGTask` the handlers use. Tests (and `-HiSimulateWake`) pass a recorder instead of a system task.
nonisolated protocol BackgroundTaskHandle: AnyObject, Sendable {
    var identifier: String { get }
    func setExpirationHandler(_ h: @escaping @Sendable () -> Void)
    func setTaskCompleted(success: Bool)
}

/// `setTaskCompleted` may be called once per task; a second call crashes (spec 4.1). Every path (normal end, expiration,
/// a late wake result after expiration) goes through one `Finisher`.
nonisolated final class TaskFinisher: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private(set) var completions = 0
    let handle: any BackgroundTaskHandle
    init(_ handle: any BackgroundTaskHandle) { self.handle = handle }

    @discardableResult func finish(success: Bool) -> Bool {
        lock.lock()
        if done { lock.unlock(); return false }
        done = true; completions += 1
        lock.unlock()
        handle.setTaskCompleted(success: success)
        return true
    }
}

/// Real `BGTask` behind the protocol. `@unchecked Sendable`: BGTask is only touched through these three calls, and the system
/// documents `setTaskCompleted` and `expirationHandler` as callable from any queue.
nonisolated final class SystemTaskHandle: BackgroundTaskHandle, @unchecked Sendable {
    let task: BGTask
    init(_ t: BGTask) { task = t }
    var identifier: String { task.identifier }
    func setExpirationHandler(_ h: @escaping @Sendable () -> Void) { task.expirationHandler = h }
    func setTaskCompleted(success: Bool) { task.setTaskCompleted(success: success) }
}

/// BGAppRefresh and BGProcessing (spec 4.1, 4.1a items 3, 4, 7).
///
/// `registerLaunchHandlers()` runs in `ANetHiApp.init`, before launch finishes, and so also on a cold launch started by an
/// App Intent: the handlers find the runtime through `HarnessHost` and tolerate the UI not existing. `submit` fails on the
/// simulator; that is "no background", never a crash.
nonisolated final class BackgroundTaskCoordinator: WakeScheduling, @unchecked Sendable {
    static let refreshID = "chat.anet.hi.harness.refresh"
    static let processingID = "chat.anet.hi.harness.processing"
    static let continuedPrefix = "chat.anet.hi.run."
    static let allSubmittable = [refreshID, processingID]

    /// ~30 s [unverified, Doc13 s2.1]: the budget we hold ourselves to, not a promise from iOS.
    static let refreshBudget: TimeInterval = 30
    static let processingBudget: TimeInterval = 120

    private let runtime: @Sendable () -> HarnessRuntime?
    private let lock = NSLock()
    private var registered = false

    init(runtime: @escaping @Sendable () -> HarnessRuntime?) { self.runtime = runtime }

    // MARK: Registration (launch only)

    /// Idempotent. Registers nothing when `harness.enabled` is false. A device that enables the harness while running
    /// registers at the next launch (registering after launch finished raises an exception in BackgroundTasks).
    @discardableResult func registerLaunchHandlers(settings: HarnessSettings = .shared) -> Bool {
        guard settings.enabled else { return false }
        lock.lock(); defer { lock.unlock() }
        guard !registered else { return true }
        let r1 = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshID, using: nil) { [self] t in handleRefresh(SystemTaskHandle(t)) }
        let r2 = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.processingID, using: nil) { [self] t in handleProcessing(SystemTaskHandle(t)) }
        registered = r1 && r2
        return registered
    }

    var isRegistered: Bool { lock.lock(); defer { lock.unlock() }; return registered }

    // MARK: Handlers (what the system calls; also what `-HiSimulateWake` calls)

    func handleRefresh(_ handle: any BackgroundTaskHandle) {
        let finisher = TaskFinisher(handle)
        handle.setExpirationHandler { [runtime] in
            runtime()?.expireNow()            // flag + one quiesce, no await
            finisher.finish(success: false)
        }
        Task {
            let ok = await performRefresh(deadline: .after(Self.refreshBudget))
            finisher.finish(success: ok)
        }
    }

    func handleProcessing(_ handle: any BackgroundTaskHandle) {
        let finisher = TaskFinisher(handle)
        handle.setExpirationHandler { [runtime] in
            runtime()?.expireNow()
            finisher.finish(success: false)
        }
        Task {
            let ok = await performProcessing(deadline: .after(Self.processingBudget))
            finisher.finish(success: ok)
        }
    }

    /// One bounded drain (plain async function, spec 7.4). Returns whether the wake finished cleanly.
    func performRefresh(deadline: Deadline) async -> Bool {
        guard let rt = runtime() else { await keepChainAlive(); return false }
        let s = await rt.wake(reason: .refresh, deadline: deadline)
        return Self.succeeded(s)
    }

    func performProcessing(deadline: Deadline) async -> Bool {
        guard let rt = runtime() else { await keepChainAlive(); return false }
        let s = await rt.wake(reason: .processing, deadline: deadline)
        return Self.succeeded(s)
    }

    /// How long after a wake that found no runtime (assembly failed, protected data locked) the next refresh may begin.
    static let noRuntimeRetry: TimeInterval = 15 * 60

    /// A wake whose runtime could not be built would otherwise end the refresh chain until the owner opens the app: the runtime is what
    /// normally schedules the next wake. Only while the harness is enabled (a disabled harness has no chain to keep).
    func keepChainAlive(settings: HarnessSettings = .shared, now: Date = Date()) async {
        guard settings.enabled else { return }
        await scheduleRefresh(earliest: now.addingTimeInterval(Self.noRuntimeRetry))
    }

    static func succeeded(_ s: WakeSummary) -> Bool {
        s.skip == nil && !s.stoppedByDeadline && (s.drain?.finishedCleanly ?? true)
    }

    // MARK: Scheduling

    @discardableResult func scheduleRefresh(earliest: Date) async -> Bool {
        guard isRegistered else { return false }
        return await submitIfNoneOutstanding(Self.refreshID) {
            let r = BGAppRefreshTaskRequest(identifier: Self.refreshID); r.earliestBeginDate = earliest; return r
        }
    }

    @discardableResult func scheduleProcessing() async -> Bool {
        guard isRegistered else { return false }
        return await submitIfNoneOutstanding(Self.processingID) {
            let r = BGProcessingTaskRequest(identifier: Self.processingID)
            r.requiresNetworkConnectivity = true; r.requiresExternalPower = false; return r
        }
    }

    /// `getPendingTaskRequests` first (spec 4.1a item 3). `notPermitted`, `unavailable` and `tooManyPendingTaskRequests`
    /// are non-fatal; they mean "no background" and the caller records it in `ResidencyStatus`.
    private func submitIfNoneOutstanding(_ id: String, _ make: () -> BGTaskRequest) async -> Bool {
        let pending = await BGTaskScheduler.shared.pendingTaskRequests()
        if pending.contains(where: { $0.identifier == id }) { return true }
        do { try await BackgroundTaskSubmitter.submit(make()); return true }       // iOS 27: `submitTaskRequest(_:)`; the sync call is deprecated there
        catch { return false }
    }

    func cancelAll() { BGTaskScheduler.shared.cancelAllTaskRequests() }

    // MARK: Identifier check (SelfTest, spec 4.3)

    /// Every identifier the code can submit must match an entry of `BGTaskSchedulerPermittedIdentifiers` as a glob.
    static func identifiersMatchPlist(_ permitted: [String], extra: [String] = []) -> (ok: Bool, missing: [String]) {
        let ids = allSubmittable + [continuedPrefix + "hrun_ab12"] + extra
        let missing = ids.filter { id in !permitted.contains { Self.glob($0, matches: id) } }
        return (missing.isEmpty, missing)
    }

    static func glob(_ pattern: String, matches s: String) -> Bool {
        guard pattern.hasSuffix("*") else { return pattern == s }
        return s.hasPrefix(String(pattern.dropLast()))
    }
}
