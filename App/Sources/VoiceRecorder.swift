import ActivityKit
import AVFoundation
import HiCore
import Observation
import Speech

/// Hi Voice：一键录音 → 本地文件 → 端侧转写（SpeechAnalyzer）→ 记忆。
/// 采集引擎（WP2，design ux-v2 §5.4/§5.5/§13.1）：
/// - 开录即落一条 `status=.processing`、无资产的语音记忆（流里立刻出现 LIVE 条）；音频写进 Vault 下的 `recording/`，
///   进程被杀后下次启动由 `recoverOrphans` 补救。音频用 CAF 容器（流式写入，未收尾也可读），不是 m4a。
/// - `level`（0…1，~20Hz）驱动输入行电平条；`lock()` 锁定；`cancel()` 丢弃；`stop()` 保存。
/// - 来电/其他音频打断 → 自动保存已录部分并加批注。
/// - 单段 ≤60 分钟：到点自动保存并续开新段。
/// - 保存先于理解：停止后先把音频落到 Vault，再后台转写；转写失败保留音频（RETRY）。
/// 录音期间保持 Live Activity（AudioRecordingIntent 的要求，也是用户能看到的录音提示）。
@Observable
final class VoiceRecorder {
    private(set) var isRecording = false
    /// 已锁定（轻点 mic 或上滑锁定）：松手不结束。
    private(set) var isLocked = false
    private(set) var startedAt: Date?
    /// 麦克风电平 0…1（~20Hz 更新，仅录音中）。
    private(set) var level: Float = 0
    /// 当前正在录的那条记忆 id（流里的 LIVE 条）。
    private(set) var currentID: String?
    /// 用户可见的结束原因（驱动批注）。
    enum EndReason { case user, interrupted, segment }

    /// 一条语音落盘后调用（含转写完成后的更新）。
    var onFinished: ((MemoryItem) -> Void)?
    /// 需要给某条写批注：(memoryID, 文本)。
    var onAnnotate: ((String, String) -> Void)?
    /// 开录 / 取消 / 结束都会让流变化：UI 刷新用。
    var onChange: (() -> Void)?

    /// 单段上限（秒）。测试可改小。
    var segmentLimit: TimeInterval = 3600

    private var recorder: AVAudioRecorder?
    private var fileURL: URL?
    private var entry: MemoryItem.Entry = .hiInput
    private var activity: Activity<CaptureActivityAttributes>?
    private weak var vault: Vault?
    private var meterTask: Task<Void, Never>?
    private var segmentTask: Task<Void, Never>?
    private var interruptionObserver: NSObjectProtocol?
    @ObservationIgnored private var levelSinks: [UUID: AsyncStream<Float>.Continuation] = [:]

    enum RecError: Error, CustomStringConvertible {
        case micDenied, startFailed, noSpace
        var description: String {
            switch self {
            case .micDenied: String(localized: "Microphone access was denied", comment: "Voice recording error")
            case .startFailed: String(localized: "Couldn’t start recording", comment: "Voice recording error")
            case .noSpace: String(localized: "Not saved: storage full", table: "Core", comment: "Voice recording error: the phone has no free space")
            }
        }
    }

    /// 电平流（输入行/波形订阅；~20Hz，录音结束时 finish）。
    func levels() -> AsyncStream<Float> {
        AsyncStream { cont in
            let id = UUID()
            levelSinks[id] = cont
            cont.onTermination = { [weak self] _ in Task { @MainActor in self?.levelSinks[id] = nil } }
        }
    }

    private static func recordingDirectory(_ vault: Vault) -> URL {
        let d = vault.directory.appendingPathComponent("recording", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// `locked: true` = 轻点 mic（开始并锁定）；false = 按住说话。
    func start(entry: MemoryItem.Entry, vault: Vault, locked: Bool = false) async throws {
        guard !isRecording else { return }
        guard await AVAudioApplication.requestRecordPermission() else { throw RecError.micDenied }
        self.vault = vault
        self.entry = entry
        isLocked = locked

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
        installInterruptionObserver()
        try beginSegment(first: true)
    }

    /// 开一段：落占位记忆 + 开始写文件。
    private func beginSegment(first: Bool) throws {
        guard let vault else { throw RecError.startFailed }
        if let free = try? Self.recordingDirectory(vault).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, free < 20_000_000 {
            throw RecError.noSpace
        }
        let now = Date()
        var item = MemoryItem(kind: .voice, capturedAt: now, entry: entry, status: .processing)
        item.title = String(localized: "Voice", comment: "Default title of a voice memory while recording")
        let url = Self.recordingDirectory(vault).appendingPathComponent("\(item.id).caf")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
        ]
        let r = try AVAudioRecorder(url: url, settings: settings)
        r.isMeteringEnabled = true
        guard r.record() else { throw RecError.startFailed }
        try vault.upsert(item)          // 先落盘：流里立刻有 LIVE 条，被杀也能找回
        recorder = r
        fileURL = url
        currentID = item.id
        startedAt = now
        isRecording = true
        log.info("voice recording started entry=\(self.entry.rawValue) segment=\(first ? "first" : "next")")
        startMeter()
        scheduleSegmentRoll()
        if first, ActivityAuthorizationInfo().areActivitiesEnabled {
            activity = try? Activity.request(attributes: .init(mode: .voice), content: .init(state: .init(startedAt: now), staleDate: nil))
        }
        onChange?()
    }

    func lock() { if isRecording { isLocked = true } }

    /// 左滑取消：丢弃音频和占位记忆，什么都不留。
    func cancel() {
        guard isRecording, let recorder, let fileURL, let id = currentID else { return }
        recorder.stop()
        try? FileManager.default.removeItem(at: fileURL)
        try? vault?.delete(id: id)
        teardown()
        Task { await endActivity() }
        log.info("voice recording cancelled")
        onChange?()
    }

    func stop() async { await finish(reason: .user) }

    private func teardown() {
        isRecording = false; isLocked = false
        recorder = nil; fileURL = nil; currentID = nil; startedAt = nil; level = 0
        meterTask?.cancel(); meterTask = nil
        segmentTask?.cancel(); segmentTask = nil
        for c in levelSinks.values { c.finish() }
        levelSinks = [:]
        if let o = interruptionObserver { NotificationCenter.default.removeObserver(o); interruptionObserver = nil }
    }

    private func endActivity() async {
        if let a = activity {
            activity = nil
            nonisolated(unsafe) let act = a     // Activity 非 Sendable；这里已不再从主 actor 访问它
            await act.end(nil, dismissalPolicy: .immediate)
        }
    }

    /// 结束当前段并保存。`.segment`：不拆会话，立刻续开下一段。
    private func finish(reason: EndReason) async {
        guard isRecording, let recorder, let fileURL, let id = currentID, let vault else { return }
        let duration = recorder.currentTime        // 必须在 stop() 之前读：停止后恒为 0
        recorder.stop()
        let started = startedAt ?? Date()
        let continuing = reason == .segment
        if continuing {
            meterTask?.cancel(); segmentTask?.cancel()
            self.recorder = nil; self.fileURL = nil; self.currentID = nil
        } else {
            teardown()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            await endActivity()
        }
        log.info("voice recording stopped duration=\(duration) reason=\(String(describing: reason))")

        do {
            let (path, bytes) = try vault.importFile(fileURL, preferredName: "\(id).caf", move: true)
            guard var item = try vault.get(id: id) else { return }
            item.capturedAt = started
            item.assets = [.init(role: .original, path: path, mime: "audio/x-caf", bytes: bytes)]
            item.title = String(localized: "Voice \(Int(duration.rounded())) sec", comment: "Default title of a voice memory; argument is duration in seconds")
            item.status = .processing          // 转写中（波形保留，正文 skeleton）
            try vault.upsert(item)
            try? vault.setDuration(duration, for: id)
            onFinished?(item)
            switch reason {
            case .interrupted: onAnnotate?(id, String(localized: "Interrupted · saved first \(Self.clock(duration))", table: "Core", comment: "Annotation on a voice slip cut short by a call or another app; argument is a mm:ss duration"))
            case .segment: onAnnotate?(id, String(localized: "Saved 60 min · continued", table: "Core", comment: "Annotation when a 60-minute recording segment was saved and a new one started"))
            case .user: break
            }
            if continuing { try beginSegment(first: false) }
            Task { await Self.transcribe(item, vault: vault, onFinished: onFinished) }
        } catch {
            log.error("save voice failed: \(error)")
            if continuing { teardown() }
            onChange?()
        }
    }

    static func clock(_ t: TimeInterval) -> String {
        let s = Int(t.rounded()); return String(format: "%02d:%02d", s / 60, s % 60)
    }

    // MARK: 转写（保存之后）

    /// 转写并回写。失败 → status=.failed（流里 RETRY，音频保留）；静音 → ready 无正文。
    @discardableResult
    static func transcribe(_ item: MemoryItem, vault: Vault, onFinished: ((MemoryItem) -> Void)?) async -> Bool {
        guard let asset = item.assets.first(where: { $0.role == .original }) else { return false }
        let url = vault.url(for: asset)
        var item = item
        do {
            let text = try await Transcriber.transcribe(url: url)
            if let latest = try vault.get(id: item.id) { item = latest }
            if !text.isEmpty {
                item.contentText = text
                if item.userText == nil { item.userText = text }     // 用户自己说的话：可作为指令来源；已有 userText（用户改过）不覆盖
                item.title = Titler.title(for: item)
                item.status = .captured      // 交给批注任务生成更好的标题
            } else { item.status = .ready }
        } catch {
            if let latest = try? vault.get(id: item.id) { item = latest }
            item.status = .failed
            log.error("transcribe failed: \(error)")
        }
        try? vault.upsert(item)
        onFinished?(item)
        return item.status != .failed
    }

    /// 重试转写（流上的 RETRY 章）。
    func retryTranscription(id: String, vault: Vault) async {
        guard var item = try? vault.get(id: id) else { return }
        item.status = .processing
        try? vault.upsert(item)
        onFinished?(item)
        _ = await Self.transcribe(item, vault: vault, onFinished: onFinished)
    }

    /// 启动时补救上次被杀的录音：有文件 → 挂回占位记忆并转写，批注「被打断」；无文件 → 删占位。
    @discardableResult
    func recoverOrphans(vault: Vault) async -> Int {
        guard !isRecording else { return 0 }
        let orphans = ((try? vault.recent(limit: 50)) ?? []).filter { $0.kind == .voice && $0.status == .processing && $0.assets.isEmpty }
        var n = 0
        for var m in orphans {
            let url = Self.recordingDirectory(vault).appendingPathComponent("\(m.id).caf")
            guard FileManager.default.fileExists(atPath: url.path), let (path, bytes) = try? vault.importFile(url, preferredName: "\(m.id).caf", move: true) else {
                try? vault.delete(id: m.id); continue
            }
            m.assets = [.init(role: .original, path: path, mime: "audio/x-caf", bytes: bytes)]
            let dur = (try? AVAudioFile(forReading: vault.url(for: m.assets[0]))).map { Double($0.length) / $0.processingFormat.sampleRate } ?? 0
            m.title = String(localized: "Voice \(Int(dur.rounded())) sec", comment: "Default title of a voice memory; argument is duration in seconds")
            try? vault.upsert(m)
            try? vault.setDuration(dur, for: m.id)
            onFinished?(m)
            onAnnotate?(m.id, String(localized: "Interrupted · saved first \(Self.clock(dur))", table: "Core", comment: "Annotation on a voice slip cut short by a call or another app; argument is a mm:ss duration"))
            _ = await Self.transcribe(m, vault: vault, onFinished: onFinished)
            n += 1
        }
        return n
    }

    // MARK: 电平 / 分段 / 打断

    private func startMeter() {
        meterTask?.cancel()
        meterTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, let r = self.recorder else { return }
                r.updateMeters()
                let db = r.averagePower(forChannel: 0)                     // -160…0 dB
                let lin = max(0, min(1, powf(10, db / 20) * 3.2))          // 说话约 -30…-10 dB，放大后落在 0.1…1
                self.level = lin
                for c in self.levelSinks.values { c.yield(lin) }
            }
        }
    }

    private func scheduleSegmentRoll() {
        segmentTask?.cancel()
        let limit = segmentLimit
        segmentTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(limit))
            guard !Task.isCancelled, let self else { return }
            await self.finish(reason: .segment)
        }
    }

    private func installInterruptionObserver() {
        guard interruptionObserver == nil else { return }
        interruptionObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            Task { @MainActor in await self?.finish(reason: .interrupted) }
        }
    }
}

/// 端侧语音转写：优先 SpeechAnalyzer（iOS 26+），语言模型按需下载。
enum Transcriber {
    static func transcribe(url: URL) async throws -> String {
        // 转写语言跟随系统首选语言：中文 → zh-CN，其余 → en-US；不支持则退到另一个。
        let preferZH = Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") == true
        let candidates = preferZH ? ["zh-CN", "en-US"] : ["en-US", "zh-CN"]
        var resolved: Locale?
        for id in candidates {
            if let l = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: id)) { resolved = l; break }
        }
        guard let locale = resolved else {
            log.error("SpeechTranscriber: no supported locale (\(candidates))")
            return ""
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            log.info("downloading speech assets for \(locale.identifier)")
            try await req.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let collect = Task {
            var out = ""
            for try await r in transcriber.results { out += String(r.text.characters) }
            return out
        }
        let file = try AVAudioFile(forReading: url)
        if let last = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        let text = try await collect.value
        log.info("transcribed \(text.count) chars")
        return text
    }
}
