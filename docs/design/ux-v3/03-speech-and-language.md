# UX v3 / 03 — 实时端侧转写 与 App 语言（调研 + 方案）

日期 2026-12-02。范围：只调研 + 写方案，未改代码、未构建。
SDK 依据：Mac 上 Xcode 27.2（27B52）iPhoneOS SDK 的 `arm64e-apple-ios.swiftinterface`（Speech、Foundation、SwiftUICore）。下文「签名」均原样摘自这些文件。
工程现状：`project.yml` deploymentTarget iOS 26.0、`developmentLanguage: en`、`CFBundleLocalizations: [en, zh-Hans]`、`UIBackgroundModes: [audio, screen-capture]`；真机 iOS 27.0.1。
标注约定：**[SDK]** = 在接口文件里核对过；**[实测待验]** = 来自经验/文档记忆，SDK 接口里看不出，需要真机验证（列在文末「验证清单」）。

---

## 0. 结论速览

| 题 | 结论 |
|---|---|
| A 实时转写 | 用 `AVAudioEngine` tap 取代 `AVAudioRecorder`：同一个 tap 里 (1) 写文件 (2) 算电平 (3) 转成 `bestAvailableAudioFormat` 后 `yield(AnalyzerInput)` 进 `AsyncStream`，喂给 `SpeechAnalyzer.start(inputSequence:)`。`SpeechTranscriber` 开 `.volatileResults`，UI 用「已确认 + 稳定 + 易变」三档墨色显示。 |
| 保存先于理解 | 实时转写只是「视图」；音频文件永远照写。实时失败 → 录音不受影响，停止后走原来的整文件转写。 |
| 中英混说 | **SDK 里没有语言自动识别**（只有 `SpeechDetector` = 有没有人声）。推荐：单转写器 + 用户选定语言（默认由系统/键盘语言推断，主人这类用户落在 zh-CN）+ 录音条上一键 `中/EN` 切换（切换 = 换一个新 analyzer 接着喂同一路音频）。不跑双转写器。 |
| 专有名词 | 三层：①`AnalysisContext.contextualStrings[.general]` 词表（来自记忆里的拉丁词）→ ②本地模糊纠错（编辑距离 + 置信度，零成本）→ ③仅在仍可疑时，把「可疑片段 + 少量词表」脱敏后发 LLM，返回 `{from,to}` 替换表而不是改写全文。 |
| B App 语言 | **不要写 `AppleLanguages`**（下次启动才生效，且会污染 `Locale.preferredLanguages`，直接破坏现有语音语言选择）。推荐「自管语言」：`AppLanguage` 存 App Group → 取 `.lproj` 子 Bundle 做查表（`String(localized:bundle:locale:)`）+ 根视图 `.environment(\.locale, …)`。即时切换、无需重启、Widget/Share/Intent/Live Activity 共用一份。系统弹窗（权限文案）与 App Shortcuts 短语仍跟系统语言，这是平台限制。 |

---

## A. 录音时实时转写

### A.1 SDK 事实（Speech.framework，iOS 26+，括号内为 27 新增）

```swift
// AnalyzerInput  (anyAppleOS 26)
public struct AnalyzerInput : Sendable {
  public init(buffer: AVAudioPCMBuffer)
  public init(buffer: AVAudioPCMBuffer, bufferStartTime: CMTime?)
  public init(buffer: CMReadySampleBuffer<CMReadOnlyDataBlockBuffer>)   // 27
  public let bufferStartTime: CMTime?
  public let bufferDuration: CMTime      // 27
  public let bufferFormat: AVAudioFormat // 27
}

// SpeechAnalyzer (actor)
public convenience init(modules: [any SpeechModule], options: SpeechAnalyzer.Options? = nil)
public convenience init<S>(inputSequence: S, modules: [any SpeechModule], options: SpeechAnalyzer.Options? = nil,
    analysisContext: AnalysisContext = .init(),
    volatileRangeChangedHandler: sending ((CMTimeRange, Bool, Bool) -> Void)? = nil) where S: Sendable & AsyncSequence, S.Element == AnalyzerInput
func prepareToAnalyze(in audioFormat: AVAudioFormat?) async throws
func prepareToAnalyze(in audioFormat: AVAudioFormat?, withProgressReadyHandler: sending ((Progress) -> Void)?) async throws
func start<S>(inputSequence: S) async throws          // 同上约束
func analyzeSequence<S>(_ inputSequence: S) async throws -> CMTime?
func finalize(through: CMTime?) async throws
func finalizeAndFinishThroughEndOfInput() async throws
func finalizeAndFinish(through: CMTime) async throws
func finish(after: CMTime) async throws
func cancelAnalysis(before: CMTime)
func cancelAndFinishNow() async
var volatileRange: CMTimeRange? { get }
func setContext(_ newContext: AnalysisContext) async throws
func setModules(_ newModules: [any SpeechModule]) async throws
static func bestAvailableAudioFormat(compatibleWith modules: [any SpeechModule]) async -> AVAudioFormat?
static func bestAvailableAudioFormat(compatibleWith modules: [any SpeechModule], considering naturalFormat: AVAudioFormat?) async -> AVAudioFormat?

// SpeechAnalyzer.Options
init(priority: TaskPriority, modelRetention: ModelRetention)                       // ModelRetention: .whileInUse / .lingering / .processLifetime
init(priority: TaskPriority, modelRetention: ModelRetention, ignoresResourceLimits: Bool)  // 27

// SpeechTranscriber
convenience init(locale: Locale, preset: Preset)
convenience init(locale: Locale, transcriptionOptions: Set<TranscriptionOption>,
                 reportingOptions: Set<ReportingOption>, attributeOptions: Set<ResultAttributeOption>)
enum TranscriptionOption { case etiquetteReplacements }
enum ReportingOption { case volatileResults, alternativeTranscriptions, fastResults }
enum ResultAttributeOption { case audioTimeRange, transcriptionConfidence }
static var supportedLocales: [Locale] { get async }
static var installedLocales: [Locale] { get async }
static func supportedLocale(equivalentTo: Locale) async -> Locale?
var results: some Sendable & AsyncSequence<SpeechTranscriber.Result, any Error>
struct Result { let range: CMTimeRange; let resultsFinalizationTime: CMTime; var text: AttributedString; let alternatives: [AttributedString] }
// SpeechModuleResult 扩展：var isFinal: Bool
// AttributeScopes.SpeechAttributes: .transcriptionConfidence (Double), .audioTimeRange (CMTimeRange)
// Presets: .transcription / .transcriptionWithAlternatives / .timeIndexedTranscriptionWithAlternatives
//          / .progressiveTranscription / .timeIndexedProgressiveTranscription

// AnalysisContext
final class AnalysisContext : Sendable {
  var contextualStrings: [ContextualStringsTag: [String]]   // 只公开了 .general；ContextualStringsTag(_ rawValue:) 可自造
  var userData: [UserDataTag: any Sendable]
}

// AssetInventory
static var maximumReservedLocales: Int; static var reservedLocales: [Locale] { get async }
static func reserve(locale: Locale) async throws -> Bool ; static func release(reservedLocale:) async -> Bool
static func status(forModules: [any SpeechModule]) async -> Status   // .unsupported < .downloading < .supported < .installed
static func assetInstallationRequest(supporting: [any SpeechModule]) async throws -> AssetInstallationRequest?

// SpeechDetector (VAD，不是语言识别)
init(detectionOptions: DetectionOptions(sensitivityLevel: .low/.medium/.high), reportResults: Bool)
Result { range, resultsFinalizationTime, speechDetected: Bool }

// iOS 27 新增的便利件（我们 deployment 是 26，用 #available 包起来，基线自己写转换器）
final class AnalyzerInputConverter {
  static func converter(compatibleWith: [any SpeechModule]) async throws -> AnalyzerInputConverter
  init(analyzerFormat: AVAudioFormat, configurationHandler: ((AVAudioConverter) -> Void)? = nil)
  func convert(_ buffer: AVAudioBuffer, at audioTime: AVAudioTime?) throws -> [AnalyzerInput]
  func flush() throws -> [AnalyzerInput]
}
final class CaptureInputSequenceProvider { … analyzerInputs: AsyncSequence<AnalyzerInput> }   // 27，AVCaptureSession 路线，我们不用
```

另：`DictationTranscriber`（老引擎）才有 `ContentHint.customizedLanguage(modelConfiguration: SFSpeechLanguageModel.Configuration)`，配合 `SFCustomLanguageModelData`（`PhraseCount`、`CustomPronunciation(grapheme:phonemes:)`、`export(to:)`）做自定义语言模型。`SpeechTranscriber` 只有 `AnalysisContext.contextualStrings` 这一个定制口。

**没有语言识别 API**：对整份接口 grep `detect|language` 只命中 `SpeechDetector`（人声检测）与 `SFSpeechLanguageModel`（自定义语言模型）。

### A.2 数据流

```
AVAudioEngine.inputNode ──tap(4096 帧 ≈85ms@48k)──► TapPipeline（音频线程，串行）
                                                       ├─► 电平 RMS ──► VoiceRecorder.level / levelSinks
                                                       ├─► AVAudioConverter → 文件格式(16k 单声道 Float32) ──► AVAudioFile.write（AAC/CAF）
                                                       └─► AVAudioConverter → analyzerFormat ──► AsyncStream<AnalyzerInput>.Continuation.yield
                                                                                                     │
                                          SpeechAnalyzer.start(inputSequence:) ◄─────────────────────┘
                                          SpeechTranscriber.results ──► LiveTranscript（committed / volatile）──► 输入行大字 / Live Activity(2s 合并)
```

要点：
- `bestAvailableAudioFormat(compatibleWith:considering: inputFormat)` 在运行时问，不要写死 16k/Int16。
- 文件与分析器各一个 `AVAudioConverter`（两个目标格式可能不同）。tap 回调是串行的，converter 只在该线程用，不加锁。
- 不要在 tap 里 `await`/阻塞。写文件（`AVAudioFile.write`）在 tap 线程同步做可以（小块、AAC 编码轻），若测出掉帧再挪到专用串行队列。
- `AnalyzerInput` 是 `Sendable`，转换完直接在 tap 线程 `yield`；`AVAudioPCMBuffer` 不是 `Sendable`，永远不要跨并发域传原始 buffer。
- 不给 `bufferStartTime`：分析器按到达顺序视为连续音频，时间轴从 0 起（与文件时间对齐，`audioTimeRange` 可直接用于回放定位）。需要补静音/断点时才传。
- 来电/路由变化：`AVAudioEngineConfigurationChange` 时 inputFormat 可能变（耳机拔插、蓝牙 HFP 16k↔48k）→ 重建 tap 与两个 converter，**analyzer 不动**（它的格式是 analyzerFormat，与输入无关）。`AVAudioSession.interruptionNotification .began` 维持现有逻辑：保存已录部分并批注。

### A.3 代码草图（针对上面的签名，Swift 6）

```swift
import AVFoundation
import Speech
import os

// MARK: 音频线程侧：一个 tap，三个出口

final class TapPipeline: @unchecked Sendable {       // 只在 tap 串行回调里被写；contin 用锁保护以便切换语言
    let fileFormat: AVAudioFormat
    private let file: AVAudioFile
    private var toFile: AVAudioConverter?
    private var toAnalyzer: AVAudioConverter?
    private let analyzerFormat: AVAudioFormat
    private let sink = OSAllocatedUnfairLock<AsyncStream<AnalyzerInput>.Continuation?>(initialState: nil)
    var onLevel: (@Sendable (Float) -> Void)?

    init(input: AVAudioFormat, file: AVAudioFile, analyzerFormat: AVAudioFormat) {
        self.file = file
        self.fileFormat = file.processingFormat
        self.analyzerFormat = analyzerFormat
        rebuild(input: input)
    }

    func rebuild(input: AVAudioFormat) {              // 路由变化后调用
        toFile = AVAudioConverter(from: input, to: fileFormat)
        toAnalyzer = AVAudioConverter(from: input, to: analyzerFormat)
    }

    func setSink(_ c: AsyncStream<AnalyzerInput>.Continuation?) { sink.withLock { $0 = c } }

    func handle(_ buf: AVAudioPCMBuffer) {
        onLevel?(Self.level(buf))
        if let c = toFile, let out = Self.convert(buf, c, to: fileFormat) {
            do { try file.write(from: out) } catch { /* 记日志，不要打断录音 */ }
        }
        if let cont = sink.withLock({ $0 }), let c = toAnalyzer, let out = Self.convert(buf, c, to: analyzerFormat) {
            cont.yield(AnalyzerInput(buffer: out))
        }
    }

    static func level(_ b: AVAudioPCMBuffer) -> Float {          // 与现有 0…1 标度一致：rms*3.2 近似
        guard let ch = b.floatChannelData?[0], b.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(b.frameLength) { sum += ch[i] * ch[i] }
        let rms = (sum / Float(b.frameLength)).squareRoot()
        return max(0, min(1, rms * 3.2 * 4))                      // 4 为经验系数，与旧 meter 对齐后微调
    }

    static func convert(_ buf: AVAudioPCMBuffer, _ conv: AVAudioConverter, to fmt: AVAudioFormat) -> AVAudioPCMBuffer? {
        let ratio = fmt.sampleRate / buf.format.sampleRate
        let cap = AVAudioFrameCount((Double(buf.frameLength) * ratio).rounded(.up)) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: cap) else { return nil }
        nonisolated(unsafe) var supplied = false
        var err: NSError?
        let st = conv.convert(to: out, error: &err) { _, status in
            if supplied { status.pointee = .noDataNow; return nil }
            supplied = true; status.pointee = .haveData; return buf
        }
        return (st == .error || out.frameLength == 0) ? nil : out
    }
}
```

```swift
// MARK: 会话：analyzer 生命周期

@MainActor
final class LiveSpeech {
    struct Snapshot: Sendable { var committed: String; var volatile: String }   // 供 UI
    var onUpdate: (@MainActor (Snapshot) -> Void)?

    private(set) var locale: Locale
    private var transcriber: SpeechTranscriber?
    private var analyzer: SpeechAnalyzer?
    private var resultsTask: Task<Void, Never>?
    private var committed = ""            // 已落定的前序段（含换语言前的段）
    private var segmentFinal = ""         // 当前 analyzer 已 final 的文本
    private var volatile = ""
    let pipeline: TapPipeline?            // 在 VoiceRecorder 里创建，这里只借用 setSink

    // 1) 预热：按下 mic 的 touch-down 就调（再等手指抬起/锁定，往往已准备好 → 首字更快）
    static func prepare(locale: Locale, inputFormat: AVAudioFormat?) async throws
        -> (SpeechTranscriber, SpeechAnalyzer, AVAudioFormat)
    {
        let t = SpeechTranscriber(locale: locale,
                                  transcriptionOptions: [],
                                  reportingOptions: [.volatileResults],        // 要更低延迟再加 .fastResults
                                  attributeOptions: [.audioTimeRange, .transcriptionConfidence])
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [t]) {
            try await req.downloadAndInstall()                                  // 国行 zh_CN 已内置，通常不触发
        }
        guard let fmt = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t], considering: inputFormat) else {
            throw SFSpeechError(.unexpectedAudioFormat)
        }
        let a = SpeechAnalyzer(modules: [t], options: .init(priority: .userInitiated, modelRetention: .lingering))
        try await a.prepareToAnalyze(in: fmt)
        return (t, a, fmt)
    }

    // 2) 开始消费：先开 results 任务，再 start（避免漏掉最早的结果）
    func begin(transcriber t: SpeechTranscriber, analyzer a: SpeechAnalyzer, terms: [String]) async throws {
        transcriber = t; analyzer = a
        let ctx = AnalysisContext()
        ctx.contextualStrings[.general] = terms                                  // 见 A.5
        try await a.setContext(ctx)
        let (stream, cont) = AsyncStream.makeStream(of: AnalyzerInput.self)       // 默认 .unbounded：宁可占内存也不丢音频
        pipeline?.setSink(cont)
        resultsTask = Task { [weak self] in
            do {
                for try await r in t.results {
                    let text = String(r.text.characters)
                    await self?.apply(text: text, isFinal: r.isFinal)
                }
            } catch { await self?.liveFailed(error) }
        }
        try await a.start(inputSequence: stream)
    }

    private func apply(text: String, isFinal: Bool) {
        if isFinal { segmentFinal += text; volatile = "" } else { volatile = text }
        onUpdate?(.init(committed: committed + segmentFinal, volatile: volatile))
    }

    private func liveFailed(_ e: Error) { /* 标记 liveFailed；录音继续；停止后走整文件转写 */ }

    // 3) 换语言（`中/EN` 一键）：停喂旧 analyzer → 收尾 → 新 analyzer 接同一路音频
    func switchLocale(to new: Locale, inputFormat: AVAudioFormat?, terms: [String]) async throws {
        let (t, a, _) = try await Self.prepare(locale: new, inputFormat: inputFormat)  // 先备好新的，旧的继续喂，切换无缺口
        try await end(finalize: true)
        committed += segmentFinal + volatile; segmentFinal = ""; volatile = ""
        locale = new
        try await begin(transcriber: t, analyzer: a, terms: terms)
    }

    // 4) 结束 / 取消
    func end(finalize: Bool) async throws {
        pipeline?.setSink(nil)                         // 停喂；continuation 随之 finish
        if finalize { try await analyzer?.finalizeAndFinishThroughEndOfInput() }
        else { await analyzer?.cancelAndFinishNow() }
        await resultsTask?.value
        resultsTask = nil; analyzer = nil; transcriber = nil
    }
    var fullText: String { committed + segmentFinal + volatile }
    init(locale: Locale, pipeline: TapPipeline?) { self.locale = locale; self.pipeline = pipeline }
}
```
> `setSink(nil)` 丢掉 continuation 引用后需显式 `cont.finish()` 才会让序列结束；落地时在 `setSink` 里把旧 continuation `finish()` 掉（上面草图省略）。

引擎侧（替换 `AVAudioRecorder`）：

```swift
let engine = AVAudioEngine()
let inFmt = engine.inputNode.outputFormat(forBus: 0)
let fileURL = Self.recordingDirectory(vault).appendingPathComponent("\(item.id).caf")
let file = try AVAudioFile(forWriting: fileURL,
    settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16_000,
               AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000],
    commonFormat: .pcmFormatFloat32, interleaved: false)           // 与现有文件格式一致（AAC in CAF, 16k mono）
let (t, a, aFmt) = try await LiveSpeech.prepare(locale: loc, inputFormat: inFmt)
let pipe = TapPipeline(input: inFmt, file: file, analyzerFormat: aFmt)
pipe.onLevel = { [weak self] lv in Task { @MainActor in self?.pushLevel(lv) } }   // ~12Hz(4096@48k)；旧版 20Hz，足够
engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: inFmt) { buf, _ in pipe.handle(buf) }
engine.prepare(); try engine.start()
```
`AVAudioSession` 保持现有 `.playAndRecord / .spokenAudio`；**不要**开 voice processing（会改格式、削弱远场、增加延迟）。

停止顺序：`removeTap` → `engine.stop()` → `LiveSpeech.end(finalize: true)`（通常 <1s）→ `file = nil`（CAF 收尾）→ 现有 `vault.importFile`。录音时长改用 `file.length / file.processingFormat.sampleRate`（`AVAudioRecorder.currentTime` 没了）。

### A.4 volatile vs finalized，以及大字里如何「平静」地显示

语义 [SDK + 实测待验]：
- `SpeechModuleResult.isFinal`、`resultsFinalizationTime`：时间 ≤ 该值的结果都已定稿。
- 开了 `.volatileResults`：同一段音频先给若干次易变结果（后一次**整体替换**前一次），之后给一次 final，并开始下一段易变。所以状态机只要两个槽：`committed += final.text`，`volatile = 最新易变`。`volatileRangeChangedHandler`/`volatileRange` 可用来交叉检查。
- 中文无空格，英文 final 往往带尾随空格：直接拼接（现有 `out += String(r.text.characters)` 已经证明可行）。

直接渲染 `committed + volatile` 会抖：易变假设会回退/改字，行尾换行重排。做法（零装饰，纯排版与节奏）：

1. **三档墨色**（都在现有灰阶 token 内）：`committed` = 主墨；易变里「跨两次更新都没变的前缀」`firm` = 主墨 60%；其余尾巴 `tail` = 主墨 35%。没有颜色、没有下划线、没有动画光标。
2. **只增不缩**：新易变文本若是旧显示的真前缀（假设在尾部撤回），忽略这次更新，直到 final 到来或出现真正的新内容。
3. **节流**：UI 最多 ~8 Hz 刷新（120ms 合并）；Live Activity 只推 `committed + firm`，沿用 `LiveActivityBridge.updateTranscript` 的 2 秒合并。
4. **动画**：不对逐字做动画（会引起整行重排）。段落落定时（final 到来）用 `Motion` 里最快一档做 opacity 过渡；Reduce Motion 下直接替换。
5. **滚动**：大字区域锚定底部，最后一行只增长；完成前不做 `.animation` 作用于布局。

```swift
struct StableText: Sendable {
    private(set) var committed = ""
    private(set) var shown = ""          // 当前易变的显示版本
    private(set) var firmCount = 0       // shown 中已稳定的字符数（Character）
    private var last = ""

    mutating func volatile(_ new: String) {
        if new.count < shown.count, shown.hasPrefix(new) { return }               // 尾部撤回：不缩
        let p = Self.commonPrefix(shown, new)                                      // 与上次显示的公共前缀
        firmCount = min(p, Self.commonPrefix(last, new))                           // 连续两次都一致才算 firm
        last = shown; shown = new
    }
    mutating func final(_ text: String) { committed += text; shown = ""; last = ""; firmCount = 0 }

    var firm: Substring { shown.prefix(firmCount) }
    var tail: Substring { shown.dropFirst(firmCount) }
    static func commonPrefix(_ a: String, _ b: String) -> Int {
        var n = 0; for (x, y) in zip(a, b) { if x != y { break }; n += 1 }; return n
    }
}
// SwiftUI：Text(committed) + Text(firm).foregroundStyle(ink.opacity(0.6)) + Text(tail).foregroundStyle(ink.opacity(0.35))
```

### A.5 延迟、资源、后台

| 项 | 预期 / 做法 |
|---|---|
| 易变首字延迟 | 经验值：英文 ~0.3–0.6s，中文略大 [实测待验]。`fastResults` 以准确度换更低延迟；先不开，实测后再定。用 `prepareToAnalyze` + 按下 mic 即预热，避免首次启动的模型加载拖延。 |
| final 延迟 | 随停顿/句子边界，通常 1–3s [实测待验]；停止时 `finalizeAndFinishThroughEndOfInput()` 把余量一次定稿。 |
| 吞吐 | 离线文件 ~13× 实时（`40-device-results.md`），实时流只占约 1/13 的算力占空比，A15 很宽裕。 |
| 内存 | 模型由系统服务托管，不计入 App 常驻（记忆自 WWDC25，**[实测待验]**）；App 侧只有 buffer：16k 单声道 Int16 ≈ 32KB/s，可忽略。`ModelRetention`：`.lingering` 让连续两次录音免重新加载；纯后台任务用 `.whileInUse`。 |
| 电量 | 额外耗电主要是转写模型 + 更长的 CPU 唤醒。缓解：UI ≤8Hz、LA ≤0.5Hz；**低电量模式 / 用户关闭「实时字幕」→ 只写文件，停止后一次性整文件转写**（`ProcessInfo.processInfo.isLowPowerModeEnabled`）。用 Instruments Energy Log 在 1 小时录音上测一次。 |
| 后台 | 已有 `UIBackgroundModes: audio` + 激活的 `.playAndRecord` 会话，进程在后台不被挂起，`AVAudioEngine` tap 与 Swift 任务继续跑；Live Activity `update` 在 App 存活时可发。**分析器能否在后台持续出结果**是 [实测待验] 项（`ignoresResourceLimits`(27) 与 `SFSpeechError.insufficientResources` 提示系统在资源紧张时可能拒绝/终止）。设计上不依赖它：后台出错 → 标记 `liveFailed`，录音照常，停止后补转写；回前台时 UI 直接读 `LiveSpeech.fullText`，不需要重放。 |
| 60 分钟分段 | 现有 `segmentLimit`：每段新建一个 analyzer 与一个文件，`committed` 衔接。 |
| 权限 | 现有 `NSSpeechRecognitionUsageDescription` 保留；`SpeechAnalyzer` 不走 `SFSpeechRecognizer` 授权流程（现有整文件转写已在真机无弹窗工作）[实测待验：新装机首次是否弹窗]。 |

**停止后用谁的文本**：若实时过程无错且 final 覆盖全部，直接用实时 final 文本（省一次 ~1/13 时长的整文件转写）；`liveFailed`、中途换过语言但想统一、或用户点「重新转写」才跑整文件。实时 final 与整文件结果同引擎同模型，质量等价 [实测待验：做 5 段真人录音 A/B]。

### A.6 自定义词表（contextualStrings）

- API：`ctx.contextualStrings[.general] = [String]`，经 `setContext` 或 `SpeechAnalyzer.init(... analysisContext:)` 传入；`setContext` 是 `async throws`，录音中也可再调（例如用户刚新建的标签）。
- **限制 SDK 未公开**：条数/长度/是否区分大小写都要实测。起步：≤100 条，每条 ≤30 字符，含中英混合短语（"KV Cache"）；用 50/100/300 三档对 `selftest-zh.m4a` 比较命中率与延迟，取拐点。
- 只有 `.general` 一个公开 tag；自造 `ContextualStringsTag("…")` 无文档意义，不用。
- 预期收益：把「KVcash」「egent」这类拉丁技术词拉回正确拼写。**contextualStrings 是否对 `SpeechTranscriber` 的 zh-CN 模型有效、幅度多大 = 实验 E1**（见文末），无效则退到 A.8 的纠错层或评估 `DictationTranscriber` + `SFCustomLanguageModelData`（需要音素，工作量大，列为备选 C 计划）。

#### 从用户记忆构建词表

原则：中文为主的文本里出现的拉丁词串，几乎一定是用户刻意说的术语；按**文档频次**（不是词频，防一篇长文霸榜）× 新近度打分；用户手动固定的词永远在榜。

```swift
import Foundation

enum Lexicon {
    struct Doc { var text: String; var date: Date }

    /// docs：最近 N 条记忆的 title/contentText/userText（取最近 ~500 条即可）；pinned：用户在设置里固定的词。
    static func terms(from docs: [Doc], pinned: [String] = [], limit: Int = 100, now: Date = .now) -> [String] {
        let latinRun = try! NSRegularExpression(
            pattern: #"[A-Za-z][A-Za-z0-9._+#-]*(?: [A-Za-z][A-Za-z0-9._+#-]*){0,3}"#)   // “KV Cache”“Claude Code”“iPhone 13”最多 4 词
        var score: [String: Double] = [:]
        var casing: [String: [String: Int]] = [:]
        for d in docs {
            let ns = d.text as NSString
            let cjk = d.text.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
            let mostlyCJK = Double(cjk) / Double(max(d.text.count, 1)) > 0.2
            let age = max(0, now.timeIntervalSince(d.date) / 86_400)
            let w = exp(-age / 60) + 0.2                                               // 60 天半衰
            var seen = Set<String>()
            for m in latinRun.matches(in: d.text, range: NSRange(location: 0, length: ns.length)) {
                let raw = ns.substring(with: m.range).trimmingCharacters(in: .whitespaces)
                guard raw.count >= 2, raw.count <= 30 else { continue }
                // 中文为主：任何拉丁串都算术语；英文为主：只收「长得像术语」的（驼峰/全大写/含数字或 .+#_-）
                guard mostlyCJK || looksTechnical(raw) else { continue }
                let key = raw.lowercased()
                guard seen.insert(key).inserted else { continue }                      // 文档频次
                score[key, default: 0] += w
                casing[key, default: [:]][raw, default: 0] += 1
            }
        }
        let ranked = score.filter { $0.value >= 0.9 }                                  // 至少约“两篇近期”才入榜
            .sorted { $0.value > $1.value }
            .compactMap { casing[$0.key]?.max(by: { $0.value < $1.value })?.key }      // 取最常见写法
        var out = pinned
        for t in ranked where !out.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) { out.append(t) }
        return Array(out.prefix(limit))
    }

    static func looksTechnical(_ s: String) -> Bool {
        s.contains(where: \.isNumber) || s.contains(where: { "._+#-".contains($0) })
        || s.dropFirst().contains(where: \.isUppercase)                                // KVCache / iOS / AutoDL
    }
}
```
刷新时机：App 启动 + 每次新增 ≥20 条记忆后异步重算，缓存到内存；开录时同步取现成结果（不在热路径计算）。词表属于用户个人数据：**只喂本机 `AnalysisContext`，永不外发**（A.8 的 LLM 层单独做最小披露）。

### A.7 中英混说：方案比较与推荐

| 方案 | 说明 | 结论 |
|---|---|---|
| ① 用户选定语言 + 一键切换（**推荐**） | 单 `SpeechTranscriber`。默认语言取 `systemLanguages`/键盘语言推断（见 B.6）：含 zh → `zh-CN`，否则 `en-US`；输入行放一个小的 `中 / EN` 切换（长按进完整设置）。切换 = 新 analyzer 接同一路音频（A.3 `switchLocale`），文本衔接。**设置里的「语音语言」独立于 UI 语言**。 | 实现简单、功耗 1×、行为可预期。zh-CN 模型对夹杂英文本就不差（主体正确，术语错误靠词表/纠错）。 |
| ② 一个 analyzer 同时挂 zh 与 en 两个 transcriber | `SpeechAnalyzer(modules:)` 接受数组，`AssetInventory.maximumReservedLocales` 暗示可同时预留多个语言 [SDK]；但两路结果如何合并没有任何 API 帮助，只能用 `transcriptionConfidence` 按时间窗择优，且功耗约 2×。 | 不推荐；记为实验 E3。 |
| ③ 停止后对整文件再跑一遍另一语言，按置信度逐段择优 | 离线 13×，成本低；但逻辑复杂，en 模型听中文是乱码，需要按 `SpeechDetector`/停顿切段。 | 暂不做。 |
| ④ 语言自动识别 | SDK 无。若将来要做，只能自带 LID/多语种模型（Core ML，注意许可），不在 v3。 | 否。 |
| ⑤ `DictationTranscriber` + `SFCustomLanguageModelData` | 唯一支持自定义语言模型/发音的路径；老引擎，质量与延迟未知。 | 仅作 contextualStrings 无效时的 C 计划。 |

`AssetInventory.status(forModules:)` 在切换前检查目标语言是否 `.installed`；未装则按钮显示下载进度（`AssetInstallationRequest.progress`），不要在录音中途才触发下载。

### A.8 后处理纠错（转写之后）

三层，逐层昂贵、逐层更晚；每层都**保留原文**（`transcriptRaw`），在条上用一行安静的批注「Fixed 2 terms · Undo」。

1. **词表偏置**（识别时，A.6）：免费、实时。
2. **本地模糊纠错**（final 文本出来后立即，零网络）：对 CJK 上下文里的每个拉丁串，若 `transcriptionConfidence < 0.6`（由 `.transcriptionConfidence` 属性逐 run 读取）或不在系统词典（`UITextChecker`）里，则在词表中找「归一化后编辑距离 ≤ max(1, ⌊len×0.25⌋)」的最近项替换。例：`KVcash`→`KV Cache`（去空格小写后距离 2）、`egent`→`Agent`（距离 1）。
   ```swift
   static func norm(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
   static func distance(_ a: [Character], _ b: [Character]) -> Int {         // Levenshtein，短串够用
       var prev = Array(0...b.count)
       for (i, x) in a.enumerated() {
           var cur = [i + 1]
           for (j, y) in b.enumerated() { cur.append(min(prev[j + 1] + 1, cur[j] + 1, prev[j] + (x == y ? 0 : 1))) }
           prev = cur
       }
       return prev[b.count]
   }
   ```
3. **LLM 仅改专有名词**（DeepSeek，**可选、默认仅在需要时**）：
   - 触发（全部满足）：用户开了「Smart fix」；联网；第 2 层之后仍有可疑片段（拉丁串非词典词且不在词表，或置信度 <0.5）≥1；文本 ≥30 字；这条不是一次性短指令。
   - 披露最小化：**不发全文**。发每个可疑片段 ±20 字上下文，经现有 PrivacyEngine 脱敏（占位符覆盖的片段不参与替换）；词表只发与可疑片段编辑距离/首字母相近的 ≤20 项（词表本身也是个人信息）。
   - 输出约束：只返回 JSON 替换表，不返回改写后的全文。
     ```
     system: You correct mis-transcribed proper nouns and technical terms in speech-recognition output.
     Never rewrite, reorder, add or delete other words. Reply with JSON only:
     {"fixes":[{"from":"<exact substring>","to":"<corrected>"}]}  (max 8; "from" must occur verbatim)
     ```
   - 应用前校验：`from` 必须在本地原文中逐字出现；`|to| ≤ 2|from|+4`；`to` 不含脱敏占位符；逐条精确替换，其余不动。失败/超时静默放弃（原文已可用）。
   - 费用：一次几百 token，只在可疑时发生；不阻塞保存，也不阻塞 UI。

何时**不**用 LLM：离线、低电量模式、全文无可疑片段、片段落在脱敏区间内、用户在该条上已手改（`userText` 已存在则不覆盖）。

### A.9 与现有代码的对接点

- `VoiceRecorder`：`recorder: AVAudioRecorder` → `engine + TapPipeline + LiveSpeech`；`startMeter()` 的轮询删掉，电平由 `pipeline.onLevel` 推；`finish()` 的 `recorder.currentTime` 换成 `file.length / sampleRate`；`recoverOrphans` 不变（CAF 文件仍在 `recording/`）。
- `Transcriber.transcribe(url:)`：保留为「整文件转写」路径，并把**语言选择**从 `Locale.preferredLanguages` 改为 `SpeechLanguage.current`（B.6），同时给它传同一份 `AnalysisContext`：`analyzer.setContext(ctx)` 后再 `analyzeSequence(from:)`。
- `LiveActivityBridge.updateTranscript(_:)` 已就绪（`lastLine` 60 字 + 2 秒合并），只需在 `LiveSpeech.onUpdate` 里把 `committed + firm` 灌进去。
- `AnnotateTask` 等下游不变：停止后 `contentText = final`，`status = .captured`。

---

## B. App 语言：默认英文 + 可切简体中文

### B.1 三种机制对比

**(1) 写 `AppleLanguages` 到 App 自己的 UserDefaults**

- 机制：`UserDefaults.standard.set(["en"], forKey: "AppleLanguages")`。系统「设置 → App → 语言」本质同一个键（写在该 App 的域里，且会重启 App）。
- 生效：**下次启动**（`CFBundle` 在进程首次取本地化时缓存首选语言；SwiftUI/`Bundle.main` 都读它）。想「立刻」只能弹「重启以应用」。
- 副作用 [实测待验，但方向确定]：App 域里的 `AppleLanguages` 覆盖全局 → **`Locale.preferredLanguages` 与 `Bundle.main.preferredLocalizations` 都会变成覆盖值**；`Locale.current` 的语言部分也随之，区域/日历仍跟系统。现有 `Transcriber` 正是读 `Locale.preferredLanguages.first`，写了 `["en"]` 之后所有人都会被当成英文用户 → 中文用户的转写默认语言错。
- 能否仍取到「真系统语言」：
  - `Locale.Language.systemLanguages`（SDK 里确有：`public static var systemLanguages: [Locale.Language]`，Foundation 接口 10809 行）——名字指向系统级列表，**是否不受 App 域覆盖影响需真机验证**；
  - 覆盖前先读并存起来（首次启动、尚未写入时）；
  - `UITextInputMode.activeInputModes` 的 `primaryLanguage`（用户启用的键盘 = 用户实际会说/写的语言，最贴近「语音语言」意图，且不受覆盖影响）；
  - 读全局域：`UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"]`（沙盒内通常可读，非公开保证）。
- 评价：简单，扩展（Widget/Share/Intent）因同一 App 域外而**不会**自动跟随（扩展是独立进程，自己的域）；需要重启；污染 `preferredLanguages`。**不选为主方案**。

**(2) SwiftUI 环境 locale 即时切换**

- `Text(LocalizedStringKey, tableName:bundle:comment:)` 的签名（SwiftUICore）：`init(_ key: LocalizedStringKey, tableName: String? = nil, bundle: Bundle? = nil, comment: StaticString? = nil)`；SwiftUI 以环境 `\.locale` 决定用哪个本地化，所以 `.environment(\.locale, Locale(identifier: "zh-Hans"))` 能让**视图树里所有 `Text("字面量")`、`Label`、`Button("…")` 等 `LocalizedStringKey` 入口**立即切语言（预览里就是这么切的）。**[实测待验：包内 `bundle: .module` 的表是否同样跟随——SwiftUI 以 locale 匹配 bundle 的 lproj，通常是]**。
- **覆盖不到**：`String(localized:)`、`LocalizedStringResource`、`NSLocalizedString`、`hiL(...)` 这类返回 `String` 的调用——SDK 签名里 `String(localized:table:bundle:locale:comment:)` 的 `locale` 默认 `.current`，而 `LocalizedStringResource.init(... locale: Locale = .current, bundle: BundleDescription = .main ...)` 同理（`public var locale: Locale` 可改）。**这个 `locale` 参数的语义是格式化（数字/日期/复数规则），目录/表的选取由 `bundle` 的已解析首选语言决定；传 `locale:` 不保证换语种** [实测待验，务必用单测钉死，不要凭此设计]。
- 评价：对 SwiftUI `Text` 足够好，但代码里已有大量 `String(localized:)`（VoiceRecorder、LiveActivityBridge、Intents、HiDesign 的 `hiL`），单靠它不够。

**(3) 自管 Bundle 查表（lproj 子 Bundle）**

- 机制：`Bundle(path: <bundle>/zh-Hans.lproj)` 是一个只含该语言资源的 Bundle；`String(localized: key, table:, bundle: lprojBundle, locale: lang.locale)` 会在该 Bundle 里查（该 Bundle 只有这一种本地化，不存在选错的可能）。String Catalog（`.xcstrings`）编译后每个 `.lproj` 里就有 `Table.strings` + `Table.stringsdict`（复数），所以也适用；SwiftPM 包的 `Bundle.module` 同样有 `.lproj`（需包含 `en` 与 `zh-Hans`，现有 `HiDesign.xcstrings` 已是 en+zh-Hans）。
- 缺 key 时返回 key 本身 = 英文源文案，正好是我们想要的回退。
- 评价：确定、即时、不依赖 SwiftUI、可在扩展里用；代价是调用点要换成带 `bundle: .hi`（或封装）。

### B.2 推荐：(3)+(2) 混合，单一来源，不写 AppleLanguages

- **单一来源**：`AppLanguage`（`en` 默认 / `zh-Hans`），存 App Group `UserDefaults(suiteName: "group.chat.anet.hi")["ui.language"]`；所有进程读同一份。**默认值恒为 `.en`，与系统语言无关**。
- **字符串**走 (3)：`Bundle.hi` 返回对应 lproj 子 Bundle；`String(localized: "…", table:, bundle: .hi, locale: .hiLocale)`。
- **SwiftUI Text** 走 (2)：App 根、Widget 根、Share 根都 `.environment(\.locale, AppLanguage.current.locale)`。
- 不用 `.id(language)` 重建整棵树（会清掉录音中的 UI 状态、滚动位置）；改用 `@Observable` 的 `LanguageModel.current`，视图 body 里读它（产生依赖）→ 切换时只重算依赖它的视图，`String` 类文案同步刷新。
- **不写 `AppleLanguages`**。唯一例外（可选）：切到中文后提供「同时让系统弹窗/快捷指令短语也用中文」说明文字，指引去 系统设置 → ANet Hi → 语言（见 B.5）。

### B.3 代码草图

```swift
// Packages/HiKit/Sources/HiCore/AppLanguage.swift  （HiCore 被 App/Widgets/Share/HiDesign 共同依赖；扩展也链 HiCore）
import Foundation
import Observation

public enum AppLanguage: String, CaseIterable, Sendable, Codable {
    case en, zhHans = "zh-Hans"

    public var lproj: String { rawValue }                                   // "en" / "zh-Hans"
    /// 语言用选定的；区域/日历/12-24 小时仍取自系统，避免“选英文后时间格式变美式”。
    public var locale: Locale {
        var c = Locale.Components(locale: .autoupdatingCurrent)
        c.languageComponents = Locale.Language.Components(
            languageCode: self == .en ? "en" : "zh",
            script: self == .zhHans ? "Hans" : nil,
            region: nil)
        return Locale(components: c)
    }
    public var displayName: String { self == .en ? "English" : "简体中文" }   // 各用本语言书写，不翻译
}

public enum LanguageStore {
    static let key = "ui.language"
    static var defaults: UserDefaults? { UserDefaults(suiteName: "group.chat.anet.hi") }
    public static var current: AppLanguage {
        get { defaults?.string(forKey: key).flatMap(AppLanguage.init(rawValue:)) ?? .en }   // 默认英文，不看系统
        set { defaults?.set(newValue.rawValue, forKey: key) }
    }
}

@MainActor @Observable public final class LanguageModel {
    public static let shared = LanguageModel()
    public private(set) var current: AppLanguage = LanguageStore.current
    public func set(_ l: AppLanguage) {
        guard l != current else { return }
        LanguageStore.current = l
        current = l
        Bundle.resetLanguageCache()
        NotificationCenter.default.post(name: .appLanguageChanged, object: nil)   // App 内：重载小组件/控件/重注册通知类别
    }
}
public extension Notification.Name { static let appLanguageChanged = Notification.Name("chat.anet.hi.languageChanged") }

// 取 lproj 子 Bundle（缓存；读 LanguageStore.current，所以在任何进程里都跟随最新选择）
public extension Bundle {
    /// 当前 Bundle 里对应所选语言的 .lproj 子 Bundle；找不到退回自己。
    var hi: Bundle { Self.cache.withLock { c in
        let lang = LanguageStore.current
        let k = "\(bundleURL.path)#\(lang.rawValue)"
        if let b = c[k] { return b }
        let b = path(forResource: lang.lproj, ofType: "lproj").flatMap(Bundle.init(path:)) ?? self
        c[k] = b; return b
    } }
    static func resetLanguageCache() { cache.withLock { $0.removeAll() } }
    private static let cache = OSAllocatedUnfairLock<[String: Bundle]>(initialState: [:])
}
public extension Locale { static var hi: Locale { LanguageStore.current.locale } }
```
（需 `import os`。`Bundle.main.hi` 在扩展进程里 `.main` 是扩展自己的 bundle，因此扩展各自的 `Localizable.xcstrings` 也走同一套。）

调用点（保持 `String(localized:)` 字面量，让 Xcode 继续抽取到 String Catalog）：

```swift
// App：原来  String(localized: "Voice", comment: "…")
String(localized: "Voice", bundle: .main.hi, locale: .hi, comment: "Default title of a voice memory while recording")
// 带表：
String(localized: "Saved 60 min · continued", table: "Core", bundle: .main.hi, locale: .hi, comment: "…")
// 包内（HiDesign）：把现有 hiL 改一行
func hiL(_ key: String.LocalizationValue) -> String {
    String(localized: key, table: "HiDesign", bundle: Bundle.module.hi, locale: .hi)
}
```
`String.init(localized:table:bundle:locale:comment:)` 的签名（Foundation 21882 行）：`init(localized keyAndValue: String.LocalizationValue, table: String? = nil, bundle: Bundle? = nil, locale: Locale = .current, comment: StaticString? = nil)` —— 与上面完全吻合。

SwiftUI：

```swift
@main struct ANetHiApp: App {
    @State private var lang = LanguageModel.shared
    var body: some Scene {
        WindowGroup {
            HiRoot()
                .environment(\.locale, lang.current.locale)       // Text("字面量") 立即跟随
                .environment(lang)                                  // 需要时在子视图里读 lang.current 触发 String 类文案刷新
        }
    }
}
// 包内视图要明确 bundle：Text("Settings", bundle: .module)  → 与 \.locale 配合；或统一用 Text(verbatim: hiL("Settings"))
```
设置页的语言选择：两个并列选项（English / 简体中文），点按即 `LanguageModel.shared.set(...)`，**当场生效，无重启提示**；选项名各用本语言书写。

### B.4 对象清单：各表面如何跟随

| 表面 | 跟随 App 内选择？ | 做法 |
|---|---|---|
| App 内 SwiftUI `Text` / `Label` | 是 | 根 `.environment(\.locale)` + 包内带 `bundle: .module` |
| App 内 `String` 文案（批注、错误、标题） | 是 | `String(localized:… bundle: .hi, locale: .hi)` |
| Widget（`Extensions/Widgets`） | 是 | 读同一个 App Group 键；根视图 `.environment(\.locale, Locale.hi)`；字符串用 `.main.hi`；切换时 App 调 `WidgetCenter.shared.reloadAllTimelines()`。`HiShared.Snapshot.titles` 是用户内容，不需翻译。 |
| Control Center 控件标签 | 部分 | `Label("…")` 字面量由系统渲染，**跟系统语言**。改用 `Label(String(localized: …, bundle: .main.hi), systemImage…)` 之类的运行时字符串（本项目用 Lucide 资产，同理），切换时 `ControlCenter.shared.reloadControls(ofKind:)`。 |
| Live Activity | 是 | App 侧构造的 `ContentState.stage/text` 已是 `String`，用 `.hi` 生成（现有 `LiveActivityBridge` 里的 `String(localized:)` 改一行）；扩展里的静态标签用 `.environment(\.locale)`。已在跑的 Activity 下一次 update 才换，可接受（短暂）。切换时可主动 `reconcile()`。 |
| Share extension | 是 | 同一 App Group 读语言；SwiftUI 根设环境 locale；字符串走 `.main.hi`。 |
| App Intents：`title/description` 元数据（`static let title: LocalizedStringResource`） | **否，跟系统** | 元数据在安装/索引时由系统读取，无法按 App 内选择变化。接受。 |
| App Intents：运行时返回的 `IntentDialog` / 自定义 snippet | 是 | `.result(dialog: IntentDialog(stringLiteral: String(localized: …, bundle: .main.hi, locale: .hi)))`；Snippet 视图设环境 locale。 |
| App Shortcuts 短语（`AppShortcuts.xcstrings`） | 否，跟系统 | 平台限制；`zh-Hans` 短语照常提供即可。 |
| 本地通知 | 是 | 调度时用 `.hi` 生成 `title/body`；通知动作按钮（`UNNotificationAction`）在注册类别时生成，监听 `.appLanguageChanged` 重注册。 |
| 权限弹窗（`InfoPlist.xcstrings`：麦克风/语音/相册/相机…） | **否，跟系统** | 系统直接读 Info.plist 本地化，且按系统/App 域解析。提供 en + zh-Hans 两份即可；英文系统看英文，中文系统看中文。若要「完全一致」，用户须在 系统设置 → ANet Hi → 语言 里单独设（系统 per-app 语言）。 |
| 日期/数字/相对时间 | 是 | 一律用格式样式并传 `.locale(.hi)` 或依赖环境 locale；不要用全局 `Locale.current`。 |
| 记忆正文 / 搜索 | 不受影响 | 用户内容原样。搜索分词不依赖 UI 语言。 |

### B.5 为什么不选「写 AppleLanguages + 重启」

1. 要重启才生效，和「点一下立刻换」的 Hi 气质冲突（正在录音时尤其糟）。
2. 破坏 `Locale.preferredLanguages`（`VoiceRecorder` 当前就读它）。
3. 扩展不跟随；要再为每个扩展写它们各自的域，或者仍然回到 App Group + 自管查表——等于做了两套。
4. 「默认英文」需要在**第一次**启动就写入并立即重启（用户会看到一次闪退/重载），体验差。

仅当将来想让「系统弹窗/快捷指令短语」也跟随，才补一个**可选**入口：切到中文时给一行说明「系统权限弹窗语言请在 设置 → ANet Hi → 语言 中设置」并深链 `UIApplication.openSettingsURLString`。

### B.6 语音语言必须与 UI 语言解耦

新增 `SpeechLanguage`（独立设置，存同一个 App Group）：

```swift
import UIKit

public enum SpeechLanguage: String, Sendable, CaseIterable { case zhCN = "zh-CN", enUS = "en-US"
    public var locale: Locale { Locale(identifier: rawValue) }

    /// 默认值：首次使用时由「系统/键盘语言」推断一次并持久化，之后只听用户的选择。
    @MainActor public static func inferInitial() -> SpeechLanguage {
        let kb = UITextInputMode.activeInputModes.compactMap { $0.primaryLanguage?.lowercased() }   // "zh-hans", "en-us", "emoji"(无)
        let sys = Locale.Language.systemLanguages.compactMap { $0.languageCode?.identifier }          // SDK: Locale.Language.systemLanguages
        let pref = Locale.preferredLanguages                                                          // 未覆盖 AppleLanguages，仍是系统值
        let all = kb + sys + pref.map { $0.lowercased() }
        return all.contains(where: { $0.hasPrefix("zh") }) ? .zhCN : .enUS
    }
    public static var current: SpeechLanguage {
        get { UserDefaults(suiteName: "group.chat.anet.hi")?.string(forKey: "speech.language").flatMap(Self.init(rawValue:)) ?? .enUS }
        set { UserDefaults(suiteName: "group.chat.anet.hi")?.set(newValue.rawValue, forKey: "speech.language") }
    }
}
```
`Transcriber.transcribe(url:)` 里把 `Locale.preferredLanguages.first…` 那段换成 `SpeechLanguage.current`，再 `SpeechTranscriber.supportedLocale(equivalentTo:)`（现有逻辑）。因为我们**不写 `AppleLanguages`**，`Locale.preferredLanguages` 依旧是真系统语言，上面的推断才可靠；万一以后有人加了覆盖，`UITextInputMode` 与 `systemLanguages` 是第二、第三来源。**首次启动**即在 Onboarding 之前调用一次 `inferInitial()` 并存盘（系统语言可能之后被用户改，但「语音语言」应是稳定偏好）。

---

## 验证清单（真机 iPhone 13 Pro Max / iOS 27.0.1，每项一句话判定）

| # | 实验 | 判定 |
|---|---|---|
| E1 | `contextualStrings`：对 `selftest-zh.m4a` 与 3 段真人录音，词表 0/50/100/300 条，统计「KV Cache/Agent/AutoDL/kLLM」命中率与首字延迟 | 命中率明显提升且延迟增加 <100ms 才启用；记录条数上限 |
| E2 | 延迟：打 `mach_continuous_time` 于 buffer yield → result 到达，分别测 volatile 首字、final；加/不加 `fastResults` | 首字 p50 <700ms 为可接受 |
| E3 | 后台：锁屏/切 App 录 5 分钟，看分析器是否持续出结果、有无 `insufficientResources`；再试 `ignoresResourceLimits: true`（27） | 无结果也可（降级路径已设计），但要知道 |
| E4 | 单测/真机：`String(localized:locale:)` 与 `LocalizedStringResource(locale:)` 在不换 `bundle` 时是否切语种；`Text` 在 `bundle: .module` 下是否跟随 `\.locale` | 钉死 B.1 (2) 的 [实测待验]；结论写进测试 |
| E5 | `Locale.Language.systemLanguages` / `preferredLanguages` / 全局域在 App 域写了 `AppleLanguages=["en"]` 之后各返回什么 | 证明 `inferInitial` 的备援来源可靠 |
| E6 | AAC-in-CAF 经 `AVAudioFile` 流式写入后，杀进程再启动，`recoverOrphans` 能否读出并转写 | 不行则改写 16k Int16 PCM CAF（≈1.9MB/分钟，≈115MB/小时），停止后再转 AAC |
| E7 | `AVAudioEngineConfigurationChange`：录音中插拔耳机/连接蓝牙，tap 重建后文件与转写是否连续 | 无明显缺口 |
| E8 | 1 小时录音：Instruments Energy Log + 内存；实时开/关对比；低电量模式行为 | 给「实时字幕」默认开关与电量提示的依据 |
| E9 | 5 段真人录音：实时 final 文本 vs 停止后整文件转写，字准率对比 | 差 <1% 则「实时 final 直接入库」成立 |
| E10 | `SpeechAnalyzer` 首次使用是否触发语音识别授权弹窗（新装机） | 决定 Onboarding 里是否需要预先说明 |

## 建议的落地顺序（一个会话内可以连续完成）

1. `AppLanguage` / `LanguageStore` / `Bundle.hi` 进 HiCore；`hiL` 与 `String(localized:)` 调用点批量替换；根 `.environment(\.locale)`；Settings 里的语言选项；Widget/Share/LA 的环境 locale 与 reload。
2. `SpeechLanguage` 独立设置并改 `Transcriber`（先修掉「语音语言被 UI 语言覆盖」这个隐患，哪怕还没做实时）。
3. `Lexicon` + `AnalysisContext`（整文件路径先用上，立刻可测 E1）。
4. `TapPipeline` + `LiveSpeech` 替换 `AVAudioRecorder`，接输入行大字（三档墨色）与 Live Activity。
5. 本地模糊纠错；LLM 纠错最后做、默认关。
