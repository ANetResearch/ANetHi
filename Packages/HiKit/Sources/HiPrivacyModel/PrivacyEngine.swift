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

    public init(directory: URL) {
        self.directory = directory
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

    /// 加载并预热（跑一次短文本，触发 ANE 编译）。可在后台任务或启动后空闲时调用；重复调用无副作用。
    public func prewarm(computeUnits: MLComputeUnits = .cpuAndNeuralEngine) async {
        let proceed: Bool = lock.withLock {
            if _state == .missing, Self.filesPresent(directory) { _state = .idle }
            guard _state == .idle || { if case .failed = _state { return true }; return false }() else { return false }
            _state = .warming
            return true
        }
        guard proceed else { return }
        do {
            let tok = try XLMRTokenizer(contentsOf: directory.appendingPathComponent(Self.tokenizerName))
            let d = FinanceModelDetector(modelURL: directory.appendingPathComponent(Self.modelName), tokenizer: tok, computeUnits: computeUnits)
            try await d.load()
            _ = try await d.detect("本月工资 32,000 元已到账，卡号尾号 8842。")
            lock.withLock { detector = d; _state = .ready }
        } catch {
            lock.withLock { _state = .failed("\(error)") }
        }
    }

    /// 内存告警 / 闲置超时：释放模型（规则层继续工作）。
    public func unload() {
        let d: FinanceModelDetector? = lock.withLock {
            let d = detector
            detector = nil
            if _state == .ready { _state = .idle }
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
