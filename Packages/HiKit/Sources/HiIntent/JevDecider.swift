#if canImport(CoreML)
import CoreML
import Foundation

// 公开 API（规格 §8.1）：
//   JevDecider(directory:computeUnits:cacheDirectory:)   Core ML 版 IntentDecider。目录里要有 HiIntent.mlpackage（或已编译的 .mlmodelc）、tokenizer.json、jev.json。
//   prewarm()          在后台线程编译（缓存到 Caches）并加载模型；可重复调用，并发调用合并成一次。
//   unload()           丢掉模型与分词器（内存告警时调用）；下一次 decide / prewarm 会重新加载。
//   predict(_:)        throws；返回 IntentDecision（source = .jev）。出错时调用方回退到 RulesDecider。
//   decide(_:)         IntentDecider 的入口：predict 出错（模型缺失 / 损坏 / 推理失败）就返回 RulesDecider 的结果（source = .rules），从不抛出。
// 推理：前缀 id + 正文 + 后缀 id，左 pad 到 jev.json `shapes` 里 >= 长度的最小形状（jev.json 有 `functions` 时，每个形状加载包里对应的静态函数）（input_ids / attention_mask 都是 Int32 [1, L]），
// 三个头的 logits 各自除以 jev.json 的温度后 softmax。个人偏置与阈值在 IntentPolicy 里，不在这里。

public struct JevTimings: Sendable, Equatable {
    public var tokenizeMs: Double
    public var inferMs: Double
    public var tokenCount: Int
    public var shape: Int
    public var truncated: Bool
}

public actor JevDecider: IntentDecider {
    public nonisolated let files: JevModelFiles
    public nonisolated let computeUnits: MLComputeUnits
    nonisolated let cacheDirectory: URL
    private let fallback: RulesDecider

    private var model: MLModel?
    /// 多函数包：形状 -> 该形状的静态函数模型（共享同一份权重）。单函数包为空。
    private var functionModels: [Int: MLModel] = [:]
    private var tokenizer: JevTokenizer?
    private var loading: Task<Void, Error>?
    /// 最近一次 `load` 的耗时（秒）：含编译（首次）或读缓存。
    public private(set) var lastLoadSeconds: Double?
    /// 最近一次加载是否编译了模型（false = 命中缓存 / 直接加载 .mlmodelc）。
    public private(set) var lastLoadCompiled = false

    public init(directory: URL, computeUnits: MLComputeUnits = .cpuOnly, cacheDirectory: URL? = nil, fallback: RulesDecider = RulesDecider()) {
        files = JevModelFiles(directory: directory)
        self.computeUnits = computeUnits
        self.cacheDirectory = cacheDirectory
            ?? (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory)
                .appendingPathComponent("HiIntent", isDirectory: true)
        self.fallback = fallback
    }

    public var isLoaded: Bool { (model != nil || !functionModels.isEmpty) && tokenizer != nil }
    public var config: JevConfig? { tokenizer?.config }

    // MARK: 加载

    public func prewarm() async throws {
        if isLoaded { return }
        if let t = loading { return try await t.value }
        let t = Task { try await self.load() }
        loading = t
        defer { loading = nil }
        try await t.value
    }

    public func unload() {
        model = nil
        functionModels = [:]
        tokenizer = nil
    }

    private func load() async throws {
        guard files.isComplete else { throw JevError.missingFile(files.directory.path) }
        let t0 = ContinuousClock.now
        let tok = try JevTokenizer(files: files)
        var compiled = false
        let url: URL
        if FileManager.default.fileExists(atPath: files.compiled.path) {
            url = files.compiled
        } else {
            (url, compiled) = try await compiledModel(config: tok.config)
        }
        do {
            try await loadModels(at: url, config: tok.config)
        } catch where !compiled && url != files.compiled {
            // 缓存里的编译产物坏了（系统升级 / 被截断）：删掉重编一次。
            try? FileManager.default.removeItem(at: url)
            let (fresh, _) = try await compiledModel(config: tok.config)
            try await loadModels(at: fresh, config: tok.config)
            compiled = true
        }
        tokenizer = tok
        lastLoadCompiled = compiled
        lastLoadSeconds = Self.ms(ContinuousClock.now - t0) / 1000
    }

    /// 单函数包：一个 MLModel；多函数包（jev.json `functions`）：每个形状一个静态函数的 MLModel。
    /// 配置就地新建（MLModelConfiguration 不是 Sendable，不能在闭包里捕获后跨 await 传）。
    private func loadModels(at url: URL, config: JevConfig) async throws {
        if let functions = config.functions {
            var loaded: [Int: MLModel] = [:]
            for shape in config.shapes {
                let c = MLModelConfiguration()
                c.computeUnits = computeUnits
                c.functionName = functions[String(shape)]
                loaded[shape] = try await MLModel.load(contentsOf: url, configuration: c)
            }
            functionModels = loaded
            model = nil
        } else {
            let c = MLModelConfiguration()
            c.computeUnits = computeUnits
            model = try await MLModel.load(contentsOf: url, configuration: c)
            functionModels = [:]
        }
    }

    /// mlpackage → mlmodelc，缓存在 Caches/HiIntent/<sha 前 16 位>-<系统版本>.mlmodelc（系统升级后 Core ML 编译产物可能不兼容，所以键里带系统版本）。
    private func compiledModel(config: JevConfig) async throws -> (URL, Bool) {
        let fm = FileManager.default
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let sha = config.modelSHA.isEmpty ? "nosha" : String(config.modelSHA.prefix(16))
        let dest = cacheDirectory.appendingPathComponent("\(sha)-\(os.majorVersion).\(os.minorVersion).mlmodelc", isDirectory: true)
        if fm.fileExists(atPath: dest.path) { return (dest, false) }
        try fm.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        var dir = cacheDirectory
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? dir.setResourceValues(v)
        let tmp = try await MLModel.compileModel(at: files.package)
        try? fm.removeItem(at: dest)
        do { try fm.moveItem(at: tmp, to: dest) } catch { try fm.copyItem(at: tmp, to: dest); try? fm.removeItem(at: tmp) }
        // 清掉旧版本的缓存。
        for old in (try? fm.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil)) ?? [] where old.lastPathComponent != dest.lastPathComponent && old.pathExtension == "mlmodelc" {
            try? fm.removeItem(at: old)
        }
        return (dest, true)
    }

    // MARK: 推理

    public func decide(_ ctx: DecisionContext) async -> IntentDecision {
        do { return try await predict(ctx) } catch { return await fallback.decide(ctx) }
    }

    public func predict(_ ctx: DecisionContext) async throws -> IntentDecision {
        try await predictWithTimings(ctx).decision
    }

    public func predictWithTimings(_ ctx: DecisionContext) async throws -> (decision: IntentDecision, timings: JevTimings) {
        try await prewarm()
        guard isLoaded, let tokenizer else { throw JevError.missingFile("model unloaded") }
        let clock = ContinuousClock()
        let t0 = clock.now
        let toks = tokenizer.tokens(for: ctx)
        let t1 = clock.now
        let cfg = tokenizer.config
        let (mode, place, affirm, shape) = try run(cfg, toks.ids)
        let t2 = clock.now
        let total = Self.ms(clock.now - t0)
        let timings = JevTimings(tokenizeMs: Self.ms(t1 - t0), inferMs: Self.ms(t2 - t1), tokenCount: toks.ids.count, shape: shape, truncated: toks.truncated)
        return (IntentDecision(mode: mode, place: place, affirm: affirm, source: .jev, latencyMs: total), timings)
    }

    /// 一次前向：pad、选形状、读三个头并校准。`ids` 已含前后缀。
    private func run(_ cfg: JevConfig, _ tokenIDs: [Int32]) throws -> (HeadResult<IntentMode>, HeadResult<TaskPlace>, HeadResult<AffirmLabel>, Int) {
        guard let shape = cfg.shapes.first(where: { $0 >= tokenIDs.count }) else { throw JevError.badConfig("no shape for \(tokenIDs.count) tokens") }
        guard let model = functionModels[shape] ?? self.model else { throw JevError.missingFile("model unloaded") }
        let ids = try MLMultiArray(shape: [1, NSNumber(value: shape)], dataType: .int32)
        let mask = try MLMultiArray(shape: [1, NSNumber(value: shape)], dataType: .int32)
        let ip = ids.dataPointer.bindMemory(to: Int32.self, capacity: shape)
        let mp = mask.dataPointer.bindMemory(to: Int32.self, capacity: shape)
        let pad = shape - tokenIDs.count
        for i in 0..<shape {
            ip[i] = i < pad ? cfg.padID : tokenIDs[i - pad]
            mp[i] = i < pad ? 0 : 1
        }
        let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["input_ids": ids, "attention_mask": mask]))
        func head<L: Hashable & Sendable & CaseIterable>(_ name: String, _ labels: [L]) throws -> HeadResult<L> {
            guard let arr = out.featureValue(for: name)?.multiArrayValue, let h = cfg.head(name) else { throw JevError.badOutput(name) }
            let v = Self.readFloats(arr, count: labels.count)
            guard v.count == labels.count, v.allSatisfy(\.isFinite) else { throw JevError.badOutput("\(name) not finite") }
            return HeadResult(logits: v.map(Double.init), labels: labels, temperature: h.temperature)
        }
        return (try head("mode", Array(IntentMode.allCases)), try head("where", Array(TaskPlace.allCases)), try head("affirm", Array(AffirmLabel.allCases)), shape)
    }

    /// 测试用：直接给 token id（含前后缀），跳过序列化与分词。
    func predict(tokenIDs: [Int32]) async throws -> IntentDecision {
        try await prewarm()
        guard isLoaded, let tokenizer else { throw JevError.missingFile("model unloaded") }
        let t0 = ContinuousClock.now
        let (m, p, a, _) = try run(tokenizer.config, tokenIDs)
        return IntentDecision(mode: m, place: p, affirm: a, source: .jev, latencyMs: Self.ms(ContinuousClock.now - t0))
    }

    static func ms(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }

    /// 按真实步长读前 `count` 个值（输出可能是 Float16，且可能带对齐填充）。
    static func readFloats(_ a: MLMultiArray, count: Int) -> [Float] {
        let stride = a.strides.last?.intValue ?? 1
        return a.withUnsafeBytes { raw in
            (0..<count).map { k in
                let i = k * stride
                switch a.dataType {
                case .float16: return Float(raw.loadUnaligned(fromByteOffset: i * 2, as: Float16.self))
                case .double: return Float(raw.loadUnaligned(fromByteOffset: i * 8, as: Double.self))
                default: return raw.loadUnaligned(fromByteOffset: i * 4, as: Float.self)
                }
            }
        }
    }
}
#endif
