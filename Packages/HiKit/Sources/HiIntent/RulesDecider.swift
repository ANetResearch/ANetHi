import Foundation

// 公开 API（规格 §8.1）：
//   RulesDecider(now:calendar:)   纯规则的 IntentDecider：Jev 模型未就绪 / 缺失 / 推理失败时的兜底，也用来让输入框的模式词即时更新。
//   decide(_:) async / decideSync(_:)   输出软概率（softmax，不是 one-hot）：mode 七类 + where + affirm，source = .rules。
// 规则是“多个弱证据相加”：每种证据给某个模式加分，最后统一 softmax（温度 1.2）。词表中英并列，来源于
// IntentRules（疑问）、NoteSupport.looksLikeCommand（命令动词）并按规格 §2 的边界规则扩充。
// 它是兜底，不是主力：在 chat 与 note 的边界（陈述 vs 闲聊）上会犯错，测试里如实记录准确率。

public struct RulesDecider: IntentDecider {
    private let clock: @Sendable () -> Date
    private let calendar: Calendar

    public init(now: @escaping @Sendable () -> Date = { Date() }, calendar: Calendar = .current) {
        self.clock = now
        self.calendar = calendar
    }

    public func decide(_ ctx: DecisionContext) async -> IntentDecision {
        decideSync(ctx)
    }

    public func decideSync(_ ctx: DecisionContext) -> IntentDecision {
        let start = DispatchTime.now().uptimeNanoseconds
        let p = Probe(DecisionSerializer.text(ctx.text))
        var score = Self.baseScores(stageEmpty: ctx.stage == .empty)
        func add(_ m: IntentMode, _ v: Double) { score[m, default: 0] += v }

        let hasMedia = !DecisionSerializer.attTokens(ctx.att).isEmpty || !DecisionSerializer.link(ctx.link).isEmpty
        let isQuestion = Self.isQuestion(p)
        let polite = Self.politeRequest(p)

        // ---- app：确定性命令 ----
        if AppCommandParser.parse(p.raw) != nil { add(.app, 8) }

        // ---- 媒体没有文字：note（训练标签；App 里没有文字的照片 / 截图不经路由，先问一句，规格 §7.1） ----
        if p.raw.isEmpty {
            if hasMedia || !ctx.ocr.isEmpty { add(.note, 8) }
        }

        // ---- note ----
        var noteStrong = false
        if Self.noteStarts.contains(where: p.starts) { add(.note, 6.5); noteStrong = true }
        else if Self.noteContains.contains(where: p.has) { add(.note, 5.5); noteStrong = true }
        if p.lower.hasPrefix("note:") || p.lower.hasPrefix("idea:") || p.lower.hasPrefix("想法：") || p.lower.hasPrefix("想法:") || p.lower.hasPrefix("灵感：") || p.lower.hasPrefix("灵感:") {
            if !noteStrong { add(.note, 6.5) }
            noteStrong = true
        }
        // 事实型陈述：含数字 / 编号 / 地点之类，没有疑问
        if !isQuestion, p.raw.contains(where: { $0.isASCII && $0.isNumber }) { add(.note, 1.0) }
        if !isQuestion, p.startsAny(["我今天", "我刚", "刚才", "今天", "昨天", "i just ", "today i ", "i met ", "i saw ", "i had "]) { add(.note, 1.2) }

        // ---- remind ----
        var remindStrong = false
        if p.hasAny(["提醒我", "提醒一下", "remind me", "set a reminder", "set an alarm", "reminder to", "帮我设个提醒", "设个提醒", "设置提醒", "设个闹钟"]) { add(.remind, 7.5); remindStrong = true }
        else if p.hasAny(["提醒", "reminder", "待办", "todo", "to-do", "to do", "别忘了", "别忘记", "不要忘记", "不要忘了", "don't forget", "dont forget", "do not forget", "到时候叫我", "时间到叫我"]) { add(.remind, 5.5); remindStrong = true }
        if p.startsAny(["记得", "remember to", "别忘"]) || p.hasAny(["need to", "have to", "gotta", "needs to"]) { add(.remind, 3.0) }
        if !polite, !isQuestion, !noteStrong {
            if (p.startsAny(Self.choreStarts) && !p.starts("交给")) || p.hasAny(["回电话", "打电话", "回个电话", "打个电话", "给我妈打电话", "call back"]) { add(.remind, 3.8) }
        }
        let time = ReminderTime.parse(p.raw, now: clock(), calendar: calendar)
        if time != nil, !isQuestion { add(.remind, 3.6) }
        else if time != nil { add(.remind, 0.6) }

        // ---- recall ----
        var own = 0.0
        if p.hasAny(Self.recallStrong) { own = 4.5 }
        else if Self.zhOwnQuestion(p) || Self.enOwnQuestion(p) { own = 4.0 }
        else if p.hasAny(Self.recallWeak) { own = isQuestion ? 4.0 : 2.0 }
        if own > 0 { add(.recall, own + (isQuestion ? 1.5 : 0)) }

        // 任务口吻（客气请求 + 动词，或句首祈使动词）：先算，chat 的知识类词表遇到它要让路。
        let rest = polite ? Self.stripPolite(p) : p
        let taskVerb = rest.startsAny(Self.taskVerbs) && !rest.startsAny(["写完", "写好了", "发现", "发愁", "订阅"])

        // ---- chat ----
        if isQuestion { add(.chat, own > 0 ? 0.5 : 2.2) }
        if !taskVerb, p.hasAny(Self.chatKnowledge) { add(.chat, 2.5) }
        if p.raw.unicodeScalars.count <= 14, p.startsAny(Self.greetings) || p.equalsAny(Self.greetings) { add(.chat, 5.0) }
        if p.raw.unicodeScalars.count <= 40, !noteStrong, p.hasAny(Self.feelings) { add(.chat, 3.5) }
        if p.hasAny(["你觉得", "你认为", "你知道", "你会", "你能", "你说", "你是谁", "你叫什么", "do you ", "are you ", "what do you think", "who are you", "你喜欢", "你怎么看"]) { add(.chat, 2.0) }

        // ---- task ----
        if taskVerb { add(.task, polite ? 5.5 : 4.8) }
        else if polite { add(.task, 3.2) }
        if Self.hasVerbAfterBa(p) { add(.task, 4.2) }
        if p.hasAny(["在我电脑上", "在电脑上", "在我的电脑上", "在服务器上", "on my computer", "on my mac", "on my laptop"]) { add(.task, 4.0) }
        if p.hasAny(["帮我", "help me", "替我", "替我去"]) { add(.task, 1.0) }
        if p.hasAny(["发邮件", "发个邮件", "发一封", "发消息给", "发短信给", "email to", "send an email", "send a message", "send the", "send me"]) { add(.task, 4.5) }
        if remindStrong { add(.task, -3.5) }
        if noteStrong { add(.task, -2.0) }

        // ---- reply ----
        if ctx.stage != .empty {
            let ack = Self.classifyAck(p)
            let ageAdj: Double = ctx.stageAge == .old ? -2.0 : (ctx.stageAge == .hour ? -1.0 : 0.3)
            if ack.label != .other || ack.thanks {
                add(.reply, (ctx.stage.wantsAffirm ? 6.5 : 4.8) + (ack.exact ? 0.6 : -0.3) + ageAdj)
            }
            if ctx.stage.wantsAffirm, isQuestion { add(.reply, 2.0 + ageAdj) }
            if ctx.stage == .answer || ctx.stage == .chat || ctx.stage == .taskDone {
                if p.hasAny(Self.followUps) || (p.raw.unicodeScalars.count <= 12 && p.startsAny(["那", "所以", "然后", "可是", "但是", "and ", "but ", "so "])) { add(.reply, 4.5 + ageAdj) }
            }
            if ctx.stage == .note {
                if p.startsAny(Self.amends) || p.hasAny(["改成", "改为", "应该是", "写错了", "i meant", "should be", "change it to", "change to", "make it"]) { add(.reply, 5.5 + ageAdj) }
            }
            if p.raw.unicodeScalars.count > 0, p.raw.unicodeScalars.count <= 4 { add(.reply, 1.5) }
            if p.equalsAny(["why", "why?", "为什么", "为什么？", "为啥", "how come"]) || p.stripped == "怎么说" { add(.reply, 6.0 + ageAdj) }
        } else if p.raw.unicodeScalars.count <= 14 {
            // 没有可回复的对象：短语气词 / 谢谢当作闲聊。
            let ack = Self.classifyAck(p)
            if ack.label != .other || ack.thanks { add(.chat, 3.8) }
        }

        // ---- 命令 / 任务不应是疑问 ----
        if isQuestion, !taskVerb { add(.task, -1.0) }

        let modeDist = Self.softmax(score, temperature: Self.temperature)
        let place = Self.placeHead(p)
        let affirm = Self.affirmHead(p)
        let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        return IntentDecision(mode: HeadResult(probabilities: modeDist), place: place, affirm: affirm, source: .rules, latencyMs: ms)
    }

    // MARK: 基础分

    static func baseScores(stageEmpty: Bool) -> [IntentMode: Double] {
        [.note: 1.0, .chat: 0.8, .remind: -1.5, .recall: -1.5, .task: -1.5, .reply: stageEmpty ? -12 : -1.5, .app: -3]
    }

    /// 温度 softmax，再与均匀分布按 3% 混合：规则不该给出 one-hot 的“确定”。
    static func softmax<L: Hashable & CaseIterable>(_ s: [L: Double], temperature: Double) -> [L: Double] {
        let all = Array(L.allCases)
        let m = s.values.max() ?? 0
        let e = all.map { exp(((s[$0] ?? 0) - m) / temperature) }
        let sum = e.reduce(0, +)
        var out: [L: Double] = [:]
        for (k, v) in zip(all, e) { out[k] = (1 - mixEpsilon) * v / sum + mixEpsilon / Double(all.count) }
        return out
    }

    static let temperature = 1.8
    static let mixEpsilon = 0.03

    // MARK: 词表

    static let noteStarts = ["记一下", "记下", "记住", "记个", "记录一下", "备忘", "速记", "存一下", "随手记", "note to self", "note that", "jot down", "make a note", "memo:", "fyi", "log:", "记：", "记:"]
    static let noteContains = ["记一下", "记下来", "记住", "速记", "随手记", "note to self", "make a note", "jot down", "写下来"]
    static let choreStarts = ["买", "交", "取", "拿", "还", "洗", "接", "带", "缴", "付", "续费", "充值", "寄", "倒", "浇", "遛", "喂", "换",
                              "call ", "buy ", "pay ", "pick up", "return ", "renew ", "submit ", "finish ", "wash ", "take ", "bring ", "clean ", "water ", "text ", "email ", "cancel ", "get ", "go to ", "fill ", "feed "]
    static let greetings = ["你好", "您好", "hi", "hello", "hey", "早上好", "早安", "晚安", "晚上好", "中午好", "下午好", "在吗", "good morning", "good night", "good evening", "how are you", "最近怎么样", "哈喽", "嗨", "你是谁", "who are you", "谢谢你", "哈哈", "lol"]
    static let feelings = ["好累", "累死", "太累", "好烦", "烦死", "心情", "难过", "开心", "焦虑", "压力好大", "压力大", "无聊", "失眠", "郁闷", "好困", "头疼", "不开心", "生气", "委屈", "紧张",
                           "i'm tired", "im tired", "so tired", "i am tired", "stressed", "anxious", "bored", "i feel", "feeling ", "exhausted", "annoyed", "so sad", "i'm sad", "i'm happy", "overwhelmed"]
    static let chatKnowledge = ["怎么", "如何", "为什么", "是什么", "什么是", "什么意思", "区别", "介绍一下", "介绍", "解释", "讲讲", "讲一下", "说说", "推荐", "建议", "怎样", "怎么办", "有什么好", "哪个好", "多久", "要不要", "好不好", "能不能", "会不会", "几分钟",
                                "how do", "how to", "how can", "how long", "how much", "what is", "what's", "what are", "why ", "explain", "tell me about", "tell me ", "difference between", "recommend", "suggest", "should i", "who is", "what does", "what's the", "any tips", "advice"]
    static let recallStrong = ["我上次", "我之前", "我以前", "上次我", "我记过", "我写过", "我说过", "我存过", "我拍过", "记了什么", "记了哪些", "记过什么", "有什么安排", "有哪些安排", "有哪些想法", "我有没有", "我是不是", "我什么时候", "跟我说过", "对我说过", "说了什么", "说过什么", "怎么说的", "提到了什么", "提了什么",
                               "last time i", "did i", "have i", "when did i", "where did i", "what did i", "who did i", "who told me", "did anyone", "do you remember", "remember when"]
    /// 带“我的”的名词：疑问句里才算回忆，陈述句只给一点分。
    static let recallWeak = ["我的笔记", "我的记录", "我的日程", "我的行程", "我的安排", "我的备忘", "笔记里", "记忆里", "记录里", "我最近", "我答应", "我去过", "我记的", "我存的",
                             "my notes", "my last", "my calendar", "my schedule", "my appointment", "my plans", "notes about", "where's my", "where is my", "what's on my", "what is on my", "what ideas", "what do i have", "in my notes", "my captures", "i wrote", "i noted", "i saved", "i kept"]
    static let followUps = ["再详细", "详细点", "详细一点", "再短", "简短点", "简短一点", "再说", "继续", "然后呢", "还有呢", "举个例子", "展开", "换个说法", "再来一个", "再来一次", "更详细", "说慢点", "more detail", "shorter", "longer", "continue", "go on", "elaborate", "expand", "what about", "another one", "one more", "tell me more", "make it"]
    static let amends = ["改成", "改为", "不对", "其实是", "写错了", "更正", "漏了", "补充", "加上", "应该是", "actually", "correction", "i meant", "should be", "change it to", "change to", "add to that"]
    static let taskVerbs = ["写", "起草", "草拟", "拟一", "拟个", "整理", "总结", "汇总", "归纳", "翻译", "生成", "制作", "做个", "做一个", "做份", "画", "发给", "发送", "发邮件", "发一封", "发个邮件", "发条", "订", "预订", "订购", "预约", "调研", "研究", "搜集", "收集", "交给",
                            "运行", "跑一下", "跑个", "跑下", "跑测试", "执行", "修改", "改一下", "修复", "修掉", "重构", "部署", "下载", "安装", "备份", "导出", "打包", "编译", "创建", "新建", "清理", "发布", "转发", "回复", "安排", "汇报", "制定", "规划", "润色", "校对", "排版", "推送", "合并", "对比", "分析",
                            "write ", "draft ", "compose ", "summarize", "summarise", "organize", "organise", "translate", "generate", "create ", "make me", "make a", "make an", "make us", "build ", "send ", "book ", "schedule ", "arrange ", "research ", "run ", "execute ", "fix ", "refactor", "deploy", "download", "install", "compile", "export", "back up", "backup",
                            "prepare ", "forward ", "reply to", "respond to", "update ", "rename", "convert", "clean up", "plan ", "put together", "set up", "analyze", "analyse", "compare ", "proofread", "rewrite", "review ", "tidy", "sort out", "pull together"]

    // MARK: 特征函数

    static func isQuestion(_ p: Probe) -> Bool {
        let t = p.stripped
        if t.hasSuffix("?") || t.hasSuffix("？") { return true }
        let firstWords: Set<String> = ["what", "when", "where", "who", "whom", "whose", "why", "how", "which", "did", "does", "is", "are", "was", "were", "can", "could", "should", "would"]
        if let f = p.tokens.first, p.tokens.count >= 2 {
            if firstWords.contains(f) { return true }
            if f == "do", ["you", "i", "we", "they"].contains(p.tokens[1]) { return true }
        }
        if ["在哪", "什么", "怎么", "为什么", "谁", "哪里", "哪儿", "哪个", "哪些", "哪天", "几点", "几号", "几个", "多少", "是不是", "有没有", "要不要", "能不能", "会不会", "好不好", "对不对", "如何", "怎样", "几分钟", "多久", "是否"].contains(where: p.raw.contains) { return true }
        return t.hasSuffix("吗") || t.hasSuffix("呢")
    }

    /// 命令语气的客气前缀（“帮我”“请”“can you”）。
    static func politeRequest(_ p: Probe) -> Bool {
        p.startsAny(["帮我", "帮忙", "麻烦", "请", "你帮我", "替我", "给我", "你能不能", "能不能", "可以帮我", "please ", "can you ", "could you ", "would you ", "help me", "i need you to", "i want you to", "go ahead and"])
    }

    static func stripPolite(_ p: Probe) -> Probe {
        var s = p.stripped
        let prefixes = ["你能不能帮我", "可以帮我", "能不能帮我", "你帮我", "麻烦你", "麻烦", "请你", "帮我", "帮忙", "替我", "给我", "请", "能不能", "please ", "can you ", "could you ", "would you ", "help me ", "i need you to ", "i want you to ", "go ahead and "]
        var changed = true
        while changed {
            changed = false
            for pre in prefixes where s.hasPrefix(pre) && s.count > pre.count {
                s = String(s.dropFirst(pre.count)).trimmingCharacters(in: .whitespaces)
                changed = true
            }
        }
        return Probe(s)
    }

    /// “把…整理成…”：把 之后（第一个标点前）出现任务动词。
    static func hasVerbAfterBa(_ p: Probe) -> Bool {
        guard let r = p.lower.range(of: "把") else { return false }
        let after = String(p.lower[r.upperBound...])
        return taskVerbs.contains { v in v.unicodeScalars.contains(where: { $0.value > 0x2E80 }) && after.contains(v) }
    }

    static func zhOwnQuestion(_ p: Probe) -> Bool {
        guard p.raw.contains("我") else { return false }
        if p.hasAny(["我怎么", "我该", "我应该", "我要不要", "我能不能", "我可以"]) { return false }
        return ["在哪", "在哪里", "什么时候", "几点", "几号", "多少", "是谁", "是什么", "哪天", "哪些", "有没有", "放哪"].contains(where: p.raw.contains) && !p.raw.hasPrefix("你")
    }

    static func enOwnQuestion(_ p: Probe) -> Bool {
        guard !p.tokens.isEmpty else { return false }
        if p.hasAny(["what did"]), p.hasAny(["say", "said", "tell", "told", "mention", "mentioned", "send", "sent", "write", "wrote", "ask", "asked"]), !p.has("you") { return true }
        if p.startsAny(["when is my", "when was my", "what time is my", "where did", "who was", "what was the name of", "what's the name of"]) { return true }
        return false
    }

    struct Ack { var label: AffirmLabel; var thanks: Bool; var exact: Bool }

    static let yesWords: Set<String> = ["好", "好的", "好吧", "好啊", "好呀", "可以", "行", "行吧", "同意", "批准", "允许", "确认", "没问题", "对", "对的", "是", "是的", "嗯", "嗯嗯", "通过", "继续", "请继续", "执行", "去吧", "做吧", "没错", "对对", "ok", "okay", "yes", "yep", "yeah", "yup", "sure", "approve", "approved", "proceed", "confirm", "fine", "continue", "allow", "accept", "agreed", "alright", "k"]
    static let noWords: Set<String> = ["不", "不要", "不行", "不可以", "不用", "不同意", "拒绝", "否", "别", "取消", "算了", "不对", "不是", "不了", "no", "nope", "nah", "deny", "denied", "reject", "stop", "don't", "dont", "cancel", "never", "decline"]
    static let thanksWords: Set<String> = ["谢谢", "多谢", "谢了", "感谢", "辛苦了", "thanks", "thank", "thx", "ty", "cheers"]

    static func classifyAck(_ p: Probe) -> Ack {
        // 取第一个标点 / 空白前的“头”，去掉句末语气词。
        let t = p.stripped
        var head = ""
        for ch in t {
            if "，,。.！!？?；;、 ".contains(ch) { if head.isEmpty { continue } else { break } }
            head.append(ch)
        }
        var h = head
        while let last = h.last, "吧啊呀哦嘛了呢哈啦".contains(last), h.count > 1 { h.removeLast() }
        let exactSet = t.unicodeScalars.count <= 8
        if p.has("go ahead") || p.has("do it") || p.has("sounds good") || p.has("looks good") || p.has("that's fine") { return Ack(label: .yes, thanks: false, exact: exactSet) }
        if p.has("do not") || p.has("don't do") || p.has("not now") { return Ack(label: .no, thanks: false, exact: exactSet) }
        if thanksWords.contains(h) || thanksWords.contains(head) { return Ack(label: .other, thanks: true, exact: exactSet) }
        if yesWords.contains(h) || yesWords.contains(head) { return Ack(label: .yes, thanks: false, exact: exactSet) }
        if noWords.contains(h) || noWords.contains(head) { return Ack(label: .no, thanks: false, exact: exactSet) }
        if t.unicodeScalars.count <= 10 {
            if ["同意", "批准", "允许", "确认", "没问题"].contains(where: t.contains) { return Ack(label: .yes, thanks: false, exact: false) }
            if ["拒绝", "不同意", "不允许", "不要", "不行", "取消"].contains(where: t.contains) { return Ack(label: .no, thanks: false, exact: false) }
        }
        return Ack(label: .other, thanks: false, exact: false)
    }

    // MARK: where / affirm

    static let computerWords = ["电脑", "文件", "文件夹", "代码", "仓库", "终端", "命令行", "脚本", "测试", "编译", "部署", "安装", "服务器", "浏览器", "下载", "桌面", "excel", "表格", "pdf", "ppt", "数据库", "本机上",
                                "git", "repo", "terminal", "script", "tests", "build", "deploy", "install", "server", "browser", "desktop", "folder", "file", "files", "code", "database", "docker", "npm", "pip", "python", "xcode", "laptop", "computer", "my mac", "spreadsheet", "commit", "branch", "pull request"]
    static let phoneWords = ["笔记", "总结", "翻译", "周报", "日报", "草稿", "日程", "提醒", "回复", "摘要", "邮件", "summarize", "summarise", "translate", "draft", "notes", "weekly", "reply", "email", "message", "summary"]

    static func placeHead(_ p: Probe) -> HeadResult<TaskPlace> {
        var c = 0.0
        for w in computerWords where p.has(w) { c += 2.5 }
        c = min(c, 7.5)
        var ph = 1.0
        for w in phoneWords where p.has(w) { ph += 1.5 }
        ph = min(ph, 4.0)
        return HeadResult(probabilities: softmax([TaskPlace.computer: c, .phone: ph], temperature: temperature))
    }

    static func affirmHead(_ p: Probe) -> HeadResult<AffirmLabel> {
        let ack = classifyAck(p)
        var s: [AffirmLabel: Double] = [.yes: -1, .no: -1, .other: 1]
        switch ack.label {
        case .yes: s[.yes] = ack.exact ? 4.5 : 3.0
        case .no: s[.no] = ack.exact ? 4.5 : 3.5
        case .other: break
        }
        if ack.thanks { s[.yes] = 0.5 }
        return HeadResult(probabilities: softmax(s, temperature: temperature))
    }
}

/// 一段文本的匹配视图：ASCII 短语按“词”匹配（避免 `art` 命中 `party`），含中文的短语按子串匹配。
struct Probe {
    /// 规范化后的原文。
    let raw: String
    let lower: String
    /// 去掉句首语气词（嗯 / 呃 / um…）与首尾标点后的小写文本。
    let stripped: String
    /// 小写文本里的 ASCII 单词（字母、数字、撇号、连字符）。
    let tokens: [String]
    private let padded: String
    private let strippedPadded: String

    init(_ text: String) {
        raw = text
        lower = text.lowercased()
        var s = lower
        let fillers = ["嗯嗯", "嗯", "呃", "额", "啊", "哦", "那个", "就是", "然后", "那么", "um ", "uh ", "er ", "so ", "well ", "ok so ", "okay so ", "like "]
        var changed = true
        while changed {
            changed = false
            s = s.trimmingCharacters(in: CharacterSet(charactersIn: " ，,。.、~…"))
            for f in fillers where s.hasPrefix(f) && s.count > f.count {
                s = String(s.dropFirst(f.count)); changed = true
            }
        }
        stripped = s.trimmingCharacters(in: CharacterSet(charactersIn: " ，,。、~…"))
        tokens = Self.tokenize(lower)
        padded = " " + tokens.joined(separator: " ") + " "
        strippedPadded = " " + Self.tokenize(stripped).joined(separator: " ") + " "
    }

    static func tokenize(_ text: String) -> [String] {
        var tokens: [String] = []
        var cur = ""
        for u in text.unicodeScalars {
            let v = u.value
            if (v >= 0x61 && v <= 0x7A) || (v >= 0x30 && v <= 0x39) || u == "'" || u == "-" {
                cur.unicodeScalars.append(u)
            } else if u == "\u{2019}" {
                cur.unicodeScalars.append("'")
            } else if !cur.isEmpty {
                tokens.append(cur); cur = ""
            }
        }
        if !cur.isEmpty { tokens.append(cur) }
        return tokens
    }

    private static func isASCIIPhrase(_ s: String) -> Bool {
        s.unicodeScalars.allSatisfy { $0.value < 0x80 }
    }

    /// 出现：ASCII 短语要求两侧是词边界，其余按子串。
    func has(_ phrase: String) -> Bool {
        if Self.isASCIIPhrase(phrase) {
            let t = phrase.trimmingCharacters(in: .whitespaces)
            return !t.isEmpty && padded.contains(" " + t + " ")
        }
        return lower.contains(phrase)
    }

    func hasAny(_ phrases: [String]) -> Bool { phrases.contains(where: has) }

    /// 句首（跳过语气词）：ASCII 短语要求词边界，其余按前缀。
    func starts(_ phrase: String) -> Bool {
        if Self.isASCIIPhrase(phrase) {
            let t = phrase.trimmingCharacters(in: .whitespaces)
            return !t.isEmpty && strippedPadded.hasPrefix(" " + t + " ")
        }
        return stripped.hasPrefix(phrase)
    }

    func startsAny(_ phrases: [String]) -> Bool { phrases.contains(where: starts) }

    func equalsAny(_ phrases: [String]) -> Bool { phrases.contains { stripped == $0 } }
}
