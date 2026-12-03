import AVFoundation
import HiCore
import HiDesign
import Observation
import SwiftUI
import UIKit

/// UX v3 引擎外观（facade）。三个 WP 并行依赖它，**WP1/WP2/WP3 不改此文件**（只能经 WP0 负责人加方法）。
/// 它把 `NoteViewModel` 里「数据 + 动作」的部分抽出来，去掉 v2 的视图态（模式、chip、折叠、日历……）。
/// v2 的 `NoteViewModel` 原样保留，直到收尾清理。
///
/// 分区：
/// 1. 接线 / 状态袋（`thread` `composer` `shell`）
/// 2. 流（entries 透传、窗口、跳转、搜索）
/// 3. 输入区状态与发送（draft / intent / attachments / send / ask / handToAgent）
/// 4. 采集（mic 状态机、录音、附件动作）——见 `MicGesture.swift`
/// 5. 话轮动作（copy / delete / pin / edit / info …）
/// 6. 待办（pending / unread / hub）
/// 7. 问候、语言、导航总线、瞬时提示
@MainActor @Observable
final class NoteSession {
    // MARK: 1. 接线
    let model: AppModel
    let store: NoteStore
    /// DEBUG 夹具：待办从夹具流推导（不读真实指令中心），问候状态不落盘。
    let isFixture: Bool
    /// 各 WP 的视图状态袋（WP0 只放空壳；WP 往自己的类里加存储属性，不必改本文件）。
    let composer = ComposerState()
    /// UX v4（WP0 加入）：Stage / Trace 状态（`Home/StageState.swift`，WP2 拥有）与菜单状态（`Menu/MenuState.swift`，WP3 拥有）。
    let stage = StageState()
    let menu = MenuState()
    /// 语音播放（v2 `InlinePlayer`，`Session/InlinePlayer.swift`）。
    let player = InlinePlayer()
    /// 本机 agent（`Harness/LocalAgent.swift`；启动 / 停止任务见 `NoteSession+Task.swift`）。
    let localAgent = LocalAgent.shared

    var now: Date { store.clock() }
    var calendar: Calendar { store.calendar }

    init(model: AppModel, store: NoteStore? = nil, isFixture: Bool = false) {
        self.model = model
        self.store = store ?? model.noteStore
        self.isFixture = isFixture
        greetingPolicy = isFixture ? GreetingPolicy() : GreetingPolicy.load()
    }

    // MARK: 2. 流

    /// 当前内存窗口（≤400 行，升序，最新在末尾）。Observation 经 `store` 透传。
    var entries: [StreamEntry] { store.entries }
    var hasMoreBefore: Bool { store.hasMoreBefore }
    var hasMoreAfter: Bool { store.hasMoreAfter }
    private(set) var isLoaded = false

    /// 载入窗口并开始观察采集引擎、评估冷启问候。幂等。
    func start() async {
        if let t = startingTask { await t.value; return }
        guard !isLoaded else { return }
        let t = Task { @MainActor in
            _ = await store.window(around: now, filter: .all)
            isLoaded = true
            lastFocusToken = model.focusInputToken
            observeEngine()
            if greeting == nil { evaluateGreeting(trigger: .coldOpen) }
            requestScroll("bottom", anchor: .bottom, animated: false)
        }
        startingTask = t
        await t.value
    }
    @ObservationIgnored private var startingTask: Task<Void, Never>?

    /// 向更早处加载（`HistoryWindow` 的哨兵调用）。
    func loadEarlier() async { await store.loadEarlier() }
    func loadLater() async { await store.loadLater() }

    func entry(_ id: String) -> StreamEntry? { store.entry(id) }
    func fullText(_ id: String) -> String? { store.fullText(id) }
    func markSeen(_ id: String) { store.markSeen(id) }
    /// 外部（设置账本、指令中心）写了新条后，重投影今天。
    func refreshToday() { store.refresh(days: [now]) }

    // 滚动 / 高亮总线（WP1 的 ConversationPage 观察并执行）
    var scrollRequest: ScrollRequest?
    private var scrollToken = 0
    var highlightID: String?

    func requestScroll(_ id: String, anchor: UnitPoint = .top, animated: Bool = true) {
        scrollToken += 1
        scrollRequest = ScrollRequest(id: id, anchor: anchor, animated: animated, token: scrollToken)
    }

    func pulse(_ id: String, seconds: Double = 1.2) {
        highlightID = id
        Task { try? await Task.sleep(for: .seconds(seconds)); if highlightID == id { highlightID = nil } }
    }

    /// `Back to now`：回到最新（窗口不在末尾时先重定位）。
    func jumpToLatest() {
        Task {
            if store.hasMoreAfter { _ = await store.window(around: now, filter: .all) }
            requestScroll("bottom", anchor: .bottom, animated: true)
        }
    }

    /// 跳到某一天（Memory 的日 / 日标记）。落点是该日第一条。
    func jumpToDay(_ day: Date) {
        Task {
            let w = await store.window(around: day, filter: .all)
            let target = calendar.startOfDay(for: day)
            if let d = store.entries.compactMap({ e -> DayBreak? in if case .dayBreak(let d) = e { d } else { nil } }).last(where: { $0.date <= target }), d.folded {
                store.setDay(d.date, expanded: true)
            }
            try? await Task.sleep(for: .milliseconds(60))
            requestScroll("m_" + (w.anchor ?? ""), anchor: .top, animated: false)
        }
    }

    /// 跳到某条（引用 / Memory 结果）：不在窗口则先重定位；滚到并高亮 1.2 s。之后 `Back to now` 可用。
    func jump(to id: String) {
        Task {
            guard let entry = store.entry(id) else { return }
            if !store.entries.contains(where: { $0.id == id }) { _ = await store.window(around: entry.at, filter: .all) }
            let day = calendar.startOfDay(for: entry.at)
            if let d = store.entries.compactMap({ e -> DayBreak? in if case .dayBreak(let d) = e { d } else { nil } }).first(where: { $0.date == day }), d.folded {
                store.setDay(day, expanded: true)
                try? await Task.sleep(for: .milliseconds(80))
            }
            try? await Task.sleep(for: .milliseconds(60))
            requestScroll(id, anchor: .center, animated: true)
            pulse(id)
        }
    }

    // 搜索 / 范围（Memory 页）
    /// 本机 FTS（<= `limit` 行），在后台线程跑；不会改动对话窗口。
    func search(_ query: String, range: ClosedRange<Date>? = nil, limit: Int = 60) async -> [MemoryHit] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let vault = store.vault
        let items = await Task.detached { (try? vault.search(q, limit: limit, range: range)) ?? [] }.value
        return items.map { MemoryHit(id: $0.id, at: $0.capturedAt, kind: $0.kind, text: $0.userText ?? $0.title ?? $0.contentText ?? "") }
    }

    /// 日期范围解析（双语输入，与界面语言无关）："last week" / "上周" / "on 12 Nov"。
    func parseRange(_ text: String) -> ClosedRange<Date>? { NoteFormat.parseRange(text, now: now, calendar: calendar) }

    /// 抽屉底部的两行小字：`6 kept today` / `4,102 in memory`。
    struct Stats: Equatable { var keptToday: Int; var memories: Int }
    func stats() -> Stats {
        let start = calendar.startOfDay(for: now)
        let today = store.entries.reduce(0) { n, e in
            switch e {
            case .line(let l) where l.at >= start: n + 1
            case .slip(let s) where s.at >= start && (s.kind != .approve): n + 1
            default: n
            }
        }
        return Stats(keptToday: today, memories: (try? store.vault.count()) ?? 0)
    }

    // MARK: 3. 输入区状态与发送

    var draft = ""
    var intent: SendIntent = .keep
    /// 用户手动选过意图：之后预测不再改选（清空输入后复位）。
    var intentIsManual = false
    var attachments: [PendingAttachment] = []
    /// 输入框有焦点（线程变暗到 30%、抽屉按钮淡出）。
    var isComposerFocused = false
    /// 输入法组合中（有标记文本）：`draft` 只在提交时更新，所以发送键只为已提交的文字亮起（规格 10.1 项 3）。
    var isComposing = false
    /// 发送动作遇到组合态时先提交标记文本（`ShTextHandle.commit`）。
    @ObservationIgnored let textHandle = ShTextHandle()
    var isAttachMenuOpen = false
    /// 递增 = 请求输入框取得焦点（`anethi://note`、`Link` 行）。
    var focusRequest = 0
    /// 递增 = 请求输入框收起键盘（点 Stage / Trace 空白、向下拖）。与 `focusRequest` 对称：焦点只由 `HomeComposer` 的绑定驱动。
    var blurRequest = 0

    var trimmedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canSend: Bool { !trimmedDraft.isEmpty || !attachments.isEmpty }
    var attachLimitReached: Bool { attachments.count >= NoteStore.maxAttachments }

    func requestFocus() { focusRequest += 1 }
    func dismissKeyboard() { blurRequest += 1 }
    func selectIntent(_ i: SendIntent) { intent = i; intentIsManual = true }
    func clearDraft() { draft = ""; attachments = []; intent = .keep; intentIsManual = false }

    func addAttachment(_ a: PendingAttachment) {
        guard attachments.count < NoteStore.maxAttachments else { return }
        attachments.append(a)
    }
    func removeAttachment(_ id: String) { attachments.removeAll { $0.id == id } }

    /// 发送当前草稿。**先清空输入、再落盘**（P5：你的话轮 <= 100 ms 出现；记录先于确认）。
    /// - `.keep`：`store.submitText` 落盘；失败则把文字放回输入框并置 `notice = .saveFailed`（返回 nil）。
    /// - `.ask`：落一条 Ask 记录并流式回答（`entries` 里的 ask 条会更新）。
    /// - `.handOver`：交给代理（未配对 -> QUEUED；绝不假装已发）。
    @discardableResult
    func send(_ override: SendIntent? = nil) async -> SendReceipt? {
        let text = draft, atts = attachments
        // 有附件时只能 Keep（Ask / Hand over 只带文字，附件会丢）。
        let which: SendIntent = atts.isEmpty ? (override ?? intent) : .keep
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !atts.isEmpty else { return nil }
        // agent 在等回答：这条文字就是回答，不记进记忆。
        if let asking = localAgent.asking, atts.isEmpty {
            clearDraft(); isAttachMenuOpen = false
            HiHaptics.soft()
            await answerRun(asking.id, text)
            return nil
        }
        clearDraft()
        isAttachMenuOpen = false
        HiHaptics.soft()
        let receipt: SendReceipt
        switch which {
        case .keep:
            let id = await store.submitText(text, attachments: atts.map(\.value))
            let saved = !id.isEmpty && ((try? store.vault.get(id: id)) ?? nil) != nil
            guard saved else {
                draft = text; attachments = atts
                notice = .saveFailed
                return nil
            }
            receipt = SendReceipt(id: id, intent: .keep, text: text, at: now)
        case .ask:
            ask(text)
            receipt = SendReceipt(id: nil, intent: .ask, text: text, at: now)
        case .handOver:
            handToAgent(text)
            receipt = SendReceipt(id: nil, intent: .handOver, text: text, at: now)
        }
        AccessibilityNotification.Announcement(nL("Saved")).post()
        if store.hasMoreAfter { _ = await store.window(around: now, filter: .all) }
        try? await Task.sleep(for: .milliseconds(140))
        requestScroll("bottom", anchor: .bottom, animated: true)
        return receipt
    }

    private var askTasks: [Task<Void, Never>] = []

    /// Ask：问题（默认取草稿）+ 可选范围（缺省时从问句里解析 "last week" / "上周"）。
    func ask(_ question: String? = nil, range: ClosedRange<Date>? = nil) {
        let q = (question ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        let r = range ?? parseRange(q)
        if question == nil { clearDraft() }
        Task {
            if store.hasMoreAfter { _ = await store.window(around: now, filter: .all) }
            let stream = store.ask(q, range: r)
            HiHaptics.impactLight()
            try? await Task.sleep(for: .milliseconds(120))
            requestScroll("bottom", anchor: .bottom, animated: true)
            // 必须持有并耗尽事件流：流被释放会取消 Ask 任务。
            let t = Task { @MainActor in
                for await ev in stream {
                    if case .failed = ev { HiHaptics.error() }
                    if case .privacy = ev { HiHaptics.success() }
                }
                requestScroll("bottom", anchor: .bottom, animated: true)
            }
            askTasks.append(t)
        }
    }

    /// 重来一次 Ask（同一问题，新回答 supersede 旧的）。
    func redoAsk(_ id: String) {
        guard let stream = store.redoAsk(id) else { return }
        HiHaptics.impactLight()
        askTasks.append(Task { @MainActor in for await _ in stream {} })
    }

    /// 交给代理（未配对：QUEUED，并保持「还没有发出任何东西」的诚实文案）。
    func handToAgent(_ text: String? = nil) {
        let t = (text ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if text == nil { clearDraft() }
        Task {
            if let hub = model.commandCenter {
                applyDefaultTrust(hub.draftTask(from: nil, text: t))
                store.refresh(days: [now])
            } else {
                let id = await store.submitText(t)
                store.annotate(id, kind: .info, text: nL("Not on ANet yet · queued, will send once paired"))
            }
            try? await Task.sleep(for: .milliseconds(160))
            requestScroll("bottom", anchor: .bottom, animated: true)
        }
    }

    /// 代理页里设的默认信任档 -> 新草稿的 `trust`。T3（自动放行）要逐任务 Face ID + 范围 + 到期，不能当默认值，所以默认最高到 T2。
    private func applyDefaultTrust(_ d: TaskDraft) {
        guard let agent = d.agent, let hub = self.hub else { return }
        let level = min(2, AgentTrust.level(for: agent))
        guard level != TrustLevel.askEveryStep.rawValue else { return }
        hub.setTrust(d.id, TrustLevel(clamping: level))
    }

    /// 把某条记忆交给代理（话轮的长按菜单 / 草稿）。
    func handToAgent(fromEntry id: String) {
        guard let e = store.entry(id) else { return }
        let t: String
        switch e {
        case .line(let l): t = l.text
        case .slip(let s): t = [s.title, s.body].compactMap { $0 }.joined(separator: " ")
        default: return
        }
        if let hub = model.commandCenter { applyDefaultTrust(hub.draftTask(from: id, text: t)); store.refresh(days: [now]) }
        else { store.annotate(id, kind: .info, text: nL("Not on ANet yet · queued, will send once paired")) }
    }

    // MARK: 5. 话轮动作

    var infoText: [String: String] = [:]
    var sentVersion: [String: String] = [:]

    func copy(_ id: String) {
        guard let e = store.entry(id) else { return }
        let t: String?
        switch e {
        case .line(let l): t = l.isTruncated ? (store.fullText(l.id) ?? l.text) : l.text
        case .slip(let s): t = store.fullText(s.id) ?? s.body ?? s.title
        default: t = nil
        }
        if let t { UIPasteboard.general.string = t; HiHaptics.light() }
    }

    /// 分享用的纯文本。
    func shareString(_ id: String) -> String {
        guard let e = store.entry(id) else { return "" }
        switch e {
        case .line(let l): return l.text
        case .slip(let s): return [s.title, store.fullText(s.id) ?? s.body].compactMap { $0 }.joined(separator: "\n")
        default: return ""
        }
    }

    /// 删除 -> 引擎自带 5 s Undo 行（`entries` 里的 `.undo`）与 7 天「最近删除」。
    func delete(_ id: String) { HiHaptics.light(); store.delete(id) }
    func undoDelete(_ id: String) { store.undoDelete(id) }
    func pin(_ id: String, _ on: Bool) { store.pin(id, on) }

    func editText(_ id: String, to new: String) {
        let t = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, var m = ((try? store.vault.get(id: id)) ?? nil), m.userText != new else { return }
        m.userText = new
        try? store.vault.upsert(m)
        store.refresh(days: [m.capturedAt])
    }

    /// 信息行（时间 · 来源 · 大小 · id）。`infoText[id]` 缓存；再调一次收起。
    func toggleInfo(_ id: String) {
        if infoText[id] != nil { infoText[id] = nil; return }
        var parts: [String] = []
        if let m = (try? store.vault.get(id: id, includeDeleted: false)) ?? nil {
            parts.append(m.capturedAt.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(.hi)))
            if let app = m.sourceApp { parts.append(nF("from %@", app)) }
            if m.kind == .voice || m.kind == .screenNarration { parts.append(nL("Transcribed on this phone")) }
            if let b = m.assets.first?.bytes { parts.append(NoteFormat.bytes(b)) }
        } else if let e = store.entry(id) {
            parts.append(e.at.formatted(.dateTime.year().month().day().hour().minute().locale(.hi)))
        }
        parts.append(id)
        infoText[id] = parts.joined(separator: " · ")
    }

    /// `What was sent`：Ask 外发的脱敏文本（`sentVersion[id]`）。
    func showSent(_ id: String, text: String) {
        if sentVersion[id] != nil { sentVersion[id] = nil; return }
        sentVersion[id] = nL("Preparing…")
        let detectors = model.privacy.detectors()
        Task { sentVersion[id] = await RedactionSession.modelView(of: text, detectors: detectors).text }
    }

    func retryVoice(_ id: String) {
        Task { await model.voice.retryTranscription(id: id, vault: store.vault); store.refreshTail() }
    }

    /// 落盘失败的条重试。
    @discardableResult func retrySave(_ id: String) -> Bool { store.retrySave(id) }

    // MARK: 6. 待办

    /// 等你处理的事（审批 > 澄清 > QUEUED）。数据只来自 `CommandCenter`（P8）；夹具模式从流推导。
    var pending: [PendingItem] {
        if !isFixture, let hub = model.commandCenter { return hub.pending }
        var items: [PendingItem] = []
        for e in store.entries {
            guard case .slip(let s) = e else { continue }
            if s.stamp == .waiting, case .approve(let p) = s.payload {
                items.append(PendingItem(id: s.id, kind: .approval, title: s.title ?? "", agent: nil, risk: p.risk, since: s.at, expiresAt: p.expiresAt))
            } else if s.stamp == .queued, case .task(let p) = s.payload {
                items.append(PendingItem(id: s.id, kind: .queued, title: s.title ?? "", agent: p.agent, risk: 0, since: s.at))
            }
        }
        return items.sorted { ($0.kind == .approval ? 0 : 1, $0.since) < ($1.kind == .approval ? 0 : 1, $1.since) }
    }
    /// 必须决定的（审批 + 澄清；QUEUED 不算「等你处理」）。
    var waiting: [PendingItem] { pending.filter { $0.kind != .queued } }
    var highRiskWaiting: PendingItem? { waiting.first { $0.kind == .approval && $0.risk >= 2 } }
    var queued: [PendingItem] { pending.filter { $0.kind == .queued } }
    var unreadCount: Int { store.entries.reduce(0) { n, e in if case .slip(let s) = e, s.unread { n + 1 } else { n } } }
    /// 抽屉按钮的红点（P10：只有未读 / 等待）。
    var showsStripDot: Bool { unreadCount > 0 || !waiting.isEmpty }
    /// 指令中心（具体类型，Tasks / Agents 页用）。
    var hub: CommandHub? { model.commandCenter as? CommandHub }
    var isPaired: Bool {
        #if DEBUG
        if let p = debugPaired { return p }
        #endif
        return hub?.isPaired ?? false
    }
    #if DEBUG
    /// `-HiPaired` / `paired-demo` 夹具：让问候与待办按「已配对」处理（夹具模式没有真实指令中心）。
    var debugPaired: Bool?
    #endif

    // MARK: 7. 问候

    /// 本次打开的问候（临时，不入库）。`nil` = 安静。WP1 渲染成 hero。
    private(set) var greeting: GreetingPolicy.Greeting?
    private var greetingPolicy: GreetingPolicy
    private var backgroundedAt: Date?
    #if DEBUG
    var forcedGreetingKey: String?
    #endif

    /// `Quiet greeting` 设置（App Group）。
    var quietGreeting: Bool {
        get { HiSharedDefaults.store.bool(forKey: "ui.quietGreeting") }
        set { HiSharedDefaults.store.set(newValue, forKey: "ui.quietGreeting") }
    }

    func evaluateGreeting(trigger: GreetingPolicy.Trigger) {
        var ctx = GreetingPolicy.Context(
            now: now, calendar: calendar, trigger: trigger,
            isFirstRun: ((try? store.vault.count()) ?? 0) == 0 && store.entries.isEmpty,
            quietGreeting: quietGreeting,
            highRiskWaiting: highRiskWaiting?.agent ?? highRiskWaiting?.title,
            lowWaitingCount: waiting.filter { $0.risk < 2 }.count,
            queuedCount: queued.count, isPaired: isPaired,
            keptToday: stats().keptToday, cameBack: trigger == .coldOpen ? 0 : unreadCount,
            isBusy: mic.isListening)
        #if DEBUG
        ctx.forcedKey = forcedGreetingKey
        #endif
        if case .greet(let g) = greetingPolicy.decide(ctx) {
            greeting = g
            greetingPolicy.recordGreeting(g, at: now)
            if !isFixture { greetingPolicy.save() }
        }
    }

    /// 场景切换（`HiRootView` 转发）：进后台记时间；回前台时按离开时长评估问候。
    func sceneChanged(_ phase: ScenePhase) {
        switch phase {
        case .background: backgroundedAt = now
        case .active:
            guard isLoaded, let at = backgroundedAt else { return }
            backgroundedAt = nil
            evaluateGreeting(trigger: .foreground(awayFor: now.timeIntervalSince(at)))
        default: break
        }
    }

    /// 经小组件 / 返回点击 / 分享 / 控制中心进入：不问候（5.6）。
    func noteCaptureEntry() { greeting = nil }

    // MARK: 语言（便捷）

    var language: AppLanguage { LanguageModel.shared.current }
    func setLanguage(_ l: AppLanguage) { LanguageModel.shared.set(l) }
    var speechLanguage: SpeechLanguage { SpeechLanguage.current }
    /// 录音 chip：切换并记为手动。
    func toggleSpeechLanguage() { SpeechLanguage.setManual(SpeechLanguage.current.toggled) }

    // MARK: 导航总线 / 瞬时提示 / 选择器

    /// WP1 / WP2 发出，`HiRootView`（WP3）消费并清空。
    var route: ShellRoute?
    func navigate(_ r: ShellRoute) { route = r }
    func routeHandled() { route = nil }

    var notice: SessionNotice?
    func say(_ n: SessionNotice, seconds: Double = 3.5) {
        notice = n
        Task { try? await Task.sleep(for: .seconds(seconds)); if notice == n { notice = nil } }
    }

    var pickerRequest: PickerRequest?
    func pickerHandled() { pickerRequest = nil }

    // 以下属性给 `MicGesture.swift` 的扩展用（Observation 要求存储属性在类体内）。
    var mic = MicGesture()
    var voiceUndo: VoiceUndo?
    /// 刚被丢弃的录音（软删除中）；Stage 交接据此判定「已丢弃」。
    var discardedVoiceID: String?
    var warmUpHandler: (() -> Void)?
    var cancelWarmUpHandler: (() -> Void)?
    var voiceStartPending = false
    var startTask: Task<Void, Never>?
    var holdTask: Task<Void, Never>?
    var undoTask: Task<Void, Never>?
    var lastFocusToken = 0
}
