#if DEBUG
import Foundation
import HiCore
import HiDesign
import SwiftUI
import QuartzCore
import Darwin

/// 仅 DEBUG：模拟器截图用。
/// - `-HiDemoData` 注入示例记忆（旧）。
/// - `-HiFixture typical-day|dense-day|first-run|large|empty`：便笺主屏换成夹具库（独立临时库，不碰真实记忆）。
/// - `-HiScene idle|typing|recording|recording-locked|search|empty-search|filters|ask-done|ask-offline|ask-blocked|ask-streaming|undo|tray|calendar|attach|slash|expand-old|scroll-top|more`：直达某个状态。
/// - `-HiRoute note-gallery|icons`（见 ANetHiApp）。
extension AppModel {
    func applyDebugLaunchArguments() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-HiDemoData") { seedDemo() }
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

/// 便笺主屏的调试夹具（WP3）。夹具与线上走同一套 NoteStore 投影，只是库是临时的、时钟固定在 `StreamFixtures.referenceNow`。
enum NoteDebug {
    struct Config {
        var store: NoteStore
        var apply: @MainActor (NoteViewModel) async -> Void
    }

    static func arg(_ name: String) -> String? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
        return a[i + 1]
    }

    @MainActor static func make() -> Config? {
        guard let fx = arg("-HiFixture") else { return nil }
        let scene = arg("-HiScene") ?? "idle"
        let store: NoteStore
        switch fx {
        case "dense-day", "every-state": store = StreamFixtures.everyState()
        case "first-run": store = firstRun()
        case "large": store = StreamFixtures.large(now: StreamFixtures.referenceNow)
        case "empty": store = StreamFixtures.empty()
        default: store = typicalDay()
        }
        return Config(store: store) { vm in await run(scene, fixture: fx, vm: vm) }
    }

    // MARK: 场景

    @MainActor private static func run(_ scene: String, fixture: String, vm: NoteViewModel) async {
        let zh = NoteFormat.zh()
        func settle() async { try? await Task.sleep(for: .milliseconds(350)) }
        switch scene {
        case "typing":
            vm.text = zh ? "给小林发 demo" : "Send the demo to Xiaolin"
            vm.mode = .typing
        case "recording":
            vm.debugElapsed = 12; vm.debugLevel = 0.6; vm.mode = .recording(locked: false)
        case "recording-locked":
            vm.debugElapsed = 47; vm.debugLevel = 0.55; vm.mode = .recording(locked: true)
        case "attach":
            vm.mode = .attach
        case "slash":
            vm.text = "/"; vm.mode = .typing
        case "search":
            vm.beginSearch(); vm.text = zh ? "报价" : "quote"
            await settle(); await vm.reload()
        case "empty-search":
            vm.beginSearch(); vm.text = zh ? "月球上的事" : "moon base"
            await settle(); await vm.reload()
        case "filters":
            vm.showFilters = true
        case "ask-done": await settle(); vm.requestScroll("fx_ask_done", anchor: .center, animated: false)
        case "ask-offline": await settle(); vm.requestScroll("fx_ask_local", anchor: .center, animated: false)
        case "ask-blocked": await settle(); vm.requestScroll("fx_ask_blocked", anchor: .center, animated: false)
        case "ask-streaming": await settle(); vm.requestScroll("fx_ask_streaming", anchor: .center, animated: false)
        case "undo":
            vm.undoSeconds = 600
            await settle()
            if let id = deletable(vm) { vm.delete(id) }
        case "tray": vm.trayExpanded = false
        case "calendar": vm.openCalendar()
        case "more": vm.showMoreDialog = true
        case "expand-old":
            await settle()
            if let d = vm.store.entries.compactMap({ e -> DayBreak? in if case .dayBreak(let d) = e, d.folded { d } else { nil } }).last {
                vm.store.setDay(d.date, expanded: true)
                try? await Task.sleep(for: .milliseconds(200))
                vm.requestScroll("m_" + d.id, anchor: .top, animated: false)
            }
        case "autoscroll":
            await settle()
            let ids = vm.store.entries.map(\.id)
            let meter = FrameMeter(); meter.start()
            let t0 = Date()
            var i = ids.count - 1, dir = -1
            while Date().timeIntervalSince(t0) < 8, !ids.isEmpty {
                vm.requestScroll(ids[i], anchor: .top, animated: false)
                i += dir * 3
                if i <= 0 { i = 0; dir = 1 } else if i >= ids.count - 1 { i = ids.count - 1; dir = -1 }
                try? await Task.sleep(for: .milliseconds(16))
            }
            meter.report(entries: ids.count)
        case "scroll-top": await settle(); vm.requestScroll(vm.store.entries.first?.id ?? "bottom", anchor: .top, animated: false)
        default: break
        }
    }

    @MainActor private static func deletable(_ vm: NoteViewModel) -> String? {
        for e in vm.store.entries.reversed() {
            switch e {
            case .line(let l) where l.save == .saved: return l.id
            case .slip(let s) where s.kind == .link || s.kind == .shot: return s.id
            default: continue
            }
        }
        return nil
    }

    // MARK: 夹具库

    private static func makeVault(_ name: String) -> Vault {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("anethi-fixtures-\(name)", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        guard let v = try? Vault(directory: dir) else { fatalError("fixture vault") }
        return v
    }

    /// 空库 + 一条引导条（首启：不弹键盘、不弹窗）。
    private static func firstRun() -> NoteStore {
        let now = StreamFixtures.referenceNow
        let vault = makeVault("first-run")
        try? vault.upsert(StreamMark(id: "fx_mark_setup", kind: .setup, key: "step1", state: "now", createdAt: now.addingTimeInterval(-60)))
        return NoteStore(vault: vault, calendar: .current, clock: { now })
    }

    /// 典型的一天：文字、语音、截图、链接、问答，加昨天与更早的折叠日。
    private static func typicalDay() -> NoteStore {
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
                    "接客户前再对一遍报价,含税价和不含税价别混了,邮件里要写清楚。"),
            content: "x", assets: audio)
        mem("t2", .text, at(9, 40), title: "t2", user: L("Milk, eggs, coffee beans", "买牛奶、鸡蛋、咖啡豆"))
        mem("s1", .screenshot, at(10, 30), entry: .photoLibrary, title: L("Order", "订单"), content: L("Order no. 8832-1190\nPaid ¥1,280.00", "订单号 8832-1190\n实付 ¥1,280.00"), assets: img)
        mem("l1", .link, at(13, 15), entry: .shareExtension, title: L("What the next generation of on-device models changes", "关于新一代端侧模型,我们想清楚的三件事"),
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
        let ask = AskRecord(id: "fx_ask_done", question: L("What did we decide about the quote last week?", "上周关于报价是怎么定的?"),
                            rangeFrom: at(0, 0, day: 8), rangeTo: at(23, 59, day: 2),
                            answer: L("On Tuesday you noted that tax-inclusive and tax-exclusive prices must not be mixed up [1], and that the quote goes out after the client call [2].",
                                      "你在周二的语音里提到含税价和不含税价不要混在一起[1];报价在接完客户电话后再发出[2]。"),
                            citationIDs: ["fx_v1", "fx_t1"], redactedCount: 2, usedCount: 2, model: "deepseek-flash", state: .done, createdAt: at(11, 20))
        try? vault.upsert(ask)
        return NoteStore(vault: vault, calendar: .current, clock: { now })
    }
}

/// 粗略的帧率计：CADisplayLink 统计 >1.5 帧间隔的卡顿（模拟器上仅作相对参考）。
@MainActor final class FrameMeter: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var frames = 0, hitches = 0
    private var worst: Double = 0
    private var t0: CFTimeInterval = 0
    func start() {
        link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link?.add(to: .main, forMode: .common)
        t0 = CACurrentMediaTime()
    }
    @objc private func tick(_ l: CADisplayLink) {
        let now = l.timestamp
        if last > 0 {
            let dt = now - last
            frames += 1
            worst = max(worst, dt)
            if dt > l.duration * 1.5 { hitches += 1 }
        }
        last = now
    }
    func report(entries: Int) {
        link?.invalidate()
        let dur = CACurrentMediaTime() - t0
        var info = mach_task_basic_info(); var c = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(c)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &c) } }
        let mb = Double(info.resident_size) / 1_048_576
        log.info("WP3PERF autoscroll entries=\(entries) fps=\(Double(self.frames) / dur) hitches=\(self.hitches) worstMs=\(self.worst * 1000) residentMB=\(mb)")
    }
}

/// 仅 DEBUG：`-HiLive "step;step;..."` 在**真实库**上跑一串动作（不是夹具），用来在模拟器里走真流程。
/// 步骤：`say:文字` 保存 · `ask:问题` 问 · `task:文字` 交给 Agent 并提交（未配对=QUEUED）· `draft:文字` 只生成草稿 ·
/// `slash:cloud|model|permissions|backup|deleted|archive` · `paste:文字` 写入剪贴板并粘贴到输入行 · `search:词` ·
/// `wait:秒` · `bottom` · `index` 打开 E4。
enum LiveScript {
    @MainActor static func run(_ script: String, vm: NoteViewModel) async {
        for raw in script.split(separator: ";") {
            let step = raw.trimmingCharacters(in: .whitespaces)
            let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
            let arg = parts.count > 1 ? parts[1] : ""
            switch parts.first ?? "" {
            case "say": vm.text = arg; vm.send()
            case "ask": vm.ask(arg)
            case "draft", "task":
                let id = await vm.store.submitText(arg)
                if let hub = vm.model.commandCenter {
                    let d = hub.draftTask(from: id, text: arg)
                    vm.refreshToday()
                    if parts.first == "task" { _ = await hub.submit(d); vm.refreshToday() }
                }
            case "slash":
                if let c = OnboardingCommands.slashCommands.first(where: { $0.id == arg }) {
                    if OnboardingCommands.run(c) != nil { vm.refreshToday() }
                }
            case "paste": UIPasteboard.general.string = arg; vm.paste()
            case "search": vm.beginSearch(); vm.text = arg
            case "wait": try? await Task.sleep(for: .milliseconds(Int((Double(arg) ?? 1) * 1000)))
            case "bottom": vm.requestScroll("bottom", anchor: .bottom, animated: false)
            case "index": vm.showIndex = true
            default: break
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }
}
#endif
