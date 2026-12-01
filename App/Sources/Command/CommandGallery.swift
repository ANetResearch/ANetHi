#if DEBUG
import HiCore
import HiDesign
import SwiftUI

// 仅 DEBUG：`-HiRoute command-gallery -HiGalleryPage <page>`。用真实的 CommandHub / NoteStore / provider 在临时库上渲染 WP4 的各个状态（可交互）。
// 页：draft queued running done failed approve-low approve-high approve-expired approve-denied trust-picker trust-t3 tray
// 样例文案（任务标题等「用户数据」）用 L(en, zh) 按系统语言取，不进 String Catalog；界面文案全部来自 Command 表。

private let isZh = Locale.current.language.languageCode?.identifier == "zh"
private func L(_ en: String, _ zh: String) -> String { isZh ? zh : en }

enum CommandGalleryRoute {
    static var requested: Bool {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-HiRoute"), i + 1 < a.count else { return false }
        return a[i + 1] == "command-gallery"
    }
    static var page: String {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-HiGalleryPage"), i + 1 < a.count else { return "draft" }
        return a[i + 1]
    }
}

@MainActor
private final class GalleryWorld {
    enum Item {
        case caption(String)
        case entry(String)                                  // 经 provider 渲染
        case draft(String, TaskDraftSlipView.Expansion)     // 直接构造（展开态）
        case progress(String, expanded: Bool)
    }

    let vault: Vault
    let hub: CommandHub
    let store: NoteStore
    let provider: CommandSlipProvider
    let now: Date
    var items: [Item] = []
    var queuedID: String?

    static func at(_ h: Int, _ m: Int) -> Date {
        Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Date()) ?? Date()
    }

    init(page: String) async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hi-cmd-gallery-\(UUID().uuidString)")
        vault = try! Vault(directory: dir)
        now = Self.at(14, 30)
        let fixed = now
        let paired = !["queued", "tray"].contains(page)
        let client: any ANetClient = paired ? DemoANetClient(vault: vault, script: CommandStrings.demoScript, stepDelay: .milliseconds(1100)) : UnpairedANetClient()
        hub = CommandHub(vault: vault, client: client, texts: CommandStrings.texts, authenticator: { _ in true }, clock: { fixed })
        store = NoteStore(vault: vault, clock: { fixed })
        store.detectsDates = false
        provider = CommandSlipProvider(hub: hub)
        let s = store
        hub.onChange = { days in s.refresh(days: days) }
        hub.start()
        await hub.refreshAgents()
        seed(page)
        hub.reload()
        _ = await store.window(around: now, filter: .all)
    }

    // MARK: 种子

    private var sendText: String { L("Email the demo to xiaolin@example.com by Friday", "周五前把 demo 发给小林 xiaolin@example.com") }

    private func memory() {
        let m = MemoryItem(id: "mem_src", kind: .text, capturedAt: Self.at(8, 41), entry: .hiInput, title: sendText, userText: sendText,
                           assets: [.init(role: .original, path: "demo.key", mime: "application/octet-stream", bytes: 2_100_000)], status: .ready)
        try? vault.upsert(m)
    }

    private func friday() -> Date {
        Calendar.current.nextDate(after: now, matching: DateComponents(weekday: 6), matchingPolicy: .nextTime) ?? now
    }

    private func task(_ id: String, _ title: String, agent: String? = "Mail", trust: Int = 1, state: TaskRecord.State, steps: [TaskStep] = [],
                      at: Date, result: String? = nil, due: Date? = nil) {
        try? vault.upsert(TaskRecord(id: id, sourceMemoryID: nil, title: title, agent: agent, trust: trust, dueAt: due, state: state, steps: steps,
                                     resultMemoryID: result, createdAt: at))
    }

    private func edit(_ id: String, _ f: (inout TaskRecord) -> Void) {
        if var t = (try? vault.task(id: id)) { f(&t); try? vault.upsert(t) }
    }

    private func steps(_ pairs: [(String, TaskStep.State)]) -> [TaskStep] { pairs.map { TaskStep(title: $0.0, state: $0.1) } }

    private func approval(_ id: String, task: String, summary: String, risk: Int, kind: ApprovalRecord.Kind = .normal, state: ApprovalRecord.State = .waiting,
                          scope: ApprovalRecord.Scope = .once, at: Date, expiresIn: TimeInterval = 23 * 3600 + 1200, refs: [String] = []) {
        let s = CommandStrings.demoScript
        let info = ApprovalPayloadInfo(category: "send", detail: kind == .p0raw ? s.p0Detail : s.approvalDetail,
                                       reason: kind == .p0raw ? s.p0Reason : s.approvalReason, preview: kind == .p0raw ? nil : s.approvalPreview)
        try? vault.upsert(ApprovalRecord(id: id, taskID: task, summary: summary, risk: risk, kind: kind, payload: info.encoded(), memoryRefs: refs,
                                         state: state, scope: scope, decidedAt: state == .waiting ? nil : at.addingTimeInterval(120),
                                         expiresAt: Date().addingTimeInterval(expiresIn), createdAt: at))
    }

    private func note(_ ref: String, _ text: String, mem: String? = nil) {
        try? vault.upsert(AnnotationRecord(memoryID: mem, entryRef: ref, kind: .info, text: text, createdAt: now))
    }

    private func seed(_ page: String) {
        let s = CommandStrings.demoScript
        let title = L("Send the demo to Xiaolin by Friday", "周五前把 demo 发给小林")
        let runSteps = steps([(s.stepFind, .done), (s.stepDraft, .done), (s.stepSend, .running)])
        switch page {
        case "draft":
            memory()
            let d = hub.draftTask(from: "mem_src", text: sendText)
            edit(d.id) { $0.createdAt = Self.at(8, 42); $0.dueAt = friday() }
            items = [.entry(d.id)]
        case "trust-picker", "trust-t3":
            memory()
            let d = hub.draftTask(from: "mem_src", text: sendText)
            edit(d.id) { $0.createdAt = Self.at(8, 42); $0.dueAt = friday() }
            items = [.draft(d.id, page == "trust-t3" ? .trustT3 : .trust)]
        case "queued":
            let d = hub.draftTask(from: nil, text: L("Book the meeting room for Wednesday 10:00", "订周三十点的会议室"))
            edit(d.id) { $0.createdAt = Self.at(8, 45) }
            items = [.entry(d.id)]
            queuedID = d.id
        case "running":
            task("task_run", title, trust: 2, state: .running, steps: runSteps, at: Self.at(13, 0))
            task("task_run2", L("Tidy up this week's report", "整理本周周报"), state: .running,
                 steps: steps([(L("Collected 12 notes", "收集了 12 条便笺"), .done), (L("Grouped by day", "按天分组"), .done), (L("Writing the summary…", "写摘要…"), .running)]), at: Self.at(13, 20))
            items = [.entry("task_run"), .caption(L("expanded", "展开")), .progress("task_run2", expanded: true)]
        case "done":
            let m = MemoryItem(id: "mem_result", kind: .agentResult, capturedAt: Self.at(14, 22), entry: .agent, title: s.resultTitle, contentText: s.resultBody,
                               sourceApp: "Mail Agent", status: .ready)
            try? vault.upsert(m)
            note("mem_result", CommandStrings.texts.resultNote("Mail"), mem: "mem_result")
            task("task_done", title, state: .done, steps: steps([(s.stepFind, .done), (s.stepDraft, .done), (s.stepSent, .done)]), at: Self.at(14, 0), result: "mem_result")
            items = [.entry("task_done"), .entry("mem_result")]
        case "failed":
            task("task_fail", L("Set up Friday's meeting with Xiaolin", "约小林周五开会"), agent: "Calendar", state: .failed,
                 steps: steps([(L("Checked your calendar", "查了你的日程"), .done), (L("Couldn't reach Xiaolin's calendar", "没连上小林的日程"), .failed)]), at: Self.at(14, 10))
            note("task_fail", CommandStrings.texts.failedNote)
            items = [.entry("task_fail")]
        case "approve-low":
            task("task_run", title, state: .running, steps: runSteps, at: Self.at(13, 0))
            approval("appr_low", task: "task_run", summary: s.approvalSummary, risk: 1, at: Self.at(13, 20))
            items = [.entry("appr_low")]
        case "approve-high":
            task("task_run", title, state: .running, steps: runSteps, at: Self.at(13, 0))
            memoryPair()
            approval("appr_high", task: "task_run", summary: L("Pay invoice 8832-1190 (¥1,280.00)", "支付发票 8832-1190（¥1,280.00）"), risk: 2, at: Self.at(13, 20))
            approval("appr_p0", task: "task_run", summary: s.p0Summary, risk: 2, kind: .p0raw, at: Self.at(13, 30), refs: ["mem_a"])
            items = [.entry("appr_high"), .caption(L("raw text leaves the phone: its own slip", "原文外发：单独成条")), .entry("appr_p0")]
        case "approve-expired":
            task("task_run", title, state: .failed, steps: runSteps, at: Self.at(13, 0))
            approval("appr_exp", task: "task_run", summary: s.approvalSummary, risk: 1, state: .expired, at: Self.at(9, 20))
            items = [.entry("appr_exp")]
        case "approve-denied":
            task("task_run", title, state: .cancelled, steps: runSteps, at: Self.at(13, 0))
            approval("appr_den", task: "task_run", summary: s.approvalSummary, risk: 1, state: .denied, at: Self.at(13, 20))
            approval("appr_ok", task: "task_run", summary: L("Attach demo.key to the email", "把 demo.key 附到邮件里"), risk: 1, state: .allowed, scope: .once, at: Self.at(13, 10))
            items = [.entry("appr_ok"), .entry("appr_den")]
        case "tray":
            memoryPair()
            task("task_run", title, trust: 1, state: .running, steps: runSteps, at: Self.at(13, 0))
            approval("appr_p0", task: "task_run", summary: s.p0Summary, risk: 2, kind: .p0raw, at: Self.at(13, 30), expiresIn: 6 * 3600, refs: ["mem_a"])
            approval("appr_a", task: "task_run", summary: s.approvalSummary, risk: 1, at: Self.at(13, 20))
            approval("appr_b", task: "task_run", summary: L("Add \"Quote review\" to Friday's calendar", "把「报价复核」加到周五日程"), risk: 0, at: Self.at(13, 25))
            task("task_q1", L("Book the meeting room for Wednesday 10:00", "订周三十点的会议室"), agent: nil, state: .queued, at: Self.at(8, 45))
            task("task_q2", L("Renew the domain before the 15th", "15 号前续费域名"), agent: nil, state: .queued, at: Self.at(8, 50))
            items = [.entry("task_run"), .entry("task_q1"), .entry("appr_a")]
        default:
            items = []
        }
    }

    private func memoryPair() {
        try? vault.upsert(MemoryItem(id: "mem_a", kind: .voice, capturedAt: Self.at(9, 5), entry: .control, title: L("Quote review", "客户报价复核"),
                                     userText: L("Go over the quote once more before the call", "接客户前再对一遍报价"), status: .ready))
    }

    /// 需要 await 的收尾（排队任务要真走一遍 submit）。
    func prepare() async {
        if let id = queuedID {
            _ = await hub.submit(TaskDraft(id: id, text: hub.task(id)?.title ?? "", agent: nil))
            _ = await store.window(around: now, filter: .all)
        }
    }
}

// MARK: - 画廊视图

struct CommandGalleryView: View {
    @State private var world: GalleryWorld?
    private let page = CommandGalleryRoute.page

    var body: some View {
        VStack(spacing: 0) {
            if let world {
                if page == "tray" { TrayLayout(world: world) } else { StreamLayout(world: world) }
            } else {
                Color.clear
            }
        }
        .background(Color.sh.background)
        .task {
            let w = await GalleryWorld(page: page)
            await w.prepare()
            world = w
        }
    }
}

@MainActor private func icon(_ s: SourceIcon) -> LucideIcon {
    switch s {
    case .bot: .bot
    case .shield: .shieldCheck
    case .mic: .mic
    default: .penLine
    }
}

private struct StreamLayout: View {
    let world: GalleryWorld
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HiNote.rowGap) {
                ForEach(Array(world.items.enumerated()), id: \.offset) { _, item in itemView(item, world) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 12)
            .hiMarginRule()
        }
    }
}

@MainActor @ViewBuilder
private func itemView(_ item: GalleryWorld.Item, _ world: GalleryWorld) -> some View {
    switch item {
    case .caption(let t):
        Text(t).hi(.time).foregroundStyle(Color.sh.mutedForeground).padding(.leading, HiNote.contentX)
    case .entry(let id):
        if case .slip(let s)? = world.store.entry(id) { slipRow(s, world) }
    case .draft(let id, let exp):
        if case .slip(let s)? = world.store.entry(id) {
            HiMarginRow(time: s.at, showTime: true, source: .bot) { TaskDraftSlipView(slip: s, hub: world.hub, expansion: exp) }
        }
    case .progress(let id, let expanded):
        if case .slip(let s)? = world.store.entry(id) {
            HiMarginRow(time: s.at, showTime: true, source: .bot) { TaskProgressSlipView(slip: s, hub: world.hub, expanded: expanded) }
        }
    }
}

@MainActor @ViewBuilder
private func slipRow(_ s: SlipModel, _ world: GalleryWorld) -> some View {
    HiMarginRow(time: s.at, showTime: true, source: icon(s.sourceIcon), unread: s.unread) {
        VStack(alignment: .leading, spacing: 6) {
            if let v = world.provider.content(for: s) { v }
            ForEach(s.annotations) { a in HiMarginNote(a.text) }
        }
    }
}

private struct TrayLayout: View {
    let world: GalleryWorld
    var body: some View {
        VStack(spacing: 0) {
            HiNoteHeader(pending: world.hub.pending.count, onLogo: {}, onSearch: {}, onMore: {})
            ScrollView {
                VStack(alignment: .leading, spacing: HiNote.rowGap) {
                    ForEach(Array(world.items.enumerated()), id: \.offset) { _, item in itemView(item, world) }
                }
                .padding(.vertical, 12)
                .hiMarginRule()
            }
            PendingTrayHost(center: world.hub)
            // 输入行占位（仅示意位置；真正的输入行在 WP3）。
            VStack(spacing: 0) {
                HiRuledLine()
                HStack {
                    Text(L("Write, or hold to talk", "说点什么,或按住说话")).hi(.note).foregroundStyle(Color.sh.mutedForeground)
                    Spacer()
                }
                .padding(.leading, HiNote.contentX).padding(.vertical, 14)
            }
            .background(Color.sh.background)
        }
    }
}
#endif
