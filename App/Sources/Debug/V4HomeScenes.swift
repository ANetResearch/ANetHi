#if DEBUG
import Foundation
import HiCore
import HiDesign
import HiIntent
import SwiftUI

/// WP2 拥有。`DebugScenes.bootstrap()` 已调用 `V4HomeScenes.register()`。
/// 每个场景 = 一个夹具（`-HiFixture`）+ 落地之后的动作。截图用 `scripts/shots.sh wp2 <scene> en light -HiFixture <fixture>`；对照表：
///
/// | 场景 | 夹具 | 额外参数 |
/// |---|---|---|
/// | marker-spike | – | （整屏画廊：3 段 5 个角标，EN + zh） |
/// | first-run | empty | |
/// | returning | returning | |
/// | kept-trace | typical-day | |
/// | typing / typing-keyboard-3lines | ask-3-sources | |
/// | recording-live / recording-long-60s / recording-release-handoff | typical-day | `-HiLiveScript` / `-HiPause handoff:0.5` |
/// | asking-thinking / ask-streaming | ask-3-sources | `-HiPause stream:0.5` |
/// | ask-done / ask-sources-open / ask-marker-preview / answer-actions-menu | ask-3-sources | `-HiDrawer marker:2` |
/// | ask-long | ask-long | |
/// | source-drawer | ask-3-sources | `-HiDrawer source:2` |
/// | source-drawer-deleted | ask-deleted-source | `-HiDrawer source:2` |
/// | what-was-sent | ask-with-redactions | `-HiDrawer sent` |
/// | ask-offline / ask-failed / ask-none | 同名 | |
/// | approval-low / approval-high / approval-queue-3 | 同名 | |
/// | approval-hold-50 | approval-high | `-HiPause hold-approve:0.5` |
/// | approval-during-recording | typical-day | |
/// | approval-while-asking | ask-3-sources | |
/// | task-draft / task-queued-unpaired / mic-denied | 同名 | |
/// | trace-peek | ask-3-sources | `-HiDrawer peek:last` |
/// | trace-peek-coalesced | burst-screenshots | `-HiDrawer peek:last` |
/// | send-override-menu / attach-menu | typical-day | |
enum V4HomeScenes {
    private static var lang: SpeechLanguage { SpeechLanguage.current }
    private static var zh: Bool { LanguageStore.current == .zhHans }

    /// 进入录音态：走真实的 `MicGesture` 状态机（不开引擎），再让录音器显示为在录。
    @MainActor static func recording(_ s: NoteSession, locked: Bool, script: String?, at t: Double, elapsed: TimeInterval) {
        var m = s.mic
        _ = m.handle(.touchDown(at: 0))
        if locked { _ = m.handle(.touchUp(at: 0.1)) } else { _ = m.handle(.holdTimer(at: 0.3)) }
        s.mic = m
        let voice = s.model.voice
        let state = script.map { LiveSpeechScript.state($0, at: t) }
        voice.debugSimulate(locked: locked, elapsed: elapsed, language: lang, live: (state?.failed ?? false) ? .failed : .running)
        if let state { voice.debugFeed(state.text) }
    }

    @MainActor static func present(_ s: NoteSession, ask id: String = HomeFixtures.mainAskID) {
        s.stage.requestedAskID = id
    }

    @MainActor static func fx(_ s: NoteSession) -> ThreadFixtures.Fx { ThreadFixtures.Fx(vault: s.store.vault, now: StreamFixtures.referenceNow) }

    @MainActor static func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

    @MainActor static func register() {
        CardScenes.register()         // watercolor cards (doc 31, 6.2): installs the -HiCards fixture store, registers cards-* scenes
        MotionScenes.register()       // round 5 motion evidence: timed focus / blur (doc 32)
        DebugScenes.registerGallery(name: "marker-spike") { _ in AnyView(MarkerSpike()) }
        ImeSelfTest.register()

        DebugScenes.register(name: "first-run") { _ in }
        DebugScenes.register(name: "returning") { s in
            await wait(250)
            s.stage.requestedOccupant = (.greeting(.home("hero.evening")), [])
        }
        DebugScenes.register(name: "kept-trace") { s in
            await wait(300)
            s.draft = zh ? "提醒我给 Aria 回电话谈合同" : "Remind me to call Aria about the contract"
            let r = await s.sendDraft(manual: ModeChoice(mode: .note))
            await wait(250)
            s.stage.keptPulse = r?.id
        }
        DebugScenes.register(name: "typing") { s in
            present(s)
            await wait(300)
            s.draft = zh ? "合同在哪里" : "where is the contract"
        }
        /// 键盘 UI 测试（`App/UITests/KeyboardUITests.swift`）：Stage 上有一条回答，输入区空闲，由测试自己点按。
        DebugScenes.register(name: "kb-answer") { s in
            present(s)
        }
        DebugScenes.register(name: "typing-keyboard-3lines") { s in
            present(s)
            await wait(300)
            s.draft = zh ? "提醒我给 Aria 打电话谈合同，顺便问问截止日期有没有改，还有周五评审要不要带上第九条的修改意见" : "Remind me to call Aria about the contract and ask whether the deadline moved, and whether to bring the clause nine edits to the Friday review"
            s.requestFocus()
            await wait(900)
        }

        // 录音
        DebugScenes.register(name: "recording-live") { s in
            await wait(250)
            let script = DebugScenes.launch.liveScript ?? (zh ? "kv-cache" : "kv-cache")
            recording(s, locked: false, script: script, at: 3.5, elapsed: 7)
        }
        DebugScenes.register(name: "recording-long-60s") { s in
            await wait(250)
            recording(s, locked: true, script: zh ? "long-60s-zh" : "long-60s-en", at: 60, elapsed: 60)
        }
        DebugScenes.register(name: "recording-release-handoff") { s in
            await wait(250)
            recording(s, locked: false, script: DebugScenes.launch.liveScript ?? "short-en", at: 3.5, elapsed: 7)
            await wait(500)
            s.mic = MicGesture()
        }

        // Ask
        DebugScenes.register(name: "asking-thinking") { s in
            let v = s.store.vault
            if var a = (try? v.ask(id: HomeFixtures.mainAskID)) ?? nil { a.state = .searching; a.answer = ""; a.model = ""; try? v.upsert(a); s.refreshToday() }
            await wait(150)
            present(s)
        }
        DebugScenes.register(name: "ask-streaming") { s in
            let v = s.store.vault
            if var a = (try? v.ask(id: HomeFixtures.mainAskID)) ?? nil {
                let f = DebugScenes.pauseFraction("stream") ?? 0.5
                let n = max(1, Int(Double(a.answer.count) * f))
                a.answer = String(a.answer.prefix(n)); a.state = .streaming
                try? v.upsert(a); s.refreshToday()
            }
            await wait(150)
            present(s)
        }
        for name in ["ask-done", "ask-long", "ask-offline", "ask-failed", "ask-none", "ask-marker-preview", "source-drawer", "source-drawer-deleted", "what-was-sent", "trace-peek-ask"] {
            DebugScenes.register(name: name) { s in await wait(150); present(s) }
        }
        DebugScenes.register(name: "ask-sources-open") { s in
            await wait(150); present(s)
            await wait(400)
            Motion.animate { s.stage.sourcesOpen = true }
        }
        DebugScenes.register(name: "answer-actions-menu") { s in
            await wait(150); present(s)
            await wait(700)
            s.stage.answerMenuOpen = true
        }

        // 审批
        for name in ["approval-low", "approval-high", "approval-queue-3"] { DebugScenes.register(name: name) { _ in } }
        DebugScenes.register(name: "approval-hold-50") { s in
            await wait(500)
            s.stage.holdProgress = DebugScenes.pauseFraction("hold-approve") ?? 0.5
            s.stage.isHolding = true
        }
        DebugScenes.register(name: "approval-during-recording") { s in
            await wait(250)
            recording(s, locked: true, script: "short-en", at: 3.5, elapsed: 12)
            await wait(500)
            let f = fx(s)
            f.pendingTask(id: "run", title: zh ? "回复 Aria" : "Reply to Aria")
            f.pendingApproval("low1", task: "run", zh ? "把草稿发给 Aria 的代理" : "Send the draft to Aria's agent", StreamFixtures.referenceNow.addingTimeInterval(-600), risk: 0, detail: zh ? "今天会有回复" : "reply expected today")
            s.refreshToday()
        }
        DebugScenes.register(name: "approval-while-asking") { s in
            let v = s.store.vault
            if var a = (try? v.ask(id: HomeFixtures.mainAskID)) ?? nil { a.state = .streaming; a.answer = String(a.answer.prefix(a.answer.count / 2)); try? v.upsert(a); s.refreshToday() }
            await wait(150); present(s)
            await wait(500)
            let f = fx(s)
            f.pendingTask(id: "run", title: zh ? "回复 Aria" : "Reply to Aria")
            f.pendingApproval("low1", task: "run", zh ? "把草稿发给 Aria 的代理" : "Send the draft to Aria's agent", StreamFixtures.referenceNow.addingTimeInterval(-600), risk: 0, detail: zh ? "今天会有回复" : "reply expected today")
            s.refreshToday()
            await wait(500)
            // 答案收尾 -> 审批接管，答案变 Trace `Answer ready`
            if var a = (try? v.ask(id: HomeFixtures.mainAskID)) ?? nil, let full = ThreadFixtures.fullAnswer { a.answer = full; a.state = .done; try? v.upsert(a); s.refreshToday() }
        }

        // 通知
        DebugScenes.register(name: "task-draft") { s in
            await wait(250)
            let agent = "Mac mini"
            s.stage.requestedOccupant = (.notice(StageNotice(kind: .taskDraft, title: .text(zh ? "给 Aria 写信谈合同" : "Write to Aria about the contract"), detail: .home("task.for", .text(agent), .int(1)),
                                                              actions: [.init(title: .home("task.send"), id: "send"), .init(title: .home("task.edit"), id: "edit")])), [])
        }
        DebugScenes.register(name: "task-queued-unpaired") { s in
            await wait(250)
            s.stage.requestedOccupant = (.notice(StageNotice(kind: .taskQueued, title: .text(zh ? "给 Aria 写信谈合同" : "Write to Aria about the contract"), detail: .home("unpaired.queued"),
                                                              actions: [.init(title: .home("pair"), id: "pair")])), [])
        }
        DebugScenes.register(name: "mic-denied") { s in
            await wait(250)
            s.stage.requestedOccupant = (.notice(StageDriver.micNotice), [])
        }

        // Trace / 菜单
        DebugScenes.register(name: "trace-peek") { _ in }
        DebugScenes.register(name: "trace-peek-coalesced") { _ in }
        DebugScenes.register(name: "send-override-menu") { s in
            await wait(250)
            s.draft = zh ? "提醒我周五给 Aria 回电话" : "Remind me to call Aria on Friday"
            await wait(500)
            s.stage.sendMenuOpen = true
        }
        DebugScenes.register(name: "attach-menu") { s in
            await wait(300)
            s.isAttachMenuOpen = true
        }
    }
}

extension ThreadFixtures {
    /// `approval-while-asking` 用：把主角 Ask 的答案补全（夹具里是 `ask-3-sources` 的那一句）。
    static var fullAnswer: String? {
        let zh = LanguageStore.current == .zhHans
        return zh ? "合同在周一的邮件笔记里[1]，Aria 说截止日期改到了周五[2][3]。" : "The contract is in your email note from Monday[1], and Aria said the deadline moved to Friday[2][3]."
    }
}
#endif
