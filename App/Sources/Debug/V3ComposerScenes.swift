#if DEBUG
import Foundation
import HiCore
import HiDesign
import SwiftUI

/// WP2 拥有。输入区 / 采集的调试场景（规格 §13.5）。录音类场景用 `VoiceRecorder.debugSimulate` 假装在录
/// （模拟器没有麦克风输入），文字用 `-HiLiveScript`（缺省 `kv-cache`）喂进真实的 `StableText`。
enum V3ComposerScenes {
    private static var scriptName: String { DebugScenes.launch.liveScript ?? "kv-cache" }

    /// 设置草稿并让意图预测跑一遍。
    @MainActor private static func typing(_ session: NoteSession, _ text: String, paired: Bool = false) {
        if paired { session.debugPaired = true }
        session.draft = text
        session.updatePredictedIntent()
    }

    /// 进入录音态：走真实的 `MicGesture` 状态机（不开引擎），再让录音器显示为在录。
    @MainActor private static func recording(_ session: NoteSession, locked: Bool, script: String?, at t: Double, language: SpeechLanguage = .enUS, elapsed: TimeInterval = 18) {
        var m = session.mic
        _ = m.handle(.touchDown(at: 0))
        if locked { _ = m.handle(.touchUp(at: 0.1)) } else { _ = m.handle(.holdTimer(at: 0.3)) }
        session.mic = m
        let voice = session.model.voice
        let state = script.map { LiveSpeechScript.state($0, at: t) }
        voice.debugSimulate(locked: locked, elapsed: elapsed, language: language, live: (state?.failed ?? false) ? .failed : .running)
        if let state { voice.debugFeed(state.text) }
    }

    @MainActor static func register() {
        DebugScenes.register(name: "composer-rest") { _ in }
        DebugScenes.register(name: "typing-keep") { s in typing(s, "Pricing page looks good. The new tiers start at 12 per seat.") }
        DebugScenes.register(name: "typing-ask") { s in typing(s, "What did I decide about the quote last week?") }
        DebugScenes.register(name: "typing-hand") { s in typing(s, "send Mia the quote tomorrow morning", paired: true) }
        DebugScenes.register(name: "typing-six-lines") { s in
            typing(s, "Notes from the call with the Research team: they want the cache numbers broken down by model, the new queue moved behind the gateway, and a short write-up by Friday so that the pricing page can go live on Monday. Also ask Mia whether the invoice template changed, and remind me to book the room for the review on the 12th. One more thing: the staging keys expire next week.")
        }
        DebugScenes.register(name: "typing-slash") { s in typing(s, "/") }
        DebugScenes.register(name: "attach-menu") { s in
            s.isAttachMenuOpen = true
        }
        DebugScenes.register(name: "attach-with-items") { s in
            s.addAttachment(.init(title: V3.composer("attach.photo"), icon: .image, value: .image(URL(fileURLWithPath: "/dev/null"))))
            s.addAttachment(.init(title: V3.composer("attach.shot"), icon: .scan, value: .image(URL(fileURLWithPath: "/dev/null"))))
            typing(s, "Both of these for Mia")
        }

        DebugScenes.register(name: "recording-hold") { s in
            recording(s, locked: false, script: scriptName, at: 3.5, language: SpeechLanguage.current, elapsed: 7)
        }
        DebugScenes.register(name: "recording-locked") { s in
            recording(s, locked: true, script: nil, at: 0, language: SpeechLanguage.current, elapsed: 4)
        }
        DebugScenes.register(name: "recording-live-mixed") { s in
            recording(s, locked: true, script: scriptName, at: 4.0, language: SpeechLanguage.current)
        }
        DebugScenes.register(name: "recording-live-fail") { s in
            recording(s, locked: true, script: "fail-midway", at: 3.0, language: .enUS)
        }
        DebugScenes.register(name: "recording-chip-zh") { s in
            recording(s, locked: true, script: "kv-cache", at: 4.0, language: .zhCN, elapsed: 31)
        }
        DebugScenes.register(name: "recording-ax3") { s in
            recording(s, locked: true, script: "en-only", at: 4.0, language: .enUS)
        }
        // 肉眼看节奏：实时播放脚本（`-HiScene recording-live-play`）。
        DebugScenes.register(name: "recording-live-play") { s in
            recording(s, locked: true, script: nil, at: 0, language: SpeechLanguage.current, elapsed: 0)
            await LiveSpeechScript.play(scriptName, on: s.model.voice)
        }

        // 发送起飞：冻结在 `-HiPause send-lift:0.5`。
        DebugScenes.register(name: "send-lift") { s in
            typing(s, "Remind me to send Mia the quote")
            s.sendWithLift()
        }
    }
}
#endif
