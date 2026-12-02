import AVFoundation
import HiCore
import Observation
import Speech

/// UX v3 §11：实时端侧转写（`SpeechTranscriber` + `.volatileResults`）。**只是视图**：音频文件由 `TapPipeline` 照写，
/// 这里出任何错都不会影响录音；停止后由 `VoiceRecorder` 决定用实时文本还是回退整文件转写。
/// 代码参考 docs/design/ux-v3/03-speech-and-language.md A.3，按 §11.1 调整：continuation 在停喂时 `finish()`；
/// 换语言先备好新的、再切 sink、再收尾旧的（音频无缺口）。
@MainActor
final class LiveSpeech {
    enum Failure: Error { case unsupportedLocale, assetsMissing, noAudioFormat }

    /// 已预热的分析器（`prepareToAnalyze` 完成）。
    struct Prepared {
        let transcriber: SpeechTranscriber
        let analyzer: SpeechAnalyzer
        let format: AVAudioFormat
        let language: SpeechLanguage
    }

    // MARK: 预热（mic touch-down 就调；之后手指抬起 / 280 ms 判定期间模型已在加载）

    private static var warm: (language: SpeechLanguage, task: Task<Prepared, Error>)?

    static func warmUp(_ language: SpeechLanguage) {
        if let w = warm, w.language == language { return }
        cancelWarmUp()
        warm = (language, Task { try await prepare(language) })
    }

    static func cancelWarmUp() {
        guard let w = warm else { return }
        warm = nil
        Task { if let p = try? await w.task.value { await p.analyzer.cancelAndFinishNow() } }
    }

    /// 取（或现做）一个已准备好的分析器。
    static func takePrepared(_ language: SpeechLanguage) async throws -> Prepared {
        if let w = warm, w.language == language {
            warm = nil
            return try await w.task.value
        }
        cancelWarmUp()
        return try await prepare(language)
    }

    /// 语言资产没装好就**不在录音里下载**：后台下载、本次录音走整文件转写（§10.5）。
    static func prepare(_ language: SpeechLanguage) async throws -> Prepared {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.locale) else { throw Failure.unsupportedLocale }
        let t = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults],
                                  attributeOptions: [.audioTimeRange, .transcriptionConfidence])
        guard await AssetInventory.status(forModules: [t]) == .installed else {
            SpeechAssets.shared.ensure(language)
            throw Failure.assetsMissing
        }
        guard let fmt = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t]) else { throw Failure.noAudioFormat }
        let a = SpeechAnalyzer(modules: [t], options: .init(priority: .userInitiated, modelRetention: .lingering))
        try await a.prepareToAnalyze(in: fmt)
        return Prepared(transcriber: t, analyzer: a, format: fmt, language: language)
    }

    // MARK: 一次录音的实时会话

    private(set) var stable = StableText()
    private(set) var language: SpeechLanguage
    private(set) var failed = false
    /// 开头有音频丢失（backlog 溢出）：停止后应走整文件转写。
    private(set) var incomplete = false
    var onUpdate: (@MainActor () -> Void)?
    var onFailure: (@MainActor () -> Void)?

    private let pipeline: TapPipeline
    private var current: Prepared?
    private var resultsTask: Task<Void, Never>?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var generation = 0

    init(pipeline: TapPipeline, language: SpeechLanguage) {
        self.pipeline = pipeline
        self.language = language
    }

    /// 先开 results 任务、再 start（避免漏掉最早的结果）；然后把 pipeline 的分析器出口接上（补喂 backlog）。
    func begin(_ p: Prepared, terms: [String]) async throws {
        generation += 1
        let gen = generation
        current = p
        language = p.language
        let ctx = AnalysisContext()
        ctx.contextualStrings[.general] = terms
        try await p.analyzer.setContext(ctx)
        let (stream, cont) = AsyncStream.makeStream(of: AnalyzerInput.self)
        continuation = cont
        resultsTask = makeResultsTask(p.transcriber, generation: gen)
        try await p.analyzer.start(inputSequence: stream)
        incomplete = pipeline.attachAnalyzer(format: p.format) { b in cont.yield(AnalyzerInput(buffer: b.pcm)) }
    }

    private func makeResultsTask(_ t: SpeechTranscriber, generation gen: Int) -> Task<Void, Never> {
        Task { [weak self] in
            do {
                for try await r in t.results {
                    let text = String(r.text.characters)
                    self?.apply(text: text, isFinal: r.isFinal, generation: gen)
                }
            } catch {
                self?.liveFailed(generation: gen, error: error)
            }
        }
    }

    private func apply(text: String, isFinal: Bool, generation gen: Int) {
        if isFinal { stable.final(text) }
        else if gen == generation { stable.volatile(text) }     // 旧分析器收尾时的易变结果丢弃
        onUpdate?()
    }

    private func liveFailed(generation gen: Int, error: Error) {
        guard gen == generation, !failed else { return }
        failed = true
        log.error("live transcription failed: \(error)")
        pipeline.detachAnalyzer()
        onFailure?()
    }

    /// `中 / EN` 一键：先备好新的（旧的继续喂），再切 sink，最后收尾旧的；committed 文本衔接。
    func switchLanguage(to new: SpeechLanguage, terms: [String]) async throws {
        guard new != language, !failed, let old = current else { return }
        let prepared = try await Self.prepare(new)
        let oldTask = resultsTask, oldCont = continuation
        generation += 1
        let gen = generation
        current = prepared
        language = new
        let ctx = AnalysisContext()
        ctx.contextualStrings[.general] = terms
        try await prepared.analyzer.setContext(ctx)
        let (stream, cont) = AsyncStream.makeStream(of: AnalyzerInput.self)
        continuation = cont
        resultsTask = makeResultsTask(prepared.transcriber, generation: gen)
        try await prepared.analyzer.start(inputSequence: stream)
        _ = pipeline.attachAnalyzer(format: prepared.format) { b in cont.yield(AnalyzerInput(buffer: b.pcm)) }   // 新的立刻接上音频
        oldCont?.finish()
        try? await old.analyzer.finalizeAndFinishThroughEndOfInput()
        await oldTask?.value
    }

    /// 刷新词表（录音中也可以）。
    func refreshTerms(_ terms: [String]) async {
        guard let p = current, !failed else { return }
        let ctx = AnalysisContext()
        ctx.contextualStrings[.general] = terms
        try? await p.analyzer.setContext(ctx)
    }

    /// 结束：停喂 -> 收尾（finalize）或取消。返回已确认全文。
    @discardableResult
    func end(finalize: Bool) async -> String {
        pipeline.detachAnalyzer()
        continuation?.finish(); continuation = nil
        if let a = current?.analyzer {
            if finalize, !failed { try? await a.finalizeAndFinishThroughEndOfInput() }
            else { await a.cancelAndFinishNow() }
        }
        await resultsTask?.value
        resultsTask = nil
        current = nil
        stable.commitAll()
        onUpdate?()
        return stable.committed
    }
}

// MARK: - 语言资产

/// 识别语言的资产状态（`中 / EN` 芯片据此禁用没装好的语言并显示 `Downloading...`）。从不在录音中途下载。
@MainActor @Observable
final class SpeechAssets {
    static let shared = SpeechAssets()
    enum State: Equatable { case unknown, installed, missing, downloading }
    private(set) var states: [SpeechLanguage: State] = [:]
    @ObservationIgnored private var tasks: [SpeechLanguage: Task<Void, Never>] = [:]

    func state(_ l: SpeechLanguage) -> State { states[l] ?? .unknown }
    /// 未知时按可用处理（模拟器没有语音资产时不要把芯片锁死）。
    func isUsable(_ l: SpeechLanguage) -> Bool { state(l) != .missing && state(l) != .downloading }

    func refresh() async {
        for l in SpeechLanguage.allCases where states[l] != .downloading {
            guard let loc = await SpeechTranscriber.supportedLocale(equivalentTo: l.locale) else { states[l] = .missing; continue }
            let t = SpeechTranscriber(locale: loc, preset: .transcription)
            states[l] = await AssetInventory.status(forModules: [t]) == .installed ? .installed : .missing
        }
    }

    func ensure(_ l: SpeechLanguage) {
        guard tasks[l] == nil, state(l) != .installed else { return }
        states[l] = .downloading
        tasks[l] = Task {
            defer { tasks[l] = nil }
            do {
                guard let loc = await SpeechTranscriber.supportedLocale(equivalentTo: l.locale) else { states[l] = .missing; return }
                let t = SpeechTranscriber(locale: loc, preset: .transcription)
                if let req = try await AssetInventory.assetInstallationRequest(supporting: [t]) { try await req.downloadAndInstall() }
                states[l] = .installed
            } catch {
                log.error("speech asset download failed: \(error)")
                states[l] = .missing
            }
        }
    }
}
