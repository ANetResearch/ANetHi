import Foundation
import HiCore
import HiDesign
import HiIntent
import SwiftUI
import UIKit

/// 启动 / 停止任务的公开契约（意图规格 11；意图路由（`SessionIntentEnvironment`）只调这里）。`TaskPlace` 来自 HiIntent（where 头）。
extension NoteSession {
    /// 本机 agent 现在能不能开始一次运行（有模型可用）。与「Reach this phone from my computer」开关无关。
    var localAgentAvailable: Bool { localAgent.isAvailable }

    /// 有没有电脑已经配对。`false` 时 `.computer` 的任务不会丢：它排队，配对后再发（沿用既有的 QUEUED 文案）。
    var computerPaired: Bool { isPaired }

    /// 开始一个任务。返回任务 id（本机：`loc_…`，电脑：任务草稿的 id）；做不到时返回 nil。
    /// - `.phone`：交给本机内核（`HarnessInput(origin: .user)`），Stage 出现 run 卡。没有模型 / 空文字时返回 nil。
    /// - `.computer`：起草一个 ANet 任务（沿用 `handToAgent`：Stage 上有 Send / Edit，未配对时诚实地说「排队」）。没有指令中心（夹具）时返回 nil。
    /// - `context`：附件的 OCR / 文字。本机：作为数据附在任务后面，且该运行标 tainted（凡有副作用都要问）；电脑：附在任务文字后面。
    @discardableResult
    func startTask(_ text: String, place: TaskPlace, context: String? = nil) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        switch place {
        case .phone:
            guard let id = localAgent.start(t, context: context) else { return nil }
            HiHaptics.impactLight()
            Task {
                try? await Task.sleep(for: .milliseconds(160))
                requestScroll("bottom", anchor: .bottom, animated: true)
            }
            return id
        case .computer:
            guard let hub else { return nil }
            let body = context.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : t + "\n\n---\n" + String($0.prefix(2000)) } ?? t
            let d = hub.draftTask(from: nil, text: body)
            if let agent = d.agent {
                // 与 `applyDefaultTrust` 同一条规则：代理页里设的默认档，封顶 T2。
                let level = min(2, AgentTrust.level(for: agent))
                if level != TrustLevel.askEveryStep.rawValue { hub.setTrust(d.id, TrustLevel(clamping: level)) }
            }
            store.refresh(days: [now])
            Task {
                try? await Task.sleep(for: .milliseconds(160))
                requestScroll("bottom", anchor: .bottom, animated: true)
            }
            return d.id
        }
    }

    /// 停下一个任务。返回 true = 在任何效果之前停下（本机：没开始过会改东西的工具；电脑：草稿 / 排队中被撤回）。
    /// 已在电脑上跑的任务会请求取消，但无法保证没有效果，返回 false。
    func cancelTask(_ id: String) async -> Bool {
        if id.hasPrefix("loc_") { return await localAgent.cancel(id) }
        guard let hub, let t = hub.task(id) else { return false }
        switch t.state {
        case .draft: hub.discardDraft(id); store.refresh(days: [now]); return true
        case .queued: hub.withdraw(id); store.refresh(days: [now]); return true
        case .sent, .running: await hub.cancel(taskID: id); store.refresh(days: [now]); return false
        default: return false
        }
    }

    // MARK: run 卡的动作

    /// `Keep`：把运行结果记进记忆。agent 写的字是数据：进 `contentText`，不进 `userText`；同一次运行只记一次（id 固定）。
    func keepRun(_ id: String) {
        guard let r = localAgent.run(id), r.phase == .done, r.keptID == nil, r.noteID == nil, !r.noteLookupPending, !r.result.isEmpty else { return }
        let mid = "mem_" + id
        if ((try? store.vault.get(id: mid)) ?? nil) == nil {
            let m = MemoryItem(id: mid, kind: .agentResult, capturedAt: now, entry: .agent, title: String(r.text.prefix(30)), contentText: r.result,
                               sourceApp: V4.pages("local.title"), status: .ready)
            do { try store.vault.upsert(m) } catch { model.toaster.show(V4.home("save.fail")); return }
        }
        localAgent.markKept(id, memoryID: mid)
        store.refresh(days: [now])
        HiHaptics.success()
        model.toaster.show(V4.home("toast.kept"))
    }

    /// `Open` on a finished run that saved its own note (a research report): the note's Peek, like a Trace row.
    func openRunNote(_ memoryID: String) {
        HiHaptics.selection()
        stage.open(.peek(entryID: memoryID))
    }

    func copyRun(_ id: String) {
        guard let r = localAgent.run(id), !r.result.isEmpty else { return }
        UIPasteboard.general.string = MarkdownPlain.text(r.result)      // model Markdown: copied as text, never raw markers
        HiHaptics.light()
        model.toaster.show(V4.home("toast.copied"))
    }

    func stopRun(_ id: String) {
        HiHaptics.impactLight()
        Task { _ = await cancelTask(id) }
    }

    /// run 卡上的 Pause：在下一个安全点停下（正在执行的工具调用做完并记下），之后 Resume 从检查点继续。
    func pauseRun(_ id: String) {
        guard let rid = localAgent.run(id)?.runID else { return }
        HiHaptics.impactLight()
        SystemPauses.shared.remove(rid.raw)                  // the owner's own pause: it stays paused until they resume it
        Task { _ = await HiRuntime.shared.presence?.pause(runID: rid.raw) }
    }

    /// 暂停的运行继续（run 卡上的 Resume）。App 在前台：内核直接接着跑；同时再申请一次后台持续处理。
    func resumeRun(_ id: String) {
        guard let rid = localAgent.run(id)?.runID else { return }
        HiHaptics.impactLight()
        SystemPauses.shared.remove(rid.raw)
        Task { _ = await HiRuntime.shared.presence?.resume(runID: rid.raw) }
    }

    /// 改方向（文档 17 §4 `steer`）：对在做的运行说的话，在下一个回合边界交给它（不打断正在执行的工具调用）。暂停着的运行同时继续：
    /// 给了新指示就是要它接着做。幂等：同一句话的 requestID 固定，重发不会交两次。
    @discardableResult
    func redirectRun(_ id: String, _ text: String) async -> Bool {
        let wasPaused = localAgent.run(id)?.phase == .paused
        guard await localAgent.redirect(id, text), let rid = localAgent.run(id)?.runID else { return false }
        if wasPaused { _ = await HiRuntime.shared.presence?.resume(runID: rid.raw) }
        return true
    }

    /// agent 问了问题：意图路由把 `reply`（Stage 上是 agent 的提问）送到这里。
    @discardableResult
    func answerRun(_ id: String, _ text: String) async -> Bool {
        let ok = await localAgent.answer(id, text)
        if !ok { model.toaster.show(V4.home("run.answer.fail")) }
        return ok
    }
}
