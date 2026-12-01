import Foundation

extension Vault {
    /// 批量写入记忆（一个事务；夹具与迁移导入用）。
    public func upsert(all items: [MemoryItem]) throws {
        let enc = JSONEncoder()
        try transaction {
            for item in items {
                let json = String(decoding: try enc.encode(item), as: UTF8.self)
                try run("INSERT OR REPLACE INTO memories(id, captured_at, kind, json, deleted_at) VALUES(?,?,?,?,?)",
                        [.text(item.id), .real(item.capturedAt.timeIntervalSince1970), .text(item.kind.rawValue), .text(json),
                         item.deletedAt.map { .real($0.timeIntervalSince1970) } ?? .null])
                try run("DELETE FROM memories_fts WHERE id = ?", [.text(item.id)])
                try run("INSERT INTO memories_fts(id, title, user_text, content_text, url) VALUES(?,?,?,?,?)",
                        [.text(item.id), .text(item.title), .text(item.userText ?? ""), .text(item.contentText ?? ""), .text(item.url ?? "")])
            }
        }
    }
}

/// 可复现的假数据：5000 条混合流 + 覆盖 §5 全部状态的一屏。供 `StreamFixtures`、测试与性能验收共用。
public enum StreamFixtureData {
    struct RNG: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) }
    }

    static let texts = [
        "周五前把 demo 发给小林", "接客户前再对一遍报价，含税价和不含税价别混了", "明天下午三点和 AutoDL 讨论 KV Cache 共享方案",
        "买牛奶、鸡蛋、咖啡豆", "Reading list: the new attention variants paper", "想法：把周报自动整理成三段",
        "Call mom on Sunday", "订会议室，周三上午十点", "报销单 8832-1190 还没交", "Idea: capture should never ask where to put it",
        "老王说下周补成本表", "Remember to renew the domain before the 15th",
    ]
    static let links = ["https://mp.weixin.qq.com/s/abc", "https://github.com/vllm-project/vllm", "https://news.ycombinator.com/item?id=1", "https://www.apple.com/newsroom/"]
    static let ocr = ["订单号 8832-1190\n实付 ¥1,280.00", "会议纪要\n方案二 倾向\n下周补成本表", "Boarding pass\nGate 12 · 08:40", "快递 SF1234567890\n已签收"]

    /// 约 `count` 条，铺在最近 `days` 天里（含截图爆发、语音连发，用于簇规则）。
    @discardableResult
    public static func populate(_ vault: Vault, count: Int = 5000, days: Int = 120, now: Date = Date(), calendar: Calendar = .current, seed: UInt64 = 7) throws -> Int {
        var rng = RNG(s: seed)
        var items: [MemoryItem] = []
        items.reserveCapacity(count)
        let today = calendar.startOfDay(for: now)
        let perDay = max(1, count / days)
        var n = 0
        var d = 0
        while n < count {
            let dayStart = calendar.date(byAdding: .day, value: -(d % days), to: today)!
            var t = dayStart.addingTimeInterval(7 * 3600 + Double.random(in: 0...1800, using: &rng))
            var inDay = 0
            while inDay < perDay, n < count {
                let r = Int.random(in: 0..<100, using: &rng)
                t += Double.random(in: 120...2400, using: &rng)
                if t >= dayStart.addingTimeInterval(86_400 - 60) || (d % days == 0 && t > now) { break }
                func put(_ kind: MemoryItem.Kind, _ at: Date, _ entry: MemoryItem.Entry = .hiInput, title: String, user: String? = nil, content: String? = nil, url: String? = nil, assets: [MemoryItem.Asset] = []) {
                    var m = MemoryItem(id: MemoryItem.newID(date: at), kind: kind, capturedAt: at, entry: entry, title: title, userText: user, contentText: content, url: url, assets: assets, status: .ready)
                    m.sourceApp = kind == .link ? "微信" : nil
                    items.append(m); n += 1; inDay += 1
                }
                switch r {
                case 0..<48:
                    let s = texts[Int.random(in: 0..<texts.count, using: &rng)]
                    put(.text, t, title: s, user: s)
                case 48..<62:
                    let s = texts[Int.random(in: 0..<texts.count, using: &rng)]
                    put(.voice, t, title: "语音", user: s, content: s, assets: [.init(role: .original, path: "fixture/voice.caf", mime: "audio/x-caf", bytes: 120_000)])
                case 62..<76:      // 截图爆发（3-5 张，间隔 <3 分钟）
                    for k in 0..<Int.random(in: 1...5, using: &rng) where n < count {
                        let o = ocr[Int.random(in: 0..<ocr.count, using: &rng)]
                        put(.screenshot, t + Double(k) * 90, .screenshotAutomation, title: String(o.prefix(10)), content: o, assets: [.init(role: .original, path: "fixture/shot.heic", mime: "image/heic", bytes: 400_000)])
                    }
                case 76..<86:
                    let u = links[Int.random(in: 0..<links.count, using: &rng)]
                    put(.link, t, .shareExtension, title: URL(string: u)?.host ?? u, content: "摘要", url: u)
                case 86..<90:
                    put(.photo, t, .photoLibrary, title: "照片", assets: [.init(role: .original, path: "fixture/photo.heic", mime: "image/heic", bytes: 900_000)])
                case 90..<92:
                    put(.file, t, title: "合同_v3.pdf", assets: [.init(role: .original, path: "fixture/合同_v3.pdf", mime: "application/pdf", bytes: 2_100_000)])
                default:
                    put(.text, t, title: "长文字", user: (0..<14).map { "第 \($0 + 1) 行：" + texts[$0 % texts.count] }.joined(separator: "\n"))
                }
            }
            d += 1
            if d > days * 3 { break }
        }
        try vault.upsert(all: items)
        return items.count
    }

    /// 覆盖 §5 每一种状态；全部落在 `now` 当天与前几天。返回写入的条 id（便于测试）。
    @discardableResult
    public static func populateEveryState(_ vault: Vault, now: Date = Date(), calendar: Calendar = .current) throws -> [String: String] {
        var ids: [String: String] = [:]
        let today = calendar.startOfDay(for: now)
        func at(_ h: Int, _ m: Int, day: Int = 0) -> Date { calendar.date(byAdding: .day, value: -day, to: today)!.addingTimeInterval(Double(h * 3600 + m * 60)) }
        var mems: [MemoryItem] = []
        func mem(_ key: String, _ kind: MemoryItem.Kind, _ when: Date, entry: MemoryItem.Entry = .hiInput, title: String, user: String? = nil,
                 content: String? = nil, url: String? = nil, app: String? = nil, assets: [MemoryItem.Asset] = [], status: MemoryItem.Status = .ready) {
            var m = MemoryItem(id: "fx_" + key, kind: kind, capturedAt: when, entry: entry, title: title, userText: user, contentText: content, sourceApp: app, url: url, assets: assets, status: status)
            m.sourceApp = app
            mems.append(m); ids[key] = m.id
        }
        let audio = [MemoryItem.Asset(role: .original, path: "fixture/voice.caf", mime: "audio/x-caf", bytes: 120_000)]
        let img = [MemoryItem.Asset(role: .original, path: "fixture/shot.heic", mime: "image/heic", bytes: 400_000)]
        // 前几天（折叠/展开）
        for dday in 4...9 { for k in 0..<5 { mem("old\(dday)_\(k)", k % 2 == 0 ? .text : .voice, at(9 + k, 10, day: dday), title: "旧条目 \(dday)-\(k)", user: "旧日的一条 \(dday)-\(k)", assets: k % 2 == 0 ? [] : audio) } }
        mem("pinnedOld", .text, at(15, 0, day: 6), title: "钉住的旧条", user: "钉住的旧条：报销截止 12-20")
        // 今天
        mem("line", .text, at(8, 41), title: "周五前把 demo 发给小林", user: "周五前把 demo 发给小林")
        mem("lineLong", .text, at(8, 50), title: "长文字", user: (1...9).map { "第 \($0) 行：接客户前再对一遍报价" }.joined(separator: "\n"))
        mem("lineRewrite", .text, at(8, 58), title: "明天 3 点开会", user: "明天3点开会")
        mem("voiceReady", .voice, at(9, 5), title: "客户报价复核", user: "接客户前再对一遍报价，含税价和不含税价别混了", content: "接客户前再对一遍报价，含税价和不含税价别混了", assets: audio)
        mem("voiceLive", .voice, at(9, 20), title: "语音", assets: [], status: .processing)
        mem("voiceTranscribing", .voice, at(9, 30), title: "语音", assets: audio, status: .processing)
        mem("voiceFailed", .voice, at(9, 40), title: "语音", assets: audio, status: .failed)
        mem("shotReady", .screenshot, at(10, 30), entry: .photoLibrary, title: "订单", content: "订单号 8832-1190\n实付 ¥1,280.00", assets: img)
        mem("shotProcessing", .screenshot, at(10, 50), entry: .photoLibrary, title: "截图", assets: img, status: .processing)
        mem("shotNoText", .screenshot, at(11, 5), entry: .photoLibrary, title: "截图", assets: img)
        mem("shotDup", .screenshot, at(11, 15), entry: .photoLibrary, title: "快递", content: "快递 SF1234567890", assets: img)
        for k in 0..<4 { mem("stack\(k)", .screenshot, at(12, 0 + k * 3), entry: .screenshotAutomation, title: "连续截图 \(k + 1)", content: "会议纪要 \(k + 1)", assets: img) }
        mem("photo", .photo, at(12, 30), entry: .camera, title: "白板", assets: [.init(role: .original, path: "fixture/photo.heic", mime: "image/heic", bytes: 900_000)])
        mem("link", .link, at(13, 15), entry: .shareExtension, title: "关于新一代注意力机制…", content: "摘要稍后在本机生成", url: "https://mp.weixin.qq.com/s/abc", app: "微信")
        mem("tellLive", .screenNarration, at(13, 40), title: "Show & Tell", status: .processing)
        mem("tellReady", .screenNarration, at(13, 50), entry: .screenCapture, title: "按钮位置不对", user: "这里的按钮位置不对，应该在右上角",
            assets: [.init(role: .original, path: "fixture/tell.mp4", mime: "video/mp4", bytes: 9_000_000)] + (0..<4).map { .init(role: .keyframe, path: "fixture/kf\($0).jpg", mime: "image/jpeg", bytes: 80_000) })
        mem("file", .file, at(14, 0), title: "合同_v3.pdf", assets: [.init(role: .original, path: "fixture/合同_v3.pdf", mime: "application/pdf", bytes: 2_100_000)])
        mem("result", .agentResult, at(14, 22), entry: .agent, title: "已把 demo 发给小林", user: "已把 demo 发给小林（14:22）", app: "Mail Agent")
        mem("citedDeleted", .text, at(8, 0, day: 1), title: "已删除的引用", user: "补成本表", status: .ready)
        mem("day2a", .text, at(9, 0, day: 2), title: "前天早", user: "前天早上的一条")
        mem("day2b", .text, at(18, 0, day: 2), title: "前天晚", user: "前天晚上的一条")
        mem("cited1", .voice, at(10, 0, day: 2), title: "会议", user: "方案二更稳妥，老王要求下周补成本表", content: "方案二更稳妥，老王要求下周补成本表", assets: audio)
        // 截屏汇总（自动入库、水位线之后）
        for k in 0..<3 { mem("auto\(k)", .screenshot, at(14, 30 + k), entry: .screenshotAutomation, title: "自动截屏 \(k)", content: "自动入库 \(k)", assets: img) }
        try vault.upsert(all: mems)
        try vault.softDelete(id: ids["citedDeleted"]!, at: now)
        try vault.setDuration(47, for: ids["voiceReady"]!)
        try vault.setDuration(72, for: ids["tellReady"]!)
        // 批注
        let ann = [
            AnnotationRecord(memoryID: ids["line"], entryRef: ids["line"]!, kind: .entity, text: "周五 12-05 · 小林"),
            AnnotationRecord(memoryID: ids["lineRewrite"], entryRef: ids["lineRewrite"]!, kind: .rewrite, text: "明天 15:00 开会", original: "明天3点开会"),
            AnnotationRecord(memoryID: ids["voiceReady"], entryRef: ids["voiceReady"]!, kind: .title, text: "客户报价复核 · 本机转写"),
            AnnotationRecord(memoryID: ids["shotNoText"], entryRef: ids["shotNoText"]!, kind: .info, text: "没认出文字"),
            AnnotationRecord(memoryID: ids["link"], entryRef: ids["link"]!, kind: .suggest, text: "加上标签「报价」?"),
        ]
        for a in ann { try vault.upsert(a) }
        try vault.upsert(StreamMark(kind: .dup, key: ids["shotDup"]!, state: "dup", payload: "1"))
        try vault.setPinned(ids["pinnedOld"]!, true)
        try vault.setPinned(ids["link"]!, true)
        try vault.upsert(StreamMark(kind: .shotsSummarySeen, key: "shots", state: "seen", payload: String(at(14, 0).timeIntervalSince1970)))
        try vault.setValue("2", for: "screenshots.dups")
        // Ask：各状态
        func ask(_ key: String, _ q: String, _ h: Int, _ m: Int, state: AskRecord.State, answer: String = "", cites: [String] = [], used: Int = 0, redacted: Int = 0, blocked: Int = 0, model: String = "deepseek-flash", failure: String? = nil) throws {
            let a = AskRecord(id: "fx_ask_" + key, question: q, rangeFrom: at(0, 0, day: 8), rangeTo: at(23, 59, day: 2), answer: answer, citationIDs: cites, redactedCount: redacted,
                              usedCount: used, blockedCount: blocked, model: model, state: state, failure: failure, createdAt: at(h, m))
            try vault.upsert(a); ids["ask_" + key] = a.id
        }
        try ask("done", "上周和老王讨论的方案是什么?", 11, 20, state: .done, answer: "11-27 的会议里,你们讨论了三个方案,倾向方案二[1];老王要求下周补成本表[2]。", cites: [ids["cited1"]!, ids["citedDeleted"]!], used: 2, redacted: 3)
        try ask("searching", "报价含税吗?", 11, 40, state: .searching)
        try ask("streaming", "我周五要发什么?", 11, 45, state: .streaming, answer: "你周五前要把 demo 发给小林", cites: [ids["line"]!])
        try ask("failed", "去年的合同在哪?", 11, 50, state: .failed, failure: "offline")
        try ask("local", "找一下订单", 11, 55, state: .local, cites: [ids["shotReady"]!], failure: "offline")
        try ask("blocked", "工资到账了吗?", 12, 10, state: .done, answer: "没有找到到账记录。", cites: [ids["line"]!], used: 1, redacted: 2, blocked: 2)
        try ask("empty", "月球上的记忆", 12, 20, state: .done, answer: "")
        // 任务 / 审批
        let tDraft = TaskRecord(id: "fx_task_draft", sourceMemoryID: ids["line"], title: "周五前把 demo 发给小林", state: .draft, createdAt: at(8, 42))
        let tQueued = TaskRecord(id: "fx_task_queued", title: "订周三十点的会议室", state: .queued, createdAt: at(8, 45))
        let tRun = TaskRecord(id: "fx_task_running", title: "整理本周周报", agent: "Mail", trust: 2, state: .running,
                              steps: [.init(title: "找到 demo.key", state: .done), .init(title: "起草邮件", state: .done), .init(title: "等待发送…", state: .running)], createdAt: at(13, 0))
        let tDone = TaskRecord(id: "fx_task_done", title: "把 demo 发给小林", agent: "Mail", state: .done, steps: [.init(title: "发送邮件", state: .done)], resultMemoryID: ids["result"], createdAt: at(14, 0))
        let tFail = TaskRecord(id: "fx_task_failed", title: "约小林周五开会", agent: "Calendar", state: .failed, createdAt: at(14, 10))
        for t in [tDraft, tQueued, tRun, tDone, tFail] { try vault.upsert(t); ids["task_" + String(t.id.dropFirst(8))] = t.id }
        func appr(_ key: String, _ s: ApprovalRecord.State, _ kind: ApprovalRecord.Kind = .normal, risk: Int = 1, h: Int, m: Int, expires: Date? = nil) throws {
            let a = ApprovalRecord(id: "fx_appr_" + key, taskID: tRun.id, summary: "要把邮件发给 xiaolin@example.com", risk: risk, kind: kind, memoryRefs: [ids["line"]!], state: s, expiresAt: expires ?? now.addingTimeInterval(86_400), createdAt: at(h, m))
            try vault.upsert(a); ids["appr_" + key] = a.id
        }
        try appr("waiting", .waiting, h: 13, m: 20)
        try appr("p0", .waiting, .p0raw, risk: 2, h: 13, m: 30)
        try appr("allowed", .allowed, h: 13, m: 35)
        try appr("denied", .denied, h: 13, m: 36)
        try appr("expired", .expired, h: 13, m: 37)
        // 设置 / 权限 / 引导 / DAY NOTE
        let se = SettingEvent(id: "fx_set_1", key: "cloudAsk", from: "on", to: "off", createdAt: at(9, 50)); try vault.upsert(se); ids["setting"] = se.id
        for (k, st) in [("mic", "needed"), ("photos", "limited"), ("camera", "denied")] {
            let m = StreamMark(id: "fx_mark_perm_\(k)", kind: .permission, key: k, state: st, createdAt: at(9, 55)); try vault.upsert(m); ids["perm_\(k)"] = m.id
        }
        let su = StreamMark(id: "fx_mark_setup", kind: .setup, key: "step1", state: "now", createdAt: at(7, 59)); try vault.upsert(su); ids["setup"] = su.id
        try vault.upsert(StreamMark(id: "fx_mark_dn", kind: .daynote, key: StreamProjector.dayID(at(0, 0, day: 2), calendar), state: "generated",
                                    payload: Vault.json(DayNoteCounts(entries: 3, pending: 1, unfinishedTasks: 0)), createdAt: at(21, 5, day: 2)))
        return ids
    }
}
