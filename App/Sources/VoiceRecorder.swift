import ActivityKit
import AVFoundation
import HiCore
import Observation
import Speech

/// Hi Voice：一键录音 → 本地文件 → 端侧转写（SpeechAnalyzer）→ 记忆。
/// 采集引擎（UX v3 §11.1，WP2）：**一个 `AVAudioEngine` tap，三个出口**——电平、写文件（AAC-in-CAF 16 kHz 单声道，同旧版，
/// 所以 `recoverOrphans` 照旧）、`SpeechAnalyzer`（实时字幕）。
/// - 开录即落一条 `status=.processing`、无资产的语音记忆（流里立刻出现）；进程被杀后下次启动由 `recoverOrphans` 补救。
/// - **保存先于理解**：文件永远照写；实时转写只是视图，失败不影响录音；停止后用实时定稿文本（覆盖完整时）或回退整文件转写。
/// - 公开回调不变：`onFinished / onAnnotate / onChange`；`level`（~12 Hz）、`lock()`、`cancel()`、`stop()` 不变。
/// - 来电/其他音频打断 → 自动保存已录部分并加批注。单段 <= 60 分钟：到点自动保存并续开新段（新文件 + 新分析器）。
/// 录音期间保持 Live Activity（AudioRecordingIntent 的要求，也是用户能看到的录音提示）。
@Observable
final class VoiceRecorder {
    private(set) var isRecording = false
    /// 已锁定（轻点 mic）：松手不结束。
    private(set) var isLocked = false
    private(set) var startedAt: Date?
    /// 麦克风电平 0…1（~12 Hz 更新，仅录音中）。
    private(set) var level: Float = 0
    /// 当前正在录的那条记忆 id（流里的 LIVE 条）。
    private(set) var currentID: String?
    /// A stop is running (round 5 review): `isRecording` stays true while the live transcript finalizes (up to 3 s), so a second
    /// stop / cancel in that window must not end it again. `finish` and `cancel` ignore calls while this is set.
    private(set) var isFinishing = false
    @ObservationIgnored private var stopAfterFinish = false
    /// 用户可见的结束原因（驱动批注）。
    enum EndReason { case user, interrupted, segment }

    /// 实时字幕状态：`off`（关闭 / 低电量）· `starting` · `running` · `failed`（录音继续，停止后补转写；UI 出 `listen.fail` 行）。
    enum LiveStatus: Equatable { case off, starting, running, failed }
    private(set) var liveStatus: LiveStatus = .off
    /// 三档墨色的实时文本（<= 8 Hz 刷新，合并 120 ms）。
    private(set) var liveText = StableText()
    /// 本次录音当前使用的识别语言（`中 / EN` 芯片读它）。
    private(set) var recordingLanguage: SpeechLanguage = .enUS

    /// 一条语音落盘后调用（含转写完成后的更新）。
    var onFinished: ((MemoryItem) -> Void)?
    /// The recording `id` stopped but could not be saved (no `onFinished` comes for it).
    var onSaveFailed: ((String) -> Void)?
    /// 需要给某条写批注：(memoryID, 文本)。
    var onAnnotate: ((String, String) -> Void)?
    /// 开录 / 取消 / 结束都会让流变化：UI 刷新用。
    var onChange: (() -> Void)?
    /// 设置里的「实时字幕」；低电量模式下无论如何只写文件。
    @ObservationIgnored var liveCaptionsEnabled: () -> Bool = { true }
    /// SmartFix（默认关；`AppModel` 注入，内部做触发条件判断）。返回对原文的替换。
    nonisolated(unsafe) static var smartFixer: (@MainActor (String) async -> [FuzzyFix.Fix])?

    /// 单段上限（秒）。测试可改小。
    var segmentLimit: TimeInterval = 3600

    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var pipeline: TapPipeline?
    @ObservationIgnored private var liveSpeech: LiveSpeech?
    @ObservationIgnored private var liveTask: Task<Void, Never>?
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var entry: MemoryItem.Entry = .hiInput
    @ObservationIgnored private weak var vault: Vault?
    @ObservationIgnored private var segmentTask: Task<Void, Never>?
    @ObservationIgnored private var interruptionObserver: NSObjectProtocol?
    @ObservationIgnored private var configObserver: NSObjectProtocol?
    @ObservationIgnored private var levelSinks: [UUID: AsyncStream<Float>.Continuation] = [:]
    #if DEBUG
    @ObservationIgnored fileprivate var isFake = false
    @ObservationIgnored fileprivate var fakeSpeechTask: Task<Void, Never>?
    #endif

    enum RecError: Error, CustomStringConvertible {
        case micDenied, startFailed, noSpace
        /// The audio session refused (`step` = "category" / "active"; `code` = the OSStatus, e.g. 561015905 from the Lock Screen).
        case audioSession(step: String, code: Int)
        var description: String {
            switch self {
            case .audioSession: String(localized: "Couldn’t start recording", bundle: .main.hi, locale: .hi, comment: "Voice recording error")
            case .micDenied: String(localized: "Microphone access was denied", bundle: .main.hi, locale: .hi, comment: "Voice recording error")
            case .startFailed: String(localized: "Couldn’t start recording", bundle: .main.hi, locale: .hi, comment: "Voice recording error")
            case .noSpace: String(localized: "Not saved: storage full", table: "Core", bundle: .main.hi, locale: .hi, comment: "Voice recording error: the phone has no free space")
            }
        }
    }

    /// 电平流（输入行/波形订阅；录音结束时 finish）。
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

    private var liveEnabled: Bool { liveCaptionsEnabled() && !ProcessInfo.processInfo.isLowPowerModeEnabled }

    // MARK: 预热（mic touch-down）

    /// 按下 mic 就调（280 ms 判定之前）：先把识别模型加载起来，首字更快。
    func warmUp() {
        guard !isRecording, liveEnabled else { return }
        LiveSpeech.warmUp(SpeechLanguage.current)
    }
    func cancelWarmUp() { if !isRecording { LiveSpeech.cancelWarmUp() } }

    // MARK: 开始

    /// When the first audio buffer of the current recording arrived (the Action Button diagnostic reads it; nil = none yet).
    @ObservationIgnored private(set) var firstAudioAt: Date?
    /// What the recording Live Activity request said at the last start ("started", "disabled", an error); the diagnostic reads it.
    @ObservationIgnored private(set) var lastActivityResult: String?

    /// `locked: true` = 轻点 mic（开始并锁定）；false = 按住说话。
    /// `activityFirst`: the Action Button from the Lock Screen (round 6). `AudioRecordingIntent` requires the recording Live Activity
    /// to exist when the recording begins, so it is requested before the audio session is activated; ended again if the start fails.
    func start(entry: MemoryItem.Entry, vault: Vault, locked: Bool = false, activityFirst: Bool = false) async throws {
        guard !isRecording else { return }
        guard await AVAudioApplication.requestRecordPermission() else { throw RecError.micDenied }
        self.vault = vault
        self.entry = entry
        isLocked = locked
        firstAudioAt = nil
        #if DEBUG
        if Self.fakeMic { try fakeStart(); return }
        #endif

        if activityFirst { lastActivityResult = LiveActivityBridge.shared.recordingStarted(at: Date()) }
        do {
            let session = AVAudioSession.sharedInstance()
            do { try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetoothHFP]) }
            catch { throw RecError.audioSession(step: "category", code: (error as NSError).code) }
            do { try session.setActive(true) }
            catch { throw RecError.audioSession(step: "active", code: (error as NSError).code) }
            installInterruptionObserver()
            try beginSegment(first: true)
        } catch {
            if activityFirst { LiveActivityBridge.shared.recordingEnded() }
            throw error
        }
    }

    /// 开一段：落占位记忆 + 开引擎、写文件、接实时。
    private func beginSegment(first: Bool) throws {
        guard let vault else { throw RecError.startFailed }
        if let free = try? Self.recordingDirectory(vault).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, free < 20_000_000 {
            throw RecError.noSpace
        }
        let now = Date()
        var item = MemoryItem(kind: .voice, capturedAt: now, entry: entry, status: .processing)
        item.title = String(localized: "Voice", bundle: .main.hi, locale: .hi, comment: "Default title of a voice memory while recording")
        let url = Self.recordingDirectory(vault).appendingPathComponent("\(item.id).caf")

        let engine = AVAudioEngine()
        let inFmt = engine.inputNode.outputFormat(forBus: 0)
        guard inFmt.sampleRate > 0, inFmt.channelCount > 0 else { throw RecError.startFailed }     // 没有输入设备（模拟器 / 路由丢失）
        let live = liveEnabled
        let pipe = try TapPipeline(input: inFmt, fileURL: url, analyzerFormat: nil, wantsAnalyzer: live)
        pipe.onLevel = { [weak self] l in Task { @MainActor in self?.pushLevel(l) } }
        let tap: @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void = { buf, _ in pipe.handle(buf) }
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: inFmt, block: tap)
        engine.prepare()
        do { try engine.start() } catch {
            engine.inputNode.removeTap(onBus: 0)
            try? FileManager.default.removeItem(at: url)
            throw RecError.startFailed
        }
        try vault.upsert(item)          // 先落盘：流里立刻有记录，被杀也能找回
        self.engine = engine; self.pipeline = pipe
        fileURL = url
        currentID = item.id
        startedAt = now
        isRecording = true
        recordingLanguage = SpeechLanguage.current
        liveText = StableText()
        log.info("voice recording started entry=\(self.entry.rawValue) segment=\(first ? "first" : "next") live=\(live)")
        installConfigObserver(engine)
        scheduleSegmentRoll()
        if live { startLive(pipe) } else { liveStatus = .off }
        if first, LiveActivityBridge.shared.isRecordingActivityUp == false { lastActivityResult = LiveActivityBridge.shared.recordingStarted(at: now) }
        onChange?()
    }

    private func startLive(_ pipe: TapPipeline) {
        liveStatus = .starting
        let lang = SpeechLanguage.current
        let ls = LiveSpeech(pipeline: pipe, language: lang)
        ls.onUpdate = { [weak self] in self?.scheduleLiveFlush() }
        ls.onFailure = { [weak self] in self?.liveFailed() }
        liveSpeech = ls
        liveTask = Task { [weak self] in
            do {
                let p = try await LiveSpeech.takePrepared(lang)
                guard !Task.isCancelled else { await p.analyzer.cancelAndFinishNow(); return }
                try await ls.begin(p, terms: LexiconStore.shared.terms)
                if self?.liveStatus == .starting { self?.liveStatus = .running }
            } catch {
                log.info("live transcription unavailable: \(error)")
                pipe.detachAnalyzer()
                self?.liveFailed()
            }
        }
    }

    private func liveFailed() {
        guard liveStatus != .off else { return }
        liveStatus = .failed
    }

    /// 合并 120 ms（<= 8 Hz）刷新 UI；Live Activity 只推 `committed + firm`（它自己再合并到 2 s）。
    private func scheduleLiveFlush() {
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard let self else { return }
            self.flushTask = nil
            guard let ls = self.liveSpeech else { return }
            self.liveText = ls.stable
            LiveActivityBridge.shared.updateTranscript(ls.stable.stableText)
        }
    }

    /// `中 / EN`：录音中换识别语言（新分析器接同一路音频，文本衔接，音频无缺口）。
    func switchLanguage(to new: SpeechLanguage) async {
        let old = recordingLanguage
        recordingLanguage = new
        #if DEBUG
        if isFake { return }
        #endif
        guard isRecording, let ls = liveSpeech, liveStatus == .running else { return }
        do { try await ls.switchLanguage(to: new, terms: LexiconStore.shared.terms) }
        catch {
            log.info("switch live language failed: \(error)")
            recordingLanguage = old
            if case LiveSpeech.Failure.assetsMissing = error {} else { liveFailed() }
        }
    }

    func lock() { if isRecording { isLocked = true } }

    private func pushLevel(_ l: Float) {
        guard isRecording else { return }
        if firstAudioAt == nil { firstAudioAt = Date() }
        level = l
        for c in levelSinks.values { c.yield(l) }
    }

    // MARK: 取消 / 停止

    /// 丢弃音频和占位记忆，什么都不留。
    func cancel() {
        guard isRecording, !isFinishing, let id = currentID else { return }
        #if DEBUG
        if isFake {
            if Self.fakeMic { try? vault?.delete(id: id) }
            teardown(); Task { await endActivity() }; onChange?(); return
        }
        #endif
        let url = fileURL
        stopEngine()
        let ls = liveSpeech
        Task { await ls?.end(finalize: false) }
        _ = pipeline?.close()
        if let url { try? FileManager.default.removeItem(at: url) }
        try? vault?.delete(id: id)
        teardown()
        Task { await endActivity() }
        log.info("voice recording cancelled")
        onChange?()
    }

    func stop() async { await finish(reason: .user) }

    private func stopEngine() {
        if let o = configObserver { NotificationCenter.default.removeObserver(o); configObserver = nil }
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    private func teardown() {
        #if DEBUG
        if Self.fakeMic { isFake = false }
        fakeSpeechTask?.cancel(); fakeSpeechTask = nil
        #endif
        isRecording = false; isLocked = false
        engine = nil; pipeline = nil; fileURL = nil; currentID = nil; startedAt = nil; level = 0
        liveTask?.cancel(); liveTask = nil
        flushTask?.cancel(); flushTask = nil
        liveSpeech = nil
        liveStatus = .off
        liveText = StableText()
        segmentTask?.cancel(); segmentTask = nil
        for c in levelSinks.values { c.finish() }
        levelSinks = [:]
        if let o = interruptionObserver { NotificationCenter.default.removeObserver(o); interruptionObserver = nil }
        if let o = configObserver { NotificationCenter.default.removeObserver(o); configObserver = nil }
    }

    private func endActivity() async {
        LiveActivityBridge.shared.recordingEnded()
    }

    /// 在 `seconds` 内等 `op`；超时返回 nil（`op` 仍在后台跑完，不阻塞保存）。
    private static func race<T: Sendable>(_ seconds: Double, _ op: @escaping @MainActor () async -> T) async -> T? {
        await withCheckedContinuation { (c: CheckedContinuation<T?, Never>) in
            let once = Once(c)
            Task { @MainActor in once.resume(await op()) }
            Task { @MainActor in try? await Task.sleep(for: .seconds(seconds)); once.resume(nil) }
        }
    }
    private final class Once<T: Sendable> {
        private var c: CheckedContinuation<T?, Never>?
        init(_ c: CheckedContinuation<T?, Never>) { self.c = c }
        func resume(_ v: T?) { c?.resume(returning: v); c = nil }
    }

    /// Once at a time (round 5 review): a second stop while one is finalizing (Home's Stop and the end of speech together, two
    /// Action Button presses) returns at once instead of ending the live transcript, closing the file and importing it twice.
    /// A user / interruption stop that arrives during a 60-minute segment roll is kept and runs after it, so the recording still ends.
    private func finish(reason: EndReason) async {
        if isFinishing {
            if reason != .segment { stopAfterFinish = true }
            log.info("voice stop ignored: already finishing")
            return
        }
        isFinishing = true
        await finishOnce(reason: reason)
        isFinishing = false
        if stopAfterFinish {
            stopAfterFinish = false
            if isRecording { await finish(reason: .user) }
        }
    }

    /// 结束当前段并保存。`.segment`：不拆会话，立刻续开下一段。
    /// 顺序（§11.1）：removeTap -> engine.stop -> 实时收尾（finalize，通常 < 1 s，最多等 3 s）-> 关文件 -> importFile -> 转写。
    private func finishOnce(reason: EndReason) async {
        #if DEBUG
        if isFake, isRecording, let id = currentID, let vault {
            // `-HiFakeFinalize <s>`: the real recorder keeps `isRecording` while the live transcript finalizes; the fake one waits
            // as long, so UI tests can press again inside that window.
            if let d = Self.fakeFinalize { try? await Task.sleep(for: .seconds(d)) }
            let said = liveText.fullText.trimmingCharacters(in: .whitespacesAndNewlines)
            teardown()
            if Self.fakeMic, var item = try? vault.get(id: id) {
                // Saved, then "transcribed": the silent fake mic heard nothing (`-HiListenSay` supplies words downstream), unless a
                // `-HiFakeSpeech` script spoke: then its words are the transcript (round 7).
                onFinished?(item)
                if said.isEmpty { item.status = .ready } else { item.contentText = said; item.userText = said; item.status = .captured }
                try? vault.upsert(item)
                onFinished?(item)
            }
            await endActivity(); onChange?(); return
        }
        #endif
        guard isRecording, let fileURL, let id = currentID, let vault else { return }
        let started = startedAt ?? Date()
        let continuing = reason == .segment
        stopEngine()
        let pipe = pipeline
        let ls = liveSpeech
        let wasLive = liveStatus == .running
        let lt = liveTask
        var liveFinal: String?
        if let ls {
            let committed = await Self.race(3) { await lt?.value; return await ls.end(finalize: true) }
            // 实时文本可直接用：没出错、没丢开头、没超时、有内容。
            if let committed, wasLive, !ls.failed, !ls.incomplete, !committed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { liveFinal = committed }
        }
        let duration = pipe?.close() ?? 0
        if continuing {
            flushTask?.cancel(); flushTask = nil; liveTask?.cancel(); liveTask = nil
            segmentTask?.cancel()
            self.pipeline = nil; self.fileURL = nil; self.currentID = nil; self.liveSpeech = nil
        } else {
            teardown()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            await endActivity()
        }
        log.info("voice recording stopped duration=\(duration) reason=\(String(describing: reason)) live=\(liveFinal != nil)")

        do {
            let (path, bytes) = try vault.importFile(fileURL, preferredName: "\(id).caf", move: true)
            guard var item = try vault.get(id: id) else { return }
            item.capturedAt = started
            item.assets = [.init(role: .original, path: path, mime: "audio/x-caf", bytes: bytes)]
            item.title = String(localized: "Voice \(Int(duration.rounded())) sec", bundle: .main.hi, locale: .hi, comment: "Default title of a voice memory; argument is duration in seconds")
            item.status = .processing          // 转写中（波形保留，正文 skeleton）
            try vault.upsert(item)
            try? vault.setDuration(duration, for: id)
            onFinished?(item)
            switch reason {
            case .interrupted: onAnnotate?(id, String(localized: "Interrupted · saved first \(Self.clock(duration))", table: "Core", bundle: .main.hi, locale: .hi, comment: "Annotation on a voice slip cut short by a call or another app; argument is a mm:ss duration"))
            case .segment: onAnnotate?(id, String(localized: "Saved 60 min · continued", table: "Core", bundle: .main.hi, locale: .hi, comment: "Annotation when a 60-minute recording segment was saved and a new one started"))
            case .user: break
            }
            if continuing { try beginSegment(first: false) }
            let annotate = onAnnotate
            Task { await Self.transcribe(item, vault: vault, liveText: liveFinal, onFinished: onFinished, onAnnotate: annotate) }
        } catch {
            log.error("save voice failed: \(error)")
            if continuing { teardown() }
            onSaveFailed?(id)
            onChange?()
        }
    }

    static func clock(_ t: TimeInterval) -> String {
        let s = Int(t.rounded()); return String(format: "%02d:%02d", s / 60, s % 60)
    }

    // MARK: 转写（保存之后）

    /// 转写并回写。失败 → status=.failed（流里 RETRY，音频保留）；静音 → ready 无正文。
    /// `liveText`：实时定稿全文（覆盖完整时直接用，省一次整文件转写）；否则整文件转写（同一份词表）。
    /// 后处理（§11.5）：本地模糊纠错常开；原文留在 `contentText`，纠错后的写进 `userText`，所以「Undo」= 把 `userText` 还原成 `contentText`。
    @discardableResult
    static func transcribe(_ item: MemoryItem, vault: Vault, liveText: String? = nil, onFinished: ((MemoryItem) -> Void)?,
                           onAnnotate: ((String, String) -> Void)? = nil) async -> Bool {
        guard let asset = item.assets.first(where: { $0.role == .original }) else { return false }
        let url = vault.url(for: asset)
        var item = item
        do {
            let raw: String
            if let liveText, !liveText.isEmpty { raw = liveText } else { raw = try await Transcriber.transcribe(url: url) }
            if let latest = try vault.get(id: item.id) { item = latest }
            if !raw.isEmpty {
                let hadUserEdit = item.userText != nil
                var text = raw
                var fixes: [FuzzyFix.Fix] = []
                if !hadUserEdit {
                    let r = FuzzyFix.apply(raw, vocabulary: LexiconStore.shared.terms, isDictionaryWord: { SpeechDictionary.isWord($0) })
                    text = r.text; fixes = r.fixes
                    if let smart = await smartFixer?(text), !smart.isEmpty {
                        text = SmartFixPolicy.apply(smart, to: text); fixes += smart
                    }
                }
                item.contentText = raw
                if !hadUserEdit { item.userText = text }     // 用户自己说的话：可作为指令来源；已有 userText（用户改过）不覆盖
                item.title = Titler.title(for: item)
                item.status = .captured      // 交给批注任务生成更好的标题
                if !fixes.isEmpty {
                    let n = fixes.count
                    onAnnotate?(item.id, n == 1 ? V3.composer("fix.one") : V3.format("fix.many", .composer, n))
                }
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
        _ = await Self.transcribe(item, vault: vault, onFinished: onFinished, onAnnotate: onAnnotate)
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
            m.title = String(localized: "Voice \(Int(dur.rounded())) sec", bundle: .main.hi, locale: .hi, comment: "Default title of a voice memory; argument is duration in seconds")
            try? vault.upsert(m)
            try? vault.setDuration(dur, for: m.id)
            onFinished?(m)
            onAnnotate?(m.id, String(localized: "Interrupted · saved first \(Self.clock(dur))", table: "Core", bundle: .main.hi, locale: .hi, comment: "Annotation on a voice slip cut short by a call or another app; argument is a mm:ss duration"))
            _ = await Self.transcribe(m, vault: vault, onFinished: onFinished, onAnnotate: onAnnotate)
            n += 1
        }
        return n
    }

    // MARK: 分段 / 打断 / 路由变化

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

    /// 耳机拔插 / 蓝牙 HFP 16k <-> 48k：输入格式变了 -> 重装 tap、重建转换器；分析器不动。
    private func installConfigObserver(_ engine: AVAudioEngine) {
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.routeChanged() }
        }
    }

    private func routeChanged() {
        guard isRecording, let engine, let pipe = pipeline else { return }
        let f = engine.inputNode.outputFormat(forBus: 0)
        guard f.sampleRate > 0, f.channelCount > 0 else { Task { await finish(reason: .interrupted) }; return }
        engine.inputNode.removeTap(onBus: 0)
        pipe.rebuild(input: f)
        let tap: @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void = { buf, _ in pipe.handle(buf) }
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: f, block: tap)
        if !engine.isRunning { engine.prepare(); do { try engine.start() } catch { Task { await finish(reason: .interrupted) } } }
    }
}

#if DEBUG
// MARK: - 调试：不开引擎的「假录音」（模拟器没有麦克风输入；`-HiScene recording-*` 与 `-HiLiveScript` 用）

extension VoiceRecorder {
    /// 进入录音态（不碰引擎 / 文件 / 记忆库）。`elapsed` = 已录时长。
    func debugSimulate(locked: Bool, elapsed: TimeInterval, language: SpeechLanguage, live: LiveStatus = .running) {
        isFake = true
        isRecording = true; isLocked = locked
        startedAt = Date().addingTimeInterval(-elapsed)
        currentID = "debug-recording"
        recordingLanguage = language
        liveStatus = live
        level = 0.55
    }
    func debugFeed(_ t: StableText) { liveText = t }

    /// `-HiFakeMic`: the real permission prompt and the real voice memory, but no audio engine. The CI simulator is driven over
    /// SSH, where macOS never grants the Simulator the Mac's microphone: `AVAudioEngine.inputNode` then aborts the app inside
    /// AURemoteIO (RPC timeout), so VoiceUITests use this. Real audio is checked on the phone (round 5 device checks).
    static var fakeMic: Bool { fakeMicOverride ?? ProcessInfo.processInfo.arguments.contains("-HiFakeMic") }
    /// Unit tests turn the fake mic on without launch arguments.
    nonisolated(unsafe) static var fakeMicOverride: Bool?
    /// `-HiFakeFinalize <seconds>` (or unit tests): how long the fake stop keeps recording while it "finalizes".
    nonisolated(unsafe) static var fakeFinalizeOverride: Double?
    static var fakeFinalize: Double? {
        if let o = fakeFinalizeOverride { return o }
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-HiFakeFinalize"), i + 1 < a.count else { return nil }
        return Double(a[i + 1])
    }
    /// Unit tests: a fake recording without the permission prompt.
    func debugStartFake(entry: MemoryItem.Entry, vault: Vault) throws {
        guard !isRecording else { return }
        self.vault = vault; self.entry = entry; isLocked = true
        try fakeStart()
    }

    fileprivate func fakeStart() throws {
        guard let vault else { throw RecError.startFailed }
        var item = MemoryItem(kind: .voice, capturedAt: Date(), entry: entry, status: .processing)
        item.title = String(localized: "Voice", bundle: .main.hi, locale: .hi, comment: "Default title of a voice memory while recording")
        try vault.upsert(item)
        isFake = true
        currentID = item.id
        startedAt = Date()
        isRecording = true
        recordingLanguage = SpeechLanguage.current
        liveText = StableText()
        liveStatus = .running
        level = 0
        log.info("voice recording started (fake mic) entry=\(self.entry.rawValue)")
        onChange?()
        if let script = Self.fakeSpeech { playFakeSpeech(script) }
    }

    /// `-HiFakeSpeech "<words>|<pause s>|<words>…"` (round 7): the fake mic "speaks" — the live words grow at a speaking pace
    /// (English a word per 180 ms, Chinese a character per 120 ms) with a speaking level, then the level drops for each pause. A
    /// leading empty segment is a pause before the first word. Drives the end of the utterance in VoiceUITests and the screenshots.
    static var fakeSpeech: String? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-HiFakeSpeech"), i + 1 < a.count else { return nil }
        return a[i + 1]
    }

    fileprivate func playFakeSpeech(_ script: String) {
        let parts = script.components(separatedBy: "|")
        fakeSpeechTask?.cancel()
        fakeSpeechTask = Task { [weak self] in
            var said = ""
            for (i, part) in parts.enumerated() {
                if i % 2 == 1 {
                    self?.level = 0.02
                    try? await Task.sleep(for: .seconds(Double(part.trimmingCharacters(in: .whitespaces)) ?? 1))
                    continue
                }
                let english = part.contains(" ")
                let units = english ? part.split(separator: " ").map(String.init) : part.map(String.init)
                let base = said.isEmpty ? "" : said + (english ? " " : "")
                for k in units.indices {
                    guard !Task.isCancelled, let self, self.isRecording else { return }
                    self.level = k % 2 == 0 ? 0.6 : 0.45
                    said = base + units.prefix(k + 1).joined(separator: english ? " " : "")
                    var st = StableText()
                    _ = st.volatile(said)
                    self.liveText = st
                    try? await Task.sleep(for: .milliseconds(english ? 180 : 120))
                }
                self?.level = 0.02
            }
        }
    }
    func debugSetLevel(_ l: Float) { level = l }
    func debugSetLive(_ s: LiveStatus) { liveStatus = s }
}
#endif

/// 端侧语音转写：优先 SpeechAnalyzer（iOS 26+），语言模型按需下载。
enum Transcriber {
    static func transcribe(url: URL) async throws -> String {
        // UX v3 §10.5：转写语言取 `SpeechLanguage.current`（与界面语言解耦；默认由系统/键盘语言推断一次）；不支持则退到另一个。
        let preferZH = SpeechLanguage.current == .zhCN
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
        // 同一份词表（§11.3 / A.9）：整文件路径也带 contextualStrings。
        let terms = LexiconStore.shared.terms
        if !terms.isEmpty {
            let ctx = AnalysisContext()
            ctx.contextualStrings[.general] = terms
            try? await analyzer.setContext(ctx)
        }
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
