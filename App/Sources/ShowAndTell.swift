import AVFoundation
import CoreImage
import HiCore
import Observation
import UIKit

/// Hi Screen / Show & Tell：录屏 + 口述 → 关键帧 + OCR + 转写 → 一条记忆（可一键下发）。
/// iOS 27 ScreenCaptureKit：经系统 picker 选"整个屏幕"并打开麦克风；帧与音频直接进主 App。
@Observable
final class ShowAndTell {
    private(set) var isRecording = false
    private(set) var startedAt: Date?
    var onFinished: ((MemoryItem) -> Void)?
    var onError: ((String) -> Void)?
    /// 非错误的提示（批注文案）：取消 `已取消 · 没有录屏`、不支持 `这台设备不能录屏`。UI 据此让条淡出/消失。
    var onNotice: ((String) -> Void)?
    /// 被系统打断后仍保存了已录部分：(记忆 id, 批注文案)。
    var onAnnotate: ((String, String) -> Void)?

    #if os(iOS) && !targetEnvironment(simulator)
    private var engine: AnyObject?
    #endif

    var isSupported: Bool {
        #if os(iOS) && !targetEnvironment(simulator)
        if #available(iOS 27, *) { return SCKEngine.available }
        #endif
        return false
    }

    func start(vault: Vault) {
        #if os(iOS) && !targetEnvironment(simulator)
        guard #available(iOS 27, *) else { onNotice?(String(localized: "This device can’t record the screen", table: "Core", bundle: .main.hi, locale: .hi, comment: "Annotation when Show & Tell is unsupported (simulator or old OS)")); return }
        let e = SCKEngine(vault: vault)
        e.onStarted = { [weak self] in self?.isRecording = true; self?.startedAt = Date() }
        e.onFinished = { [weak self] item, interruptedAfter in
            self?.isRecording = false; self?.startedAt = nil; self?.engine = nil
            self?.onFinished?(item)
            if let t = interruptedAfter {
                self?.onAnnotate?(item.id, String(localized: "Interrupted · saved first \(VoiceRecorder.clock(t))", table: "Core", bundle: .main.hi, locale: .hi, comment: "Annotation on a slip cut short by a call or the system; argument is a mm:ss duration"))
            }
        }
        e.onSaved = { [weak self] item in self?.onFinished?(item) }
        e.onCancelled = { [weak self] in
            self?.isRecording = false; self?.startedAt = nil; self?.engine = nil
            self?.onNotice?(String(localized: "Cancelled · nothing recorded", table: "Core", bundle: .main.hi, locale: .hi, comment: "Annotation when the system screen-recording picker was cancelled"))
        }
        e.onError = { [weak self] msg in
            self?.isRecording = false; self?.startedAt = nil; self?.engine = nil
            self?.onError?(msg)
        }
        engine = e
        e.presentPicker()
        #else
        onNotice?(String(localized: "This device can’t record the screen", table: "Core", bundle: .main.hi, locale: .hi, comment: "Annotation when Show & Tell is unsupported (simulator or old OS)"))
        #endif
    }

    func stop() {
        #if os(iOS) && !targetEnvironment(simulator)
        if #available(iOS 27, *) { (engine as? SCKEngine)?.stop() }
        #endif
    }
}

#if os(iOS) && !targetEnvironment(simulator)
import ScreenCaptureKit

@available(iOS 27, *)
private final class SCKEngine: NSObject, SCContentSharingPickerObserver, SCStreamDelegate, SCStreamOutput, SCRecordingOutputDelegate, @unchecked Sendable {
    static var available: Bool { SCContentSharingPicker.shared.isAvailable }

    let vault: Vault
    var onStarted: (@MainActor () -> Void)?
    var onFinished: (@MainActor (MemoryItem, TimeInterval?) -> Void)?
    var onError: (@MainActor (String) -> Void)?
    var onCancelled: (@MainActor () -> Void)?
    /// 视频与关键帧已落盘（理解之前）。
    var onSaved: (@MainActor (MemoryItem) -> Void)?
    /// 录制被系统结束（来电等），非用户点停止。
    private var userStopped = false
    private var interrupted = false

    private var stream: SCStream?
    private var recording: SCRecordingOutput?
    private let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent("showtell-\(MemoryItem.newID()).mp4")
    private let frameQueue = DispatchQueue(label: "chat.anet.hi.showtell.frames")
    private let ciContext = CIContext()
    private var startedAt = Date()
    private var lastKeyframeAt: CMTime = .invalid
    private var lastSignature: [UInt8] = []
    private var keyframes: [(t: Double, url: URL)] = []    // 只在 frameQueue 上访问

    init(vault: Vault) { self.vault = vault }

    func presentPicker() {
        let picker = SCContentSharingPicker.shared
        var cfg = picker.defaultConfiguration
        cfg.showsMicrophoneControl = true
        picker.defaultConfiguration = cfg
        picker.add(self)
        picker.isActive = true
        picker.present()
    }

    func stop() {
        userStopped = true
        stream?.stopCapture { [weak self] err in
            if let err { NSLog("HiShowTell stopCapture: \(err)") }
            _ = self
        }
    }

    // MARK: picker

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        cleanupPicker()
        Task { @MainActor in self.onCancelled?() }
    }

    func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        cleanupPicker()
        Task { @MainActor in self.onError?(String(localized: "Couldn’t start screen recording: \(error.localizedDescription)", bundle: .main.hi, locale: .hi, comment: "Error; argument is system error text")) }
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        guard self.stream == nil else { return }
        do {
            let config = SCStreamConfiguration()
            let s = SCStream(filter: filter, configuration: config, delegate: self)
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: frameQueue)
            let rc = SCRecordingOutputConfiguration()
            rc.outputURL = outputURL
            rc.outputFileType = .mp4
            rc.mixesAudioWithMicrophone = true
            let ro = SCRecordingOutput(configuration: rc, delegate: self)
            try s.addRecordingOutput(ro)
            self.stream = s
            self.recording = ro
            self.startedAt = Date()
            s.startCapture { [weak self] err in
                guard let self else { return }
                if let err {
                    self.cleanupPicker()
                    Task { @MainActor in self.onError?(String(localized: "Screen recording failed: \(err.localizedDescription)", bundle: .main.hi, locale: .hi, comment: "Error; argument is system error text")) }
                } else {
                    NSLog("HiShowTell started, mic=\(filter.isMicrophoneEnabled)")
                    Task { @MainActor in self.onStarted?() }
                }
            }
        } catch {
            cleanupPicker()
            Task { @MainActor in self.onError?(String(localized: "Couldn’t set up screen recording: \(error.localizedDescription)", bundle: .main.hi, locale: .hi, comment: "Error; argument is system error text")) }
        }
    }

    private func cleanupPicker() {
        let p = SCContentSharingPicker.shared
        p.remove(self)
        p.isActive = false
    }

    // MARK: stream

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        NSLog("HiShowTell stopped with error: \(error)")
        if !userStopped { interrupted = true }
        // 录制文件仍会由 recordingOutputDidFinishRecording 收尾。
    }

    /// 关键帧：每 ≥1.5s 取样一次，画面变化明显才保存（8x8 灰度签名差异）。
    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sb.isValid, let pb = sb.imageBuffer else { return }
        let t = sb.presentationTimeStamp
        if lastKeyframeAt.isValid, CMTimeGetSeconds(CMTimeSubtract(t, lastKeyframeAt)) < 1.5 { return }
        lastKeyframeAt = t
        let img = CIImage(cvPixelBuffer: pb)
        let sig = signature(img)
        if !lastSignature.isEmpty {
            let diff = zip(sig, lastSignature).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
            if diff < 64 * 6 { return }   // 平均每格 <6 灰度级：视为同一画面
        }
        lastSignature = sig
        let scale = min(1, 1280 / max(img.extent.width, img.extent.height))
        let small = img.transformed(by: .init(scaleX: scale, y: scale))
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let jpg = ciContext.jpegRepresentation(of: small, colorSpace: cs, options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.7]) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("kf-\(UUID().uuidString).jpg")
        try? jpg.write(to: url)
        keyframes.append((Date().timeIntervalSince(startedAt), url))
    }

    private func signature(_ img: CIImage) -> [UInt8] {
        let s = img.transformed(by: .init(scaleX: 8 / img.extent.width, y: 8 / img.extent.height))
        var buf = [UInt8](repeating: 0, count: 8 * 8 * 4)
        ciContext.render(s, toBitmap: &buf, rowBytes: 32, bounds: CGRect(x: 0, y: 0, width: 8, height: 8), format: .RGBA8, colorSpace: nil)
        return stride(from: 0, to: buf.count, by: 4).map { UInt8((Int(buf[$0]) + Int(buf[$0 + 1]) + Int(buf[$0 + 2])) / 3) }
    }

    // MARK: recording

    func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) { NSLog("HiShowTell recording started") }

    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        cleanupPicker()
        Task { @MainActor in self.onError?(String(localized: "Recording failed: \(error.localizedDescription)", bundle: .main.hi, locale: .hi, comment: "Error; argument is system error text")) }
    }

    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        cleanupPicker()
        let frames = frameQueue.sync { keyframes }
        let duration = Date().timeIntervalSince(startedAt)
        Task { @MainActor in
            do {
                let item = try await self.finish(frames: frames, duration: duration)
                self.onFinished?(item, self.interrupted ? duration : nil)
            } catch {
                self.onError?(String(localized: "Couldn’t save: \(error.localizedDescription)", bundle: .main.hi, locale: .hi, comment: "Error; argument is system error text"))
            }
        }
    }

    /// 结束后在手机上生成结构化 Context：关键帧 + OCR + 带时间的转写。
    @MainActor
    private func finish(frames: [(t: Double, url: URL)], duration: Double) async throws -> MemoryItem {
        let id = MemoryItem.newID(date: startedAt)
        var assets: [MemoryItem.Asset] = []
        let (vpath, vbytes) = try vault.importFile(outputURL, preferredName: "\(id).mp4", move: false)
        assets.append(.init(role: .original, path: vpath, mime: "video/mp4", bytes: vbytes))

        for (i, f) in frames.prefix(40).enumerated() {
            let (p, b) = try vault.importFile(f.url, preferredName: "\(id)-kf\(i).jpg")
            assets.append(.init(role: .keyframe, path: p, mime: "image/jpeg", bytes: b))
        }
        var item = MemoryItem(id: id, kind: .screenNarration, capturedAt: startedAt, entry: .screenCapture, assets: assets)
        item.title = String(localized: "Show & Tell \(Int(duration.rounded())) sec", bundle: .main.hi, locale: .hi, comment: "Default title of a Show & Tell memory; argument is duration in seconds")
        item.status = .processing
        try vault.upsert(item)         // 先落盘：视频与关键帧已在 Vault，理解（OCR/转写）在其后
        try? vault.setDuration(duration, for: id)
        onSaved?(item)

        var ocrParts: [String] = []
        for (f, a) in zip(frames.prefix(40), assets.dropFirst()) {
            if let data = try? Data(contentsOf: vault.url(for: a)), let text = await ScreenshotIngestor.ocr(data) { ocrParts.append("[\(Int(f.t))s] " + text) }
        }
        item.contentText = ocrParts.isEmpty ? nil : ocrParts.joined(separator: "\n\n")    // 屏幕上的东西：第三方内容
        try vault.upsert(item)

        // 口述转写：从 mp4 抽音轨再转写。用户说的话才是意图（userText）。
        if let audio = try? await Self.extractAudio(from: outputURL),
           let said = try? await Transcriber.transcribe(url: audio), !said.isEmpty {
            item.userText = said
            try? FileManager.default.removeItem(at: audio)
        }
        item.title = item.userText.flatMap { Titler.firstLine($0) } ?? item.title
        item.status = .captured
        try vault.upsert(item)
        try? FileManager.default.removeItem(at: outputURL)
        return item
    }

    static func extractAudio(from url: URL) async throws -> URL {
        let asset = AVURLAsset(url: url)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("st-audio-\(UUID().uuidString).m4a")
        guard let ex = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw NSError(domain: "HiShowTell", code: 1)
        }
        try await ex.export(to: out, as: .m4a)
        return out
    }
}
#endif
