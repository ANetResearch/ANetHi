import Foundation
import HiCore
import HiDesign
import HiLLM
import HiPrivacyModel
import Observation
import UIKit
import OSLog

let log = Logger(subsystem: "chat.anet.hi", category: "app")

/// 全局状态：记忆库、时间线、大脑（LLM）、采集器。
@Observable
final class AppModel {
    let vault: Vault
    let spool = HiPaths.spool
    let settings = HiSettings()
    private(set) var brain: HiBrain?
    /// 端侧隐私模型（金融类）。未就绪时只用规则层脱敏。
    let privacy = PrivacyEngine(directory: HiPaths.privacyModelDirectory())
    private(set) var privacyState: PrivacyEngine.State = .missing
    let voice = VoiceRecorder()
    let showTell = ShowAndTell()
    let screenshots: ScreenshotIngestor

    private(set) var items: [MemoryItem] = []
    var lastError: String?
    var focusInputToken = 0     // 变化时首页输入框获得焦点
    var showMemory = false
    var showActivity = false
    var showSettings = false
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
        voice.onFinished = { [weak self] item in self?.didCapture(item) }
        showTell.onFinished = { [weak self] item in self?.didCapture(item) }
        showTell.onError = { [weak self] msg in self?.lastError = msg }
        installRuntime()
        rebuildBrain()
        privacyState = privacy.state
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [privacy] _ in
            privacy.unload()
        }
        reload()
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
        rt.ingestScreenshots = { [weak self] in
            guard let self else { return 0 }
            let n = try await self.screenshots.ingestNew()
            self.reload()
            return n
        }
    }

    func reload() {
        items = (try? vault.recent(limit: 500)) ?? []
    }

    /// 前台/被唤醒时：收 spool，补扫截屏。
    func onActive() {
        warmPrivacy()
        let new = Ingestor(vault: vault, spool: spool).drain()
        if !new.isEmpty { log.info("ingested \(new.count) spool entries") }
        if HiRuntime.shared.pendingRoute == "note" {
            HiRuntime.shared.pendingRoute = nil
            showMemory = false; showActivity = false
            focusInputToken += 1
        }
        Task {
            if let n = try? await screenshots.ingestNew(), n > 0 { log.info("ingested \(n) screenshots") }
            reload()
            await enrichTitles()
        }
        reload()
    }

    func didCapture(_ item: MemoryItem) {
        reload()
        Task { await enrichTitles() }
    }

    // MARK: Hi 输入

    enum Mode: String, CaseIterable, Identifiable {
        case auto = "Auto", remember = "Remember", execute = "Execute"
        var id: String { rawValue }
        /// 用户可见名称（rawValue 保持稳定，不随语言变化）。
        var title: String {
            switch self {
            case .auto: String(localized: "Auto", comment: "Input mode tab: infer intent automatically")
            case .remember: String(localized: "Remember", comment: "Input mode tab: save to memory")
            case .execute: String(localized: "Execute", comment: "Input mode tab: hand task to an Agent")
            }
        }
    }

    enum Outcome: Equatable {
        case remembered(String)
        case asking(question: String)
        case executeDraft(task: String, target: String?)
    }

    func submit(_ text: String, mode: Mode) async -> Outcome {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return .remembered("") }
        var intent: HiIntent = mode == .remember ? .remember : mode == .execute ? .execute : .remember
        var guess: IntentGuess?
        if mode == .auto {
            if let brain { guess = try? await brain.guessIntent(t) }
            if guess == nil { guess = HiBrain.heuristicIntent(t) }
            intent = guess!.intent
        }
        switch intent {
        case .ask:
            return .asking(question: t)
        case .execute:
            // 执行永远先给用户确认（design v1 §3）；同时先把这句话作为记忆保存，不丢。
            remember(t, title: guess?.title)
            return .executeDraft(task: guess?.task ?? t, target: guess?.target)
        case .remember:
            remember(t, title: guess?.title)
            return .remembered(t)
        }
    }

    func remember(_ text: String, title: String? = nil, entry: MemoryItem.Entry = .hiInput) {
        var item = MemoryItem(kind: .text, entry: entry, userText: text)
        item.title = title ?? Titler.title(for: item)
        do { try vault.upsert(item) } catch { lastError = "\(error)" }
        reload()
    }

    func delete(_ item: MemoryItem) {
        try? vault.delete(id: item.id)
        reload()
    }

    // MARK: 标题生成（有模型时）

    private var enriching = false

    func enrichTitles() async {
        guard let brain, !enriching else { return }
        enriching = true
        defer { enriching = false }
        let todo = items.filter { $0.status == .captured && ($0.contentText != nil || $0.userText != nil) }.prefix(10)
        for var item in todo {
            let text = [item.userText, item.contentText].compactMap { $0 }.joined(separator: "\n")
            if let g = try? await brain.guessIntent(String(text.prefix(1500))), let t = g.title, !t.isEmpty {
                item.title = t
            }
            item.status = .ready
            try? vault.upsert(item)
        }
        reload()
    }
}
