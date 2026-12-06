import Foundation
import HiCore
import HiIntent
import Testing
import UserNotifications
@testable import ANetHi

/// "Ask Hi" plumbing (round 5, docs/design/ux-v4/32-round5.md, voice). The capture itself runs in VoiceUITests on the simulator.
@Suite struct ListenTests {
    /// `anethi://listen` exists only in debug builds (round 5 review: a release build would let any app or page start the mic).
    @Test func listenDeepLinkParses() {
        #expect(AppDeepLink.parse(URL(string: "anethi://listen")!) == .listen)
        #expect(AppDeepLink.parse(URL(string: "hi://listen")!) == .listen)
        #expect(AppDeepLink.parse(URL(string: "anethi://note")!) == .note)
    }

    /// Settings shows the Action Button guide only on phones that have the button; the 13 Pro Max gets Back Tap.
    @Test func actionButtonModels() {
        #expect(!DeviceTraits.hasActionButton(model: "iPhone14,3"))      // 13 Pro Max (the owner's second phone)
        #expect(!DeviceTraits.hasActionButton(model: "iPhone15,4"))      // 15
        #expect(DeviceTraits.hasActionButton(model: "iPhone16,1"))       // 15 Pro
        #expect(DeviceTraits.hasActionButton(model: "iPhone16,2"))       // 15 Pro Max
        #expect(DeviceTraits.hasActionButton(model: "iPhone17,5"))       // 16e
        #expect(DeviceTraits.hasActionButton(model: "iPhone18,2"))       // 17 Pro Max
        #expect(DeviceTraits.hasActionButton(model: "iPhone19,2"))       // 18 Pro Max and later
        #expect(!DeviceTraits.hasActionButton(model: "iPad16,3"))
        #expect(!DeviceTraits.hasActionButton(model: "arm64"))
    }

    /// The mic gesture adopts a capture the Action Button started, so Home's Stop / Done / Discard drive it.
    @Test func homeAdoptsAnExternalStart() {
        var m = MicGesture()
        _ = m.handle(.externalStart)
        #expect(m.isRecording && m.isLocked)
    }

    /// Two stops inside the finalize window (round 5 review: Stop on Home and the end of speech, or two Action Button presses):
    /// the recording is saved once, the second stop and a cancel in that window do nothing, and the recorder ends idle.
    @MainActor @Test func aSecondStopWhileFinishingDoesNothing() async throws {
        VoiceRecorder.fakeMicOverride = true
        VoiceRecorder.fakeFinalizeOverride = 0.4
        defer { VoiceRecorder.fakeMicOverride = nil; VoiceRecorder.fakeFinalizeOverride = nil }
        let vault = try Vault(directory: FileManager.default.temporaryDirectory.appendingPathComponent("listen-\(UUID())"))
        let rec = VoiceRecorder()
        var finished: [MemoryItem.Status] = []
        rec.onFinished = { finished.append($0.status) }
        try rec.debugStartFake(entry: .actionButton, vault: vault)
        let id = try #require(rec.currentID)
        let first = Task { await rec.stop() }
        try await Task.sleep(for: .milliseconds(100))
        #expect(rec.isRecording && rec.isFinishing)
        await rec.stop()                       // the second stop returns at once
        rec.cancel()                           // and a cancel in the window does not delete what is being saved
        #expect(rec.isFinishing)
        await first.value
        #expect(!rec.isRecording && !rec.isFinishing)
        #expect(finished == [.processing, .ready])
        #expect(try vault.get(id: id) != nil)
    }

    /// Mic off on a cold launch (round 5 review): the press can come before any Home session installed `onDenied`. The denial
    /// waits and is shown once when Home installs it; later denials are shown at once.
    @MainActor @Test func aDenialBeforeHomeExistsIsShownWhenHomeArrives() {
        let c = ListenCapture(model: nil)
        c.denied()
        var shown = 0
        c.onDenied = { shown += 1 }
        #expect(shown == 1)
        c.onDenied = { shown += 1 }            // a second Home session: nothing left to replay
        #expect(shown == 1)
        c.denied()
        #expect(shown == 2)
    }

    // MARK: round 6

    /// A Home mic recording is followed from its start: once the transcript is in, the words go to the router (`deliver`), and the
    /// Trace says "Understanding…" until the router has decided.
    @MainActor @Test func aHomeRecordingIsRoutedOnceTranscribed() async throws {
        let c = ListenCapture(model: nil)
        var got: [(String, String)] = []
        c.deliver = { t, id in got.append((t, id)) }
        c.follow("mem_a")
        var item = MemoryItem(id: "mem_a", kind: .voice, entry: .hiInput, status: .processing)
        c.voiceFinished(item)                  // saved, not transcribed yet
        #expect(c.isFollowing("mem_a") && got.isEmpty)
        item.userText = "30s后提醒我一下"
        item.status = .captured
        c.voiceFinished(item)
        try await Task.sleep(for: .milliseconds(100))
        #expect(got.count == 1 && got.first?.0 == "30s后提醒我一下" && got.first?.1 == "mem_a")
        #expect(!c.isFollowing("mem_a"))
        c.voiceFinished(item)                  // a later retry of the transcription is not routed again
        try await Task.sleep(for: .milliseconds(50))
        #expect(got.count == 1)
    }

    /// Discarded / undone before it was understood, or nothing was heard: nothing is routed, and the Trace lets go of it.
    @MainActor @Test func aDiscardedOrSilentRecordingIsNotRouted() async throws {
        let c = ListenCapture(model: nil)
        var got = 0
        c.deliver = { _, _ in got += 1 }
        c.follow("mem_b")
        c.voiceFinished(MemoryItem(id: "mem_b", kind: .voice, entry: .hiInput, status: .processing))
        c.unfollow("mem_b")
        c.voiceFinished(MemoryItem(id: "mem_b", kind: .voice, entry: .hiInput, userText: "buy milk", status: .captured))
        c.follow("mem_c")
        c.voiceFinished(MemoryItem(id: "mem_c", kind: .voice, entry: .hiInput, status: .processing))
        c.voiceFinished(MemoryItem(id: "mem_c", kind: .voice, entry: .hiInput, status: .ready))      // silence: no words
        try await Task.sleep(for: .milliseconds(50))
        #expect(got == 0 && !c.isFollowing("mem_b") && !c.isFollowing("mem_c"))
    }

    /// A recording that is not followed (a "Record with Hi" control capture, a recovered orphan) stays a voice memory.
    @MainActor @Test func anUnfollowedRecordingIsNotRouted() async throws {
        let c = ListenCapture(model: nil)
        var got = 0
        c.deliver = { _, _ in got += 1 }
        c.voiceFinished(MemoryItem(id: "mem_d", kind: .voice, entry: .control, userText: "call mom", status: .captured))
        try await Task.sleep(for: .milliseconds(50))
        #expect(got == 0)
    }

    /// The Action Button diagnostic: codes read as their four characters, and it survives a relaunch (UserDefaults).
    @Test func actionButtonDiagnostic() throws {
        #expect(ActionButtonDiagnostic.describe(code: 561015905) == "561015905 '!pla'")
        #expect(ActionButtonDiagnostic.describe(code: 561145187) == "561145187 '!rec'")
        #expect(ActionButtonDiagnostic.describe(code: -50) == "-50")
        let d = try #require(UserDefaults(suiteName: "diag-\(UUID())"))
        var x = ActionButtonDiagnostic(at: Date(timeIntervalSince1970: 1_800_000_000), path: .backgroundFailed, fromControl: true, appState: 2, locked: true)
        x.sessionStep = "active"; x.sessionCode = 561015905; x.liveActivity = "started"
        x.save(d)
        #expect(ActionButtonDiagnostic.load(d) == x)
    }

    /// "30s后提醒我" rings 30 s after it was said: a time-interval notification counted from the scheduling moment; a clock time
    /// stays a calendar match (it follows the wall clock).
    @Test func shortRemindersAreTimeIntervals() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_007)
        let rel = ReminderDue(date: now.addingTimeInterval(30), whenKey: "", hasTimeOfDay: true, isDeadline: false, after: 30)
        let t = try #require(SystemReminderScheduler.trigger(for: rel, now: now.addingTimeInterval(4)) as? UNTimeIntervalNotificationTrigger)
        #expect(t.timeInterval == 26)              // the permission prompt took 4 s: it still rings 30 s after the words
        let late = try #require(SystemReminderScheduler.trigger(for: rel, now: now.addingTimeInterval(40)) as? UNTimeIntervalNotificationTrigger)
        #expect(late.timeInterval == 1)
        let abs = ReminderDue(date: now.addingTimeInterval(3600), whenKey: "", hasTimeOfDay: true, isDeadline: false)
        #expect(SystemReminderScheduler.trigger(for: abs, now: now) is UNCalendarNotificationTrigger)
    }

    /// The receipt says a short duration as said, and a clock time from an hour and a half up.
    @Test func receiptDurations() {
        #expect(IntentCopy.duration(0.2) == nil)
        #expect(IntentCopy.duration(30)?.contains("30") == true)
        #expect(IntentCopy.duration(90)?.contains("30") == true)
        #expect(IntentCopy.duration(300)?.contains("5") == true)
        #expect(IntentCopy.duration(3600) != nil)
        #expect(IntentCopy.duration(5400) == nil)
    }
}
