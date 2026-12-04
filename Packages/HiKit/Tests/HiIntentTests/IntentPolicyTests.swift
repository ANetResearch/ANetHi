import Foundation
import Testing
@testable import HiIntent

private func decision(_ mode: [IntentMode: Double], place: [TaskPlace: Double] = [.phone: 0.9, .computer: 0.1],
                      affirm: [AffirmLabel: Double] = [.yes: 0.1, .no: 0.1, .other: 0.8]) -> IntentDecision {
    IntentDecision(mode: HeadResult(probabilities: mode), place: HeadResult(probabilities: place), affirm: HeadResult(probabilities: affirm), source: .jev)
}

private func ctx(stage: StageKind = .empty, agents: AgentAvailability = .both, text: String = "x") -> DecisionContext {
    DecisionContext(stage: stage, stageAge: .now, agents: agents, text: text)
}

private let policy = IntentPolicy()

@Suite struct IntentPolicyTests {
    // MARK: 阈值与“更安全者”

    @Test func actsOnTopWhenAboveItsThreshold() {
        let r = policy.resolve(decision: decision([.note: 0.7, .chat: 0.3]), context: ctx())
        #expect(r.mode == .note)
        #expect(!r.isGuess && !r.isManual)
        #expect(r.predicted == .note)
    }

    @Test func thresholdsAreDifferentPerMode() {
        // chat 的阈值是 0.5，note 是 0.6：0.55 对 chat 够，对 note 不够。
        #expect(policy.resolve(decision: decision([.chat: 0.55, .recall: 0.45]), context: ctx()).isGuess == false)
        let n = policy.resolve(decision: decision([.note: 0.55, .recall: 0.45]), context: ctx())
        #expect(n.isGuess)
        #expect(n.mode == .recall) // recall 比 note 更安全
    }

    @Test func belowThresholdPicksSaferOfTopTwo() {
        // top = note 0.55 (< .6)，second = chat：chat 更安全
        let a = policy.resolve(decision: decision([.note: 0.55, .chat: 0.40, .task: 0.05]), context: ctx())
        #expect(a.mode == .chat && a.isGuess)
        // top = chat 0.45 (< .5)，second = note：chat 更安全，仍是 chat
        let b = policy.resolve(decision: decision([.chat: 0.45, .note: 0.40, .task: 0.15]), context: ctx())
        #expect(b.mode == .chat && b.isGuess)
        // top = app 0.6 (< .75)，second = chat -> chat
        let c = policy.resolve(decision: decision([.app: 0.6, .chat: 0.3, .note: 0.1]), context: ctx())
        #expect(c.mode == .chat)
    }

    @Test func taskIsNeverStartedBelowItsThreshold() {
        let r = policy.resolve(decision: decision([.task: 0.7, .recall: 0.2, .note: 0.1]), context: ctx())
        #expect(r.mode == .recall && r.isGuess && r.route == nil)
        let r2 = policy.resolve(decision: decision([.task: 0.79, .note: 0.21]), context: ctx())
        #expect(r2.mode == .note)
        let ok = policy.resolve(decision: decision([.task: 0.85, .note: 0.15]), context: ctx())
        #expect(ok.mode == .task && !ok.isGuess && ok.route == .phone)
    }

    @Test func secondPlaceTaskNeverWinsTheTieBreak() {
        let r = policy.resolve(decision: decision([.reply: 0.5, .task: 0.45, .note: 0.05]), context: ctx(stage: .approval))
        #expect(r.mode == .reply)
    }

    @Test func safetyOrderIsRecallChatNoteRemindReplyAppTask() {
        // 每一对 (top 低于阈值, second)：选择名次小的。
        let order = IntentMode.safetyOrder
        for i in order.indices {
            for j in order.indices where i != j {
                let top = order[i], second = order[j]
                let d = decision([top: 0.45, second: 0.44, order.first(where: { $0 != top && $0 != second })!: 0.11])
                let r = policy.resolve(decision: d, context: ctx(stage: .approval, text: "open approvals"))     // 能解析的命令：app 可以被猜中
                let want = min(i, j) == i ? top : second
                #expect(r.mode == want, "top \(top) second \(second)")
            }
        }
    }

    @Test func aGuessNeverLandsOnAnAppCommandThatDoesNotParse() {
        // 截图 + "save this"：task 0.49（低于 0.8）、app 0.35、note 0.1。原来猜成 app，结果只是一次对话。
        let d = decision([.task: 0.49, .app: 0.35, .note: 0.10, .chat: 0.06])
        let r = policy.resolve(decision: d, context: ctx(text: "save this"))
        #expect(r.mode == .note && r.isGuess)
        // 能解析的命令照常可以被猜中
        let ok = policy.resolve(decision: d, context: ctx(text: "open approvals"))
        #expect(ok.mode == .app && ok.isGuess)
        // 达到阈值的 app 不受影响（执行时解析不了就是“不是命令 · 改为回答”）
        #expect(policy.resolve(decision: decision([.app: 0.9, .chat: 0.1]), context: ctx(text: "save this")).mode == .app)
        // top 是解析不了的 app 且低于阈值：在其余里取更安全的
        let t = policy.resolve(decision: decision([.app: 0.6, .note: 0.25, .remind: 0.15]), context: ctx(text: "x"))
        #expect(t.mode == .note && t.isGuess)
    }

    // MARK: 硬约束

    @Test func replyIsImpossibleWithoutAStageOccupant() {
        let d = decision([.reply: 0.9, .chat: 0.07, .note: 0.03])
        let none = policy.resolve(decision: d, context: ctx(stage: .empty))
        #expect(none.mode == .chat)
        #expect(none.adjusted.probability(of: .reply) == 0)
        #expect(abs(none.adjusted.ranked.map(\.probability).reduce(0, +) - 1) < 1e-9)
        for s in StageKind.allCases where s != .empty {
            #expect(policy.resolve(decision: d, context: ctx(stage: s)).mode == .reply, "\(s)")
        }
    }

    @Test func personalBiasIsAddedToTheLogits() {
        var b = PersonalBias()
        for _ in 0..<10 { b.record(predicted: .chat, chosen: .note) }
        let d = decision([.note: 0.45, .chat: 0.55])
        #expect(policy.resolve(decision: d, context: ctx()).mode == .chat) // 无偏置：chat 0.55 >= 0.5
        let r = policy.resolve(decision: d, context: ctx(), bias: b)
        // 偏置 note +1、chat -1：p(note) = .45e / (.45e + .55/e) ≈ 0.86
        #expect(r.mode == .note && !r.isGuess)
        #expect(abs(r.adjusted.probability(of: .note) - (0.45 * exp(1)) / (0.45 * exp(1) + 0.55 * exp(-1))) < 1e-9)
    }

    @Test func customThresholdsFromJevConfig() {
        let cfg = IntentPolicyConfig.fromJev(thresholds: ["task": 0.5, "bogus": 0.1])
        #expect(cfg.threshold(.task) == 0.5)
        #expect(cfg.threshold(.chat) == 0.5)
        #expect(cfg.threshold(.note) == 0.6)
        let r = IntentPolicy(config: cfg).resolve(decision: decision([.task: 0.6, .note: 0.4]), context: ctx())
        #expect(r.mode == .task)
    }

    // MARK: 手选

    @Test func manualChoiceAlwaysWins() {
        let d = decision([.task: 0.97, .note: 0.03])
        let r = policy.resolve(decision: d, context: ctx(), manual: ManualIntent(mode: .note))
        #expect(r.mode == .note && r.isManual && !r.isGuess)
        #expect(r.predicted == .task)
        #expect(r.route == nil)
        for m in IntentMode.allCases where m != .reply {
            #expect(policy.resolve(decision: d, context: ctx(), manual: ManualIntent(mode: m)).mode == m)
        }
    }

    @Test func manualReplyWithoutStageFallsBackToChat() {
        let r = policy.resolve(decision: decision([.note: 0.9, .chat: 0.1]), context: ctx(stage: .empty), manual: ManualIntent(mode: .reply))
        #expect(r.mode == .chat && r.isManual)
        let ok = policy.resolve(decision: decision([.note: 0.9, .chat: 0.1]), context: ctx(stage: .answer), manual: ManualIntent(mode: .reply))
        #expect(ok.mode == .reply)
    }

    @Test func manualTaskPlaceIsHonoured() {
        let d = decision([.note: 0.9, .task: 0.1], place: [.phone: 0.95, .computer: 0.05])
        let r = policy.resolve(decision: d, context: ctx(agents: .both), manual: ManualIntent(mode: .task, place: .computer))
        #expect(r.mode == .task && r.route == .computer)
        // 手选 computer 但没配对：不偷偷改道本机，排队。
        let q = policy.resolve(decision: d, context: ctx(agents: .phone), manual: ManualIntent(mode: .task, place: .computer))
        #expect(q.route == .queuedForPairing)
    }

    // MARK: where 路由

    @Test func routingMatrix() {
        func route(_ agents: AgentAvailability, phone: Double) -> TaskRoute? {
            policy.resolve(decision: decision([.task: 0.95, .note: 0.05], place: [.phone: phone, .computer: 1 - phone]), context: ctx(agents: agents)).route
        }
        // 模型想去电脑（phone 概率 0.1）
        #expect(route(.both, phone: 0.1) == .computer)
        #expect(route(.computer, phone: 0.1) == .computer)
        // round 5：没有已配对的电脑就不等，本机立刻做（不看 phone 头的概率），Trace 诚实地说没有电脑。
        #expect(route(.phone, phone: 0.1) == .phoneUnpaired)
        #expect(route(.phone, phone: 0.001) == .phoneUnpaired)
        #expect(route(.unavailable, phone: 0.1) == .queuedForPairing) // 本机也不可用：排队等配对
        #expect(route(.phone, phone: 0.3) == .phoneUnpaired)
        #expect(route(.unavailable, phone: 0.3) == .queuedForPairing)
        // 模型想用本机
        #expect(route(.both, phone: 0.9) == .phone)
        #expect(route(.phone, phone: 0.9) == .phone)
        #expect(route(.computer, phone: 0.9) == .computer) // 本机不可用，改去电脑
        #expect(route(.unavailable, phone: 0.9) == .unavailable)
    }

    // MARK: affirm 预选

    @Test func affirmPreselectOnlyForApprovalAndAgentAsk() {
        let yes: [AffirmLabel: Double] = [.yes: 0.9, .no: 0.05, .other: 0.05]
        let no: [AffirmLabel: Double] = [.yes: 0.05, .no: 0.9, .other: 0.05]
        let other: [AffirmLabel: Double] = [.yes: 0.2, .no: 0.1, .other: 0.7]
        let weak: [AffirmLabel: Double] = [.yes: 0.5, .no: 0.1, .other: 0.4]
        let modes: [IntentMode: Double] = [.reply: 0.95, .chat: 0.05]
        func pre(_ a: [AffirmLabel: Double], _ s: StageKind) -> AffirmLabel? {
            policy.resolve(decision: decision(modes, affirm: a), context: ctx(stage: s)).affirmPreselect
        }
        #expect(pre(yes, .approval) == .yes)
        #expect(pre(no, .approval) == .no)
        #expect(pre(yes, .agentAsk) == .yes)
        #expect(pre(other, .approval) == nil)
        #expect(pre(weak, .approval) == nil)
        for s in [StageKind.answer, .chat, .note, .taskRunning, .taskDone] { #expect(pre(yes, s) == nil, "\(s)") }
        // 不是 reply 时不预选
        let r = policy.resolve(decision: decision([.chat: 0.9, .reply: 0.1], affirm: yes), context: ctx(stage: .approval))
        #expect(r.mode == .chat && r.affirmPreselect == nil)
    }

    // MARK: 穷举不变量

    @Test func invariantsHoldOverTheWholeGrid() {
        var count = 0
        for top in IntentMode.allCases {
            for second in IntentMode.allCases where second != top {
                for p in stride(from: 0.30, through: 0.99, by: 0.07) {
                    var weights: [IntentMode: Double] = [:]
                    weights[top, default: 0] += p
                    weights[second, default: 0] += (1 - p) * 0.7
                    weights[.note, default: 0] += (1 - p) * 0.2
                    weights[.chat, default: 0] += (1 - p) * 0.1
                    let d = decision(weights)
                    for stage in StageKind.allCases {
                        for agents in AgentAvailability.allCases {
                            for placePhone in [0.05, 0.3, 0.95] {
                                let dd = IntentDecision(mode: d.mode, place: HeadResult(probabilities: [.phone: placePhone, .computer: 1 - placePhone]), affirm: d.affirm, source: .rules)
                                let c = ctx(stage: stage, agents: agents)
                                let r = policy.resolve(decision: dd, context: c)
                                count += 1
                                // 1) reply 需要 stage
                                if stage == .empty { #expect(r.mode != .reply) }
                                // 2) 非手选的 task 必须达到阈值
                                if r.mode == .task { #expect(r.adjusted.probability(of: .task) >= 0.8 - 1e-12) }
                                // 3) route 当且仅当 task
                                #expect((r.route != nil) == (r.mode == .task))
                                // 4) 去电脑只在电脑可用时；去本机只在本机可用时
                                if r.route == .computer { #expect(agents.computerCapable) }
                                if r.route == .phone { #expect(agents.phoneCapable) }
                                // 5) 非 guess 时 top 达标
                                if !r.isGuess { #expect(r.adjusted.topProbability >= IntentPolicyConfig.default.threshold(r.adjusted.top) - 1e-12) }
                                // 6) guess 时选择不比 top 更不安全
                                if r.isGuess { #expect(r.mode.safetyRank <= r.adjusted.top.safetyRank) }
                                // 7) 预选只出现在 reply + 审批/提问
                                if r.affirmPreselect != nil { #expect(r.mode == .reply && stage.wantsAffirm) }
                                // 8) 手选永远赢
                                if placePhone == 0.3 {
                                    for m in IntentMode.allCases {
                                        let mr = policy.resolve(decision: dd, context: c, manual: ManualIntent(mode: m))
                                        #expect(mr.isManual && !mr.isGuess)
                                        #expect(mr.mode == (m == .reply && stage == .empty ? .chat : m))
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        #expect(count > 10_000)
    }
}
