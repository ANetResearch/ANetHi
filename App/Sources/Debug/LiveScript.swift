#if DEBUG
import Foundation
import HiCore

/// UX v3 §13.8 `-HiLiveScript kv-cache|fail-midway|en-only`：脚本化的实时转写喂入（模拟器没有麦克风 / 语音资产时用它截图）。
/// 脚本是一串带时间戳的 `volatile / final / fail`，喂进真实的 `StableText` 状态机，所以三档墨色、只增不缩的行为与真机一致。
/// （v2 的 `LiveScript`（DebugLaunch.swift）是便笺命令脚本，与此无关。）
enum LiveSpeechScript {
    enum Step: Sendable { case volatile(String), final(String), fail }
    struct Entry: Sendable { var t: Double; var step: Step }

    static let names = ["kv-cache", "fail-midway", "en-only"]

    static func entries(_ name: String) -> [Entry] {
        switch name {
        case "en-only":
            return [
                .init(t: 0.4, step: .volatile("Okay")),
                .init(t: 0.9, step: .volatile("Okay so the KV")),
                .init(t: 1.4, step: .volatile("Okay so the KV cache")),
                .init(t: 1.9, step: .volatile("Okay so the KV Cache hit rate")),
                .init(t: 2.5, step: .final("Okay so the KV Cache hit rate ")),
                .init(t: 3.0, step: .volatile("went up after")),
                .init(t: 3.5, step: .volatile("went up after we moved the")),
                .init(t: 4.0, step: .volatile("went up after we moved the agent to the new qu")),
            ]
        case "fail-midway":
            return [
                .init(t: 0.5, step: .volatile("I want to write down the")),
                .init(t: 1.0, step: .final("I want to write down the plan for Friday. ")),
                .init(t: 2.0, step: .fail),
            ]
        default: // kv-cache：中英混说
            return [
                .init(t: 0.4, step: .volatile("好的")),
                .init(t: 0.9, step: .volatile("好的，我们把")),
                .init(t: 1.4, step: .volatile("好的，我们把 KV")),
                .init(t: 1.9, step: .volatile("好的，我们把 KV Cache 命中")),
                .init(t: 2.5, step: .final("好的，我们把 KV Cache 命中率提升了 37%，")),
                .init(t: 3.0, step: .volatile("然后让")),
                .init(t: 3.5, step: .volatile("然后让 Agent 去把代码")),
                .init(t: 4.0, step: .volatile("然后让 Agent 去把代码拉下来测一")),
            ]
        }
    }

    /// 脚本播到 `t` 秒时的状态（确定性，截图用）。
    static func state(_ name: String, at t: Double) -> (text: StableText, failed: Bool) {
        var s = StableText()
        var failed = false
        for e in entries(name) where e.t <= t {
            switch e.step {
            case .volatile(let v): s.volatile(v)
            case .final(let f): s.final(f)
            case .fail: failed = true
            }
        }
        return (s, failed)
    }

    /// 脚本的结束时间。
    static func duration(_ name: String) -> Double { entries(name).map(\.t).max() ?? 0 }

    /// 实时播放（真机 / 模拟器上肉眼看节奏）：每步按时间戳喂给录音器。
    @MainActor static func play(_ name: String, on voice: VoiceRecorder) async {
        var s = StableText()
        var last = 0.0
        for e in entries(name) {
            try? await Task.sleep(for: .milliseconds(Int((e.t - last) * 1000)))
            last = e.t
            switch e.step {
            case .volatile(let v): s.volatile(v)
            case .final(let f): s.final(f)
            case .fail: voice.debugSetLive(.failed)
            }
            voice.debugFeed(s)
        }
    }
}
#endif
