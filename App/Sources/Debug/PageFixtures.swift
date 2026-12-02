#if DEBUG
import Foundation
import HiCore

/// WP3 拥有。页面夹具（规格 12.5）：`six-months`（600 条 / 90 天）`tasks-mixed` `tasks-unpaired` `agents-3` `approvals-history` `insights-full` `storage-1_2gb`。
/// `named` 返回 nil = 不是本表的夹具。全部确定（固定种子 / `StreamFixtures.referenceNow`）；用户内容按启动语言写（默认英文）。
/// 每个夹具一个独立临时库，不碰真实记忆。
enum PageFixtures {
    static let names: Set<String> = ["six-months", "tasks-mixed", "tasks-unpaired", "agents-3", "approvals-history", "insights-full", "storage-1_2gb"]

    @MainActor static func named(_ name: String) -> NoteStore? {
        guard names.contains(name) else { return nil }
        let now = StreamFixtures.referenceNow
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("anethi-v4-page-\(name)", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        guard let vault = try? Vault(directory: dir) else { fatalError("fixture vault") }
        let fx = ThreadFixtures.Fx(vault: vault, now: now)
        switch name {
        case "six-months": populateLong(fx, days: 90, perDay: 7)
        case "tasks-mixed": base(fx); tasks(fx, paired: true)
        case "tasks-unpaired": base(fx); tasks(fx, paired: false)
        case "agents-3": base(fx); agents(fx)
        case "approvals-history": base(fx); approvals(fx)
        case "insights-full": populateLong(fx, days: 40, perDay: 4); insights(fx)
        case "storage-1_2gb": base(fx); storage(fx)
        default: break
        }
        let store = NoteStore(vault: vault, calendar: .current, clock: { now })
        store.detectsDates = false
        return store
    }

    // MARK: 积木

    /// 最近几天的几条：页面不空，但不抢戏。
    private static func base(_ fx: ThreadFixtures.Fx) {
        fx.text("b1", fx.at(9, 15), fx.L("Coffee with Mia at ten", "十点和小米喝咖啡"))
        fx.text("b2", fx.at(9, 20, day: 1), fx.L("Call mom on Sunday", "周日给妈妈打电话"))
        fx.voice("b3", fx.at(14, 2), text: fx.L("Remind me to send Mia the quote", "提醒我把报价发给小米"), seconds: 42)
        fx.shot("b4", fx.at(11, 30), ocr: nil, app: fx.L("Pricing page", "定价页"), image: 0)
        fx.text("b5", fx.at(17, 45, day: 1), fx.L("Idea: capture should never ask where to put it", "想法：记录不该问放在哪里"))
    }

    private static let phrases: [(String, String)] = [
        ("KV cache notes", "KV Cache 笔记"), ("The quote thread", "报价的来龙去脉"), ("Agent trust levels", "代理的信任等级"),
        ("Vendor pricing", "供应商报价"), ("Reading list: attention variants", "阅读清单：注意力变体"), ("Budget review", "预算复盘"),
        ("Lunch with Lao Wang on Thursday", "周四和老王吃午饭"), ("Call mom on Sunday", "周日给妈妈打电话"), ("Mia wants the cost table", "小米要成本表"),
        ("Book the meeting room", "订会议室"), ("Idea: capture should never ask", "想法：记录不该多问"), ("Quote for the second batch", "第二批的报价"),
        ("Pricing page copy", "定价页文案"), ("Train tickets for Friday", "周五的火车票"), ("Gift for Dad", "给爸爸的礼物"), ("Invoice number check", "核对发票号码"),
        ("Standup: blocked on review", "站会：卡在评审"), ("Sketch for the onboarding", "引导页草图"), ("Return the camera", "归还相机"), ("Dentist on the 14th", "14 号看牙医"),
    ]

    /// 确定的长历史：`days` 天、每天约 `perDay` 条（周末少一些），类型：文字 / 语音 / 截图 / 链接 / 照片。
    private static func populateLong(_ fx: ThreadFixtures.Fx, days: Int, perDay: Int) {
        var seed: UInt64 = 0x5EED
        func next() -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) }
        for d in 0..<days {
            let weekend = fx.cal.isDateInWeekend(fx.cal.date(byAdding: .day, value: -d, to: fx.now) ?? fx.now)
            let n = max(1, perDay + (next() % 3) - 1 - (weekend ? 3 : 0))
            for k in 0..<n {
                let h = 8 + (k * 2 + next() % 2) % 13, m = next() % 60
                let at = fx.at(h, m, day: d)
                if d == 0 && at > fx.now { continue }
                let p = phrases[(d * 3 + k * 7 + next() % 5) % phrases.count]
                let id = "L\(d)_\(k)"
                switch next() % 20 {
                case 0...10: fx.text(id, at, fx.L(p.0, p.1))
                case 11...15: fx.voice(id, at, text: fx.L(p.0, p.1), seconds: Double(8 + next() % 80))
                case 16...18: fx.shot(id, at, ocr: nil, app: fx.L("Safari", "Safari"), image: d + k)
                default: fx.link(id, at, url: "https://example.com/\(id)", title: fx.L(p.0, p.1), summary: nil)
                }
            }
        }
    }

    // MARK: 任务

    private static func task(_ fx: ThreadFixtures.Fx, _ id: String, _ title: String, state: TaskRecord.State, agent: String?, trust: Int = 1,
                             created: Date, updated: Date? = nil, steps: [TaskStep] = [], result: String? = nil) {
        try? fx.vault.upsert(TaskRecord(id: "fx_task_" + id, title: title, agent: agent, trust: trust, state: state, steps: steps,
                                        resultMemoryID: result.map { "fx_" + $0 }, createdAt: created, updatedAt: updated))
    }

    private static func tasks(_ fx: ThreadFixtures.Fx, paired: Bool) {
        if !paired {
            task(fx, "u1", fx.L("Send Mia the quote", "把报价发给小米"), state: .queued, agent: "Mac mini", created: fx.at(13, 40))
            task(fx, "u2", fx.L("Book the meeting room for Wednesday", "订周三的会议室"), state: .queued, agent: nil, created: fx.at(14, 5))
            task(fx, "u3", fx.L("Summarise the vendor emails", "总结供应商的邮件"), state: .queued, agent: "Research", created: fx.at(14, 20))
            return
        }
        task(fx, "run1", fx.L("Read the new attention papers", "读新的注意力机制论文"), state: .running, agent: "Research", created: fx.at(13, 0), updated: fx.at(14, 40), steps: [
            TaskStep(title: fx.L("Found 6 papers", "找到 6 篇论文"), state: .done), TaskStep(title: fx.L("Reading the papers", "阅读论文"), state: .running),
            TaskStep(title: fx.L("Write a summary", "写总结")), TaskStep(title: fx.L("Save to memory", "存入记忆"))])
        task(fx, "run2", fx.L("Check the train times for Friday", "查周五的火车时刻"), state: .running, agent: "Mac mini", created: fx.at(14, 10), updated: fx.at(14, 50), steps: [
            TaskStep(title: fx.L("Opened the booking page", "打开订票页面"), state: .done), TaskStep(title: fx.L("Comparing times", "对比时刻"), state: .running)])
        task(fx, "q1", fx.L("Send Mia the quote", "把报价发给小米"), state: .queued, agent: "Mac mini", created: fx.at(14, 30))
        task(fx, "q2", fx.L("Book the meeting room for Wednesday", "订周三的会议室"), state: .queued, agent: "Aria", created: fx.at(14, 35))
        fx.agentResult("res1", fx.at(14, 22), fx.L("Mia has the quote. She replied that Friday works and asked for a signed copy.", "小米收到报价了。她回复周五可以，并想要一份签字版。"), agent: "Mac mini")
        task(fx, "d1", fx.L("Send the draft to Mia", "把草稿发给小米"), state: .done, agent: "Mac mini", created: fx.at(10, 0), updated: fx.at(10, 12),
             steps: [TaskStep(title: fx.L("Sent the email", "发出邮件"), state: .done)], result: "res1")
        task(fx, "d2", fx.L("Tidy the Downloads folder", "整理下载文件夹"), state: .done, agent: "Research", created: fx.at(9, 0, day: 1), updated: fx.at(9, 30, day: 1))
        task(fx, "d3", fx.L("Find the cheapest flight", "找最便宜的航班"), state: .done, agent: "Aria", created: fx.at(16, 0, day: 2), updated: fx.at(16, 20, day: 2))
        task(fx, "f1", fx.L("Clean up the Drafts folder", "整理草稿文件夹"), state: .failed, agent: "Research", created: fx.at(11, 0), updated: fx.at(11, 6), steps: [
            TaskStep(title: fx.L("Looked in Drafts", "查看草稿"), state: .done), TaskStep(title: fx.L("No access to Drafts", "无法访问草稿"), state: .failed)])
    }

    // MARK: 代理（Aria T1、Research T2、Ops T3 并带期限）

    private static func agents(_ fx: ThreadFixtures.Fx) {
        task(fx, "a1", fx.L("Book the meeting room for Wednesday", "订周三的会议室"), state: .running, agent: "Aria", created: fx.at(13, 0, day: 6), updated: fx.at(14, 58))
        task(fx, "a2", fx.L("Send Mia the quote", "把报价发给小米"), state: .done, agent: "Aria", created: fx.at(10, 0, day: 3), updated: fx.at(10, 20, day: 3))
        task(fx, "a3", fx.L("Read the new attention papers", "读新的注意力机制论文"), state: .done, agent: "Research", created: fx.at(9, 0, day: 12), updated: fx.at(9, 40, day: 1))
        task(fx, "a4", fx.L("Queue the vendor emails", "排队处理供应商邮件"), state: .queued, agent: "Research", created: fx.at(14, 0))
        task(fx, "a5", fx.L("Rotate the logs", "轮换日志"), state: .done, agent: "Ops", created: fx.at(8, 0, day: 20), updated: fx.at(8, 5, day: 5))
        AgentTrust.set(1, for: "Aria"); AgentTrust.set(2, for: "Research"); AgentTrust.set(3, for: "Ops")
        HiSharedDefaults.store.set(fx.now.addingTimeInterval(8 * 3600), forKey: "agent.t3exp.Ops")
        HiSharedDefaults.store.set(["calendar", "send"], forKey: "agent.t3scope.Ops")
    }

    // MARK: 审批

    private static func approvals(_ fx: ThreadFixtures.Fx) {
        task(fx, "run", fx.L("Clean up the Drafts folder", "整理草稿文件夹"), state: .running, agent: "Research", trust: 1, created: fx.at(13, 0))
        fx.approval("p1", task: "run", summary: fx.L("Open 3 links for the Mia thread", "为小米那条线打开 3 个链接"), fx.at(14, 30), risk: 0)
        fx.approval("p2", task: "run", summary: fx.L("Delete 14 files in Drafts", "删除草稿中的 14 个文件"), fx.at(14, 40), risk: 2,
                    detail: fx.L("14 files in Drafts / Quotes", "草稿 / 报价 中的 14 个文件"), reason: nil)
        func resolved(_ id: String, _ summary: String, _ state: ApprovalRecord.State, day: Int, h: Int) {
            var a = ApprovalRecord(id: "fx_appr_" + id, taskID: "fx_task_run", summary: summary, risk: 1, state: state, decidedAt: fx.at(h, 0, day: day),
                                   expiresAt: fx.at(h + 3, 0, day: day), createdAt: fx.at(h - 1, 0, day: day))
            if state == .expired { a.decidedAt = nil }
            try? fx.vault.upsert(a)
        }
        resolved("r1", fx.L("Send the quote to Mia", "把报价发给小米"), .allowed, day: 0, h: 10)
        resolved("r2", fx.L("Add Friday lunch to the calendar", "把周五午饭加进日历"), .allowed, day: 0, h: 12)
        resolved("r3", fx.L("Share the cost table", "分享成本表"), .denied, day: 1, h: 16)
        resolved("r4", fx.L("Rename 6 files", "重命名 6 个文件"), .allowed, day: 2, h: 9)
        resolved("r5", fx.L("Move invoices to Finance", "把发票移到财务"), .expired, day: 4, h: 11)
    }

    // MARK: Insights：提问带脱敏数量、任务有完成与失败

    private static func insights(_ fx: ThreadFixtures.Fx) {
        for i in 0..<9 {
            fx.ask("i\(i)", fx.L("What did we decide about the quote?", "报价的事我们定了什么？"), fx.at(10 + i % 6, 0, day: i * 3), state: .done,
                   answer: fx.L("You agreed to quote the tax-inclusive price first.", "你们商定先报含税价。"), cites: [], used: 2, redacted: 1 + i % 3)
        }
        for i in 0..<12 {
            task(fx, "ins\(i)", fx.L("Weekly task \(i + 1)", "每周任务 \(i + 1)"), state: i == 5 ? .failed : .done, agent: "Research",
                 created: fx.at(9, 0, day: i * 2), updated: fx.at(9, 30, day: i * 2))
        }
    }

    // MARK: 空间：约 1.2 GB（只有元数据里的字节数，没有真文件）

    private static func storage(_ fx: ThreadFixtures.Fx) {
        func big(_ id: String, _ kind: MemoryItem.Kind, _ day: Int, bytes: Int64, mime: String) {
            try? fx.vault.upsert(MemoryItem(id: "fx_" + id, kind: kind, capturedAt: fx.at(10, 0, day: day), entry: .hiInput, title: fx.L("Big item", "大文件"),
                                            assets: [.init(role: .original, path: "fixture/none", mime: mime, bytes: bytes)], status: .ready))
        }
        for i in 0..<9 { big("sa\(i)", .voice, i + 1, bytes: 60_000_000, mime: "audio/x-caf") }          // 540 MB
        for i in 0..<8 { big("sp\(i)", .photo, i + 2, bytes: 47_000_000, mime: "image/jpeg") }          // 376 MB
        for i in 0..<10 { big("ss\(i)", .screenshot, i + 3, bytes: 23_000_000, mime: "image/png") }      // 230 MB
    }
}
#endif
