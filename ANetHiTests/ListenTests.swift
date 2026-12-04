import Foundation
import HiCore
import Testing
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
}
