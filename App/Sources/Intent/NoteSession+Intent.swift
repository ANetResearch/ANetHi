import Foundation
import HiCore
import HiDesign
import HiIntent
import SwiftUI
import UIKit

/// 意图路由接到会话上（意图规格 8、9）：输入框的模式词、发送、Change；`SessionIntentEnvironment` 是路由要做的每件事的真实实现。
extension NoteSession {
    // MARK: 输入 -> 判别的上下文

    /// 此刻的判别输入：via / Stage 占用者与年龄 / 上一次发送 / agent / 附件（含已缓存的 OCR 与场景）/ 文字。纯数据拼装在 `DecisionContextBuilder`（已单测）。
    func contextInput(via: InputVia = .typed) -> ContextInput {
        let stageSnap = StageMapper.snapshot(occupant: stage.occupant, since: stage.occupantSince, lastKept: router.lastKept, now: now)
        return ContextInput(via: via, stage: stageSnap, last: router.last, now: now, phoneAgent: localAgentAvailable, computerPaired: computerPaired,
                            attachments: attachments.compactMap { Self.signal(for: $0) }, text: trimmedDraft)
    }

    static func signal(for a: PendingAttachment, signals: MediaSignals? = nil) -> AttachmentSignal? {
        guard let kind = AttachmentMapping.kind(of: a.value, isScreenshot: a.isScreenshot) else { return nil }
        var link: String?
        if case .link(let u, _) = a.value { link = AttachmentMapping.linkLabel(url: u) }
        return AttachmentSignal(kind: kind, signals: signals ?? a.signals, link: link)
    }

    // MARK: 模式词

    /// 输入或附件或 Stage 变了：250 ms 后更新模式词（第一次立刻用规则给一个）。草稿清空（且没有附件）= 手选失效。
    func refreshModeWord() {
        updatePhotoQuestion()
        if trimmedDraft.isEmpty && attachments.isEmpty { router.inputCleared() }
        router.refreshSoon { [weak self] in self?.contextInput() ?? ContextInput() }
    }

    /// Jev finished loading (or was unloaded): the decision cached for the text in the composer came from the rules, which guess Keep below
    /// the task threshold. Drop it and decide again, so the mode word and the send agree with Jev (round 5: a request typed in the first
    /// seconds after a cold launch was kept as a note instead of starting the task).
    func intentEngineChanged() {
        router.invalidate()
        if !trimmedDraft.isEmpty || !attachments.isEmpty { refreshModeWord() }
    }

    /// 模式词菜单里选了一个（发送前手改）：记入纠正日志，词立刻换成它。
    func chooseMode(_ c: ModeChoice) {
        router.choose(c, for: contextInput())
        HiHaptics.selection()
    }

    // MARK: 附件的媒体信号（意图规格 7）

    /// 可分析的附件：图片 / 视频。其余 nil。
    static func mediaSource(_ a: PendingAttachment) -> (url: URL, isVideo: Bool)? {
        switch AttachmentMapping.kind(of: a.value, isScreenshot: a.isScreenshot) {
        case .image, .screenshot: if case .image(let u) = a.value { return (u, false) } else if case .file(let u, _) = a.value { return (u, false) }
        case .video: if case .file(let u, _) = a.value { return (u, true) }
        default: break
        }
        return nil
    }

    func startAnalysis(id: String, _ media: (url: URL, isVideo: Bool)) {
        analysisTasks[id]?.cancel()
        analysisTasks[id] = Task { [weak self] in
            let sig = media.isVideo ? await MediaAnalyzer.analyze(videoAt: media.url) : await MediaAnalyzer.analyze(imageAt: media.url)
            guard let self else { return }
            self.mediaCache[id] = sig
            if let i = self.attachments.firstIndex(where: { $0.id == id }) {
                self.attachments[i].signals = sig
                self.attachments[i].analyzing = false
            }
            self.analysisTasks[id] = nil
            self.refreshModeWord()
        }
    }

    func cancelAnalysis() {
        for (_, t) in analysisTasks { t.cancel() }
        analysisTasks = [:]
    }

    /// 发送时还没分析完的附件：最多再等 `timeout` 秒（分析在加入时就开始了，通常早已完成）。
    func waitForAnalysis(ids: [String], timeout: TimeInterval) async {
        let tasks = ids.compactMap { analysisTasks[$0] }
        guard !tasks.isEmpty else { return }
        await MediaAnalyzer.withLimit(timeout, fallback: ()) { for t in tasks { await t.value } }
    }

    // MARK: 发送

    struct PreparedSend {
        var input: SendInput
        var attachments: [PendingAttachment]
        /// 发送瞬间会用的模式（键盘去留用）：与模式词一致（同一上下文用已显示的判定）。
        var mode: IntentMode
        var text: String
        /// 发送瞬间的手选（输入框清空会让 `router.manual` 失效，这一次要照它做）。
        var manual: ManualIntent?
    }

    /// 发送的第一步（同步）：定下输入与模式。`HomeComposer` 在 Stage 让位（`driver.userSent()`）**之前**调用——reply 要看到发送时 Stage 上的东西。
    func prepareSend(manual choice: ModeChoice? = nil) -> PreparedSend? {
        guard canSend else { return nil }
        if let choice { router.choose(choice, for: contextInput()) }
        let input = SendInput(context: contextInput(), attachments: attachments.map(\.value))
        let mode = router.peek(input.context).resolved.mode
        photosAnswered()
        return PreparedSend(input: input, attachments: attachments, mode: mode, text: trimmedDraft, manual: router.manual)
    }

    /// 发送的第二步：**先清空输入、再做事**（P5：你的话轮 <= 100 ms 出现）。失败（没存上 / 没有 agent / 没人在等回答）把文字放回输入框。
    @discardableResult
    func perform(_ p: PreparedSend) async -> SendReceipt? {
        clearDraft()
        isAttachMenuOpen = false
        HiHaptics.soft()
        UserDefaults.standard.set(true, forKey: Self.firstSendKey)
        var input = p.input
        let waiting = p.attachments.filter(\.analyzing).map(\.id)
        if !waiting.isEmpty {
            await waitForAnalysis(ids: waiting, timeout: 0.7)
            input.context.attachments = p.attachments.compactMap { Self.signal(for: $0, signals: mediaCache[$0.id] ?? $0.signals) }
        }
        for a in p.attachments { mediaCache[a.id] = nil }
        let outcome = await router.send(input, manual: p.manual)
        if outcome.failed {
            restore(p, outcome)
            return nil
        }
        AccessibilityNotification.Announcement(IntentCopy.line(for: outcome).map(V4.render) ?? nL("Saved")).post()
        if store.hasMoreAfter { _ = await store.window(around: now, filter: .all) }
        try? await Task.sleep(for: .milliseconds(140))
        requestScroll("bottom", anchor: .bottom, animated: true)
        let receipt = SendReceipt(id: outcome.noteID, mode: outcome.mode, text: p.text, at: now)
        // Watercolor cards (doc 31 2.1): T1 note / T2 reminder, and the end of a chat conversation (T3 rule a).
        CardWiring.session = self
        var reminderFailed = false
        if case .todo(.failed) = outcome.kind { reminderFailed = true }
        CardTrigger.shared?.sent(receipt, reminderFailed: reminderFailed)
        return receipt
    }

    private func restore(_ p: PreparedSend, _ o: IntentOutcome) {
        draft = p.input.text
        attachments = p.attachments
        guard case .failed(let reason) = o.kind else { return }
        switch reason {
        case .save: notice = .saveFailed
        case .noAgent: model.toaster.show(V4.home(computerPaired ? "run.unavailable" : "intent.noagent"))
        case .answer, .noTarget: model.toaster.show(V4.home("intent.noreply"))
        }
        refreshModeWord()
    }

    /// 取草稿、按（手选或预测的）模式发送。键盘去留以外的调用（调试场景、测试、Voice Control）走这里。
    @discardableResult
    func sendDraft(manual: ModeChoice? = nil) async -> SendReceipt? {
        guard let p = prepareSend(manual: manual) else { return nil }
        return await perform(p)
    }

    nonisolated static let firstSendKey = "ui.firstSendDone"
    /// 第一次发送之前，空的 Home 上有一句话说 Hi 会做什么（意图规格 9）；发送过一次就不再出现。
    var hasSentBefore: Bool { UserDefaults.standard.bool(forKey: Self.firstSendKey) }

    // MARK: Change（发送后 5 秒）

    func changeMode(to c: ModeChoice) {
        HiHaptics.selection()
        Task { [weak self] in
            guard let self else { return }
            // Change on something said: its voice memory is settled again for the new mode (kept, tagged, or set aside).
            let voice = lastVoiceSend.flatMap { router.outcome?.id == $0.outcome ? $0.voiceID : nil }
            guard let o = await router.change(to: c) else { return }
            if let voice, !o.failed { settleVoice(o, voiceID: voice) }
            if o.failed, case .failed(let reason) = o.kind, reason == .noAgent { model.toaster.show(V4.home(computerPaired ? "run.unavailable" : "intent.noagent")) }
            AccessibilityNotification.Announcement(IntentCopy.line(for: o).map(V4.render) ?? "").post()
            try? await Task.sleep(for: .milliseconds(140))
            requestScroll("bottom", anchor: .bottom, animated: true)
        }
    }

    // MARK: Ask 的取消（撤销 / Change）

    func cancelAsk(_ id: String) {
        askTasks[id]?.cancel(); askTasks[id] = nil
        stage.requestedClear = id
        Task { [weak self] in
            // 等 Ask 流停止写库再删，否则它最后一次落盘会让删掉的记录复活。
            for _ in 0..<20 {
                guard let self else { return }
                if let a = (try? store.vault.ask(id: id)) ?? nil, a.state == .searching || a.state == .streaming { try? await Task.sleep(for: .milliseconds(50)); continue }
                break
            }
            self?.store.delete(id)
        }
    }

    // MARK: 对话回答的「Keep」

    /// 把一轮对话的回答记下（安静的 Keep）。回答是 Hi 写的：进 `contentText`（不进用户自己的 `userText`），同一轮只记一次（id 固定）。
    func keepChat(_ id: String) {
        guard let t = chat.turn(id), t.phase == .done, t.keptID == nil, !t.answer.isEmpty else { return }
        let mid = "mem_" + id
        if ((try? store.vault.get(id: mid)) ?? nil) == nil {
            let m = MemoryItem(id: mid, kind: .agentResult, capturedAt: now, entry: .hiInput, title: String(t.question.prefix(30)),
                               userText: nil, contentText: t.question + "\n\n" + t.answer, status: .ready)
            do { try store.vault.upsert(m) } catch { model.toaster.show(V4.home("save.fail")); return }
        }
        chat.markKept(id, memoryID: mid)
        CardWiring.live?.relinkChat(turnID: id, memoryID: mid)      // the conversation's card now belongs to the kept memory
        store.refresh(days: [now])
        HiHaptics.success()
        model.toaster.show(V4.home("toast.kept"))
    }
}

// MARK: - 路由的环境

/// `IntentEnvironment` 的真实实现：把路由要做的事接到会话、存储、本机 agent、提醒通知上。
@MainActor
final class SessionIntentEnvironment: IntentEnvironment {
    weak var session: NoteSession?

    init(session: NoteSession) { self.session = session }

    var now: Date { session?.now ?? Date() }
    var calendar: Calendar { session?.calendar ?? .current }

    // MARK: note / remind

    func keep(text: String, attachments: [Attachment]) async -> String? {
        guard let s = session else { return nil }
        let ids = await s.store.submit(text, attachments: attachments)
        guard let primary = ids.first, ((try? s.store.vault.get(id: primary)) ?? nil) != nil else { return nil }
        s.keptGroups[primary] = ids
        return primary
    }

    func deleteKept(_ id: String) {
        guard let s = session else { return }
        let ids = s.keptGroups[id] ?? [id]
        s.keptGroups[id] = nil
        HiHaptics.light()
        for i in ids { s.store.delete(i) }
    }

    func markTodo(_ id: String, text: String, due: ReminderDue?) {
        guard let s = session else { return }
        let tag: String
        if let due {
            let when = due.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute().locale(.hi))
            tag = V4.home("intent.todo.tag.at", when)
        } else {
            tag = V4.home("intent.todo.tag")
        }
        s.todoTags[id] = s.store.annotate(id, kind: .entity, text: tag)
    }

    func scheduleReminder(id: String, text: String, due: ReminderDue) async -> ReminderSchedule {
        guard let s = session else { return .failed }
        return await s.reminders.schedule(id: id, text: text, due: due, alarm: ReminderTime.asksForAlarm(text))
    }

    /// Round 6: the voice memory the words came from is the note (audio + transcript, saved before it was understood).
    /// Set aside by an earlier routing of the same words (Change from a question back to Keep): it comes back from Recently deleted.
    func keepSaid(_ source: String, text: String) async -> String? {
        guard let s = session, let m = (try? s.store.vault.get(id: source)) ?? nil else { return nil }
        if m.deletedAt != nil { s.store.undoDelete(source) }
        return m.id
    }

    /// Undo Keep / Remind on a voice memory: it stays (the recording); the to-do mark goes.
    func unkeepSaid(_ id: String) {
        guard let s = session else { return }
        if let tag = s.todoTags.removeValue(forKey: id) { s.store.dismissAnnotation(tag) }
    }

    func cancelReminder(id: String) { session?.reminders.cancel(id: id) }

    // MARK: recall / chat

    func recall(_ question: String, context: String?) async -> String? {
        guard let s = session else { return nil }
        return await s.askNow(question, context: context) ?? ""
    }

    func chat(_ message: String, context: String?) async -> String? {
        guard let s = session else { return nil }
        let id = s.chat.start(message, context: context)
        Task {
            try? await Task.sleep(for: .milliseconds(160))
            s.requestScroll("bottom", anchor: .bottom, animated: true)
        }
        return id
    }

    func cancelAnswer(_ id: String) {
        guard let s = session, !id.isEmpty else { return }
        if id.hasPrefix(StageMapper.chatPrefix) {
            s.chat.cancel(id)
            s.stage.requestedClear = id
        } else {
            s.cancelAsk(id)
        }
    }

    // MARK: task

    func startTask(_ text: String, place: TaskPlace, context: String?) -> String? {
        session?.startTask(text, place: place, context: context)
    }

    func cancelTask(_ id: String) async -> Bool {
        guard let s = session else { return false }
        return await s.cancelTask(id)
    }

    // MARK: reply

    func answerRun(_ id: String, _ text: String) async -> Bool {
        guard let s = session else { return false }
        return await s.answerRun(id, text)
    }

    func redirectRun(_ id: String, _ text: String) async -> Bool {
        guard let s = session else { return false }
        return await s.redirectRun(id, text)
    }

    func focusApproval(_ id: String, preselect: AffirmLabel?, said: String) {
        guard let s = session else { return }
        s.stage.approvalPreselect = StageState.ApprovalPreselect(id: id, choice: preselect, said: said)
        s.stage.requestedApprovalFocus = id
    }

    func amendNote(_ id: String, appending text: String) -> UndoAction? {
        guard let s = session, var m = (try? s.store.vault.get(id: id)) ?? nil else { return nil }
        let old = m.userText ?? ""
        m.userText = old.isEmpty ? text : old + "\n" + text
        guard (try? s.store.vault.upsert(m)) != nil else { return nil }
        s.store.refresh(days: [m.capturedAt])
        return { [weak s] in
            guard let s, var cur = (try? s.store.vault.get(id: id)) ?? nil else { return false }
            cur.userText = old.isEmpty ? nil : old
            guard (try? s.store.vault.upsert(cur)) != nil else { return false }
            s.store.refresh(days: [cur.capturedAt])
            return true
        }
    }

    // MARK: app

    func perform(_ command: AppCommand) -> Bool {
        guard let s = session else { return false }
        s.dismissKeyboard()
        switch command {
        case .setLanguage(let l): s.setLanguage(l)
        case .openPage(let p):
            switch p {
            case .memory: s.navigate(.go(.memory))
            case .tasks: s.navigate(.go(.tasks))
            case .approvals: s.navigate(.go(.approvals))
            case .agents: s.navigate(.go(.agents))
            case .settings: s.navigate(.go(.settings))
            case .insights: s.navigate(.go(.insights))
            case .calendar: s.navigate(.calendar)
            }
        case .search(let q): s.navigate(.search(q))
        case .undoLast, .deleteLastKept: break      // 路由自己处理
        }
        return true
    }
}
