import AVFoundation
import HiCore
import HiDesign
import SwiftUI
import UIKit

// UX v3 §5.3 / §5.4：mic 手势状态机（`HiCore.MicGesture`，纯值、已单测）与引擎之间的执行层，以及 `+` 菜单动作。
// 状态机本体在 `Packages/HiKit/Sources/HiCore/Conversation/MicGesture.swift`。

/// 采集状态（输入区 / 线程冻结 / 抽屉按钮淡出都读它）。
enum CaptureState: Equatable, Sendable {
    case idle
    /// 手指已按下、还没判定轻点或按住：聆听视觉已进入，识别器已预热。
    case pressing
    case recording(locked: Bool)
    /// Round 7: a tapped recording ended by itself and is being understood (the mic still runs for the resume window). Not the
    /// recording look: the composer shows the mic, the Stage shows the frozen words and "Understanding".
    case heard
    case showAndTell
}

extension NoteSession {
    // MARK: 状态读取

    var capture: CaptureState {
        if model.showTell.isRecording { return .showAndTell }
        if mic.isHeard { return .heard }
        if mic.isRecording { return .recording(locked: mic.isLocked) }
        if mic.isListening { return .pressing }
        return .idle
    }
    /// 聆听模式（touch-down 起）：线程冻结成 20% 快照、抽屉按钮淡出。
    var isListening: Bool { mic.isListening }
    /// 录音期间页面必须禁用横向翻页（`HiRootView` 的 `scrollDisabled`）。
    var isPagerLocked: Bool { mic.disablesPager || model.showTell.isRecording }
    var recordingLevel: Float { model.voice.level }
    var recordingStartedAt: Date? { model.voice.startedAt }
    func recordingElapsed(at date: Date = Date()) -> TimeInterval { model.voice.startedAt.map { date.timeIntervalSince($0) } ?? 0 }

    // MARK: 输入（ComposerZone 的 MicButton 转发）

    private func uptime() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// 触摸落下。预热识别器（`warmUpHandler`）；280 ms 后若仍按着 -> 按住说话。
    func micTouchDown() {
        if model.showTell.isRecording { model.showTell.stop(); return }
        let t = uptime()
        let wasLocked = mic.isLocked
        perform(mic.handle(.touchDown(at: t)))
        guard !wasLocked, case .pressing = mic.state else { return }
        holdTask?.cancel()
        holdTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(MicGesture.holdThreshold))
            guard !Task.isCancelled, let self else { return }
            self.perform(self.mic.handle(.holdTimer(at: self.uptime())))
        }
    }

    func micTouchUp() { holdTask?.cancel(); perform(mic.handle(.touchUp(at: uptime()))) }
    /// 系统抢走触摸（滚动、弹层）。
    func micTouchCancelled() { holdTask?.cancel(); perform(mic.handle(.touchCancelled)) }
    /// 锁定态：`Done` 词（保存）。`Stop recording`（VoiceOver）也走这里。
    func micDone() { perform(mic.handle(.donePressed)) }
    /// 锁定态：`Discard` 词（丢弃音频，不产生条）。
    func micDiscard() { perform(mic.handle(.discardPressed)) }
    /// Round 7: "Keep listening" / "一直听" under the live words: this tapped recording no longer ends by itself.
    func micKeepListening() {
        guard mic.isLocked, model.listen.autoEnds else { return }
        HiHaptics.selection()
        model.listen.keepListening()
    }
    /// The "Keep listening" word is offered: a tapped recording (or an adopted Ask Hi capture) that still ends by itself.
    /// Not tied to `turn`: at the moment of heard the mic follows a beat after the capture, and the line must not flip to "until you
    /// stop" in between.
    var offersKeepListening: Bool {
        mic.isLocked && model.listen.autoEnds && model.listen.activeID == model.voice.currentID
    }

    // MARK: 副作用执行

    func perform(_ effects: [MicGesture.Effect]) {
        for e in effects {
            switch e {
            case .warmUp: warmUpHandler?(); IntentEngine.shared.warm()      // round 7: the partials are read while listening
            case .resumeListening: model.listen.resumeByTap()
            case .cancelWarmUp: cancelWarmUpHandler?()
            case .haptic(let h):
                switch h {
                case .soft: HiHaptics.soft()
                case .light: HiHaptics.light()
                case .rigid: HiHaptics.rigid()
                case .success: HiHaptics.success()
                case .error: HiHaptics.error()
                }
            case .startRecording(let locked): startVoiceGated(locked: locked)
            case .stopAndSave(let offerUndo): stopVoice(offerUndo: offerUndo)
            case .discardRecording: discardVoice()
            }
        }
    }

    /// Granted: record. Never asked: the system prompt at once (spec 5.7), then a locked recording on Allow. Off (denied, or
    /// restricted by Screen Time / a profile, which the system reports as denied): the honest line + Open Settings on the Stage,
    /// on every press (round 5, docs/design/ux-v4/32-round5.md).
    private func startVoiceGated(locked: Bool) {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            startVoice(locked: locked)
        case .denied:
            holdTask?.cancel()
            perform(mic.handle(.startFailed))
            micDenied()
        default:
            perform(mic.handle(.externalStop))
            holdTask?.cancel()
            HiHaptics.impactLight()
            PermissionCoordinator.shared.gate(.mic, onDenied: { [weak self] in self?.micDenied() }) { [weak self] in
                // Allowed: start as a tap (locked); the finger is long gone by the time the prompt is answered.
                guard let self, !self.model.voice.isRecording else { return }
                let t = self.uptime()
                self.perform(self.mic.handle(.touchDown(at: t)))
                self.perform(self.mic.handle(.touchUp(at: t + 0.01)))
            }
        }
    }

    /// The microphone is off for Hi: one honest line and Open Settings on the Stage (StageDriver.micNotice), every time.
    func micDenied() {
        micDeniedTick += 1
        say(.micDenied, seconds: 6)
    }

    private func startVoice(locked: Bool) {
        guard !model.voice.isRecording else { return }
        voiceStartPending = true
        startTask = Task { [weak self] in
            guard let self else { return }
            defer { self.voiceStartPending = false }
            do {
                try await self.model.voice.start(entry: .hiInput, vault: self.store.vault, locked: locked)
                // Round 6: what is said into the Home mic goes through the router like typed text once transcribed.
                // Round 7: a tap says one thing: it ends by itself when the owner is done (a hold is the owner's to end).
                if let id = self.model.voice.currentID {
                    self.model.listen.follow(id)
                    if locked { self.model.listen.listen(to: id) }
                }
                self.store.refreshTail()
                self.requestScroll("bottom", anchor: .bottom, animated: true)
            } catch {
                self.perform(self.mic.handle(.startFailed))
                if case VoiceRecorder.RecError.micDenied = error { self.micDenied() }
                else if case VoiceRecorder.RecError.noSpace = error { self.say(.noSpace) }
                else { self.say(.voiceStartFailed) }
            }
        }
    }

    private func stopVoice(offerUndo: Bool) {
        Task { [weak self] in
            guard let self else { return }
            await self.startTask?.value
            let id = self.model.voice.currentID
            await self.model.voice.stop()
            self.store.refreshTail()
            if let id, !self.model.listen.isFollowing(id) { AccessibilityNotification.Announcement(nL("Saved")).post() }
            if offerUndo, let id {
                let u = VoiceUndo(id: id, expiresAt: self.now.addingTimeInterval(HiNote.undoSeconds))
                self.voiceUndo = u
                self.undoTask?.cancel()
                self.undoTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(HiNote.undoSeconds))
                    if !Task.isCancelled, self?.voiceUndo == u { self?.voiceUndo = nil }
                }
            }
            try? await Task.sleep(for: .milliseconds(120))
            self.requestScroll("bottom", anchor: .bottom, animated: true)
        }
    }

    /// 丢弃 = 停录保存再软删除（7 天可找回），Toast 带 6 s `Undo`（规格 3.2 / 5.3）。
    private func discardVoice() {
        Task { [weak self] in
            guard let self else { return }
            await self.startTask?.value       // 先等启动完成：启动中按丢弃时 id 此刻才有
            let id = self.model.voice.currentID
            self.model.listen.abandon(id)     // thrown away (an Ask Hi capture or a Home recording): nothing is routed
            self.discardedVoiceID = id
            await self.model.voice.stop()
            guard let id else { self.store.refreshTail(); return }      // 还没开始录就丢弃：没有可撤销的东西，静默
            self.store.delete(id)
            self.store.refreshTail()
            self.model.toaster.show(V4.home("toast.discarded"), action: (V4.home("toast.undo"), { [weak self] in
                guard let self else { return }
                self.undoDelete(id)
                self.discardedVoiceID = nil
                self.store.refreshTail()
            }))
        }
    }

    /// 5 s Undo：删除刚按住录下的语音（沿用引擎的删除逻辑：软删除 + 7 天找回）。
    func undoVoice() {
        guard let u = voiceUndo else { return }
        voiceUndo = nil
        undoTask?.cancel()
        model.listen.unfollow(u.id)          // undone before it was understood: nothing is routed
        store.delete(u.id)
    }

    /// 采集引擎侧状态变化（来电、路由丢失、Show & Tell 起止）。由 `observeEngine()` 自动调用。
    func engineChanged() {
        // Round 7: the capture ended by itself (heard) or the owner talked on (resumed): the mic follows.
        if mic.isLocked, model.voice.isRecording, model.listen.activeID == model.voice.currentID, model.listen.turn == .heard || model.listen.turn == .ending {
            perform(mic.handle(.heard))
        } else if mic.isHeard, model.voice.isRecording, model.listen.turn == .listening {
            perform(mic.handle(.resumed))
        }
        if mic.isRecording, !voiceStartPending, !model.voice.isRecording { perform(mic.handle(.interrupted)) }
        // Started from outside the mic ("Ask Hi" / a Control / a deep link): Home shows it as a locked recording.
        else if !mic.isRecording, !voiceStartPending, model.voice.isRecording { holdTask?.cancel(); perform(mic.handle(.externalStart)) }
        // AppModel 的非错误提示 / 错误 / 「快速写」入口 -> 会话（v2 在 NoteScreen 里做，v3 由会话自己做）。
        if let n = model.lastNotice { model.lastNotice = nil; say(.text(n)) }
        if let e = model.lastError { model.lastError = nil; say(.text(e)) }
        if model.focusInputToken != lastFocusToken { lastFocusToken = model.focusInputToken; noteCaptureEntry(); menu.openNow(.home); requestFocus() }
    }

    /// 用 Observation 追踪引擎的 `isRecording`，变化时回调（不依赖任何视图在场）。
    func observeEngine() {
        withObservationTracking {
            _ = model.voice.isRecording
            _ = model.listen.turn
            _ = model.showTell.isRecording
            _ = model.lastNotice
            _ = model.lastError
            _ = model.focusInputToken
        } onChange: { [weak self] in
            Task { @MainActor in self?.engineChanged(); self?.observeEngine() }
        }
    }

    // MARK: `+` 菜单

    /// 点 `+` 菜单的一行。选择器类（照片 / 截图 / 相机）设 `pickerRequest`，由 `ComposerZone` 呈现；
    /// 其余直接执行。菜单随后关闭。
    func attach(_ verb: AttachVerb) {
        isAttachMenuOpen = false
        switch verb {
        case .photo: pickerRequest = .photos
        case .screenshot: pickerRequest = .screenshots
        case .tell: model.showTell.start(vault: store.vault)
        case .camera:
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                // Off (now, or "Don't Allow" just now): the honest line + Open Settings, not a dead row (round 5 review).
                PermissionCoordinator.shared.gate(.camera, onDenied: { [weak self] in self?.say(.cameraDenied, seconds: 6) }) { [weak self] in
                    self?.pickerRequest = .camera
                }
            } else { say(.cameraUnavailable) }
        case .paste: if paste() == .nothing { say(.nothingToPaste) }
        case .link:
            let pb = UIPasteboard.general
            if let u = pb.url ?? pb.string.flatMap({ URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }), u.scheme?.hasPrefix("http") == true {
                draft = u.absoluteString
            }
            requestFocus()
        }
    }

    /// 读剪贴板：链接 / 图片 -> 附件；文字 -> 追加进草稿；空 -> `.nothing`（调用方出 `Nothing to paste.`）。
    @discardableResult
    func paste() -> PasteOutcome {
        let pb = UIPasteboard.general
        if let u = pb.url ?? pb.string.flatMap({ URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }).flatMap({ $0.scheme?.hasPrefix("http") == true ? $0 : nil }) {
            addAttachment(.init(title: u.host() ?? u.absoluteString, icon: .link, value: .link(u)))
            return .attached
        } else if let img = pb.image, let data = img.jpegData(compressionQuality: 0.9) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("paste-\(UUID().uuidString.prefix(6)).jpg")
            try? data.write(to: url)
            addAttachment(.init(title: nL("Pasted image"), icon: .image, value: .image(url)))
            return .attached
        } else if let s = pb.string, !s.isEmpty {
            draft += (draft.isEmpty ? "" : "\n") + s
            return .appendedText
        }
        return .nothing
    }

    /// 选择器返回的图片 / 相机照片 -> 附件。
    func addPickedImage(_ url: URL, title: String? = nil) {
        addAttachment(.init(title: title ?? nL("Photo"), icon: .image, value: .image(url)))
    }
}
