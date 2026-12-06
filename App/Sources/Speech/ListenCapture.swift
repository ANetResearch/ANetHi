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
    /// Round 6: voice memories whose words go through the router (Ask Hi captures and Home mic recordings), from the stop until
    /// the router has decided. The Trace says "Transcribing…" / "Understanding…" for them, never "Kept: voice" before it is.
    private(set) var following: Set<String> = []
    enum End: String, Equatable { case secondPress, speechEnded, noSpeech, stopped, discarded, denied, failed }

    /// Round 7 (docs/design/ux-v4/36-round7.md, voice): where the active capture is. Home's mic and Stage read it.
    /// - listening: recording; ends by itself when the person is done (unless `autoEnds` is off: "Keep listening").
    /// - heard: the person seems done. Home leaves the recording look and shows "Understanding"; the mic still runs for the
    ///   resume window, so talking on (or a tap on the mic) continues the same recording.
    /// - ending: stopping, saving and transcribing; then the router.
    enum Turn: Equatable { case listening, heard, ending }
    private(set) var turn: Turn?
    /// The active capture ends by itself (off after "Keep listening").
    private(set) var autoEnds = false
    /// Classifies a still partial transcript while listening (installed by the Home session: the intent router read through
    /// `SaidCompleteness`). Not installed (a cold launch before Home exists): no verdict, so the patient 1.5 s.
    @ObservationIgnored var classify: (@MainActor (String) async -> UtteranceEndpointer.Verdict?)?
    @ObservationIgnored private var endpointer: UtteranceEndpointer?
    @ObservationIgnored private var classifying = false
    /// Debug counters / tests: the last partial classification (ms, end to end through the router) and how many there were.
    @ObservationIgnored private(set) var lastClassifyMs: Double?
    @ObservationIgnored private(set) var classifyCount = 0
    /// Debug counters / tests: the verdict at the last "heard" and how many times talking on resumed a capture (this launch).
    @ObservationIgnored private(set) var lastHeardVerdict: UtteranceEndpointer.Verdict?
    @ObservationIgnored private(set) var resumeCount = 0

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
    /// Home mic recordings being followed (round 6), with when they started: a long one (a meeting recap) stays a voice memory.
    @ObservationIgnored private var homeStarts: [String: Date] = [:]
    /// Longer than this, a Home mic recording is a recap, kept as it is; it is not read as one request.
    static let routeLimit: TimeInterval = 120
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
        if diag != nil {
            // The first buffer comes a moment after the start: give it up to a second for the diagnostic.
            Task { [weak self] in
                for _ in 0..<25 where self?.model?.voice.firstAudioAt == nil { try? await Task.sleep(for: .milliseconds(40)) }
                self?.completeDiagnostic()
            }
        }
    }

    // MARK: the Action Button on the Lock Screen (round 6)

    /// The diagnostic of the press in progress: the foreground fallback (`press` after `continueInForeground`) completes it.
    @ObservationIgnored private var diag: ActionButtonDiagnostic?
    @ObservationIgnored private var diagStarted: TimeInterval = 0
    /// How long the background start waits for the first audio buffer before it counts as "no audio".
    static let firstAudioWait: Duration = .milliseconds(1200)

    /// The Ask Hi intent ran while Hi was not in front (`ListenIntent` / `AskHiControlIntent`, `AudioRecordingIntent`, round 6).
    /// - Recording: a second press, it ends the capture (`.ended`).
    /// - Unlocked phone, or no microphone permission yet: nothing to try here; the intent opens Hi and it listens in front.
    /// - Locked: start recording now, without Face ID. The recording Live Activity is requested first (AudioRecordingIntent's
    ///   rule), then the audio session is activated from inside the intent, then the engine. Recording = audio arrived within
    ///   `firstAudioWait`. Apple DTS (forum 856176, Nov 2026) says this is refused outside CallKit / PushToTalk (`setActive` fails with
    ///   561015905); it is still tried properly, and the result goes to the diagnostic, so a device press settles it.
    func pressInBackground(from source: Source) async -> ListenBackgroundResult {
        guard let model else { return .openApp }
        let app = UIApplication.shared
        diagStarted = ProcessInfo.processInfo.systemUptime
        var d = ActionButtonDiagnostic(at: Date(), path: .unlocked, fromControl: source == .control, appState: app.applicationState.rawValue,
                                       locked: !app.isProtectedDataAvailable)
        defer { diag = d; d.save() }
        if model.voice.isRecording || stoppingID != nil || model.voice.isFinishing {
            d.path = .secondPress
            await press(entry: .actionButton, from: source)
            return .ended
        }
        #if DEBUG
        let force = ProcessInfo.processInfo.arguments.contains("-HiForceBackgroundListen") || UserDefaults.standard.bool(forKey: "hi.debug.forceBackgroundListen")
        #else
        let force = false
        #endif
        guard d.locked || force else { d.path = .unlocked; return .openApp }
        guard AVAudioApplication.shared.recordPermission == .granted else { d.path = .needsPermission; return .openApp }
        guard !busy else { d.path = .secondPress; return .ended }
        busy = true
        defer { busy = false }
        do {
            try await model.voice.start(entry: .actionButton, vault: vault?() ?? model.vault, locked: true, activityFirst: true)
        } catch {
            d.liveActivity = model.voice.lastActivityResult
            if case VoiceRecorder.RecError.audioSession(let step, let code) = error { d.sessionStep = step; d.sessionCode = code }
            else { d.sessionStep = String(describing: error).prefix(40).description }
            d.path = .backgroundFailed
            log.info("ask hi: background start refused (\(String(describing: error))); opening Hi")
            return .openApp
        }
        d.liveActivity = model.voice.lastActivityResult
        let deadline = ContinuousClock.now.advanced(by: Self.firstAudioWait)
        while model.voice.firstAudioAt == nil, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(40)) }
        guard let first = model.voice.firstAudioAt else {
            d.path = .backgroundSilent
            model.voice.cancel()
            log.info("ask hi: background start gave no audio; opening Hi")
            return .openApp
        }
        d.firstAudioMs = Int(first.timeIntervalSince(d.at) * 1000)
        d.path = .backgroundRecording
        HiHaptics.rigid()
        if source == .control { UserDefaults.standard.set(true, forKey: Self.controlRanKey) }
        activeID = model.voice.currentID
        lastEnd = nil
        log.info("ask hi: listening from the Lock Screen id=\(self.activeID ?? "-")")
        watch()
        return .recording
    }

    /// `continueInForeground` threw: the phone was not unlocked. A background recording goes on; otherwise nothing more happens.
    func foregroundFailed(_ error: String) {
        guard var d = diag ?? ActionButtonDiagnostic.load() else { return }
        d.foregroundError = String(error.prefix(80))
        diag = d
        d.save()
    }

    /// The fallback reached listening in front: the time it took, and to the first audio.
    private func completeDiagnostic() {
        guard var d = diag, let model else { return }
        diag = nil
        guard d.path != .backgroundRecording, d.path != .secondPress else { return }
        let elapsed = ProcessInfo.processInfo.systemUptime - diagStarted
        guard elapsed < 60 else { return }           // a later, unrelated press
        d.foregroundMs = Int(elapsed * 1000)
        if let first = model.voice.firstAudioAt { d.firstAudioMs = Int(first.timeIntervalSince(d.at) * 1000) }
        d.save()
    }

    /// The intent ran outside Hi's process or before Hi's hooks existed (it can only open Hi): noted for the diagnostic.
    static func noteNotInApp(fromControl: Bool) {
        ActionButtonDiagnostic(at: Date(), path: .notInApp, fromControl: fromControl, appState: -1, locked: false).save()
    }

    /// "Microphone is off" on Home, now or as soon as a Home session installs `onDenied`.
    func denied() {
        if let onDenied { onDenied() } else { pendingDenied = true }
    }

    /// The person discarded it on Home (`x`): nothing is routed.
    func abandon(_ id: String? = nil) {
        if let id { unfollow(id) }
        activeID = nil
        turn = nil
        stopWatching()
        lastEnd = .discarded
    }

    /// Round 7: a tapped Home mic recording says one thing, like Ask Hi: it ends by itself when the person is done. Called when it
    /// starts (after `follow`).
    func listen(to id: String) {
        guard let model, model.voice.currentID == id, activeID == nil else { return }
        activeID = id
        lastEnd = nil
        log.info("voice: listening for the end id=\(id)")
        watch()
    }

    /// "Keep listening" / "一直听": this recording no longer ends by itself (Stop / Done ends it, as before round 7).
    func keepListening() {
        guard activeID != nil, turn == .listening || turn == .heard else { return }
        endpointer?.keepListening()
        autoEnds = false
        turn = .listening
        log.info("voice: keep listening")
    }

    /// A tap on the mic while heard: not done after all, the same recording continues.
    func resumeByTap() {
        guard turn == .heard else { return }
        endpointer?.resumeByTap(at: ProcessInfo.processInfo.systemUptime)
        turn = .listening
        resumeCount += 1
        log.info("voice: resumed by a tap")
    }

    /// The words of `id` are on their way to the router (recording, saving, transcribing or being understood).
    /// A Home recording longer than `routeLimit` is a recap and is not on its way.
    func isOnItsWay(_ id: String) -> Bool {
        if let started = homeStarts[id], Date().timeIntervalSince(started) > Self.routeLimit { return false }
        return activeID == id || routing.contains(id) || following.contains(id) || pending.contains { $0.1 == id }
    }

    /// Round 6 (owner: the Home mic kept "帮我调研一下康冠科技" as a voice memo): a recording started from the Home mic is routed
    /// like typed text once its transcript is in (`NoteSession.routeDictation`). Called when it starts.
    func follow(_ id: String) {
        routing.insert(id)
        homeStarts[id] = Date()
    }

    /// Thrown away (Discard, Undo) before it was routed: nothing is routed.
    func unfollow(_ id: String) {
        routing.remove(id)
        following.remove(id)
        homeStarts[id] = nil
        pending.removeAll { $0.1 == id }
    }

    func isFollowing(_ id: String) -> Bool { following.contains(id) }

    // MARK: end of speech

    private func watch() {
        monitor?.cancel()
        guard model != nil else { return }
        endpointer = UtteranceEndpointer(startedAt: ProcessInfo.processInfo.systemUptime)
        autoEnds = true
        turn = .listening
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, let model = self.model, !Task.isCancelled, self.stoppingID == nil else { return }
                guard model.voice.isRecording, !model.voice.isFinishing, model.voice.currentID == self.activeID else {
                    // Ended elsewhere (Stop / Done on Home, the Live Activity, a call): the transcript still gets routed.
                    if self.lastEnd == nil { self.lastEnd = .stopped }
                    if self.turn != nil { self.turn = .ending }
                    await self.settle(self.activeID)
                    return
                }
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-HiListenHold") { continue }     // UI tests: only a press ends it
                #endif
                guard var ep = self.endpointer else { return }
                let now = ProcessInfo.processInfo.systemUptime
                let decision = ep.feed(at: now, level: model.voice.level, transcript: model.voice.liveText.fullText)
                let ask = ep.textToClassify(at: now)
                self.endpointer = ep
                if let ask { self.classifyPartial(ask) }
                switch decision {
                case .keepListening: continue
                case .endNoSpeech: await self.end(.noSpeech); return
                case .heard(let v):
                    // Round 7: the recording look leaves now (light haptic); the mic runs on for the resume window.
                    self.turn = .heard
                    self.lastHeardVerdict = v
                    HiHaptics.light()
                    log.info("voice: heard (\(v?.rawValue ?? "no verdict", privacy: .public), \(ep.silenceNeeded, format: .fixed(precision: 1), privacy: .public) s of silence)")
                case .resume:
                    self.turn = .listening
                    self.resumeCount += 1
                    log.info("voice: talking on, resumed")
                case .commit:
                    await self.end(.speechEnded)
                    return
                }
            }
        }
    }

    /// Asks the intent model about a still partial transcript (one at a time; a newer partial waits for the next still moment).
    private func classifyPartial(_ text: String) {
        guard let classify, !classifying else { return }
        classifying = true
        Task { [weak self] in
            let t0 = ContinuousClock.now
            let v = await classify(text)
            guard let self else { return }
            self.classifying = false
            let d = ContinuousClock.now - t0
            let ms = Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
            self.lastClassifyMs = ms
            self.classifyCount += 1
            guard let v else { return }
            self.endpointer?.setVerdict(v, for: text)
            log.info("voice: partial read as \(v.rawValue, privacy: .public) in \(ms, format: .fixed(precision: 1), privacy: .public) ms (\(text.count, privacy: .public) chars)")
        }
    }

    private func stopWatching() {
        monitor?.cancel(); monitor = nil
        endpointer = nil
        autoEnds = false
        if activeID == nil { turn = nil }
    }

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
            // Nothing was said within 5 s: stop silently and keep nothing (doc 20 section 2).
            activeID = nil
            turn = nil
            unfollow(id)
            model.voice.cancel()
            HiHaptics.light()
            return
        }
        turn = .ending
        if why != .speechEnded { HiHaptics.success() }       // the end of speech already gave its light haptic at "heard"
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
        turn = nil
        stopWatching()
        lastEnd = .failed
    }

    // MARK: the transcript -> the router

    /// `VoiceRecorder.onFinished`: called once when the file is saved (processing) and again when the transcript is in.
    func voiceFinished(_ item: MemoryItem) {
        guard item.id == activeID || routing.contains(item.id) else { return }
        if item.id == activeID { activeID = nil; turn = nil; stopWatching(); routing.insert(item.id) }
        if item.status == .processing {
            // Saved (the stop): a Home recording longer than `routeLimit` is a recap and stays a voice memory.
            if let started = homeStarts.removeValue(forKey: item.id), Date().timeIntervalSince(started) > Self.routeLimit {
                routing.remove(item.id)
                log.info("voice: long recording kept as a voice memory id=\(item.id)")
                return
            }
            following.insert(item.id)
            return
        }
        homeStarts[item.id] = nil
        routing.remove(item.id)
        var text = (item.userText ?? item.contentText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        #if DEBUG
        // `-HiListenSay "<words>"`: what the simulator's silent microphone "heard" (VoiceUITests drives the router with it).
        let a = ProcessInfo.processInfo.arguments
        if let i = a.firstIndex(of: "-HiListenSay"), i + 1 < a.count { text = a[i + 1] }
        #endif
        // No words (silence, or transcription failed): the voice memory stays as it is, nothing to route. Saved before understood.
        guard !text.isEmpty else { following.remove(item.id); return }
        let id = item.id
        following.insert(id)
        if let deliver { Task { await deliver(text, id); self.following.remove(id) } } else { pending.append((text, id)) }
    }

    private func flushPending() {
        guard let deliver, !pending.isEmpty else { return }
        let items = pending
        pending = []
        Task { for (t, id) in items { await deliver(t, id); self.following.remove(id) } }
    }
}
