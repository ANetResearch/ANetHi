#if DEBUG
import Foundation
import HiCore
import HiDesign
import SwiftUI
import QuartzCore
import Darwin

/// 仅 DEBUG：模拟器截图用。
/// - `-HiDemoData` 注入示例记忆（旧）。
/// - `-HiFixture` / `-HiScene` 等见 `Debug/DebugScenes.swift`。
/// - `-HiRoute note-gallery|icons`（见 ANetHiApp）。
extension AppModel {
    func applyDebugLaunchArguments() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-HiDemoData") { seedDemo() }
        // `-HiActionDiagSample`: a Lock Screen press as Apple DTS expects it to end (Settings > Developer screenshot / UI test).
        if args.contains("-HiActionDiagSample") {
            var d = ActionButtonDiagnostic(at: Date(), path: .backgroundFailed, fromControl: true, appState: 2, locked: true)
            d.liveActivity = "started"; d.sessionStep = "active"; d.sessionCode = 561015905; d.foregroundMs = 1840; d.firstAudioMs = 1960
            d.save()
        }
    }

    private func seedDemo() {
        guard !items.contains(where: { $0.id == "demo-0" }) else { return }
        let samples: [(MemoryItem.Kind, String, String?)] = [
            (.text, "明天下午三点和 AutoDL 讨论抢占式推理的 KV Cache 共享方案", nil),
            (.voice, "给 Agent 的语音：把这周的周报整理成三段", nil),
            (.link, "Agent Network 开发者文档 · 配对流程", nil),
            (.screenshot, "截屏：订单 #8841 的物流状态", nil),
            (.screenNarration, "Show & Tell：演示新建工作区的步骤", nil),
            (.photo, "白板照片：Q1 路线图草稿", nil),
        ]
        for (n, s) in samples.enumerated() {
            var m = MemoryItem(id: "demo-\(n)", kind: s.0, entry: .hiInput, status: .ready)
            m.contentText = s.1
            m.title = s.1
            m.capturedAt = Date().addingTimeInterval(Double(-n) * (n < 3 ? 2400 : 90000))
            if s.0 == .link { m.url = "https://agentnetwork.org.cn/docs" }
            try? vault.upsert(m)
        }
        reload()
    }
}

/// 调试夹具库（独立临时库，不碰真实记忆；时钟固定在 `StreamFixtures.referenceNow`）。
enum NoteDebug {
    static func arg(_ name: String) -> String? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
        return a[i + 1]
    }

    // MARK: 夹具库

    private static func makeVault(_ name: String) -> Vault {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("anethi-fixtures-\(name)", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        guard let v = try? Vault(directory: dir) else { fatalError("fixture vault") }
        return v
    }

    /// 空库 + 一条引导条（首启：不弹键盘、不弹窗）。
    static func firstRun() -> NoteStore {
        let now = StreamFixtures.referenceNow
        let vault = makeVault("first-run")
        try? vault.upsert(StreamMark(id: "fx_mark_setup", kind: .setup, key: "step1", state: "now", createdAt: now.addingTimeInterval(-60)))
        return NoteStore(vault: vault, calendar: .current, clock: { now })
    }

    /// 典型的一天：文字、语音、截图、链接、问答，加昨天与更早的折叠日。
    static func typicalDay() -> NoteStore {
        let now = StreamFixtures.referenceNow
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let zh = NoteFormat.zh()
        func at(_ h: Int, _ m: Int, day: Int = 0) -> Date { cal.date(byAdding: .day, value: -day, to: today)!.addingTimeInterval(Double(h * 3600 + m * 60)) }
        func L(_ en: String, _ cn: String) -> String { zh ? cn : en }
        let vault = makeVault("typical-day")
        let audio = [MemoryItem.Asset(role: .original, path: "fixture/voice.caf", mime: "audio/x-caf", bytes: 120_000)]
        let img = [MemoryItem.Asset(role: .original, path: "fixture/shot.heic", mime: "image/heic", bytes: 400_000)]
        var mems: [MemoryItem] = []
        func mem(_ id: String, _ kind: MemoryItem.Kind, _ when: Date, entry: MemoryItem.Entry = .hiInput, title: String, user: String? = nil, content: String? = nil,
                 url: String? = nil, app: String? = nil, assets: [MemoryItem.Asset] = []) {
            var m = MemoryItem(id: "fx_" + id, kind: kind, capturedAt: when, entry: entry, title: kind == .text ? (user ?? title) : title, userText: user, contentText: content, sourceApp: app, url: url, assets: assets, status: .ready)
            m.sourceApp = app
            mems.append(m)
        }
        for d in 4...8 { for k in 0..<3 { mem("old\(d)_\(k)", k == 1 ? .voice : .text, at(9 + k * 2, 10, day: d), title: "old", user: L("An older note \(d)-\(k)", "更早的一条 \(d)-\(k)"), assets: k == 1 ? audio : []) } }
        mem("y0", .text, at(9, 20, day: 1), title: "y0", user: L("Renew the domain before the 15th", "15 号前续费域名"))
        mem("y1", .voice, at(16, 5, day: 1), title: "y1", user: L("Ideas for the onboarding flow", "引导流程的几个想法"), content: L("Ideas for the onboarding flow", "引导流程的几个想法"), assets: audio)
        mem("y2", .link, at(18, 40, day: 1), entry: .shareExtension, title: L("Notes on attention variants", "注意力机制变体笔记"), content: L("Summary will be made on this phone", "摘要稍后在本机生成"), url: "https://github.com/vllm-project/vllm", app: L("Safari", "Safari"))
        mem("t1", .text, at(8, 41), title: "t1", user: L("Send the demo to Xiaolin by Friday", "周五前把 demo 发给小林"))
        mem("v1", .voice, at(9, 5), title: L("Quote check", "客户报价复核"),
            user: L("Run the quote by the client once more before the call: tax-inclusive price versus tax-exclusive, and don't mix them up in the email.",
                    "接客户前再对一遍报价，含税价和不含税价别混了，邮件里要写清楚。"),
            content: "x", assets: audio)
        mem("t2", .text, at(9, 40), title: "t2", user: L("Milk, eggs, coffee beans", "买牛奶、鸡蛋、咖啡豆"))
        mem("s1", .screenshot, at(10, 30), entry: .photoLibrary, title: L("Order", "订单"), content: L("Order no. 8832-1190\nPaid ¥1,280.00", "订单号 8832-1190\n实付 ¥1,280.00"), assets: img)
        mem("l1", .link, at(13, 15), entry: .shareExtension, title: L("What the next generation of on-device models changes", "关于新一代端侧模型，我们想清楚的三件事"),
            content: L("Summary will be made on this phone", "摘要稍后在本机生成"), url: "https://mp.weixin.qq.com/s/abc", app: L("WeChat", "微信"))
        mem("t3", .text, at(14, 2), title: "t3", user: L("Discuss KV cache sharing with AutoDL tomorrow at 3pm", "明天下午三点和 AutoDL 讨论 KV Cache 共享方案"))
        try? vault.upsert(all: mems)
        try? vault.setDuration(47, for: "fx_v1")
        try? vault.setDuration(23, for: "fx_y1")
        for a in [
            AnnotationRecord(memoryID: "fx_t1", entryRef: "fx_t1", kind: .entity, text: L("Fri 12-05 · Xiaolin", "周五 12-05 · 小林")),
            AnnotationRecord(memoryID: "fx_v1", entryRef: "fx_v1", kind: .title, text: L("Quote check · transcribed on this phone", "客户报价复核 · 本机转写")),
            AnnotationRecord(memoryID: "fx_t3", entryRef: "fx_t3", kind: .entity, text: L("Wed 12-03 15:00", "周三 12-03 15:00")),
        ] { try? vault.upsert(a) }
        let ask = AskRecord(id: "fx_ask_done", question: L("What did we decide about the quote last week?", "上周关于报价是怎么定的？"),
                            rangeFrom: at(0, 0, day: 8), rangeTo: at(23, 59, day: 2),
                            answer: L("On Tuesday you noted that tax-inclusive and tax-exclusive prices must not be mixed up [1], and that the quote goes out after the client call [2].",
                                      "你在周二的语音里提到含税价和不含税价不要混在一起[1];报价在接完客户电话后再发出[2]。"),
                            citationIDs: ["fx_v1", "fx_t1"], redactedCount: 2, usedCount: 2, model: "deepseek-flash", state: .done, createdAt: at(11, 20))
        try? vault.upsert(ask)
        return NoteStore(vault: vault, calendar: .current, clock: { now })
    }
}
#endif
