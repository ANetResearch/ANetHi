import Foundation
import HiCore
import HiDesign
import HiLLM
import HiPrivacyModel
import Observation
import UIKit
import OSLog

let log = Logger(subsystem: "chat.anet.hi", category: "app")

/// 供 `@Sendable` 闭包（NoteStore 的 askProvider / enrichers）读取当前大脑；AppModel 在设置变化时更新。
nonisolated final class BrainBox: @unchecked Sendable {
    typealias ChatProvider = @Sendable (_ turns: [HiBrain.ChatTurn], _ message: String, _ context: String?) -> AsyncStream<AskEvent>?

    private let lock = NSLock()
    private var _brain: HiBrain?
    private var _chatOverride: ChatProvider?
    private var contexts: [String: String] = [:]
    var brain: HiBrain? { get { lock.withLock { _brain } } set { lock.withLock { _brain = newValue } } }
    /// 夹具 / 测试用：替换对话回答的来源（没有网络也能走通 chat）。生产环境为 nil。
    var chatOverride: ChatProvider? { get { lock.withLock { _chatOverride } } set { lock.withLock { _chatOverride = newValue } } }

    /// 对话回答（意图规格 8.3 chat）：同一个模型客户端与脱敏，不检索记忆。没有模型 -> nil（调用方说清楚「需要模型」）。
    func chat(turns: [HiBrain.ChatTurn], message: String, context: String?) -> AsyncStream<AskEvent>? {
        if let o = chatOverride { return o(turns, message, context) }
        return brain?.chatEvents(turns: turns, message: message, context: context)
    }

    /// 带附件文字的 Ask：问题 -> 附件文字（读一次就清掉；`askProvider` 在流开始时取）。
    func setAskContext(_ text: String?, for question: String) {
        lock.withLock { contexts[question] = text }
    }
    func takeAskContext(for question: String) -> String? {
        lock.withLock { contexts.removeValue(forKey: question) }
    }
}

/// 组合根：持有 vault / brain / privacy / noteStore（流）/ 采集器。UI 经 `noteStore`（NoteStreaming）读写便笺流；
/// 下面标 `compat` 的是旧 UI 的兼容 shim，WP3 切换提交后删除。
@Observable
final class AppModel {
    let vault: Vault
    /// 便笺流（design ux-v2 §9）。
    let noteStore: NoteStore
    /// 指令中心（WP4 在 CommandSlips.register 里赋值）；页眉/待办夹读 `commandCenter?.pending ?? []`。
    var commandCenter: (any CommandCenter)?
    @ObservationIgnored let brainBox = BrainBox()
    let spool = HiPaths.spool
    let settings = HiSettings()
    private(set) var brain: HiBrain?
    /// 端侧隐私模型（金融类）。未就绪时只用规则层脱敏。
    let privacy = PrivacyEngine(directory: HiPaths.privacyModelDirectory())
    private(set) var privacyState: PrivacyEngine.State = .missing
    let voice = VoiceRecorder()
    /// "Ask Hi": open straight into listening (Action Button, Control, Back Tap, Siri, `anethi://listen`). Round 5.
    @ObservationIgnored lazy var listen = ListenCapture(model: self)
    let showTell = ShowAndTell()
    let screenshots: ScreenshotIngestor

    private(set) var items: [MemoryItem] = []
    var lastError: String?
    /// 非错误提示（如 Show & Tell 被取消 / 不支持）。WP3 以批注呈现。
    var lastNotice: String?
    var focusInputToken = 0     // 变化时首页输入框获得焦点
    var showMemory = false
    /// Siri/通知深链换算出的路由；`V4Root` 观察并转给 `session.navigate`。
    var pendingShellRoute: ShellRoute?
    var showActivity = false
    let toaster = Toaster()
    var debugAsk: String?
    var debugOpenFirst = false

    init() {
        do {
            vault = try Vault(directory: try HiPaths.vaultDirectory())
        } catch {
            fatalError("Vault 打不开: \(error)")
        }
        screenshots = ScreenshotIngestor(vault: vault)
        noteStore = NoteStore(vault: vault)
        wireNoteStore()
        CommandBootstrap.start(model: self)
        voice.onFinished = { [weak self] item in self?.didCapture(item); self?.listen.voiceFinished(item) }
        voice.onSaveFailed = { [weak self] id in self?.listen.saveFailed(id) }
        voice.onAnnotate = { [weak self] id, text in self?.noteStore.annotate(id, text: text) }
        voice.onChange = { [weak self] in self?.noteStore.refreshTail() }
        // UX v3 §11：实时字幕开关（设置）与可选的 SmartFix（默认关）。
        voice.liveCaptionsEnabled = { [weak self] in self?.settings.liveCaptions ?? true }
        VoiceRecorder.smartFixer = { [weak self] text in await self?.smartFix(text) ?? [] }
        showTell.onFinished = { [weak self] item in self?.didCapture(item) }
        showTell.onAnnotate = { [weak self] id, text in self?.noteStore.annotate(id, text: text) }
        showTell.onNotice = { [weak self] text in self?.lastNotice = text }
        showTell.onError = { [weak self] msg in self?.lastError = msg }
        installRuntime()
        #if DEBUG
        // `-HiListenAtLaunch`: the Action Button's intent on a cold launch, which runs as soon as the runtime hook exists, before any
        // Home session (UI tests; a URL arrives later, after the scene is up, so it cannot stand in for this).
        if ProcessInfo.processInfo.arguments.contains("-HiListenAtLaunch") { Task { @MainActor in await HiRuntime.shared.listen?(false) } }
        #endif
        // Round 5: lost in the UX v3 integration (OnboardingSlips.register set it); without it no permission mark was ever written.
        PermissionCoordinator.shared.model = self
        rebuildBrain()
        privacyState = privacy.state
        IntentEngine.shared.start()      // Jev 意图模型：后台编译 / 加载；就绪前 IntentEngine.shared.decider 用规则
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [privacy] _ in
            privacy.unload()
        }
        reload()
        // Once: earlier builds sent LLM requests through URLSession.shared, whose disk cache kept the Authorization header
        // (Library/Caches/<bundle>/Cache.db). LLM clients now use NoStoreSession; drop what the old cache holds.
        if !UserDefaults.standard.bool(forKey: "hi.purgedURLCache.v1") {
            URLCache.shared.removeAllCachedResponses()
            UserDefaults.standard.set(true, forKey: "hi.purgedURLCache.v1")
        }
        // Watercolor cards (doc 31): the live store, set as `CardStores.shared.current` only if nothing (a Debug fixture) set it first.
        CardWiring.start(model: self)
        #if DEBUG
        applyDebugLaunchArguments()
        #endif
    }

    /// 设置变化后重建模型客户端。
    func rebuildBrain() {
        let privacy = privacy
        brain = settings.llmConfig.map {
            HiBrain(client: ChatClient(config: $0), allowSensitive: settings.allowSensitive, detectors: { privacy.detectors() })
        }
        brainBox.brain = brain
    }

    /// 把大脑接到流上：Ask 事件流（无大脑 → nil → 本机检索）与后台标题批注。
    private func wireNoteStore() {
        let box = brainBox, vault = vault
        noteStore.askProvider = { question, range in
            guard let brain = box.brain else { return nil }
            return brain.askEvents(question, vault: vault, range: range, attachmentText: box.takeAskContext(for: question))
        }
        noteStore.enrichers = [{ item in
            guard let brain = box.brain else { return EnrichmentOutput() }
            let text = [item.userText, item.contentText].compactMap { $0 }.joined(separator: "\n")
            guard !text.isEmpty, let g = try? await brain.guessIntent(String(text.prefix(1500))), let t = g.title, !t.isEmpty else { return EnrichmentOutput() }
            return EnrichmentOutput(title: t)
        }]
    }

    /// 后台预热隐私模型（首次在 ANE 上编译约 20 秒，之后 <1 秒）；已就绪或无模型文件时无操作。
    func warmPrivacy() {
        guard privacy.state != .ready, privacy.state != .warming else { return }
        privacyState = .warming
        Task {
            await privacy.prewarm()
            privacyState = privacy.state
            log.info("privacy model: \(String(describing: self.privacyState))")
        }
    }

    private func installRuntime() {
        let rt = HiRuntime.shared
        rt.startVoice = { [weak self] source in
            guard let self else { return }
            try await self.voice.start(entry: source == .app ? .hiInput : .control, vault: self.vault)
        }
        rt.stopVoice = { [weak self] in await self?.voice.stop() }
        rt.listen = { [weak self] fromControl in await self?.listen.press(from: fromControl ? .control : .intent) }
        rt.listenInBackground = { [weak self] fromControl in
            await self?.listen.pressInBackground(from: fromControl ? .control : .intent) ?? .openApp
        }
        rt.listenForegroundFailed = { [weak self] error in self?.listen.foregroundFailed(error) }
        rt.decideApproval = { [weak self] id, allow in
            guard let hub = self?.commandCenter as? CommandHub else { return false }
            // 远程表面：只允许一次；高风险由指令中心以 needsHold 拒绝（LA 上本来就没有按钮）。
            let o = await hub.resolve(id, allow ? .allow : .deny, scope: .once, channel: .remoteSurface)
            return o.isApplied
        }
        rt.revokeAutopilot = { [weak self] taskID in (self?.commandCenter as? CommandHub)?.revokeAutopilot(taskID: taskID) }
        rt.submitText = { [weak self] text in
            guard let self else { return }
            _ = await self.noteStore.submitText(text)
            self.didCaptureText()
        }
        rt.drainSpool = { [weak self] in
            guard let self else { return }
            _ = Ingestor(vault: self.vault, spool: self.spool).drain()
            self.noteStore.refreshTail(); self.reload()
        }
        rt.ask = { [weak self] q in
            guard let self else { return nil }
            var out = ""
            for await ev in self.noteStore.ask(q, range: nil) {
                if case .text(let c) = ev { out += c }
            }
            return out
        }
        rt.ingestScreenshots = { [weak self] in
            guard let self else { return 0 }
            let n = try await self.screenshots.ingestNew()
            self.reload()
            return n
        }
    }

    func reload() {
        items = (try? vault.recent(limit: 500)) ?? []
        LiveActivityBridge.shared.refreshSnapshot(vault: vault, pending: commandCenter?.pending.count ?? 0)
    }

    /// 前台/被唤醒时：收 spool，补扫截屏。
    func onActive() {
        warmPrivacy()
        let new = Ingestor(vault: vault, spool: spool).drain()
        if !new.isEmpty { log.info("ingested \(new.count) spool entries") }
        // An Ask Hi press that ran outside this process (round 6): listen now that Hi is in front, unless this process already got it.
        if let fromControl = HiShared.takeListenRequest(), HiRuntime.shared.pendingRoute?.hasPrefix("listen") != true, !voice.isRecording {
            ListenCapture.noteNotInApp(fromControl: fromControl)
            Task { await listen.press(from: fromControl ? .control : .intent) }
        }
        if let route = HiRuntime.shared.pendingRoute {
            HiRuntime.shared.pendingRoute = nil
            showMemory = false; showActivity = false
            switch route {
            case "tell": showTell.start(vault: vault)
            case "note": focusInputToken += 1
            case "listen": Task { await listen.press(from: .intent) }
            case "listen.control": Task { await listen.press(from: .control) }
            default:
                // V4：ask:<q> → 首页发问；approval:<id> → 回首页（批准在 Stage 里）。
                if route.hasPrefix("ask:") { pendingShellRoute = .ask(String(route.dropFirst(4))) }
                else if route.hasPrefix("approval:") { pendingShellRoute = .go(.home) }
                // A tapped ANet Inbox notification (4.2) when the app model was not there yet.
                else if route == "inbox.approvals" { pendingShellRoute = .go(.approvals) }
                else if route == "inbox.tasks" { pendingShellRoute = .go(.tasks) }
            }
        }
        noteStore.housekeeping()
        Task {
            await LexiconStore.shared.refresh(vault: vault)
            await SpeechAssets.shared.refresh()
            await voice.recoverOrphans(vault: vault)
            if let n = try? await screenshots.ingestNew(), n > 0 { log.info("ingested \(n) screenshots") }
            noteStore.refreshTail()
            reload()
            await enrichTitles()
        }
        reload()
    }

    func didCaptureText() { noteStore.refreshTail(); reload() }

    func didCapture(_ item: MemoryItem) {
        LexiconStore.shared.noteCaptured(vault: vault)
        noteStore.refresh(days: [item.capturedAt])
        reload()
        Task { await enrichTitles() }
    }

    /// SmartFix（§11.5 层 3）：默认关；只在开启、非低电量、有可疑片段时才把「片段 ±20 字」脱敏后发给模型。
    func smartFix(_ text: String) async -> [FuzzyFix.Fix] {
        guard settings.smartFix, let brain, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return [] }
        let vocab = LexiconStore.shared.terms
        let suspects = SmartFixPolicy.suspects(in: text, vocabulary: vocab, isDictionaryWord: { SpeechDictionary.isWord($0) })
        guard SmartFixPolicy.shouldRun(enabled: true, online: true, lowPower: false, text: text, suspectCount: suspects.count, hasUserEdit: false) else { return [] }
        return await SmartFix.fixes(text: text, suspects: suspects, vocabulary: vocab, brain: brain)
    }

    // MARK: Hi 输入

    func remember(_ text: String, title: String? = nil, entry: MemoryItem.Entry = .hiInput) {
        var item = MemoryItem(kind: .text, entry: entry, userText: text)
        item.title = title ?? Titler.title(for: item)
        do { try vault.upsert(item) } catch { lastError = "\(error)" }
        noteStore.refresh(days: [item.capturedAt])
        reload()
    }

    /// compat：旧 UI 的删除。硬删除改为软删除（7 天可找回）。
    func delete(_ item: MemoryItem) {
        noteStore.delete(item.id)
        reload()
    }

    // MARK: 标题生成（有模型时）

    private var enriching = false

    /// compat：旧 UI 的批量标题。现在走流的后台批注（`NoteStore.enrich`，只写批注/标题/状态，不碰 userText）。
    func enrichTitles() async {
        guard !enriching else { return }
        enriching = true
        defer { enriching = false }
        for item in items.filter({ $0.status == .captured }).prefix(10) { await noteStore.enrich(item.id) }
        reload()
    }
}
