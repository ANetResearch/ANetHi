import AVFoundation
import Foundation

/// UX v3 §11.1：一个 `AVAudioEngine` tap，三个出口 —— 电平、写文件（AAC-in-CAF 16 kHz 单声道，与旧版一致，`recoverOrphans` 照旧可用）、分析器。
/// 在音频线程串行调用 `handle(_:)`；`setSink` / `rebuild` / `close` 在其他线程调用，由内部锁保护。
/// **保存先于理解**：文件永远照写；分析器出口只是视图。
public final class TapPipeline: @unchecked Sendable {
    /// `AVAudioPCMBuffer` 不是 `Sendable`；这里的缓冲区是转换后新建的、之后只被消费者读，所以包一层。
    public struct Buffer: @unchecked Sendable { public let pcm: AVAudioPCMBuffer }

    public let fileFormat: AVAudioFormat
    public private(set) var analyzerFormat: AVAudioFormat?
    /// 分析器还没就绪（预热 / 模型加载）时，把转换成文件格式的最近音频留着，就绪后补喂，所以开头几个词不会丢。上限约 34 秒。
    public static let backlogLimit = 400

    private let lock = NSLock()
    private var file: AVAudioFile?
    private var toFile: AVAudioConverter?
    private var toAnalyzer: AVAudioConverter?
    private var sink: (@Sendable (Buffer) -> Void)?
    private var input: AVAudioFormat
    private var wantsAnalyzer: Bool
    private var backlog: [AVAudioPCMBuffer] = []
    private var backlogOverflowed = false
    private var _onLevel: (@Sendable (Float) -> Void)?
    private var _framesWritten: Int64 = 0
    private var _writeErrors = 0

    /// 电平回调（0...1，音频线程；调用方自行跳到主线程）。
    public var onLevel: (@Sendable (Float) -> Void)? {
        get { lock.withLock { _onLevel } }
        set { lock.withLock { _onLevel = newValue } }
    }
    public var writeErrors: Int { lock.withLock { _writeErrors } }

    public static var recordingSettings: [String: Any] { [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 16_000,
        AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 32_000,
    ] }

    /// - Parameter wantsAnalyzer: 稍后会调用 `attachAnalyzer`；在此之前缓存 backlog。
    public init(input: AVAudioFormat, fileURL: URL, analyzerFormat: AVAudioFormat?, wantsAnalyzer: Bool = false) throws {
        self.input = input
        self.wantsAnalyzer = wantsAnalyzer && analyzerFormat == nil
        let f = try AVAudioFile(forWriting: fileURL, settings: Self.recordingSettings, commonFormat: .pcmFormatFloat32, interleaved: false)
        self.file = f
        self.fileFormat = f.processingFormat
        self.analyzerFormat = analyzerFormat
        rebuild(input: input)
    }

    /// 路由变化（耳机拔插、蓝牙 HFP 16k <-> 48k）后重建两个转换器；分析器不动（它的格式与输入无关）。
    public func rebuild(input: AVAudioFormat) {
        let ff = fileFormat
        let a = AVAudioConverter(from: input, to: ff)
        lock.withLock {
            self.input = input
            toFile = a
            toAnalyzer = analyzerFormat.flatMap { AVAudioConverter(from: input, to: $0) }
        }
    }

    /// 分析器就绪：补喂 backlog，然后接上实时出口。持锁完成，保证顺序（音频线程最多等几毫秒）。
    /// 返回 backlog 是否溢出（溢出 = 开头有丢失，调用方应在停止后走整文件转写）。
    @discardableResult
    public func attachAnalyzer(format: AVAudioFormat, sink s: @escaping @Sendable (Buffer) -> Void) -> Bool {
        lock.withLock {
            analyzerFormat = format
            wantsAnalyzer = false
            toAnalyzer = AVAudioConverter(from: input, to: format)
            if let bc = AVAudioConverter(from: fileFormat, to: format) {
                for b in backlog { if let out = Self.convert(b, bc, to: format) { s(Buffer(pcm: out)) } }
            }
            backlog = []
            sink = s
            return backlogOverflowed
        }
    }

    /// 放弃分析器（实时失败 / 关闭）：清掉 backlog。
    public func detachAnalyzer() {
        lock.withLock { wantsAnalyzer = false; sink = nil; backlog = [] }
    }

    public func setSink(_ s: (@Sendable (Buffer) -> Void)?) { lock.withLock { sink = s } }

    /// 音频线程。
    public func handle(_ buf: AVAudioPCMBuffer) {
        let (cl, cf, lv) = lock.withLock { (file, toFile, _onLevel) }
        lv?(Self.level(buf))
        var fileOut: AVAudioPCMBuffer?
        if let cl, let cf, let out = Self.convert(buf, cf, to: fileFormat) {
            fileOut = out
            do {
                try cl.write(from: out)
                lock.withLock { _framesWritten += Int64(out.frameLength) }
            } catch { lock.withLock { _writeErrors += 1 } }
        }
        // 分析器出口（持锁判断并入队，保证与 attachAnalyzer 的补喂不交错）。
        lock.withLock {
            if let sk = sink, let ca = toAnalyzer, let af = analyzerFormat {
                if let out = Self.convert(buf, ca, to: af) { sk(Buffer(pcm: out)) }
            } else if wantsAnalyzer, let fileOut {
                backlog.append(fileOut)
                if backlog.count > Self.backlogLimit { backlog.removeFirst(); backlogOverflowed = true }
            }
        }
    }

    /// 停止后收尾：关文件，返回时长（秒）= 写入帧数 / 文件采样率。
    @discardableResult
    public func close() -> TimeInterval {
        lock.withLock {
            sink = nil
            backlog = []
            file = nil
            return Double(_framesWritten) / fileFormat.sampleRate
        }
    }

    public var duration: TimeInterval { lock.withLock { Double(_framesWritten) / fileFormat.sampleRate } }

    /// RMS -> 0...1（说话约 0.1...1）。
    public static func level(_ b: AVAudioPCMBuffer) -> Float {
        guard b.frameLength > 0 else { return 0 }
        var sum: Float = 0
        let n = Int(b.frameLength)
        if let ch = b.floatChannelData?[0] {
            for i in 0..<n { sum += ch[i] * ch[i] }
        } else if let ch = b.int16ChannelData?[0] {
            for i in 0..<n { let v = Float(ch[i]) / 32768; sum += v * v }
        } else { return 0 }
        let rms = (sum / Float(n)).squareRoot()
        return max(0, min(1, rms * 3.2 * 3))
    }

    public static func convert(_ buf: AVAudioPCMBuffer, _ conv: AVAudioConverter, to fmt: AVAudioFormat) -> AVAudioPCMBuffer? {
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
