import Testing
@testable import HiCore

@Suite struct MicGestureTests {
    private func drive(_ m: inout MicGesture, _ inputs: [MicGesture.Input]) -> [MicGesture.Effect] {
        inputs.flatMap { m.handle($0) }
    }

    @Test func tapStartsLockedRecording() {
        var m = MicGesture()
        var fx = m.handle(.touchDown(at: 10))
        #expect(fx == [.warmUp])                                       // 预热先于 280 ms 判定
        #expect(m.isListening && m.disablesPager && !m.isRecording)    // 按下阶段：聆听视觉 + 禁用翻页，但还没开录
        fx = m.handle(.touchUp(at: 10.1))
        #expect(fx == [.startRecording(locked: true), .haptic(.light)])
        #expect(m.isLocked && m.isRecording && m.showsStop && m.showsDiscardDone)
    }

    @Test func holdStartsUnlockedAndReleaseSavesWithUndo() {
        var m = MicGesture()
        _ = m.handle(.touchDown(at: 0))
        #expect(m.handle(.holdTimer(at: 0.1)).isEmpty)                  // 太早的定时器忽略
        let start = m.handle(.holdTimer(at: 0.28))
        #expect(start == [.startRecording(locked: false), .haptic(.soft)])
        #expect(m.isRecording && !m.isLocked && !m.showsDiscardDone)    // 按住时不显示 Discard / Done
        let end = m.handle(.touchUp(at: 3))
        #expect(end == [.stopAndSave(offerUndo: true), .haptic(.success)])
        #expect(m.state == .idle && !m.disablesPager)
    }

    @Test func lockedStopByTappingSquareOrDone() {
        var m = MicGesture()
        _ = drive(&m, [.touchDown(at: 0), .touchUp(at: 0.1)])
        // 点 square：下一次按下 + 抬起 = 停止并保存（无 Undo）
        #expect(m.handle(.touchDown(at: 5)).isEmpty)
        #expect(m.handle(.touchUp(at: 5.05)) == [.stopAndSave(offerUndo: false), .haptic(.success)])
        #expect(m.state == .idle)

        _ = drive(&m, [.touchDown(at: 6), .touchUp(at: 6.1)])
        #expect(m.handle(.donePressed) == [.stopAndSave(offerUndo: false), .haptic(.success)])
        #expect(m.state == .idle)
    }

    @Test func discardOnlyInLockedMode() {
        var m = MicGesture()
        #expect(m.handle(.discardPressed).isEmpty)                      // idle：忽略
        _ = m.handle(.touchDown(at: 0)); _ = m.handle(.holdTimer(at: 0.3))
        #expect(m.handle(.discardPressed).isEmpty && m.isRecording)     // 按住中：没有 Discard
        _ = m.handle(.touchUp(at: 1))
        _ = drive(&m, [.touchDown(at: 2), .touchUp(at: 2.1)])
        #expect(m.handle(.discardPressed) == [.discardRecording, .haptic(.light)])
        #expect(m.state == .idle)
    }

    @Test func tapNeverFiresHoldAfterRelease() {
        var m = MicGesture()
        _ = drive(&m, [.touchDown(at: 0), .touchUp(at: 0.1)])           // 已锁定
        #expect(m.handle(.holdTimer(at: 0.28)).isEmpty)                 // 迟到的定时器不得二次开录
        #expect(m.isLocked)
    }

    @Test func releaseJustPastThresholdWithoutTimerStillSaves() {
        var m = MicGesture()
        _ = m.handle(.touchDown(at: 0))
        let fx = m.handle(.touchUp(at: 0.3))                            // 定时器还没来得及触发
        #expect(fx == [.startRecording(locked: false), .stopAndSave(offerUndo: true)])
        #expect(m.state == .idle)
    }

    @Test func cancelledTouchWhilePressingStartsNothing() {
        var m = MicGesture()
        _ = m.handle(.touchDown(at: 0))
        #expect(m.handle(.touchCancelled) == [.cancelWarmUp])
        #expect(m.state == .idle && !m.disablesPager)
    }

    @Test func cancelledTouchWhileHoldingSaves() {
        var m = MicGesture()
        _ = m.handle(.touchDown(at: 0)); _ = m.handle(.holdTimer(at: 0.3))
        #expect(m.handle(.touchCancelled) == [.stopAndSave(offerUndo: true), .haptic(.success)])
        #expect(m.state == .idle)
    }

    @Test func cancelledTouchWhileLockedKeepsRecording() {
        var m = MicGesture()
        _ = drive(&m, [.touchDown(at: 0), .touchUp(at: 0.1)])
        _ = m.handle(.touchDown(at: 2))
        #expect(m.handle(.touchCancelled).isEmpty)
        #expect(m.handle(.touchUp(at: 3)).isEmpty && m.isLocked)        // 取消后的抬起不算停止
    }

    @Test func interruptionResetsWithoutSavingTwice() {
        var m = MicGesture()
        _ = drive(&m, [.touchDown(at: 0), .touchUp(at: 0.1)])
        #expect(m.handle(.interrupted).isEmpty)                         // 引擎已自行保存已录部分
        #expect(m.state == .idle)
        _ = m.handle(.touchDown(at: 5)); _ = m.handle(.holdTimer(at: 5.3))
        #expect(m.handle(.interrupted).isEmpty && m.state == .idle)
    }

    @Test func startFailureResets() {
        var m = MicGesture()
        _ = drive(&m, [.touchDown(at: 0), .touchUp(at: 0.1)])
        #expect(m.handle(.startFailed) == [.haptic(.error)])
        #expect(m.state == .idle)
    }

    @Test func externalStopFromAnyState() {
        var m = MicGesture()
        _ = m.handle(.touchDown(at: 0))
        #expect(m.handle(.externalStop) == [.cancelWarmUp] && m.state == .idle)
        _ = drive(&m, [.touchDown(at: 1), .touchUp(at: 1.1)])
        #expect(m.handle(.externalStop).isEmpty && m.state == .idle)
    }

    @Test func pagerLockedFromTouchDownToEnd() {
        var m = MicGesture()
        #expect(!m.disablesPager)
        _ = m.handle(.touchDown(at: 0)); #expect(m.disablesPager)
        _ = m.handle(.touchUp(at: 0.1)); #expect(m.disablesPager)
        _ = m.handle(.donePressed); #expect(!m.disablesPager)
    }

    /// Action Button / "Ask Hi" / a Control started the engine: Home adopts it as locked, then Done / Stop / Discard work as usual.
    @Test func externalStartIsAdoptedAsLocked() {
        var m = MicGesture()
        #expect(m.handle(.externalStart).isEmpty)
        #expect(m.state == .locked(armed: false) && m.isRecording && m.showsStop)
        #expect(m.handle(.donePressed) == [.stopAndSave(offerUndo: false), .haptic(.success)])
        #expect(m.state == .idle)
        // A finger already down on the mic when the button is pressed: adopted too (no second recording).
        _ = m.handle(.touchDown(at: 0))
        #expect(m.handle(.externalStart).isEmpty && m.state == .locked(armed: false))
        #expect(m.handle(.discardPressed) == [.discardRecording, .haptic(.light)])
        // Already recording: ignored.
        _ = drive(&m, [.touchDown(at: 1), .touchUp(at: 1.1)])
        #expect(m.handle(.externalStart).isEmpty && m.state == .locked(armed: false))
    }

    // MARK: round 7: a tap says one thing; Hi notices when you are done

    /// Auto-end: the recording look leaves at once (no Stop, not listening), the engine is still running for the resume window,
    /// the pager stays locked; the engine's stop then brings it to idle without a second save.
    @Test func heardLeavesTheRecordingLook() {
        var m = MicGesture()
        _ = drive(&m, [.touchDown(at: 0), .touchUp(at: 0.1)])
        #expect(m.handle(.heard).isEmpty)                               // the light haptic is the engine side's
        #expect(m.state == .heard && m.isHeard)
        #expect(!m.showsStop && !m.showsDiscardDone && !m.isLocked && !m.isListening)
        #expect(m.isRecording && m.disablesPager)
        #expect(m.handle(.donePressed).isEmpty && m.handle(.discardPressed).isEmpty && m.state == .heard)
        #expect(m.handle(.interrupted).isEmpty && m.state == .idle)     // the engine committed: stop, save, route
    }

    /// Talking on inside the window: back to the same tapped recording, Stop again.
    @Test func talkingOnResumesTheSameRecording() {
        var m = MicGesture()
        _ = drive(&m, [.touchDown(at: 0), .touchUp(at: 0.1), .heard])
        #expect(m.handle(.resumed).isEmpty)
        #expect(m.state == .locked(armed: false) && m.showsStop && m.isRecording)
        #expect(m.handle(.donePressed) == [.stopAndSave(offerUndo: false), .haptic(.success)])
    }

    /// A tap on the mic while heard continues too: no new recording, and the lift that follows does not stop it.
    @Test func tapWhileHeardContinues() {
        var m = MicGesture()
        _ = drive(&m, [.touchDown(at: 0), .touchUp(at: 0.1), .heard])
        #expect(m.handle(.touchDown(at: 3)) == [.resumeListening, .haptic(.soft)])
        #expect(m.handle(.touchUp(at: 3.08)).isEmpty)
        #expect(m.handle(.holdTimer(at: 3.3)).isEmpty)
        #expect(m.state == .locked(armed: false) && m.isRecording)
    }

    /// Hold is yours: it never auto-ends (a stray `.heard` is ignored), release ends it.
    @Test func holdNeverAutoEnds() {
        var m = MicGesture()
        _ = drive(&m, [.touchDown(at: 0), .holdTimer(at: 0.28)])
        #expect(m.handle(.heard).isEmpty && m.state == .holding)
        #expect(m.handle(.resumed).isEmpty && m.state == .holding)
        #expect(m.handle(.touchUp(at: 9)) == [.stopAndSave(offerUndo: true), .haptic(.success)])
        // And nothing in idle.
        #expect(m.handle(.heard).isEmpty && m.state == .idle)
    }

    /// An Ask Hi capture adopted by Home ends by itself the same way.
    @Test func adoptedCaptureCanBeHeard() {
        var m = MicGesture()
        _ = m.handle(.externalStart)
        _ = m.handle(.heard)
        #expect(m.isHeard)
        #expect(m.handle(.externalStop).isEmpty && m.state == .idle)
    }
}
