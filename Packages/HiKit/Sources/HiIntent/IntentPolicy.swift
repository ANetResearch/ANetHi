import Foundation

// 公开 API（规格 §8.2）：
//   IntentPolicyConfig   阈值（缺省 = 规格 §5 / jev.json）、安全次序、两个辅助阈值。
//   PersonalBias         每个模式的 logit 偏置（§8.5），见 CorrectionLog.swift。
//   ManualIntent         用户手选的模式词（可带 place）；永远优先。
//   IntentPolicy.resolve(decision:context:bias:manual:) -> ResolvedIntent
//     1. 个人偏置加到 mode 的 logit（logit = ln p，等价于 p * e^bias 再归一化）；
//     2. 硬约束：stage = none 时 reply 不可能（重新归一化）；没有已配对电脑时 where = computer 不可能：本机能做就立刻在本机做
//        （`phoneUnpaired`，Trace 诚实地说「没有配对的电脑」），本机也做不了才排队等配对（round 5，owner 反馈 1）；
//     3. p(top) >= 阈值(top) 就做 top；否则取前二里更安全的（recall, chat, note, remind, reply, app, task）。task 低于阈值永远不启动；
//        猜测不会落在 app 上，除非文字能被命令解析器解析（app 的动作就是那条命令；解析不了的 app 只会变成一次对话，不如次选）；
//     4. 手选永远赢（唯一例外：stage = none 时手选 reply 无对象，降为 chat）。
//   ResolvedIntent       最终动作：模式、task 的去向（phone / computer / 排队待配对 / 不可用）、affirm 预选、是否是猜测。

public struct IntentPolicyConfig: Sendable, Equatable {
    /// 每个模式的“可以直接执行”阈值。
    public var thresholds: [IntentMode: Double]
    public var safetyOrder: [IntentMode]
    /// affirm 头的 top（yes / no）至少这么高才预选。
    public var affirmPreselectMin: Double

    public init(thresholds: [IntentMode: Double] = IntentPolicyConfig.defaultThresholds,
                safetyOrder: [IntentMode] = IntentMode.safetyOrder,
                affirmPreselectMin: Double = 0.6) {
        self.thresholds = thresholds
        self.safetyOrder = safetyOrder
        self.affirmPreselectMin = affirmPreselectMin
    }

    /// 规格 §5 jev.json 里的 thresholds。
    public static let defaultThresholds: [IntentMode: Double] = [
        .note: 0.6, .remind: 0.6, .recall: 0.6, .chat: 0.5, .task: 0.8, .reply: 0.6, .app: 0.75,
    ]

    public static let `default` = IntentPolicyConfig()

    /// 由 jev.json 的 `thresholds`（字符串键）构造；缺少或未知的键用缺省 / 忽略。
    public static func fromJev(thresholds raw: [String: Double]) -> IntentPolicyConfig {
        var t = defaultThresholds
        for (k, v) in raw { if let m = IntentMode(rawValue: k) { t[m] = v } }
        return IntentPolicyConfig(thresholds: t)
    }

    public func threshold(_ m: IntentMode) -> Double { thresholds[m] ?? Self.defaultThresholds[m] ?? 0.6 }
    func rank(_ m: IntentMode) -> Int { safetyOrder.firstIndex(of: m) ?? safetyOrder.count }
}

/// 手选。place 只对 task 有意义。
public struct ManualIntent: Sendable, Equatable {
    public var mode: IntentMode
    public var place: TaskPlace?
    public init(mode: IntentMode, place: TaskPlace? = nil) {
        self.mode = mode
        self.place = place
    }
}

public enum TaskRoute: Sendable, Equatable {
    /// 本机 pi 内核。
    case phone
    /// 已配对电脑（ANet hand-over）。
    case computer
    /// 模型想去电脑，但没有已配对（且在用）的电脑：本机立刻做（round 5：以前这里排队等配对，什么都不发生）。
    /// Trace 说「On this phone · no computer paired」；Change 菜单仍列出 Task · computer。
    case phoneUnpaired
    /// 想去电脑但没配对，本机也做不了（或用户手选了电脑）：入队，配对后发送。
    case queuedForPairing
    /// 没有任何 agent 可用（本机未配置模型且没配对）。
    case unavailable
}

public struct ResolvedIntent: Sendable, Equatable {
    public var mode: IntentMode
    /// 仅 mode = task 时有值。
    public var route: TaskRoute?
    /// 仅 mode = reply 且 stage 是审批 / agent 提问、affirm 头够自信时有值（yes 或 no）。只做预选，用户仍要点。
    public var affirmPreselect: AffirmLabel?
    /// 没达到阈值，按“更安全者”猜的。
    public var isGuess: Bool
    public var isManual: Bool
    /// 策略自己（不含手选）会选的模式，写纠正日志时当 predicted。
    public var predicted: IntentMode
    /// 叠加偏置、应用硬约束后的 mode 分布。
    public var adjusted: HeadResult<IntentMode>
}

public struct IntentPolicy: Sendable {
    public var config: IntentPolicyConfig

    public init(config: IntentPolicyConfig = .default) {
        self.config = config
    }

    public func resolve(decision: IntentDecision, context: DecisionContext, bias: PersonalBias = .zero, manual: ManualIntent? = nil) -> ResolvedIntent {
        // 1 + 2：偏置与硬约束。
        var weights: [IntentMode: Double] = [:]
        for m in IntentMode.allCases {
            if m == .reply, context.stage == .empty { weights[m] = 0; continue }
            let p = max(decision.mode.probability(of: m), 1e-12)
            weights[m] = exp(log(p) + bias[m])
        }
        let adjusted = HeadResult<IntentMode>(probabilities: weights)

        // 3：阈值 / 更安全者。
        let top = adjusted.ranked[0]
        var chosen = top.label
        var guess = false
        if top.probability < config.threshold(top.label) {
            guess = true
            // 候选：去掉“解析不了的 app”（例：截图 + "save this"：task 0.49 / app 0.35 -> 原来猜成 app，结果只是一次对话，什么也没记下）。
            let appOK = AppCommandParser.parse(context.text) != nil
            let pool = adjusted.ranked.filter { $0.label != .app || appOK }
            let first = pool.first?.label ?? top.label
            chosen = first
            if pool.count > 1, config.rank(pool[1].label) < config.rank(first) { chosen = pool[1].label }   // task 排在最后：低于阈值永远不启动
        }
        let predicted = chosen

        // 4：手选。
        var mode = chosen
        var isManual = false
        if let manual {
            isManual = true
            guess = false
            mode = (manual.mode == .reply && context.stage == .empty) ? .chat : manual.mode
        }

        let route: TaskRoute? = mode == .task ? route(decision: decision, context: context, preferred: isManual ? manual?.place : nil) : nil
        var affirm: AffirmLabel?
        if mode == .reply, context.stage.wantsAffirm {
            let a = decision.affirm
            if a.top != .other, a.topProbability >= config.affirmPreselectMin { affirm = a.top }
        }
        return ResolvedIntent(mode: mode, route: route, affirmPreselect: affirm, isGuess: guess, isManual: isManual, predicted: predicted, adjusted: adjusted)
    }

    /// task 的去向（§8.2 第 2 条）。
    func route(decision: IntentDecision, context: DecisionContext, preferred: TaskPlace?) -> TaskRoute {
        let phoneOK = context.agents.phoneCapable
        let computerOK = context.agents.computerCapable
        let want = preferred ?? decision.place.top
        switch want {
        case .phone:
            if phoneOK { return .phone }
            return computerOK ? .computer : .unavailable
        case .computer:
            if computerOK { return .computer }
            // 手选 computer 时尊重手选：本机能做也不改道，只排队。
            // 否则没有电脑就不等：本机能做就本机做，不看 phone 头的概率（「帮我调研一下康冠科技」where = computer p 0.99，以前排队，什么都没跑）。
            if preferred == nil, phoneOK { return .phoneUnpaired }
            return .queuedForPairing
        }
    }
}
