import CoreML
import Foundation
import HiCore
import HiTokenizer

/// 金融隐私模型检测器（privacy-codec ckpt-xlmr-s12 → Core ML，裁剪词表）。
/// 推理与 training/train.py:char_probabilities + spans.py:spans_from 对齐：
/// 512 窗口、重叠 128；token 概率平均后摊到字符；P(O) < 阈值即敏感；跨单个空格连接；按行切分；类别多数票。
/// 只在主 App 里使用（模型几百 MB），扩展只用规则层。
public actor FinanceModelDetector: PrivacyDetector {
    public nonisolated let id = DetectorID.financeModel

    public static let labels = ["O", "fin_payment_account", "fin_auth_secret", "fin_transaction_ref", "fin_transaction_date",
                                "fin_transaction_amount", "fin_counterparty", "fin_transaction_context", "fin_balance_asset",
                                "fin_income_payroll", "fin_tax_detail", "fin_credit_risk", "fin_product_terms",
                                "fin_investment_position", "fin_insurance_claim", "fin_kyc_profile"]

    let modelURL: URL
    nonisolated let tokenizer: XLMRTokenizer
    let computeUnits: MLComputeUnits
    public let threshold: Float
    let maxLength = 512
    let stride = 128
    let shapes = [128, 256, 512]
    private var model: MLModel?

    public init(modelURL: URL, tokenizer: XLMRTokenizer, computeUnits: MLComputeUnits = .cpuAndNeuralEngine, threshold: Float = 0.5) {
        self.modelURL = modelURL
        self.tokenizer = tokenizer
        self.computeUnits = computeUnits
        self.threshold = threshold
    }

    public func load() async throws {
        guard model == nil else { return }
        let cfg = MLModelConfiguration()
        cfg.computeUnits = computeUnits
        model = try await MLModel.load(contentsOf: modelURL, configuration: cfg)
    }

    /// 内存告警或长时间闲置时调用。
    public func unload() { model = nil }

    public func detect(_ text: String) async throws -> [PrivacySpan] {
        let units = Array(text.utf16)
        guard !units.isEmpty else { return [] }
        let probs = try await charProbabilities(text, count: units.count)
        return Self.spans(units: units, probs: probs, threshold: threshold).map { s in
            PrivacySpan(range: s.range, kind: Self.kind(for: s.label), confidence: s.confidence, source: .financeModel)
        }
    }

    static func kind(for label: Int) -> PrivacyKind {
        switch labels[label] {
        case "fin_payment_account": .account
        case "fin_auth_secret": .secret
        case "fin_transaction_amount", "fin_balance_asset", "fin_income_payroll", "fin_tax_detail",
             "fin_investment_position", "fin_insurance_claim": .money
        default: .finText
        }
    }

    // MARK: 推理

    /// 与 HF return_overflowing_tokens(max_length, stride) 一致的窗口：每窗 <s> + 至多 510 个 token + </s>，相邻窗重叠 stride 个。
    func windows(_ enc: XLMRTokenizer.Encoding) -> [(ids: [Int32], offsets: [Range<Int>])] {
        let body = Array(zip(enc.ids, enc.offsets).dropFirst().dropLast())
        let room = maxLength - 2
        var out: [(ids: [Int32], offsets: [Range<Int>])] = []
        var start = 0
        repeat {
            let chunk = body[start..<min(body.count, start + room)]
            out.append(([tokenizer.bosID] + chunk.map(\.0) + [tokenizer.eosID], [0..<0] + chunk.map(\.1) + [0..<0]))
            if start + room >= body.count { break }
            start += room - stride
        } while true
        return out
    }

    func charProbabilities(_ text: String, count n: Int) async throws -> [[Float]] {
        try await load()
        guard let model else { return [] }
        let L = Self.labels.count
        var probs = [[Float]](repeating: [Float](repeating: 0, count: L), count: n)
        var counts = [Float](repeating: 0, count: n)
        for w in windows(tokenizer.encode(text)) {
            let len = shapes.first { $0 >= w.ids.count } ?? maxLength
            let ids = try MLMultiArray(shape: [1, NSNumber(value: len)], dataType: .int32)
            let mask = try MLMultiArray(shape: [1, NSNumber(value: len)], dataType: .int32)
            for i in 0..<len {
                ids[i] = NSNumber(value: i < w.ids.count ? w.ids[i] : tokenizer.padID)
                mask[i] = NSNumber(value: i < w.ids.count ? 1 : 0)
            }
            let input = try MLDictionaryFeatureProvider(dictionary: ["input_ids": ids, "attention_mask": mask])
            let out = try Self.predict(model, input)
            guard let p = out.featureValue(for: "probs")?.multiArrayValue else { continue }
            // 按内存步长读（ANE 输出常带对齐填充，且多为 Float16；MLMultiArray 的线性下标不处理填充）。
            let row = Self.rows(p, tokens: w.offsets.count, labels: L)
            for (t, r) in w.offsets.enumerated() where !r.isEmpty {
                for c in r where c < n {
                    for k in 0..<L { probs[c][k] += row[t * L + k] }
                    counts[c] += 1
                }
            }
        }
        for c in 0..<n {
            if counts[c] > 0 { for k in 0..<L { probs[c][k] /= counts[c] } } else { probs[c][0] = 1 }
        }
        return probs
    }

    /// 把 [1, T, L] 输出按真实步长拷成紧凑的 Float 数组（只取前 tokens 行）。
    static func rows(_ p: MLMultiArray, tokens: Int, labels L: Int) -> [Float] {
        let st = p.strides.map(\.intValue)
        var out = [Float](repeating: 0, count: tokens * L)
        p.withUnsafeBytes { raw in
            for t in 0..<tokens {
                for k in 0..<L {
                    let i = t * st[1] + k * st[2]
                    switch p.dataType {
                    case .float16: out[t * L + k] = Float(raw.load(fromByteOffset: i * 2, as: Float16.self))
                    case .double: out[t * L + k] = Float(raw.load(fromByteOffset: i * 8, as: Double.self))
                    default: out[t * L + k] = raw.load(fromByteOffset: i * 4, as: Float.self)
                    }
                }
            }
        }
        return out
    }

    /// 同步推理（在 actor 上执行，不跨隔离域传递 MLModel）。
    static func predict(_ m: MLModel, _ i: MLFeatureProvider) throws -> MLFeatureProvider { try m.prediction(from: i) }

    // MARK: spans_from（training/spans.py）

    struct RawSpan { var range: Range<Int>; var label: Int; var confidence: Float }

    static func spans(units: [UInt16], probs: [[Float]], threshold: Float) -> [RawSpan] {
        let n = units.count
        let space: UInt16 = 0x20, tab: UInt16 = 0x09, nl: UInt16 = 0x0A
        func isSpace(_ u: UInt16) -> Bool { u == space || u == tab || u == nl || u == 0x0D || u == 0x0B || u == 0x0C || u == 0x3000 || u == 0xA0 }
        var active = probs.map { $0[0] < threshold }
        var fin = probs.map { p -> Int in
            var best = 1
            for k in 2..<p.count where p[k] > p[best] { best = k }
            return best
        }
        var i = 0
        while i < n {
            if !active[i], units[i] == space || units[i] == tab, i > 0, active[i - 1] {
                var j = i
                while j < n, units[j] == space || units[j] == tab, !active[j] { j += 1 }
                if j < n, active[j], j - i <= 1 {
                    for k in i..<j { active[k] = true; fin[k] = fin[i - 1] }
                }
                i = j
                continue
            }
            i += 1
        }
        var out: [RawSpan] = []
        i = 0
        while i < n {
            if !active[i] || isSpace(units[i]) { i += 1; continue }
            var j = i
            while j < n, active[j], units[j] != nl { j += 1 }
            var end = j
            while end > i, isSpace(units[end - 1]) { end -= 1 }
            var votes = [Int: Int]()
            for k in i..<end { votes[fin[k], default: 0] += 1 }
            let label = votes.max { a, b in a.value != b.value ? a.value < b.value : a.key > b.key }?.key ?? 1
            let conf = (i..<end).map { 1 - probs[$0][0] }.reduce(0, +) / Float(max(1, end - i))
            out.append(RawSpan(range: i..<end, label: label, confidence: conf))
            i = j
        }
        return out
    }
}
