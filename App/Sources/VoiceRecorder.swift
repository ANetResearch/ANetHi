import ActivityKit
import AVFoundation
import HiCore
import Observation
import Speech

/// Hi Voice：一键录音 → 本地文件 → 端侧转写（SpeechAnalyzer）→ 记忆。
/// 录音期间保持 Live Activity（AudioRecordingIntent 的要求，也是用户能看到的录音提示）。
@Observable
final class VoiceRecorder {
    private(set) var isRecording = false
    private(set) var startedAt: Date?
    var onFinished: ((MemoryItem) -> Void)?

    private var recorder: AVAudioRecorder?
    private var fileURL: URL?
    private var entry: MemoryItem.Entry = .hiInput
    private var activity: Activity<CaptureActivityAttributes>?
    private weak var vault: Vault?

    enum RecError: Error, CustomStringConvertible {
        case micDenied, startFailed
        var description: String {
            self == .micDenied
                ? String(localized: "Microphone access was denied", comment: "Voice recording error")
                : String(localized: "Couldn’t start recording", comment: "Voice recording error")
        }
    }

    func start(entry: MemoryItem.Entry, vault: Vault) async throws {
        guard !isRecording else { return }
        guard await AVAudioApplication.requestRecordPermission() else { throw RecError.micDenied }
        self.vault = vault
        self.entry = entry

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(MemoryItem.newID()).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
        ]
        let r = try AVAudioRecorder(url: url, settings: settings)
        guard r.record() else { throw RecError.startFailed }
        recorder = r
        fileURL = url
        let now = Date()
        startedAt = now
        isRecording = true
        log.info("voice recording started entry=\(entry.rawValue)")

        if ActivityAuthorizationInfo().areActivitiesEnabled {
            activity = try? Activity.request(attributes: .init(mode: .voice),
                                             content: .init(state: .init(startedAt: now), staleDate: nil))
        }
    }

    func stop() async {
        guard isRecording, let recorder, let fileURL else { return }
        recorder.stop()
        let duration = recorder.currentTime
        isRecording = false
        self.recorder = nil
        let started = startedAt ?? Date()
        startedAt = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        if let a = activity {
            activity = nil
            nonisolated(unsafe) let act = a     // Activity 非 Sendable；这里已不再从主 actor 访问它
            await act.end(nil, dismissalPolicy: .immediate)
        }
        log.info("voice recording stopped duration=\(duration)")

        guard let vault else { return }
        do {
            let (path, bytes) = try vault.importFile(fileURL, move: false)
            var item = MemoryItem(kind: .voice, capturedAt: started, entry: entry,
                                  assets: [.init(role: .original, path: path, mime: "audio/mp4", bytes: bytes)])
            item.title = String(localized: "Voice \(Int(duration.rounded())) sec", comment: "Default title of a voice memory; argument is duration in seconds")
            item.status = .processing
            try vault.upsert(item)
            onFinished?(item)

            // 端侧转写（失败不影响已保存的录音）。
            if let text = try? await Transcriber.transcribe(url: fileURL), !text.isEmpty {
                item.contentText = text
                item.userText = text        // 用户自己说的话：可作为指令来源
                item.title = Titler.title(for: item)
                item.status = .captured     // 交给 enrichTitles 生成更好的标题
                try vault.upsert(item)
                onFinished?(item)
            } else {
                item.status = .ready
                try vault.upsert(item)
            }
            try? FileManager.default.removeItem(at: fileURL)
        } catch {
            log.error("save voice failed: \(error)")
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
