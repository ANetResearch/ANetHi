#if DEBUG
import Foundation
import HiCore

/// UX v3 §13.8 `-HiLiveScript kv-cache|fail-midway|en-only`：脚本化的实时转写喂入（模拟器没有麦克风 / 语音资产时用它截图）。
/// 脚本是一串带时间戳的 `volatile / final / fail`，喂进真实的 `StableText` 状态机，所以三档墨色、只增不缩的行为与真机一致。
/// （v2 的 `LiveScript`（DebugLaunch.swift）是便笺命令脚本，与此无关。）
enum LiveSpeechScript {
    enum Step: Sendable { case volatile(String), final(String), fail }
    struct Entry: Sendable { var t: Double; var step: Step }

    static let names = ["kv-cache", "fail-midway", "en-only", "long-60s-en", "long-60s-zh", "short-en"]

    static func entries(_ name: String) -> [Entry] {
        switch name {
        case "short-en":
            return [
                .init(t: 0.4, step: .volatile("Remind me")),
                .init(t: 0.9, step: .volatile("Remind me to call Aria")),
                .init(t: 1.5, step: .volatile("Remind me to call Aria about the con")),
            ]
        case "long-60s-en":
            return longScript(enLong, step: 2)
        case "long-60s-zh":
            return longScript(zhLong, step: 4)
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

    /// 60 秒口述：每句分段变长（易变），句末定稿；最后一句停在易变态（尾巴还没定）。
    static func longScript(_ sentences: [String], step: Int) -> [Entry] {
        var out: [Entry] = []
        var t = 0.4
        let total = sentences.count
        for (i, sent) in sentences.enumerated() {
            let units: [String] = sent.contains(" ") && !sent.unicodeScalars.contains(where: { $0.value > 0x2E80 })
                ? sent.split(separator: " ").map(String.init) : sent.map(String.init)
            let join = units.count > 0 && sent.contains(" ") && !sent.unicodeScalars.contains(where: { $0.value > 0x2E80 }) ? " " : ""
            var k = step
            while k < units.count { out.append(.init(t: t, step: .volatile(units[..<k].joined(separator: join)))); t += 0.7; k += step }
            if i < total - 1 { out.append(.init(t: t, step: .final(sent + (join.isEmpty ? "" : " ")))); t += 0.5 }
            else { out.append(.init(t: t, step: .volatile(sent.dropLast(units.count > 3 ? 1 : 0).description))); t += 0.4 }
        }
        return out
    }

    static let enLong = [
        "Okay so I want to get this down before I forget it, because the call with Aria went longer than I planned.",
        "She said the contract deadline moves to Friday, and that the final numbers will arrive on Thursday morning.",
        "I should read clause nine again before the review, because the renewal terms changed from twelve months to twenty four.",
        "Also remind me to ask whether the deposit goes to the old account or the new one, since the email mentioned both.",
        "The review on Friday is at two in the afternoon, and Marcus wants to join, so I need to forward him the signed copy.",
        "One more thing, the cost table for Mia is still open, and she wants it by the end of next week.",
        "If the numbers change on Thursday, I will call Aria before the review instead of waiting, and I will write down what she says.",
        "And finally, I keep thinking that we should stop sending drafts by email, and put everything in one place.",
    ]
    static let zhLong = [
        "好的，我想趁还没忘记先记下来，因为和 Aria 的电话比我预想的要长。",
        "她说合同的截止日期改到了周五，最终的数字会在周四早上发过来。",
        "评审之前我应该再读一遍第九条，因为续约期限从十二个月改成了二十四个月。",
        "另外提醒我问一下定金是打到旧账号还是新账号，因为邮件里两个都提到了。",
        "周五的评审在下午两点，马库斯想参加，所以我得把签字版转发给他。",
        "还有一件事，给小米的成本表还没做完，她希望下周末之前拿到。",
        "如果周四的数字有变化，我会在评审之前直接给 Aria 打电话，而不是干等着，并且把她说的话记下来。",
        "最后，我一直觉得我们不应该再用邮件发草稿了，应该把所有东西放在一个地方。",
    ]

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
