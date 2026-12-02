#if DEBUG
import Foundation
import HiCore

/// WP2 拥有。Home 夹具（规格 12.5）：empty returning ask-3-sources ask-long ask-none ask-offline ask-failed ask-deleted-source
/// ask-with-redactions approval-low approval-high approval-queue-3 task-draft task-queued-unpaired mic-denied typical-day dense-day burst-screenshots。
/// `named` 返回 nil = 不是本表的夹具。确定（`StreamFixtures.referenceNow` + 固定 id）；每个夹具一个独立临时库。
/// 用户内容按启动语言写（`Fx.L`），所以 zh 截图里的笔记也是中文。
enum HomeFixtures {
    static let names: Set<String> = [
        "empty", "returning", "ask-3-sources", "ask-long", "ask-none", "ask-offline", "ask-failed", "ask-deleted-source", "ask-with-redactions",
        "approval-low", "approval-high", "approval-queue-3", "task-draft", "task-queued-unpaired", "mic-denied", "typical-day", "dense-day", "burst-screenshots",
    ]

    /// 主角 Ask 的条 id（场景用它让答案上 Stage）。
    static let mainAskID = "fx_ask_main"

    @MainActor static func named(_ name: String) -> NoteStore? {
        guard names.contains(name) else { return nil }
        let now = StreamFixtures.referenceNow
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("anethi-v4-home-\(name)", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        guard let vault = try? Vault(directory: dir) else { fatalError("fixture vault") }
        var fx = ThreadFixtures.Fx(vault: vault, now: now)
        fx.populateHome(name)
        let store = NoteStore(vault: vault, calendar: .current, clock: { now })
        store.detectsDates = false
        return store
    }
}

extension ThreadFixtures.Fx {
    /// 一个有名字的笔记（标题是用户看到的来源名）。
    func note(_ id: String, _ when: Date, title: String, text: String, kind: MemoryItem.Kind = .text, app: String? = nil) {
        let m = MemoryItem(id: "fx_" + id, kind: kind, capturedAt: when, entry: .hiInput, title: title, userText: kind == .text ? text : nil,
                           contentText: kind == .text ? nil : text, sourceApp: app, status: .ready)
        try? vault.upsert(m)
    }

    func askMain(state: AskRecord.State = .done, answer: String, cites: [String], used: Int, redacted: Int = 0, blocked: Int = 0, failure: String? = nil,
                 question: String? = nil, at when: Date? = nil) {
        let q = question ?? L("Where is the contract?", "合同在哪里？")
        let a = AskRecord(id: HomeFixtures.mainAskID, question: q, answer: answer, citationIDs: cites, redactedCount: redacted, usedCount: used, blockedCount: blocked,
                          model: state == .done || state == .streaming ? "deepseek-flash" : "", state: state, failure: failure, createdAt: when ?? at(14, 52))
        try? vault.upsert(a)
    }

    /// 三个来源（规格 6.3：邮件笔记 / 语音 / 截图）。
    func contractSources() {
        note("c_mail", at(9, 5, day: 2), title: L("Contract email", "合同邮件"),
             text: L("Contract from Northwind, signed copy is attached. Return it by Friday.", "来自北风公司的合同，附有签字版。周五前寄回。"))
        voice("c_call", at(21, 4, day: 2), text: L("Aria called. The deadline moves to Friday, she will send the final numbers on Thursday.", "Aria 打来电话。截止日期改到周五，她周四会发来最终数字。"),
              seconds: 94, title: L("Voice, Aria call", "语音，Aria 来电"))
        let img = makeImage("shotcal", style: 2)
        try? vault.upsert(MemoryItem(id: "fx_c_shot", kind: .screenshot, capturedAt: at(18, 30, day: 3), entry: .photoLibrary, title: L("Screenshot", "截图"),
                                     contentText: L("Calendar view. Friday 14:00 contract review with Aria.", "日历视图。周五 14:00 与 Aria 合同评审。"), sourceApp: L("Calendar", "日历"),
                                     assets: [.init(role: .original, path: img, mime: "image/png", bytes: 80_000)], status: .ready))
    }

    func pendingTask(id: String, title: String, trust: Int = 1, agent: String = "Aria's agent", state: TaskRecord.State = .running) {
        try? vault.upsert(TaskRecord(id: "fx_task_" + id, title: title, agent: agent, trust: trust, state: state, steps: [], createdAt: at(13, 0)))
    }

    func pendingApproval(_ id: String, task: String, _ summary: String, _ when: Date, risk: Int, detail: String?) {
        let info = ApprovalPayloadInfo(detail: detail, reason: nil).encoded()
        try? vault.upsert(ApprovalRecord(id: "fx_appr_" + id, taskID: "fx_task_" + task, summary: summary, risk: risk, kind: .normal, payload: info, state: .waiting,
                                         expiresAt: now.addingTimeInterval(86_400), createdAt: when))
    }

    mutating func populateHome(_ name: String) {
        switch name {
        case "empty":
            break
        case "returning":
            text("r1", at(9, 20, day: 1), L("Call mom on Sunday", "周日给妈妈打电话"))
            voice("r2", at(14, 20), text: L("The cache numbers look better after the queue move.", "换了队列之后缓存数字好看多了。"), seconds: 42, title: L("Cache numbers", "缓存数字"))
        case "typical-day":
            typicalDay()
        case "dense-day":
            typicalDay(); dense()
        case "burst-screenshots":
            base()
            for i in 0..<6 { shot("b\(i)", at(14, 10, s: i * 9), ocr: "Pricing \(i)", auto: true, image: i) }
        case "ask-3-sources":
            base(); contractSources()
            askMain(answer: L("The contract is in your email note from Monday[1], and Aria said the deadline moved to Friday[2][3].",
                              "合同在周一的邮件笔记里[1]，Aria 说截止日期改到了周五[2][3]。"),
                    cites: ["fx_c_mail", "fx_c_call", "fx_c_shot"], used: 3)
        case "ask-with-redactions":
            base()
            note("c_mail", at(9, 5, day: 2), title: L("Contract email", "合同邮件"),
                 text: L("Send the signed copy to aria.chen@northwind.example. Call 138 0013 8000 if it bounces.", "把签字版发到 aria.chen@northwind.example。退信就打 138 0013 8000。"))
            note("c_note", at(10, 5, day: 1), title: L("Aria", "Aria"), text: L("Account 6222 0212 3456 7890 is for the deposit.", "定金打到账号 6222 0212 3456 7890。"))
            askMain(answer: L("Send the signed copy to Aria by Friday[1]. The deposit goes to the account in your note[2].", "周五前把签字版发给 Aria[1]。定金打到笔记里那个账号[2]。"),
                    cites: ["fx_c_mail", "fx_c_note"], used: 2, redacted: 3, blocked: 1)
        case "ask-deleted-source":
            base(); contractSources()
            askMain(answer: L("The contract is in your email note from Monday[1], and Aria said the deadline moved to Friday[2][3].",
                              "合同在周一的邮件笔记里[1]，Aria 说截止日期改到了周五[2][3]。"),
                    cites: ["fx_c_mail", "fx_c_call", "fx_c_shot"], used: 3)
            try? vault.softDelete(id: "fx_c_call", at: now.addingTimeInterval(-60))
        case "ask-long":
            base(); contractSources()
            let p1 = L("The contract is in your email note from Monday[1]. It came from Northwind with a signed copy attached, and the note says to return it by Friday. You wrote that you wanted legal to read clause nine before signing anything, because the renewal terms changed from twelve months to twenty-four.",
                       "合同在周一的邮件笔记里[1]。它来自北风公司，附有签字版，笔记说周五前寄回。你写过，签任何东西之前想让法务先读第九条，因为续约期限从十二个月改成了二十四个月。")
            let p2 = L("Aria called on Saturday evening[2]. She said the deadline moves to Friday and that she will send the final numbers on Thursday, so the review on your calendar[3] is the last checkpoint. Nothing else is open on this thread, and nobody has asked you to sign yet.",
                       "Aria 周六晚上打来电话[2]。她说截止日期改到周五，并且周四会发来最终数字，所以日历上的评审[3]是最后一个检查点。这件事没有别的待办，也没有人要求你现在签字。")
            let p3 = L("If you want a short version: read clause nine, wait for Thursday's numbers, then sign on Friday after the review. If the numbers change, the review is the moment to say so, and the email note is the place to look for the original terms.",
                       "简短地说：先读第九条，等周四的数字，周五评审之后再签。如果数字有变，评审就是提出来的时机，原始条款可以回头看那封邮件笔记。")
            askMain(answer: p1 + "\n\n" + p2 + "\n\n" + p3, cites: ["fx_c_mail", "fx_c_call", "fx_c_shot"], used: 3)
        case "ask-none":
            base()
            askMain(state: .done, answer: "", cites: [], used: 0, question: L("What did I say about the moon base?", "我说过月球基地的什么？"))
        case "ask-offline":
            base(); contractSources()
            askMain(state: .local, answer: "", cites: ["fx_c_mail", "fx_c_call", "fx_c_shot"], used: 3, failure: "offline")
        case "ask-failed":
            base()
            askMain(state: .failed, answer: "", cites: [], used: 0, failure: "other")
        case "approval-low":
            base()
            pendingTask(id: "run", title: L("Reply to Aria", "回复 Aria"))
            pendingApproval("low1", task: "run", L("Send the draft to Aria's agent", "把草稿发给 Aria 的代理"), at(14, 30), risk: 0, detail: L("reply expected today", "今天会有回复"))
        case "approval-high":
            base()
            pendingTask(id: "run", title: L("Clean up Drafts", "整理草稿"))
            pendingApproval("high1", task: "run", L("Delete 14 files in Drafts", "删除草稿里的 14 个文件"), at(14, 30), risk: 2, detail: L("cannot be undone", "无法撤销"))
        case "approval-queue-3":
            base()
            pendingTask(id: "run", title: L("Reply to Aria", "回复 Aria"))
            pendingApproval("low1", task: "run", L("Send the draft to Aria's agent", "把草稿发给 Aria 的代理"), at(14, 10), risk: 0, detail: L("reply expected today", "今天会有回复"))
            pendingApproval("low2", task: "run", L("Open 3 links for the review", "为评审打开 3 个链接"), at(14, 20), risk: 0, detail: nil)
            pendingApproval("high1", task: "run", L("Delete 14 files in Drafts", "删除草稿里的 14 个文件"), at(14, 30), risk: 2, detail: L("cannot be undone", "无法撤销"))
        case "task-draft":
            base()
            task("d1", L("Write to Aria about the contract", "给 Aria 写信谈合同"), at(14, 40), state: .draft, agent: "Mac mini")
        case "task-queued-unpaired":
            base()
            task("q1", L("Write to Aria about the contract", "给 Aria 写信谈合同"), at(14, 40), state: .queued, agent: nil)
        case "mic-denied":
            base()
        default:
            typicalDay()
        }
    }
}
#endif
