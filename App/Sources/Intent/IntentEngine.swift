import CoreML
import Foundation
import HiIntent
import OSLog
import UIKit

/// 端侧意图判别的 App 侧入口（规格 §5、§8.1）。输入框的模式词与发送路径（`NoteSession.router`）用 `IntentEngine.shared.decider` / `policy`；
/// 这里只负责：启动时在后台找到并加载 Jev 模型（Models/HiIntent 打进 bundle，或 Application Support/HiIntentModel），
/// 加载完成前（或没有模型、加载失败、内存告警卸载后）`decider` 给出 RulesDecider 的结果。
///
/// `decider` 是一个稳定的对象：拿着它不用怕换实现，每次 `decide` 在调用时才选 Jev 还是规则。
nonisolated final class IntentEngine: @unchecked Sendable {
    static let shared = IntentEngine()
    static let stateDidChange = Notification.Name("IntentEngine.stateDidChange")

    enum State: Equatable, Sendable {
        /// 还没 `start()`。
        case idle
        /// bundle 里没有模型（构建时没带 Models/HiIntent）：只用规则。
        case unavailable
        case loading
        case ready
        /// 内存告警后卸载；下一次 `decide` 会在后台重新加载，这一次先用规则。
        case unloaded
        case failed(String)
    }

    private let lock = NSLock()
    private var _state: State = .idle
    private var jev: JevDecider?
    private var _config: JevConfig?
    private var _loadSeconds: Double?
    private let logger = Logger(subsystem: "chat.anet.hi", category: "intent")
    let rules = RulesDecider()
    /// 默认只用 CPU：不占 GPU（后台不能用）、不触发 ANE 的十几秒首次编译；设备上的最佳单元由 jev-bench 场景量出来再定。
    let computeUnits: MLComputeUnits = .cpuOnly

    private init() {}

    var state: State { lock.withLock { _state } }
    /// 模型加载后的 jev.json（界面 / 策略阈值用）；未就绪为 nil。
    var config: JevConfig? { lock.withLock { _config } }
    var loadSeconds: Double? { lock.withLock { _loadSeconds } }
    /// 稳定的判别器：就绪走 Jev，否则规则。
    var decider: any IntentDecider { AdaptiveDecider(engine: self) }
    /// 策略：模型就绪用 jev.json 里的阈值，否则缺省阈值（同一组数字，见规格 §5）。
    var policy: IntentPolicy {
        guard let c = config else { return IntentPolicy() }
        return IntentPolicy(config: .fromJev(thresholds: c.thresholds))
    }

    /// Before a send: while the model is still loading (cold launch, the Action Button's first sentence), wait for it, at most
    /// `timeout`. Returns at once when it is ready, failed, unavailable or not started. Compile + load measured 1.0 s on the Mac.
    func settle(timeout: TimeInterval = 2.5) async {
        let deadline = Date().addingTimeInterval(timeout)
        while state == .loading, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Round 7 voice: the mic is about to listen and partial transcripts will be read while the owner talks, so there must be no
    /// load delay. Not started: start; unloaded after a memory warning: load again now rather than at the first partial.
    func warm() {
        switch state {
        case .idle: start()
        case .unloaded: load()
        default: break
        }
    }

    private func setState(_ s: State) {
        lock.withLock { _state = s }
        NotificationCenter.default.post(name: Self.stateDidChange, object: nil)
    }

    /// 模型目录：bundle 里的 `HiIntent/`，其次 Application Support/HiIntentModel（开发时可旁加载）。
    static func modelDirectory() -> URL? {
        var candidates: [URL] = []
        if let u = Bundle.main.url(forResource: "HiIntent", withExtension: nil) { candidates.append(u) }
        if let s = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false) {
            candidates.append(s.appendingPathComponent("HiIntentModel", isDirectory: true))
        }
        return candidates.first { JevModelFiles(directory: $0).isComplete }
    }

    /// 启动时调用一次；立即返回，编译 / 加载在后台。
    func start() {
        let begin: Bool = lock.withLock {
            guard _state == .idle else { return false }
            _state = .loading
            return true
        }
        guard begin else { return }
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { [weak self] _ in
            self?.unloadForMemory()
        }
        load()
    }

    private func load() {
        guard let dir = Self.modelDirectory() else {
            logger.info("jev: no model in this build, rules only")
            setState(.unavailable)
            return
        }
        let decider = lock.withLock { () -> JevDecider in
            if let j = jev { return j }
            let j = JevDecider(directory: dir, computeUnits: computeUnits)
            jev = j
            return j
        }
        setState(.loading)
        Task.detached(priority: .utility) { [self] in
            do {
                try await decider.prewarm()
                let cfg = await decider.config
                let secs = await decider.lastLoadSeconds
                lock.withLock { _config = cfg; _loadSeconds = secs }
                setState(.ready)
                logger.info("jev: ready sha \(cfg?.shortModelSHA ?? "?") in \(secs ?? -1, format: .fixed(precision: 2)) s")
            } catch {
                logger.error("jev: load failed: \(String(describing: error))")
                setState(.failed(String(describing: error)))
            }
        }
    }

    private func unloadForMemory() {
        guard state == .ready, let j = lock.withLock({ jev }) else { return }
        setState(.unloaded)
        Task.detached(priority: .utility) { await j.unload() }
    }

    fileprivate func readyDecider() -> JevDecider? {
        let (s, j) = lock.withLock { (_state, jev) }
        switch s {
        case .ready: return j
        case .unloaded: load()      // 下一次再用 Jev；这一次规则
        default: break
        }
        return nil
    }

    private struct AdaptiveDecider: IntentDecider {
        let engine: IntentEngine
        func decide(_ ctx: DecisionContext) async -> IntentDecision {
            if let j = engine.readyDecider() { return await j.decide(ctx) }
            return await engine.rules.decide(ctx)
        }
    }
}
