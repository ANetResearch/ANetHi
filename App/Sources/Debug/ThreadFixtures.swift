#if DEBUG
import Foundation
import HiCore
import HiDesign
import SwiftUI
import UIKit

/// UX v3 §13.8：线程的调试夹具。每个 `-HiScene` 名字同时是一个夹具名（`StreamFixtures.named`），
/// 所以 `scripts/shots.sh wp1 <scene> en light -HiFixture <scene>` 就得到那一屏。用户内容按启动语言写（英文默认），
/// 真实的 `NoteStore` 跑在临时 Vault 上，所以投影 / 窗口 / 隐私规则与线上同一套。
@MainActor
enum ThreadFixtures {
    static let names: Set<String> = [
        "first-run", "empty", "typical-day", "typical", "greeting-evening", "typical-ink-aging", "dense-day", "six-months", "digest-old",
        "ask-streaming", "ask-done", "ask-privacy-expanded", "ask-scope", "ask-offline", "ask-cloud-off", "ask-none",
        "voice-done", "voice-transcribing", "voice-failed", "shot-one", "shot-burst", "tell-done", "photo", "link", "paste",
        "task-draft-paired", "task-queued", "task-running", "task-done", "task-failed", "unpaired", "paired-demo", "unpaired-greeting",
        "approval-low", "approval-high", "approval-high-expanded", "approval-expired", "waiting-line-low", "waiting-bar-high", "waiting-low", "waiting-high",
        "setting-undo", "perm-mic", "perm-denied", "setup-pair", "error-save", "day-change", "back-to-now", "tap-actions",
    ]

    static func store(_ name: String) -> NoteStore {
        let now = StreamFixtures.referenceNow
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("anethi-v3-\(name)", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        guard let vault = try? Vault(directory: dir) else { fatalError("fixture vault") }
        var fx = Fx(vault: vault, now: now)
        fx.populate(name)
        let store = NoteStore(vault: vault, calendar: .current, clock: { now })
        store.detectsDates = false
        return store
    }

    struct Fx {
        let vault: Vault
        let now: Date
        let cal = Calendar.current
        let zh = LanguageStore.current == .zhHans
        var n = 0

        init(vault: Vault, now: Date) { self.vault = vault; self.now = now }

        func L(_ en: String, _ zhText: String) -> String { zh ? zhText : en }
        func at(_ h: Int, _ m: Int, day: Int = 0, s: Int = 0) -> Date {
            cal.date(byAdding: .day, value: -day, to: cal.startOfDay(for: now))!.addingTimeInterval(Double(h * 3600 + m * 60 + s))
        }

        // MARK: 写入

        func text(_ id: String, _ when: Date, _ s: String, pinned: Bool = false) {
            try? vault.upsert(MemoryItem(id: "fx_" + id, kind: .text, capturedAt: when, entry: .hiInput, title: String(s.prefix(40)), userText: s, status: .ready))
            if pinned { try? vault.setPinned("fx_" + id, true) }
        }

        func voice(_ id: String, _ when: Date, text: String?, seconds: Double = 42, status: MemoryItem.Status = .ready, title: String? = nil) {
            let a = MemoryItem.Asset(role: .original, path: "fixture/voice.caf", mime: "audio/x-caf", bytes: 120_000)
            try? vault.upsert(MemoryItem(id: "fx_" + id, kind: .voice, capturedAt: when, entry: .hiInput, title: title ?? L("Voice note", "语音"), userText: text, contentText: text,
                                         assets: [a], status: status))
            try? vault.setDuration(seconds, for: "fx_" + id)
            if let title { try? vault.upsert(AnnotationRecord(memoryID: "fx_" + id, entryRef: "fx_" + id, kind: .title, text: title)) }
        }

        func shot(_ id: String, _ when: Date, ocr: String? = nil, app: String? = nil, auto: Bool = false, image: Int = 0) {
            let path = makeImage("shot\(image % 6)", style: image)
            var m = MemoryItem(id: "fx_" + id, kind: .screenshot, capturedAt: when, entry: auto ? .screenshotAutomation : .photoLibrary, title: ocr.map { String($0.prefix(24)) } ?? L("Screenshot", "截图"),
                               contentText: ocr, sourceApp: app, assets: [.init(role: .original, path: path, mime: "image/png", bytes: 80_000)], status: .ready)
            m.sourceApp = app
            try? vault.upsert(m)
        }

        func photo(_ id: String, _ when: Date) {
            let path = makeImage("photo0", style: 3)
            try? vault.upsert(MemoryItem(id: "fx_" + id, kind: .photo, capturedAt: when, entry: .camera, title: L("Whiteboard", "白板"),
                                         assets: [.init(role: .original, path: path, mime: "image/png", bytes: 90_000)], status: .ready))
        }

        func link(_ id: String, _ when: Date, url: String, title: String, summary: String?) {
            var m = MemoryItem(id: "fx_" + id, kind: .link, capturedAt: when, entry: .shareExtension, title: title, contentText: summary, url: url, status: .ready)
            m.sourceApp = "Safari"
            try? vault.upsert(m)
        }

        func tell(_ id: String, _ when: Date, narration: String, seconds: Double = 72) {
            var assets = [MemoryItem.Asset(role: .original, path: "fixture/tell.mp4", mime: "video/mp4", bytes: 9_000_000)]
            for k in 0..<3 { assets.append(.init(role: .keyframe, path: makeImage("kf\(k)", style: k + 1), mime: "image/png", bytes: 60_000)) }
            try? vault.upsert(MemoryItem(id: "fx_" + id, kind: .screenNarration, capturedAt: when, entry: .screenCapture, title: "Show & Tell", userText: narration, assets: assets, status: .ready))
            try? vault.setDuration(seconds, for: "fx_" + id)
        }

        func ask(_ id: String, _ q: String, _ when: Date, state: AskRecord.State, answer: String = "", cites: [String] = [], used: Int = 0, redacted: Int = 0,
                 failure: String? = nil, range: (Date, Date)? = nil, model: String = "deepseek-flash") {
            let a = AskRecord(id: "fx_ask_" + id, question: q, rangeFrom: range?.0, rangeTo: range?.1, answer: answer, citationIDs: cites, redactedCount: redacted, usedCount: used,
                              model: state == .done || state == .streaming ? model : "", state: state, failure: failure, createdAt: when)
            try? vault.upsert(a)
        }

        func task(_ id: String, _ title: String, _ when: Date, state: TaskRecord.State, agent: String? = "Research", steps: [TaskStep] = [], result: String? = nil) {
            try? vault.upsert(TaskRecord(id: "fx_task_" + id, title: title, agent: agent, trust: 0, state: state, steps: steps, resultMemoryID: result.map { "fx_" + $0 }, createdAt: when))
        }

        func approval(_ id: String, task: String, summary: String, _ when: Date, risk: Int, state: ApprovalRecord.State = .waiting, detail: String? = nil, reason: String? = nil, kind: ApprovalRecord.Kind = .normal) {
            let info = ApprovalPayloadInfo(detail: detail, reason: reason).encoded()
            try? vault.upsert(ApprovalRecord(id: "fx_appr_" + id, taskID: "fx_task_" + task, summary: summary, risk: risk, kind: kind, payload: info, state: state,
                                             expiresAt: now.addingTimeInterval(86_400), createdAt: when))
        }

        func agentResult(_ id: String, _ when: Date, _ text: String, agent: String) {
            var m = MemoryItem(id: "fx_" + id, kind: .agentResult, capturedAt: when, entry: .agent, title: String(text.prefix(30)), userText: text, status: .ready)
            m.sourceApp = agent
            try? vault.upsert(m)
        }

        @discardableResult
        func makeImage(_ name: String, style: Int) -> String {
            let rel = "fixture/\(name).png"
            let url = vault.filesDirectory.appendingPathComponent(rel)
            if FileManager.default.fileExists(atPath: url.path) { return rel }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let size = CGSize(width: 520, height: 340)
            let img = UIGraphicsImageRenderer(size: size).image { ctx in
                let light = UITraitCollection(userInterfaceStyle: .light)
                func c(_ color: Color) -> UIColor { UIColor(color).resolvedColor(with: light) }
                c(Color.sh.background).setFill(); ctx.fill(CGRect(origin: .zero, size: size))
                c(Color.sh.background).setFill(); ctx.fill(CGRect(x: 24, y: 24, width: size.width - 48, height: size.height - 48))
                c(Color.sh.border).setFill()
                let bars: [(CGFloat, CGFloat)] = [(0.55, 22), (0.8, 10), (0.7, 10), (0.4, 10)]
                var y: CGFloat = 52
                for (i, b) in bars.enumerated() {
                    let w = (size.width - 96) * (style % 2 == 0 ? b.0 : max(0.3, b.0 - 0.15))
                    c(i == 0 ? Color.sh.mutedForeground : Color.sh.border).setFill()
                    ctx.fill(CGRect(x: 48, y: y, width: w, height: b.1)); y += b.1 + 14
                }
                c(Color.sh.foreground).setFill()
                ctx.fill(CGRect(x: 48, y: size.height - 96, width: 120 + CGFloat(style % 3) * 30, height: 36))
            }
            try? img.pngData()?.write(to: url)
            return rel
        }

        // MARK: 场景

        mutating func populate(_ name: String) {
            switch name {
            case "first-run", "empty":
                break
            case "typical", "typical-day", "greeting-evening", "unpaired", "paired-demo":
                typicalDay()
            case "typical-ink-aging":
                typicalDay(); aging()
            case "dense-day":
                typicalDay(); dense()
            case "six-months", "digest-old":
                typicalDay(); sixMonths()
            case "ask-streaming":
                base()
                text("q1", at(14, 31), L("What did we decide about the quote?", "报价的事我们定了什么？"))
                ask("streaming", L("What did we decide about the quote?", "报价的事我们定了什么？"), at(14, 32), state: .streaming,
                    answer: L("On 27 Nov you agreed to quote the tax-inclusive price first. Mia asked for a", "11 月 27 日你们商定先报含税价。小米要求"), cites: ["fx_q0"], used: 3, redacted: 1)
            case "ask-done", "ask-privacy-expanded":
                base()
                text("q0", at(10, 5, day: 2), L("Quote: send the tax-inclusive price first", "报价：先发含税价"))
                text("q1", at(11, 20, day: 1), L("Mia wants the cost table by next week", "小米要成本表，下周给她"))
                ask("done", L("What did I promise Mia?", "我答应了小米什么？"), at(14, 32), state: .done,
                    answer: L("You promised Mia the cost table by next week[1], and you agreed to send the tax-inclusive quote first[2].",
                              "你答应小米下周给她成本表[1]，并且说好先发含税报价[2]。"),
                    cites: ["fx_q1", "fx_q0"], used: 2, redacted: 2)
            case "ask-scope":
                base()
                text("q0", at(10, 5, day: 6), L("Plan two is safer, Lao Wang wants the cost table", "方案二更稳妥，老王要成本表"))
                ask("scope", L("What did we discuss last week?", "上周我们聊了什么？"), at(14, 32), state: .done,
                    answer: L("Mostly plan two. You leaned towards it[1] because it is safer.", "主要是方案二。你倾向它[1]，因为更稳妥。"),
                    cites: ["fx_q0"], used: 1, redacted: 0, range: (at(0, 0, day: 9), at(23, 59, day: 3)))
            case "ask-offline":
                base()
                text("q0", at(10, 5, day: 1), L("Invoice 4412 is due Friday", "发票 4412 周五到期"))
                text("q1", at(9, 5, day: 2), L("Quote for Mia, tax-inclusive", "给小米的报价，含税"))
                ask("local", L("When is the invoice due?", "发票什么时候到期？"), at(14, 32), state: .local, cites: ["fx_q0", "fx_q1"], failure: "offline")
            case "ask-cloud-off":
                base()
                ask("off", L("What did I decide about the quote?", "报价的事我定了什么？"), at(14, 32), state: .failed, failure: "noModel")
            case "ask-none":
                base()
                ask("none", L("What did I say about the moon base?", "我说过月球基地的什么？"), at(14, 32), state: .done, answer: "")
            case "voice-done":
                base()
                voice("v1", at(14, 20), text: L("Okay so the KV cache hit rate went up after we moved the agent to the new queue, I want to write that down before the meeting.",
                                                  "KV Cache 命中率提升了 37%，把 agent 搬到新队列之后才有的，开会前我想先记下来。"),
                      seconds: 42, title: L("KV cache hit rate", "KV Cache 命中率"))
            case "voice-transcribing":
                base()
                voice("v1", at(14, 20), text: nil, seconds: 18, status: .processing)
            case "voice-failed":
                base()
                voice("v1", at(14, 20), text: nil, seconds: 9, status: .failed)
            case "shot-one":
                base()
                shot("s1", at(14, 12), ocr: L("Invoice 4412\nDue Friday\nTotal 1,280.00", "发票 4412\n周五到期\n合计 1,280.00"), app: "Safari", image: 0)
            case "shot-burst":
                base()
                shot("s1", at(14, 10, s: 0), ocr: "Pricing", auto: true, image: 0)
                shot("s2", at(14, 10, s: 14), ocr: "Pricing 2", auto: true, image: 1)
                shot("s3", at(14, 10, s: 31), ocr: "Pricing 3", auto: true, image: 2)
                shot("s4", at(14, 10, s: 47), ocr: "Pricing 3", auto: true, image: 3)
                try? vault.upsert(StreamMark(kind: .dup, key: "fx_s4", state: "dup", payload: "1"))
            case "tell-done":
                base()
                tell("t1", at(14, 5), narration: L("This button is in the wrong place, it should be top right. The spacing under the title is too tight. Everything else looks fine.",
                                                   "这个按钮位置不对，应该在右上角。标题下面的间距太紧了。其他都没问题。"))
            case "photo":
                base()
                photo("p1", at(14, 12))
            case "link":
                base()
                link("l1", at(14, 12), url: "https://stratechery.com/2026/the-agent-layer", title: L("The agent layer", "代理层"),
                     summary: L("Argues that the interesting layer moves from models to the agents that route work between them.", "文章认为有价值的一层正在从模型转向在模型之间调度工作的代理。"))
            case "paste":
                base()
                let line = L("Notes from the vendor call: pricing is per seat, with a floor of ten seats and a yearly commitment. ", "供应商电话记录：按席位计价，最低十个席位，需要年度承诺。")
                text("paste1", at(14, 12), String(repeating: line, count: 12))
            case "task-draft-paired":
                base()
                task("d1", L("Send Mia the quote", "把报价发给小米"), at(14, 20), state: .draft)
            case "task-queued", "unpaired-greeting":
                base()
                task("q1", L("Send Mia the quote", "把报价发给小米"), at(13, 40), state: .queued)
                task("q2", L("Book the meeting room for Wednesday", "订周三的会议室"), at(14, 5), state: .queued)
            case "task-running":
                base()
                task("r1", L("Read the new attention papers", "读新的注意力机制论文"), at(14, 0), state: .running, steps: [
                    TaskStep(title: L("Found 6 papers", "找到 6 篇论文"), state: .done), TaskStep(title: L("Reading the papers", "阅读论文"), state: .running),
                    TaskStep(title: L("Write a summary", "写总结")), TaskStep(title: L("Save to memory", "存入记忆"))])
            case "task-done":
                base()
                agentResultMemory(id: "res1", at(14, 22), L("Mia has the quote. She replied that Friday works and asked for a signed copy.", "小米收到报价了。她回复周五可以，并想要一份签字版。"))
                task("done1", L("Send Mia the quote", "把报价发给小米"), at(14, 0), state: .done, steps: [TaskStep(title: L("Sent the email", "发出邮件"), state: .done)], result: "res1")
            case "task-failed":
                base()
                task("f1", L("Clean up the Drafts folder", "整理草稿文件夹"), at(14, 0), state: .failed, steps: [
                    TaskStep(title: L("Looked in Drafts", "查看草稿"), state: .done), TaskStep(title: L("No access to Drafts", "无法访问草稿"), state: .failed)])
            case "approval-low", "waiting-line-low", "waiting-low":
                base()
                task("run", L("Read the new attention papers", "读新的注意力机制论文"), at(13, 0), state: .running)
                approval("low1", task: "run", summary: L("Open 3 links", "打开 3 个链接"), at(14, 30), risk: 0)
            case "approval-high", "approval-high-expanded", "waiting-bar-high", "waiting-high":
                base()
                task("run", L("Clean up the Drafts folder", "整理草稿文件夹"), at(13, 0), state: .running)
                approval("high1", task: "run", summary: L("Delete 14 files in Drafts", "删除草稿中的 14 个文件"), at(14, 30), risk: 2,
                         detail: L("14 files in Drafts / Quotes", "草稿 / 报价 中的 14 个文件"), reason: nil)
            case "approval-expired":
                base()
                task("run", L("Clean up the Drafts folder", "整理草稿文件夹"), at(11, 0), state: .running)
                approval("exp1", task: "run", summary: L("Delete 14 files in Drafts", "删除草稿中的 14 个文件"), at(11, 30), risk: 1, state: .expired)
            case "setting-undo":
                base()
                try? vault.upsert(SettingEvent(id: "fx_set1", key: "cloudAsk", from: "on", to: "off", createdAt: now.addingTimeInterval(-2)))
            case "perm-mic":
                base()
                try? vault.upsert(StreamMark(id: "fx_perm_mic", kind: .permission, key: "mic", state: "needed", createdAt: at(14, 30)))
            case "perm-denied":
                base()
                try? vault.upsert(StreamMark(id: "fx_perm_mic", kind: .permission, key: "mic", state: "denied", createdAt: at(14, 30)))
            case "setup-pair":
                base()
                try? vault.upsert(StreamMark(id: "fx_setup_pair", kind: .setup, key: "pair", state: "now", createdAt: at(14, 30)))
            case "error-save":
                base()
                text("lost", at(14, 30), L("Call the vendor back before five", "五点前给供应商回电话"))
            case "day-change":
                text("a1", at(21, 10, day: 1), L("Late idea: capture should never ask where to put it", "晚上的想法：记录不该问要放在哪里"))
                text("a2", at(23, 40, day: 1), L("Sleep on the pricing question", "定价的问题睡一觉再说"))
                text("a3", at(8, 20), L("Coffee with Mia at ten", "十点和小米喝咖啡"))
                shot("a4", at(9, 5), ocr: nil, app: "Safari", image: 2)
            case "back-to-now":
                typicalDay(); dense()
            case "tap-actions":
                base()
                text("t1", at(14, 12), L("Remind me to send Mia the quote", "提醒我把报价发给小米"))
            default:
                typicalDay()
            }
        }

        // MARK: 积木

        /// 前两天的几条，让页面有历史（不抢今天的主角）。
        func base() {
            text("y1", at(9, 20, day: 1), L("Call mom on Sunday", "周日给妈妈打电话"))
            text("y2", at(17, 45, day: 1), L("Idea: capture should never ask where to put it", "想法：记录不该问放在哪里"))
            text("t0", at(9, 15), L("Coffee with Mia at ten", "十点和小米喝咖啡"))
        }

        func agentResultMemory(id: String, _ when: Date, _ text: String) {
            var m = MemoryItem(id: "fx_" + id, kind: .agentResult, capturedAt: when, entry: .agent, title: String(text.prefix(30)), userText: text, status: .ready)
            m.sourceApp = "Research"
            try? vault.upsert(m)
        }

        /// 规格 3.2：一个傍晚的典型主页。
        func typicalDay() {
            text("y1", at(9, 20, day: 1), L("Call mom on Sunday", "周日给妈妈打电话"))
            text("y2", at(17, 45, day: 1), L("Idea: capture should never ask where to put it", "想法：记录不该问放在哪里"))
            text("send", at(9, 40), L("Remind me to send Mia the quote", "提醒我把报价发给小米"))
            shot("s1", at(11, 30), ocr: nil, app: L("Pricing page", "定价页"), image: 0)
        }

        /// 8 个话轮：展示年龄档位（最新大、往前逐级变小变淡）。
        func aging() {
            text("g1", at(8, 10, day: 3), L("Reading list: the new attention variants paper", "阅读清单：新的注意力变体论文"))
            ask("a1", L("What was on my reading list?", "我的阅读清单里有什么？"), at(8, 20, day: 3), state: .done,
                answer: L("The new attention variants paper is the only item.", "目前只有那篇新的注意力变体论文。"), cites: ["fx_g1"], used: 1)
            text("g2", at(10, 0, day: 1), L("Mia wants the cost table by next week", "小米要成本表，下周给她"))
            ask("a2", L("What does Mia want?", "小米要什么？"), at(10, 5, day: 1), state: .done,
                answer: L("Mia wants the cost table by next week[1].", "小米要下周的成本表[1]。"), cites: ["fx_g2"], used: 1)
            text("g3", at(12, 20), L("Lunch with Lao Wang on Thursday", "周四和老王吃午饭"))
            ask("a3", L("What is on Thursday?", "周四有什么？"), at(12, 25), state: .done,
                answer: L("Lunch with Lao Wang on Thursday[1].", "周四和老王吃午饭[1]。"), cites: ["fx_g3"], used: 1)
            ask("a4", L("Anything I should do before the meeting?", "开会前我该做什么？"), at(14, 31), state: .done,
                answer: L("Finish the cost table for Mia, and confirm lunch with Lao Wang on Thursday[1].", "做完给小米的成本表，并确认周四和老王的午饭[1]。"),
                cites: ["fx_g3"], used: 2, redacted: 1)
        }

        func dense() {
            for i in 0..<22 {
                let h = 6 + i / 3, m = (i % 3) * 20
                if i % 5 == 4 { shot("d\(i)", at(h, m), ocr: nil, app: "Notes", image: i) }
                else { text("d\(i)", at(h, m), L("Dense day note \(i + 1): ", "密集的一天 \(i + 1)：") + ["quote", "papers", "lunch", "call", "budget"][i % 5]) }
            }
        }

        func sixMonths() {
            let titles = [L("KV cache notes", "KV Cache 笔记"), L("The quote thread", "报价的来龙去脉"), L("Agent trust levels", "代理的信任等级"),
                          L("Vendor pricing", "供应商报价"), L("Reading list", "阅读清单"), L("Budget review", "预算复盘")]
            for w in 3..<26 {
                for k in 0..<3 {
                    let day = w * 7 + k
                    text("w\(w)_\(k)", at(10 + k, 15, day: day), titles[(w + k) % titles.count] + (k == 2 ? " \(w)" : ""))
                }
                if w % 4 == 0 { shot("ws\(w)", at(15, 0, day: w * 7), ocr: nil, app: "Safari", image: w) }
            }
            for d in 2..<13 { text("r\(d)", at(9 + d % 6, 5, day: d), L("Recent note ", "近期笔记 ") + "\(d)") }
        }
    }
}
#endif
