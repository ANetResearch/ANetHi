import CoreML
import Foundation
import HiCore
import HiTokenizer

/// 隐私引擎：管理金融模型的生命周期，并给 HiBrain 提供当前可用的检测器组合。
/// - 模型目录：`<dir>/privacy-fin.mlmodelc` + `<dir>/xlmr-tok.bin`（开发期用 devicectl 拷入，正式版首次下载/ODR）。
/// - 首次在 ANE 上加载约 20 秒（编译，系统会缓存；之后 <1 秒）：在后台预热，未就绪时只用规则层。
/// - 内存告警或闲置时 unload()。
public final class PrivacyEngine: @unchecked Sendable {
    public enum State: Equatable, Sendable {
        case missing            // 没有模型文件
        case idle               // 有文件，未加载
        case warming
        case ready
        case failed(String)
    }

    public let directory: URL
    private let lock = NSLock()
    private var _state: State
    private var detector: FinanceModelDetector?
    private var lastUsed = Date()

    public static let modelName = "privacy-fin.mlmodelc"
    public static let tokenizerName = "xlmr-tok.bin"

    public init(directory: URL, defaults: UserDefaults = .standard) {
        self.directory = directory
        self.defaults = defaults
        _state = Self.filesPresent(directory) ? .idle : .missing
    }

    public var state: State { lock.withLock { _state } }

    static func filesPresent(_ dir: URL) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: dir.appendingPathComponent(modelName).path)
            && fm.fileExists(atPath: dir.appendingPathComponent(tokenizerName).path)
    }

    /// 当前检测器组合（同步快照，供 HiBrain 每次外发使用）。
    public func detectors() -> [any PrivacyDetector] {
        lock.lock(); defer { lock.unlock() }
        lastUsed = Date()
        if _state == .ready, let detector { return [RegexDetector(), detector] }
        return [RegexDetector()]
    }

    public enum Backend: String, Sendable { case gpu, neuralEngine }

    private var warmTask: Task<Void, Never>?
    /// 当前在用的计算单元（ready 时有效）。
    public private(set) var backend: Backend = .gpu
    /// 最近一次预热的分段耗时（诊断用）。
    public private(set) var warmReport = ""
    private let defaults: UserDefaults
    static let aneFailKey = "privacy.ane.failures"
    /// ANE 判定为"真的跑在 ANE 上"的单窗（≤128 token）延迟上限。正常约 11ms，退化时约 270ms。
    static let aneOKMillis = 60

    /// 预热分两段（A15 实测 ANE 编译时好时坏：成功约 20 秒、之后 <1 秒；失败约 90 秒且退化到慢路径、占 1.5GB）：
    /// 1. 先用 GPU（约 1 秒加载、短文本约 100ms），立即 ready；
    /// 2. 再在后台试 ANE，实测够快才切换并释放 GPU 那份；退化则立刻丢弃。连续失败 2 次后不再尝试。
    /// 并发调用共享同一次预热；返回时第 1 段已结束（第 2 段可能仍在后台）。
    public func prewarm(tryNeuralEngine: Bool = true) async {
        let task: Task<Void, Never>? = lock.withLock {
            if let warmTask { return warmTask }
            if _state == .missing, Self.filesPresent(directory) { _state = .idle }
            let retry: Bool = { if case .failed = _state { return true }; return false }()
            guard _state == .idle || retry else { return nil }
            _state = .warming
            let dir = directory
            let t = Task { [weak self] in
                let clock = ContinuousClock()
                do {
                    var t0 = clock.now
                    let tok = try XLMRTokenizer(contentsOf: dir.appendingPathComponent(Self.tokenizerName))
                    let tTok = Self.ms(clock.now - t0)
                    t0 = clock.now
                    let gpu = FinanceModelDetector(modelURL: dir.appendingPathComponent(Self.modelName), tokenizer: tok, computeUnits: .cpuAndGPU)
                    try await gpu.load()
                    _ = try await gpu.detect(Self.probe)
                    let tGPU = Self.ms(clock.now - t0)
                    self?.finishWarm(detector: gpu, backend: .gpu, report: "tokenizer=\(tTok)ms gpu=\(tGPU)ms", error: nil)
                } catch {
                    self?.finishWarm(detector: nil, backend: .gpu, report: "", error: error)
                }
            }
            warmTask = t
            return t
        }
        await task?.value
        if tryNeuralEngine { upgradeToNeuralEngine() }
    }

    static let probe = "本月工资 32,000 元已到账，卡号尾号 8842。Payroll deposit of $8,450.00 to account ending 4471."
    static func ms(_ d: Duration) -> Int { Int(d / .milliseconds(1)) }

    private var aneTask: Task<Void, Never>?

    /// 后台尝试切到 ANE（见 prewarm 说明）。可重复调用；进行中或已在 ANE 上时无操作。
    public func upgradeToNeuralEngine() {
        lock.withLock {
            guard aneTask == nil, _state == .ready, backend == .gpu, let tok = detector?.tokenizer,
                  defaults.integer(forKey: Self.aneFailKey) < 2 else { return }
            let url = directory.appendingPathComponent(Self.modelName)
            aneTask = Task.detached(priority: .utility) { [weak self] in
                let clock = ContinuousClock()
                let t0 = clock.now
                let ane = FinanceModelDetector(modelURL: url, tokenizer: tok, computeUnits: .cpuAndNeuralEngine)
                var ok = false
                var note = ""
                do {
                    try await ane.load()
                    let tLoad = Self.ms(clock.now - t0)
                    _ = try await ane.detect(Self.probe)
                    let t1 = clock.now
                    _ = try await ane.detect(Self.probe)
                    let tRun = Self.ms(clock.now - t1)
                    ok = tRun <= Self.aneOKMillis
                    note = "ane load=\(tLoad)ms run=\(tRun)ms \(ok ? "ok" : "degraded")"
                } catch {
                    note = "ane error \(error)"
                }
                if !ok { await ane.unload() }
                self?.finishANE(ok ? ane : nil, note: note)
            }
        }
    }

    private func finishANE(_ ane: FinanceModelDetector?, note: String) {
        let old: FinanceModelDetector? = lock.withLock {
            aneTask = nil
            warmReport += " " + note
            let fails = defaults.integer(forKey: Self.aneFailKey)
            defaults.set(ane == nil ? fails + 1 : 0, forKey: Self.aneFailKey)
            guard let ane, _state == .ready else { return nil }
            let old = detector
            detector = ane
            backend = .neuralEngine
            return old
        }
        if let old { Task { await old.unload() } }
    }

    private func finishWarm(detector d: FinanceModelDetector?, backend b: Backend, report: String, error: Error?) {
        lock.withLock {
            warmTask = nil
            warmReport = report
            if let d { detector = d; backend = b; _state = .ready } else { _state = .failed("\(error.map { "\($0)" } ?? "unknown")") }
        }
    }

    /// 内存告警 / 闲置超时：释放模型（规则层继续工作）。
    public func unload() {
        let d: FinanceModelDetector? = lock.withLock {
            let d = detector
            detector = nil
            if _state == .ready { _state = .idle }
            backend = .gpu
            return d
        }
        if let d { Task { await d.unload() } }
    }

    /// 闲置超过 `seconds` 则卸载。
    public func unloadIfIdle(seconds: TimeInterval = 300) {
        let idle = lock.withLock { Date().timeIntervalSince(lastUsed) > seconds }
        if idle { unload() }
    }
}
