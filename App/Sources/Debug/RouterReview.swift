#if DEBUG
import Foundation
import HiCore
import HiIntent

/// 仅 DEBUG：`-HiScene intent-review`。在 App 里用**真实**的判别链路（`IntentEngine`：Jev 模型 + jev.json 阈值 + `IntentPolicy`）
/// 跑一组贴近真实的输入（中 / 英 / 混合 / 语音口吻 / 带 Stage / 带截图），截图的 OCR 与场景由 Vision 现场读出（不是写死的文字）。
/// 每行写到 `tmp/intent-review.tsv`（App 容器）并打印 `REVIEW` 行；结果表见 docs/design/intent/21-router-review.md。
enum RouterReview {
    struct Case {
        var text: String
        /// 期望的模式（`task.phone` / `task.computer` 带去向）；`|` 分隔的都算对。
        var expect: String
        var stage: StageKind = .empty
        var stageAge: TimeInterval = 20
        var via: InputVia = .typed
        var agents: (phone: Bool, computer: Bool) = (true, false)
        var shot: String?
    }

    static let cases: [Case] = [
        // note
        Case(text: "停车在B2-35", expect: "note"),
        Case(text: "Anna's number is 555-0142", expect: "note"),
        Case(text: "idea: a podcast about tea", expect: "note"),
        Case(text: "今天跑了5公里，膝盖有点疼", expect: "note|chat"),
        Case(text: "嗯 那个 就是 老王说周三的会改到下午三点", expect: "note", via: .voice),
        Case(text: "记一下 要不要换工作", expect: "note"),
        Case(text: "wifi密码是 hi2024abc", expect: "note"),
        Case(text: "今天和Jason聊了下Q3 roadmap，他倾向先做iOS", expect: "note"),
        Case(text: "the blue folder is in the second drawer", expect: "note"),
        // remind
        Case(text: "明早八点提醒我交报告", expect: "remind"),
        Case(text: "buy milk", expect: "remind"),
        Case(text: "周五前给Aria回电话", expect: "remind"),
        Case(text: "remind me to call mom tonight", expect: "remind"),
        Case(text: "那个 明天下午记得去取快递", expect: "remind", via: .voice),
        Case(text: "交房租", expect: "remind"),
        Case(text: "don't forget dentist on Tuesday 3pm", expect: "remind"),
        Case(text: "下周一提醒我续签证", expect: "remind"),
        Case(text: "book flights for March", expect: "remind"),
        // recall
        Case(text: "我上次停车在哪", expect: "recall"),
        Case(text: "what did Anna say about the contract", expect: "recall"),
        Case(text: "上周记了哪些想法", expect: "recall"),
        Case(text: "我明天有什么安排", expect: "recall"),
        Case(text: "when is my dentist appointment", expect: "recall"),
        Case(text: "Jason对Q3 roadmap怎么看来着", expect: "recall"),
        Case(text: "wifi密码是多少来着", expect: "recall"),
        // chat
        Case(text: "你好", expect: "chat"),
        Case(text: "今天好累", expect: "chat"),
        Case(text: "溏心蛋煮几分钟", expect: "chat"),
        Case(text: "explain HPKE in one paragraph", expect: "chat"),
        Case(text: "明天天气怎么样", expect: "chat"),
        Case(text: "what's a good name for a tea podcast?", expect: "chat"),
        Case(text: "有点想辞职", expect: "chat"),
        Case(text: "thanks", expect: "chat"),
        Case(text: "SwiftUI 里怎么让键盘不挡住输入框", expect: "chat"),
        Case(text: "How long do I boil a soft egg?", expect: "chat"),
        // task
        Case(text: "帮我把这周的笔记整理成周报", expect: "task.phone"),
        Case(text: "draft a reply to Anna saying I'll be late", expect: "task.phone"),
        Case(text: "在我电脑上跑一下测试", expect: "task.computer", agents: (true, true)),
        Case(text: "translate this into English: 我们下周二开会讨论预算", expect: "task.phone|chat"),
        Case(text: "帮我订一张下周五去上海的高铁票", expect: "task.computer", agents: (true, true)),
        Case(text: "can you summarize my notes from the Q3 meeting into a doc", expect: "task.phone"),
        Case(text: "Turn this week's notes into a weekly report", expect: "task.phone"),
        Case(text: "帮我把会议纪要发给Jason", expect: "task.computer|task.phone", agents: (true, true)),
        // reply（Stage 上有东西）
        Case(text: "可以", expect: "reply", stage: .approval),
        Case(text: "no, don't send it", expect: "reply", stage: .approval),
        Case(text: "ok", expect: "reply", stage: .approval),
        Case(text: "再详细点", expect: "reply", stage: .chat),
        Case(text: "然后呢", expect: "reply", stage: .answer),
        Case(text: "改成4点", expect: "reply", stage: .note, stageAge: 40),
        Case(text: "use the other file", expect: "reply", stage: .agentAsk),
        Case(text: "停一下", expect: "reply", stage: .taskRunning),
        Case(text: "帮我把这周的笔记整理成周报", expect: "task.phone", stage: .chat),
        Case(text: "停车在B2-35", expect: "note", stage: .note, stageAge: 120),
        // app
        Case(text: "切换到中文", expect: "app"),
        Case(text: "open approvals", expect: "app"),
        Case(text: "撤销", expect: "app"),
        Case(text: "删掉刚才那条", expect: "app"),
        Case(text: "search tea", expect: "app"),
        Case(text: "switch to English", expect: "app"),
        Case(text: "打开设置", expect: "app"),
        // 截图（Vision OCR + 场景现场读出）
        Case(text: "怎么办", expect: "chat", shot: "error"),
        Case(text: "what now?", expect: "chat", shot: "error"),
        Case(text: "帮我修掉", expect: "task.computer", agents: (true, true), shot: "error"),
        Case(text: "", expect: "note", shot: "receipt"),
        Case(text: "", expect: "note", shot: "error"),
        Case(text: "记一下这顿午饭", expect: "note", shot: "receipt"),
        Case(text: "总结一下", expect: "task.phone|chat", shot: "doc"),
        Case(text: "这是什么意思", expect: "chat", shot: "zh-chat"),
        Case(text: "提醒我明天回复他", expect: "remind", shot: "zh-chat"),
        // 更难的：没有提示词、口语、混合、边界
        Case(text: "明天要交报告", expect: "remind|note"),
        Case(text: "Aria's birthday is March 3", expect: "note"),
        Case(text: "what should I get Aria for her birthday", expect: "chat"),
        Case(text: "我是不是答应过Aria什么事", expect: "recall"),
        Case(text: "帮我想想周末去哪玩", expect: "chat"),
        Case(text: "写一首关于秋天的短诗", expect: "chat|task.phone"),
        Case(text: "嗯", expect: "chat"),
        Case(text: "ok", expect: "reply", stage: .taskDone),
        Case(text: "下午三点开会", expect: "note|remind"),
        Case(text: "mtg w/ Jason tmr 3pm re budget", expect: "note|remind"),
        Case(text: "然后 嗯 就是我觉得那个方案还是太贵了 下次跟老板说一下", expect: "note|remind", via: .voice),
        Case(text: "这个是什么", expect: "chat", shot: "receipt"),
        Case(text: "save this", expect: "note", shot: "doc"),
        Case(text: "把这张图里的字整理成笔记", expect: "task.phone|note", shot: "doc"),
        Case(text: "list my todos", expect: "recall|app"),
        Case(text: "set the language to Chinese please", expect: "app"),
        Case(text: "how do I undo", expect: "chat"),
        Case(text: "我昨天花了多少钱", expect: "recall"),
        Case(text: "can you check the build on my laptop", expect: "task.computer", agents: (true, true)),
        Case(text: "在我电脑上跑一下测试", expect: "task.computer"),
    ]

    static func label(_ r: ResolvedIntent) -> String {
        guard r.mode == .task else { return r.mode.rawValue }
        switch r.route {
        case .phone: return "task.phone"
        // The label is where the model wanted it: `phoneUnpaired` runs on the phone only because no computer is paired.
        case .computer, .queuedForPairing, .phoneUnpaired: return "task.computer"
        default: return "task.none"
        }
    }

    @MainActor static func run() async {
        let engine = IntentEngine.shared
        engine.start()
        for _ in 0..<600 where engine.state == .loading || engine.state == .idle { try? await Task.sleep(for: .milliseconds(100)) }
        let source = engine.state == .ready ? "jev" : "rules(\(engine.state))"
        let decider = engine.decider
        let policy = engine.policy
        var shots: [String: MediaSignals] = [:]
        var rows = ["#\tinput\tcontext\texpect\tjev top\tp\t2nd\tfinal\tguess\tok\tms\tsource"]
        var right = 0
        let now = Date()
        for (i, c) in cases.enumerated() {
            var atts: [AttachmentSignal] = []
            var shotMs = 0.0
            if let k = c.shot {
                if shots[k] == nil {
                    let t0 = ContinuousClock.now
                    shots[k] = await MediaAnalyzer.analyze(imageAt: RouterScenes.renderShot(k))
                    let d = ContinuousClock.now - t0
                    shotMs = Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
                }
                atts = [AttachmentSignal(kind: .screenshot, signals: shots[k])]
            }
            let stage = StageSnapshot(kind: c.stage, since: c.stage == .empty ? nil : now.addingTimeInterval(-c.stageAge))
            let input = ContextInput(via: c.via, stage: stage, now: now, phoneAgent: c.agents.phone, computerPaired: c.agents.computer,
                                     attachments: atts, text: c.text)
            let ctx = DecisionContextBuilder.build(input)
            let d = await decider.decide(ctx)
            let r = policy.resolve(decision: d, context: ctx)
            let final = label(r)
            let ok = c.expect.split(separator: "|").contains { $0 == final }
            if ok { right += 1 }
            let second = d.mode.second.map { "\($0.label.rawValue) \(String(format: "%.2f", $0.probability))" } ?? ""
            var context = [c.via == .typed ? nil : "via=\(c.via.rawValue)", c.stage == .empty ? nil : "stage=\(c.stage.rawValue)",
                           c.agents.computer ? "agents=both" : nil].compactMap { $0 }
            if let k = c.shot {
                let s = shots[k]
                context.append("shot=\(k) scene=\((s?.scene ?? []).map(\.rawValue).joined(separator: ",")) ocr=\"\(String((s?.ocr ?? "").prefix(40)).replacingOccurrences(of: "\n", with: " / "))\"" + (shotMs > 0 ? " ocr_ms=\(Int(shotMs))" : ""))
            }
            if r.affirmPreselect != nil { context.append("affirm=\(r.affirmPreselect!.rawValue)") }
            let row = [String(i + 1), c.text.isEmpty ? "(no words)" : c.text, context.joined(separator: " "), c.expect, d.mode.top.rawValue,
                       String(format: "%.2f", d.mode.topProbability), second, final, r.isGuess ? "guess" : "", ok ? "yes" : "NO",
                       String(format: "%.1f", d.latencyMs), d.source.rawValue].joined(separator: "\t")
            rows.append(row)
            print("REVIEW " + row)
        }
        rows.append("# \(right)/\(cases.count) right · source \(source)")
        print("REVIEW # \(right)/\(cases.count) right · source \(source)")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("intent-review.tsv")
        try? rows.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    @MainActor static func register() {
        DebugScenes.register(name: "intent-review") { _ in await run() }
    }
}
#endif
