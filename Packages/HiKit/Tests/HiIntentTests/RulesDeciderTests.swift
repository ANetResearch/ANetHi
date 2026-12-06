import Foundation
import Testing
@testable import HiIntent

// RulesDecider 的表驱动测试。
//   dev  表：写规则时对着调的（乐观）。
//   held 表：规则写完前单独写好，调规则时不看它（更接近真实），失败项不针对性修词表。
// 两张表的准确率都会打印出来，并在报告里如实记录。断言的下限比实测低一点，防回退，不是目标。

private struct RuleCase {
    let text: String
    let mode: IntentMode
    var stage: StageKind = .empty
    var age: AgeBucket = .now
    var att: [String] = []
    var via: InputVia = .typed
    var ctx: DecisionContext {
        DecisionContext(via: via, stage: stage, stageAge: age, last: nil, agents: .both, att: att, text: text)
    }
}

private func c(_ text: String, _ mode: IntentMode, stage: StageKind = .empty, age: AgeBucket = .now, att: [String] = [], via: InputVia = .typed) -> RuleCase {
    RuleCase(text: text, mode: mode, stage: stage, age: age, att: att, via: via)
}

private let rules = RulesDecider(now: { ReminderTimeTests.now }, calendar: ReminderTimeTests.cal)

private let devCases: [RuleCase] = [
    // note
    c("停车在B2-35", .note), c("Anna's number is 555-0142", .note), c("idea: a podcast about tea", .note), c("记一下 明天要带伞", .note),
    c("记住 小王的生日是3月8号", .note), c("备忘 wifi密码是 tea12345", .note), c("note to self: passport photo specs are 35x45mm", .note),
    c("Note: the Wi-Fi password is tea12345", .note), c("我今天见了王老师，聊了论文选题", .note), c("刚才路上看到一家新开的咖啡店", .note),
    c("今天花了230块吃饭", .note), c("the meeting room code is 4411", .note), c("灵感：做一个关于茶的播客", .note), c("记一下：要不要换工作？", .note),
    c("房东电话 138 0000 1111", .note), c("", .note, att: ["image"]), c("", .note, att: ["screenshot"]), c("", .note, att: ["video"], via: .share),
    // remind
    c("明早八点提醒我交报告", .remind), c("周五前给Aria回电话", .remind), c("buy milk", .remind), c("call mom", .remind), c("交房租", .remind),
    c("remind me to water the plants", .remind), c("提醒我下午三点开会", .remind), c("别忘了带身份证", .remind), c("don't forget the umbrella", .remind),
    c("pay the electricity bill", .remind), c("下周三交作业", .remind), c("记得给妈妈打电话", .remind),
    c("remind me tomorrow at 9 to send the invoice to the accounting team", .remind), c("半小时后提醒我关火", .remind), c("30s后提醒我一下", .remind), c("remind me in 30 seconds", .remind),
    c("pick up the dry cleaning", .remind), c("明天下午3点开会", .remind), c("待办：买打印纸", .remind), c("remember to book the dentist", .remind),
    // recall
    c("我上次停车在哪", .recall), c("what did Anna say about the contract", .recall), c("上周记了哪些想法", .recall), c("我明天有什么安排", .recall),
    c("when did I last see the dentist", .recall), c("我之前说过要买什么来着", .recall), c("did I write anything about the move", .recall),
    c("Anna说了什么", .recall), c("where did I park", .recall), c("我有没有记过王老师的电话?", .recall), c("what did I note last week", .recall),
    c("我的行程里周五有什么", .recall), c("last time I talked to Bob what did he say", .recall), c("我的笔记里关于茶的有哪些", .recall),
    // chat
    c("你好", .chat), c("今天好累", .chat), c("溏心蛋煮几分钟", .chat), c("explain HPKE in one paragraph", .chat), c("hello", .chat),
    c("明天天气怎么样", .chat), c("what is the capital of Australia", .chat), c("how do I get better at sleeping", .chat), c("推荐几本关于习惯养成的书", .chat),
    c("为什么天空是蓝色的", .chat), c("thanks", .chat), c("谢谢", .chat), c("who are you", .chat), c("我最近总是失眠怎么办", .chat),
    c("difference between TCP and UDP", .chat), c("I'm so tired today", .chat), c("你觉得我该不该学钢琴", .chat), c("哈哈", .chat), c("good morning", .chat),
    c("ok", .chat), c("嗯", .chat),
    // task
    c("帮我把这周的笔记整理成周报", .task), c("draft a reply to Anna", .task), c("在我电脑上跑一下测试", .task), c("写一封给房东的邮件，说空调坏了", .task),
    c("summarize my notes from this week into a document", .task), c("把这个PDF翻译成英文", .task), c("send the report to Anna", .task),
    c("帮我订明天去上海的高铁票", .task), c("translate this file into Chinese", .task), c("整理一下下载文件夹", .task), c("please write a short bio for me", .task),
    c("fix the failing unit tests in the repo", .task), c("给Anna发邮件说会议改到三点", .task), c("book a table for two on Friday", .task),
    c("总结一下今天的会议记录", .task), c("run the build and tell me what fails", .task), c("生成一份旅行计划", .task),
    // reply
    c("可以", .reply, stage: .approval), c("好的", .reply, stage: .approval), c("不要", .reply, stage: .approval), c("no, use the other file", .reply, stage: .agentAsk),
    c("再详细点", .reply, stage: .answer), c("改成4点", .reply, stage: .note), c("yes", .reply, stage: .approval), c("go ahead", .reply, stage: .approval),
    c("deny", .reply, stage: .approval), c("shorter please", .reply, stage: .answer), c("继续", .reply, stage: .taskRunning), c("thanks", .reply, stage: .answer),
    c("谢谢", .reply, stage: .taskDone), c("actually make it 5pm", .reply, stage: .note), c("why?", .reply, stage: .answer), c("ok", .reply, stage: .answer),
    c("嗯", .reply, stage: .chat),
    // app
    c("切换到中文", .app), c("switch to English", .app), c("open approvals", .app), c("打开设置", .app), c("撤销", .app), c("undo", .app),
    c("删掉刚才那条", .app), c("delete the last one", .app), c("搜索 茶会", .app), c("search tea ceremony", .app), c("go to calendar", .app), c("打开任务页面", .app),
]

private let heldCases: [RuleCase] = [
    // note
    c("Parking spot is level 3 near the elevator", .note), c("朋友推荐了一本书叫《被讨厌的勇气》", .note), c("wifi at the cabin: pinetree99", .note),
    c("小李说下个月搬家", .note), c("Met Sara at the conference, she works on speech models", .note), c("报销单号 A-20931", .note), c("", .note, att: ["file"]),
    c("记下来，王姐的咖啡偏好是燕麦拿铁", .note),
    // remind
    c("Call the plumber tomorrow morning", .remind), c("周日晚上记得给花浇水", .remind), c("submit the expense report by Friday", .remind),
    c("下午五点取快递", .remind), c("remind me about the dentist on Monday", .remind), c("明天上午十点开周会", .remind), c("renew my passport next month", .remind),
    // recall
    c("什么时候说过要去杭州", .recall), c("what did I decide about the budget last month", .recall), c("where did I put the spare key", .recall),
    c("上个月我花在餐饮上多少钱", .recall), c("Bob上次提到的餐厅叫什么", .recall), c("what did Maria tell me about the schedule", .recall),
    // chat
    c("Is it normal to feel sleepy after lunch?", .chat), c("讲个笑话", .chat), c("what's a good name for a cat", .chat), c("我心情不太好", .chat),
    c("how long should I boil an egg", .chat), c("red wine or white with salmon?", .chat), c("Python和Go哪个更适合写后端", .chat), c("hey", .chat),
    // task
    c("Create a slide outline about tea ceremonies", .task), c("把会议纪要发给全体同事", .task), c("set up a new git branch for the login fix on my computer", .task),
    c("帮我写一段产品介绍", .task), c("compile the release notes from this month's commits", .task), c("整理出一份读书清单存成文档", .task),
    c("Rename all the photos in my Downloads folder by date", .task),
    // reply
    c("approve", .reply, stage: .approval), c("不行，拒绝", .reply, stage: .approval), c("yes please", .reply, stage: .approval),
    c("use the second one", .reply, stage: .agentAsk), c("can you make it shorter", .reply, stage: .answer), c("不对，是下午四点", .reply, stage: .note),
    // app
    c("open settings", .app), c("切换成英文", .app), c("undo that", .app), c("delete the last note", .app),
]

private func accuracy(_ cases: [RuleCase]) -> (acc: Double, misses: [String], perMode: [IntentMode: (ok: Int, n: Int)]) {
    var ok = 0
    var misses: [String] = []
    var per: [IntentMode: (ok: Int, n: Int)] = [:]
    for t in cases {
        let d = rules.decideSync(t.ctx)
        var e = per[t.mode] ?? (0, 0)
        e.n += 1
        if d.mode.top == t.mode { ok += 1; e.ok += 1 } else {
            misses.append("[\(t.stage.rawValue)] \(t.text.isEmpty ? "<empty \(t.att)>" : t.text): want \(t.mode.rawValue) got \(d.mode.top.rawValue) (\(String(format: "%.2f", d.mode.topProbability)))")
        }
        per[t.mode] = e
    }
    return (Double(ok) / Double(cases.count), misses, per)
}

@Suite struct RulesDeciderTests {
    @Test func tablesAreBigEnough() {
        #expect(devCases.count + heldCases.count >= 120)
        for m in IntentMode.allCases {
            #expect(devCases.filter { $0.mode == m }.count >= 10, "\(m) dev")
            #expect(heldCases.filter { $0.mode == m }.count >= 4, "\(m) held")
        }
    }

    @Test func devAccuracy() {
        let r = accuracy(devCases)
        print("RULES dev accuracy \(String(format: "%.3f", r.acc)) (\(devCases.count) cases)")
        for m in IntentMode.allCases { if let e = r.perMode[m] { print("  \(m.rawValue): \(e.ok)/\(e.n)") } }
        for m in r.misses { print("  MISS \(m)") }
        #expect(r.acc >= 0.85)
    }

    @Test func heldOutAccuracy() {
        let r = accuracy(heldCases)
        print("RULES held-out accuracy \(String(format: "%.3f", r.acc)) (\(heldCases.count) cases)")
        for m in IntentMode.allCases { if let e = r.perMode[m] { print("  \(m.rawValue): \(e.ok)/\(e.n)") } }
        for m in r.misses { print("  MISS \(m)") }
        #expect(r.acc >= 0.60)
    }

    @Test func combinedAccuracyReport() {
        let all = devCases + heldCases
        let r = accuracy(all)
        print("RULES combined accuracy \(String(format: "%.3f", r.acc)) (\(all.count) cases)")
        #expect(r.acc >= 0.75)
    }

    @Test func probabilitiesAreSoftAndNormalised() {
        for t in devCases + heldCases {
            let d = rules.decideSync(t.ctx)
            for h in [d.mode.ranked.map(\.probability), d.place.ranked.map(\.probability), d.affirm.ranked.map(\.probability)] {
                #expect(abs(h.reduce(0, +) - 1) < 1e-9)
                #expect(h.allSatisfy { $0 > 0 }, "\(t.text)")
                #expect(h.max()! <= 0.98, "\(t.text) is one-hot-ish")
            }
            #expect(d.source == .rules)
        }
    }

    @Test func replyIsNeverTheAnswerWithoutAStageOccupant() {
        for t in devCases + heldCases {
            var ctx = t.ctx
            ctx.stage = .empty
            let d = rules.decideSync(ctx)
            #expect(d.mode.top != .reply, "\(t.text)")
            #expect(d.mode.probability(of: .reply) < 0.05)
        }
    }

    @Test func ackWithoutStageIsChatWithStageIsReply() {
        for w in ["好的", "ok", "可以", "嗯", "thanks", "谢谢"] {
            let none = rules.decideSync(DecisionContext(stage: .empty, text: w))
            #expect(none.mode.top == .chat, "\(w) without stage")
            let some = rules.decideSync(DecisionContext(stage: .approval, stageAge: .now, text: w))
            #expect(some.mode.top == .reply, "\(w) with approval")
        }
    }

    @Test func staleStageWeakensReply() {
        let fresh = rules.decideSync(DecisionContext(stage: .answer, stageAge: .now, text: "好的")).mode.probability(of: .reply)
        let old = rules.decideSync(DecisionContext(stage: .answer, stageAge: .old, text: "好的")).mode.probability(of: .reply)
        #expect(old < fresh)
    }

    @Test func remindMeAlwaysRemindsEvenWhenLong() {
        let long = "remind me next week when I'm back from the trip to write up the whole summary of the architecture review and send it to the team"
        #expect(rules.decideSync(DecisionContext(text: long)).mode.top == .remind)
    }

    @Test func mediaWithoutWordsDefaultsToNote() {
        for att in [["image"], ["screenshot"], ["video"], ["audio"], ["file"], ["image*3"]] {
            #expect(rules.decideSync(DecisionContext(att: att, ocr: "Total 42.50", scene: ["receipt"], text: "")).mode.top == .note)
        }
    }

    @Test func textWithMediaIsDecidedByTheText() {
        #expect(rules.decideSync(DecisionContext(att: ["screenshot"], ocr: "Error: build failed", scene: ["error"], text: "怎么办")).mode.top == .chat)
        #expect(rules.decideSync(DecisionContext(att: ["screenshot"], ocr: "Error: build failed", scene: ["error"], text: "帮我修掉")).mode.top == .task)
    }

    @Test func whereHead() {
        let computer = ["在我电脑上跑一下测试", "fix the failing unit tests in the repo", "整理一下下载文件夹", "run the build and deploy to the server", "install node and clone the repo", "把桌面上的文件按日期归档"]
        let phone = ["帮我把这周的笔记整理成周报", "draft a reply to Anna", "translate this paragraph to French", "总结一下今天的会议记录", "帮我写一封请假邮件", "summarize my notes into a weekly summary"]
        for t in computer { #expect(rules.decideSync(DecisionContext(agents: .both, text: t)).place.top == .computer, "\(t)") }
        for t in phone { #expect(rules.decideSync(DecisionContext(agents: .both, text: t)).place.top == .phone, "\(t)") }
    }

    @Test func affirmHead() {
        let yes = ["可以", "好的", "ok", "approve", "go ahead", "同意", "没问题", "yes", "sure", "确认"]
        let no = ["不要", "拒绝", "no, use the other file", "deny", "don't", "不行", "取消", "stop"]
        let other = ["把标题改成周报", "what is this file?", "再详细点", "明天下午三点", "tell me more"]
        for t in yes { #expect(rules.decideSync(DecisionContext(stage: .approval, text: t)).affirm.top == .yes, "\(t)") }
        for t in no { #expect(rules.decideSync(DecisionContext(stage: .approval, text: t)).affirm.top == .no, "\(t)") }
        for t in other { #expect(rules.decideSync(DecisionContext(stage: .approval, text: t)).affirm.top == .other, "\(t)") }
    }

    @Test func asyncAndSyncAgree() async {
        let ctx = DecisionContext(text: "明早八点提醒我交报告")
        let a = await rules.decide(ctx)
        let b = rules.decideSync(ctx)
        #expect(a.mode.top == b.mode.top && a.source == .rules)
        #expect(a.latencyMs >= 0)
    }

    @Test func isFast() {
        let start = Date()
        for t in devCases { _ = rules.decideSync(t.ctx) }
        let per = Date().timeIntervalSince(start) / Double(devCases.count)
        print("RULES mean latency \(String(format: "%.2f", per * 1000)) ms")
        #expect(per < 0.02)
    }

    @Test func policyOnRulesOutputActsSensibly() {
        // 规则的软概率配合策略：明确的任务达到 task 阈值，含糊的退回更安全的模式。
        let policy = IntentPolicy()
        let clear = DecisionContext(agents: .both, text: "帮我把这周的笔记整理成周报")
        #expect(policy.resolve(decision: rules.decideSync(clear), context: clear).mode == .task)
        let vague = DecisionContext(agents: .both, text: "周报")
        let r = policy.resolve(decision: rules.decideSync(vague), context: vague)
        #expect(r.mode != .task)
    }
}
