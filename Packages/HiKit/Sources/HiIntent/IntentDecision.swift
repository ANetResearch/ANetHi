import Foundation

// 公开 API（规格 §8.1）：
//   HeadResult<Label>   一个头的输出：按概率降序的 (label, probability)，top / topProbability / margin。
//   IntentDecision      三个头（mode / place / affirm）+ source（jev / rules）+ 延迟（毫秒）。
//   IntentDecider       `decide(_:) async -> IntentDecision`；JevDecider（Core ML，RUNTIME 流）与 RulesDecider 都实现它。
// 概率已按每个头自己的温度校准（jev.json 的 temperature）；策略层再叠加个人偏置，见 IntentPolicy。

public struct HeadResult<Label: Hashable & Sendable & CaseIterable>: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public let label: Label
        public let probability: Double
    }

    /// 按概率降序；同概率时按 `Label.allCases` 的顺序（确定性）。
    public let ranked: [Entry]

    public var top: Label { ranked[0].label }
    public var topProbability: Double { ranked[0].probability }
    public var second: Entry? { ranked.count > 1 ? ranked[1] : nil }
    /// p(top) - p(second)。
    public var margin: Double { topProbability - (second?.probability ?? 0) }

    public func probability(of label: Label) -> Double {
        ranked.first { $0.label == label }?.probability ?? 0
    }

    /// 由（未必归一化的）非负权重构造；缺失的标签按 0；总和 <= 0 时均匀分布。
    public init(probabilities: [Label: Double]) {
        let all = Array(Label.allCases)
        var weights = all.map { max(0, probabilities[$0] ?? 0) }
        var sum = weights.reduce(0, +)
        if !(sum > 0) || !sum.isFinite {
            weights = Array(repeating: 1, count: all.count)
            sum = Double(all.count)
        }
        let entries = all.enumerated().map { (i, l) in (i, Entry(label: l, probability: weights[i] / sum)) }
        ranked = entries.sorted { a, b in
            a.1.probability != b.1.probability ? a.1.probability > b.1.probability : a.0 < b.0
        }.map(\.1)
    }

    /// 由原始 logits（顺序 = `labels`）经温度 softmax 构造。`labels` 与 logits 等长。
    public init(logits: [Double], labels: [Label], temperature: Double = 1) {
        precondition(logits.count == labels.count && !labels.isEmpty, "logits / labels 不等长")
        let t = temperature > 0 ? temperature : 1
        let scaled = logits.map { $0 / t }
        let m = scaled.max() ?? 0
        let exps = scaled.map { exp($0 - m) }
        var dict: [Label: Double] = [:]
        for (l, e) in zip(labels, exps) { dict[l] = e }
        self.init(probabilities: dict)
    }
}

public enum DecisionSource: String, Sendable, Codable {
    case jev, rules
}

public struct IntentDecision: Sendable, Equatable {
    public var mode: HeadResult<IntentMode>
    /// where 头。对非 task 的输入也有值，只在 mode = task 时被使用。
    public var place: HeadResult<TaskPlace>
    /// affirm 头。只在 mode = reply 且 stage 是审批 / agent 提问时被使用。
    public var affirm: HeadResult<AffirmLabel>
    public var source: DecisionSource
    /// 推理耗时（毫秒）。
    public var latencyMs: Double

    public init(mode: HeadResult<IntentMode>, place: HeadResult<TaskPlace>, affirm: HeadResult<AffirmLabel>,
                source: DecisionSource, latencyMs: Double = 0) {
        self.mode = mode
        self.place = place
        self.affirm = affirm
        self.source = source
        self.latencyMs = latencyMs
    }
}

public protocol IntentDecider: Sendable {
    func decide(_ ctx: DecisionContext) async -> IntentDecision
}
