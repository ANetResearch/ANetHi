import AVFoundation
import HiCore
import HiDesign
import Observation
import UIKit

/// "Ask Hi / 问 Hi" (docs/design/intent/20-guided-dictation.md section 3; round 5 design note, voice): one press opens Hi
/// straight into listening, the next press ends it, and so does the end of speech. What was said then goes through the normal
/// router (`NoteSession.routeDictation`), exactly like a typed send.
///
/// Owned by `AppModel`, not by the Home view: the Action Button / Control / Back Tap / Siri intent runs in the app process as the
/// app comes to the front, and the microphone starts here before any Home view has drawn (cold launch included). Home adopts the
/// running recorder as a locked recording (`MicGesture.Input.externalStart`), so its Stop / Done / Discard work as usual.
///
/// The recording itself is the ordinary voice capture (`VoiceRecorder`): saved before it is understood, live captions on the Stage,
/// a Live Activity while it runs (so it keeps going if the screen locks).
@MainActor @Observable
final class ListenCapture {
    /// The voice memory this capture is recording (nil = no Ask Hi capture running).
    private(set) var activeID: String?
    /// How the last capture ended (tests and the debug counters read it).
    private(set) var lastEnd: End?
    enum End: String, Equatable { case secondPress, speechEnded, noSpeech, stopped, discarded, denied, failed }

    /// The Home session routes the transcript (`NoteSession.routeDictation`). Not installed yet (cold launch, the capture outlived
    /// the view): the transcript waits in `pending` and is delivered when it is.
    @ObservationIgnored var deliver: (@MainActor (_ text: String, _ voiceID: String) async -> Void)? {
        didSet { flushPending() }
    }
    /// The microphone is off: Home shows its line + Open Settings. Not installed yet (a cold launch: the intent runs before any
    /// Home session exists): the denial waits in `pendingDenied` and is shown when it is (round 5 review).
    @ObservationIgnored var onDenied: (@MainActor () -> Void)? {
        didSet { if pendingDenied, let onDenied { pendingDenied = false; onDenied() } }
    }
    /// Where the voice memory goes: the Home session's store (the same vault as its mic and router), else the app's vault.
    @ObservationIgnored var vault: (@MainActor () -> Vault?)?

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var monitor: Task<Void, Never>?
    @ObservationIgnored private var routing: Set<String> = []
    @ObservationIgnored private var pending: [(String, String)] = []
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var pendingDenied = false
    /// The capture `end` is stopping (round 5 review): presses and the end-of-speech monitor leave it alone until the stop is done.
    @ObservationIgnored private var stoppingID: String?

    init(model: AppModel?) { self.model = model }

    /// Where a press came from. Only `.control` (the Ask Hi control: the Action Button's Controls entry, also Control Center) marks
    /// Settings' Action Button row; Siri, Back Tap shortcuts and the debug deep link do not (round 5 review: the row was honest only
    /// about "Ask Hi ran somehow").
    enum Source: Equatable { case control, intent, link }

    /// `@AppStorage` key for Settings' Action Button row: the Ask Hi control has started listening on this phone.
    static let controlRanKey = "hi.listen.controlRan"

    /// One press of the Action Button (or the Control, Back Tap, Siri, the debug `anethi://listen`). Recording -> end it (the
    /// second press always wins, also over a recording started from the mic). Otherwise start listening.
    func press(entry: MemoryItem.Entry = .actionButton, from source: Source = .intent) async {
        guard let model, !busy else { return }
        // A stop is already running (the end of speech, Stop on Home, the previous press): this press has nothing left to end.
        if stoppingID != nil || model.voice.isFinishing { log.info("ask hi: press ignored, already stopping"); return }
        if model.voice.isRecording {
            if activeID == nil { await model.voice.stop(); HiHaptics.success(); return }       // a mic / Control recording: save it
            await end(.secondPress)
            return
        }
        busy = true
        defer { busy = false }
        // Whatever page was open, the capture shows on Home (its Stage carries the live words and Stop).
        model.showMemory = false; model.showActivity = false
        model.pendingShellRoute = .go(.home)
        switch AVAudioApplication.shared.recordPermission {
        case .granted: break
        case .denied:
            lastEnd = .denied
            HiHaptics.error()
            denied()
            return
        default:
            // First use: the system prompt now (the app is in front; the intent opened it).
            guard await AVAudioApplication.requestRecordPermission() else {
                lastEnd = .denied
                await PermissionCoordinator.shared.refresh()
                denied()
                return
            }
            await PermissionCoordinator.shared.refresh()
        }
        do {
            do {
                try await model.voice.start(entry: entry, vault: vault?() ?? model.vault, locked: true)
            } catch {
                // On a cold launch the intent can run a moment before the scene is active, and the audio session refuses to
                // start until it is: wait for the app to be in front (up to 1.5 s) and try once more.
                switch error { case VoiceRecorder.RecError.micDenied, VoiceRecorder.RecError.noSpace: throw error; default: break }
                log.info("ask hi: first start failed (\(error)); retrying once the app is active")
                for _ in 0..<15 where UIApplication.shared.applicationState != .active { try? await Task.sleep(for: .milliseconds(100)) }
                try await model.voice.start(entry: entry, vault: vault?() ?? model.vault, locked: true)
            }
        } catch {
            lastEnd = .failed
            HiHaptics.error()
            log.error("ask hi: could not start listening: \(error)")
            switch error {
            case VoiceRecorder.RecError.micDenied: denied()
            case VoiceRecorder.RecError.noSpace: model.lastError = V3.thread("err.nospace")
            default: model.lastError = V3.thread("err.voice")
            }
            return
        }
        HiHaptics.rigid()
        if source == .control { UserDefaults.standard.set(true, forKey: Self.controlRanKey) }
        activeID = model.voice.currentID
        lastEnd = nil
        log.info("ask hi: listening id=\(self.activeID ?? "-")")
        watch()
    }

    /// "Microphone is off" on Home, now or as soon as a Home session installs `onDenied`.
    func denied() {
        if let onDenied { onDenied() } else { pendingDenied = true }
    }

    /// The person discarded it on Home (`x`): nothing is routed.
    func abandon() {
        stopWatching()
        activeID = nil
        lastEnd = .discarded
    }

    // MARK: end of speech

    private func watch() {
        monitor?.cancel()
        guard let model else { return }
        let started = ProcessInfo.processInfo.systemUptime
        monitor = Task { [weak self, weak model] in
            var ep = SpeechEndpointer(startedAt: started)
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, let model, !Task.isCancelled, self.stoppingID == nil else { return }
                guard model.voice.isRecording, !model.voice.isFinishing, model.voice.currentID == self.activeID else {
                    // Ended elsewhere (Stop / Done on Home, the Live Activity, a call): the transcript still gets routed.
                    if self.lastEnd == nil { self.lastEnd = .stopped }
                    await self.settle(self.activeID)
                    return
                }
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-HiListenHold") { continue }     // UI tests: only a press ends it
                #endif
                let len = model.voice.liveText.fullText.count
                switch ep.feed(at: ProcessInfo.processInfo.systemUptime, level: model.voice.level, transcriptLength: len) {
                case .keepListening: continue
                case .endNoSpeech: await self.end(.noSpeech); return
                case .endOfSpeech: await self.end(.speechEnded); return
                }
            }
        }
    }

    private func stopWatching() { monitor?.cancel(); monitor = nil }

    /// Ends the capture once: marked as stopping before the first await, so a press or the monitor arriving while the live
    /// transcript finalizes (up to 3 s) does not stop it a second time (round 5 review).
    private func end(_ why: End) async {
        guard let model, let id = activeID, stoppingID == nil, !model.voice.isFinishing else { return }
        stoppingID = id
        defer { stoppingID = nil }
        lastEnd = why
        stopWatching()
        log.info("ask hi: end \(why.rawValue)")
        if why == .noSpeech {
            // Nothing was said within 4 s: stop silently and keep nothing (doc 20 section 2).
            activeID = nil
            model.voice.cancel()
            HiHaptics.light()
            return
        }
        HiHaptics.success()
        await model.voice.stop()
        // `stop` reports the saved file (`voiceFinished`) before it returns; still active = it was not saved.
        if activeID == id { saveFailed(id) }
    }

    /// The recorder stopped elsewhere: wait for its stop to finish (finalize + save, a few seconds at most), then, if the file never
    /// reached `voiceFinished`, let go of the capture instead of showing it as running forever.
    private func settle(_ id: String?) async {
        guard let id, let model else { return }
        for _ in 0..<80 where model.voice.isFinishing { try? await Task.sleep(for: .milliseconds(100)) }
        if activeID == id, !model.voice.isRecording || model.voice.currentID != id { saveFailed(id) }
    }

    /// `VoiceRecorder.onSaveFailed`, or a stop that produced no saved file: nothing to route; the capture is over.
    func saveFailed(_ id: String) {
        guard activeID == id else { return }
        log.error("ask hi: the recording was not saved id=\(id)")
        activeID = nil
        stopWatching()
        lastEnd = .failed
    }

    // MARK: the transcript -> the router

    /// `VoiceRecorder.onFinished`: called once when the file is saved (processing) and again when the transcript is in.
    func voiceFinished(_ item: MemoryItem) {
        guard item.id == activeID || routing.contains(item.id) else { return }
        if item.id == activeID { activeID = nil; stopWatching(); routing.insert(item.id) }
        guard item.status != .processing else { return }
        routing.remove(item.id)
        var text = (item.userText ?? item.contentText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        #if DEBUG
        // `-HiListenSay "<words>"`: what the simulator's silent microphone "heard" (VoiceUITests drives the router with it).
        let a = ProcessInfo.processInfo.arguments
        if let i = a.firstIndex(of: "-HiListenSay"), i + 1 < a.count { text = a[i + 1] }
        #endif
        // No words (silence, or transcription failed): the voice memory stays as it is, nothing to route. Saved before understood.
        guard !text.isEmpty else { return }
        if let deliver { Task { await deliver(text, item.id) } } else { pending.append((text, item.id)) }
    }

    private func flushPending() {
        guard let deliver, !pending.isEmpty else { return }
        let items = pending
        pending = []
        Task { for (t, id) in items { await deliver(t, id) } }
    }
}
