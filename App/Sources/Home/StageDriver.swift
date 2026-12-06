import Foundation
import HiCore
import HiDesign
import HiIntent
import Observation
import SwiftUI
import UIKit

/// 把会话里正在发生的事（录音、审批、Ask、任务、通知、问候、流）翻译成仲裁器事件，写进 `session.stage`。
/// `HomeStage` 持有一个；一切规则在 `StageArbiter`（纯、已测），这里只做「观察 -> 事件 -> 写状态」。
@MainActor
final class StageDriver {
    unowned let session: NoteSession
    var stage: StageState { session.stage }

    private var started = false
    private var observing = false
    private var knownApprovals: Set<String> = []
    private var knownAsks: Set<String> = []
    private var knownTasks: Set<String> = []
    private var knownMarks: Set<String> = []
    private var busyAsks: Set<String> = []
    private var handoffTask: Task<Void, Never>?
    private var pulseTask: Task<Void, Never>?
    private var recordingEntryID: String?
    /// Round 7: the voice memory being recorded (its words may be on their way to the router after the stop).
    private var recordingVoiceID: String?
    private var lastIdentity = ""
    private var micNoticeShown = false
    private var micDeniedTick = 0
    private var traceFrozen = false
    private var shownRunID: String?
    private var shownChatID: String?
    private var busyChats: Set<String> = []
    /// The photo question last put on the Stage (`syncPhotoQuestion`, round 6).
    private var shownPhotoQuestion: PhotoAsk?

    init(session: NoteSession) { self.session = session }

    // MARK: 启动

    func start() {
        guard !started else { return }
        started = true
        for e in session.entries {
            guard case .slip(let s) = e else { continue }
            switch s.payload {
            case .ask: knownAsks.insert(s.id)
            case .task: knownTasks.insert(s.id)
            case .mark: knownMarks.insert(s.id)
            default: break
            }
        }
        sync(initial: true)
        observe()
    }

    private func observe() {
        withObservationTracking {
            _ = session.entries
            _ = session.capture
            _ = session.model.listen.following
            _ = session.model.listen.autoEnds
            _ = session.model.listen.turn
            _ = session.voiceTraces
            _ = session.model.voice.liveText
            _ = session.model.voice.liveStatus
            _ = session.pendingApprovalsSorted.map(\.id)
            _ = session.localAgent.stageRun
            _ = session.chat.turns
            _ = stage.requestedClear
            _ = stage.requestedApprovalFocus
            _ = session.notice
            _ = session.micDeniedTick
            _ = session.greeting
            _ = session.isPaired
            _ = stage.localDecisions
            _ = stage.requestedOccupant
            _ = stage.requestedAskID
            _ = stage.stoppedAsks
            _ = session.photoQuestion
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.sync()
                self.observe()
            }
        }
    }

    // MARK: 同步

    private func sync(initial: Bool = false) {
        consumeRequests()
        syncRecording()
        syncApprovals()
        syncRun()
        syncAsks()
        syncChat()
        syncTasks()
        syncNotices()
        syncPhotoQuestion(shown: &shownPhotoQuestion)
        // 问候在 `session.start()` 里评估，可能晚于这里的首次同步：Stage 还没被碰过时，问候到了就上台（否则首次打开的 Home 一片空白）。
        if initial || (!stage.interacted && stage.occupant == .none) { syncGreeting() }
        else if session.greeting == nil, case .greeting = stage.occupant { apply(.userSent) }
        syncTrace()
        updateScale()
    }

    func apply(_ event: StageEvent) {
        let d = StageArbiter.resolve(current: stage.occupant, waiting: stage.waiting, event: event)
        if d.occupant != stage.occupant { stage.occupant = d.occupant }
        if d.waiting != stage.waiting { stage.waiting = d.waiting }
        if case .answer(let a)? = d.demoted, case .approval = d.occupant { stage.readyAnswerID = a.entryID }
        else if case .approval = d.occupant {} else { stage.readyAnswerID = nil }
        rehydrate()
    }

    /// 排队里的答案取回最新内容；升到 Stage 的答案换成最新快照。
    private func rehydrate() {
        if case .answer(let a) = stage.occupant, let id = a.entryID, let snap = AskSnapshot.read(id, session: session) {
            let n = snap.occupant(session: session, stopped: stage.stoppedAsks.contains(id))
            if case .answer = n, n != stage.occupant { stage.occupant = n }
        }
        stage.waiting = stage.waiting.map { o in
            if case .answer(let a) = o, let id = a.entryID, let snap = AskSnapshot.read(id, session: session) {
                return snap.occupant(session: session, stopped: stage.stoppedAsks.contains(id))
            }
            return o
        }
    }

    // MARK: 场景 / 夹具的显式请求

    private func consumeRequests() {
        if let (o, w) = stage.requestedOccupant {
            stage.requestedOccupant = nil
            stage.occupant = o; stage.waiting = w
            lastIdentity = ""
        }
        if let id = stage.requestedAskID {
            stage.requestedAskID = nil
            knownAsks.insert(id)
            startAsk(id)
        }
        if let id = stage.requestedClear {
            stage.requestedClear = nil
            clearAnswer(id)
        }
        if let id = stage.requestedApprovalFocus {
            stage.requestedApprovalFocus = nil
            focusApproval(id)
        }
    }

    /// 撤销 / Change：把这个回答（Ask 或对话）从 Stage 和队列里拿走。
    private func clearAnswer(_ id: String) {
        if stage.currentAskID == id { stage.currentAskID = nil }
        busyAsks.remove(id); busyChats.remove(id)
        stage.waiting.removeAll { if case .answer(let a) = $0 { a.entryID == id } else { false } }
        if case .answer(let a) = stage.occupant, a.entryID == id { apply(.userSent) }
        syncTrace()
    }

    /// reply 到审批：这个审批上 Stage（若在队列里就换上来，现在的占用者排到队列前面）。只是带到前台，批不批准用户自己点。
    private func focusApproval(_ id: String) {
        if case .approval(let a) = stage.occupant, a.id == id { return }
        guard let i = stage.waiting.firstIndex(where: { if case .approval(let a) = $0 { a.id == id } else { false } }) else { return }
        let target = stage.waiting.remove(at: i)
        let current = stage.occupant
        stage.occupant = target
        if current != .none { stage.waiting.insert(current, at: 0) }
    }

    // MARK: 录音

    private func syncRecording() {
        let cap = session.capture
        let live: Bool
        switch cap { case .recording, .showAndTell: live = true; default: live = false }
        if live {
            handoffTask?.cancel(); handoffTask = nil
            stage.handoffActive = false
            traceFrozen = false
            let r = currentRecording(isTell: cap == .showAndTell)
            if case .recording = stage.occupant { if stage.occupant != .recording(r) { stage.occupant = .recording(r) } } else {
                stage.displacedByRecording = stage.occupant == .none ? nil : (stage.occupant, stage.occupantSince)
                apply(.recordingStarted(r))
            }
            if let id = session.model.voice.currentID { recordingVoiceID = id }
            if recordingEntryID == nil { recordingEntryID = session.entries.reversed().compactMap { e -> String? in if case .slip(let s) = e, case .voice(let p) = s.payload, p.state == .live { s.id } else { nil } }.first }
        } else if cap == .heard, case .recording(var r) = stage.occupant {
            // Round 7: it ended by itself. The words freeze where they were and Hi is understanding them; the mic still runs for the
            // resume window, and talking on brings the live words back (the branch above).
            handoffTask?.cancel(); handoffTask = nil
            if r.phase != .understanding {
                r.phase = .understanding; r.transcript = Self.frozen(r); r.pendingTail = ""
                stage.occupant = .recording(r)
            }
        } else if case .recording = stage.occupant, !stage.handoffActive {
            beginHandoff()
        }
    }

    private func currentRecording(isTell: Bool) -> StageRecording {
        let live = session.model.voice.liveText
        let firm = String(live.shown.prefix(live.firmCount))
        let tail = String(live.shown.dropFirst(live.firmCount))
        let prior: TimeInterval = { if case .recording(let r) = stage.occupant { r.elapsed } else { 0 } }()
        let el = session.recordingStartedAt != nil ? session.recordingElapsed() : prior
        // Kept = "Keep listening" was tapped (the capture is watched, listening, and no longer ends by itself). While it is ending the
        // line stays as it was, so it never flips to "until you stop" in the beat before the Stage turns to understanding.
        let l = session.model.listen
        let watched = l.activeID != nil && l.activeID == session.model.voice.currentID
        let ending: StageRecording.Ending = session.capture == .recording(locked: false) ? .held
            : (watched && (l.autoEnds || l.turn != .listening) ? .auto : .kept)
        return StageRecording(isShowAndTell: isTell, transcript: live.committed + firm, pendingTail: tail, elapsed: el, phase: .listening, ending: ending)
    }

    /// 松手：转写在 Stage 上再停 1.2 s（原因 = 松手），然后交给 Trace。丢弃则立即清掉并出 Toast。
    /// Round 7: words on their way to the router (a Home mic recording or an Ask Hi capture) stay on the Stage, frozen, as
    /// "Understanding" until the router has acted, then hand off at once (the result is what follows: the receipt, the answer, the
    /// run). At most `understandLimit`; the Trace keeps saying "Understanding…" after that.
    private func beginHandoff() {
        stage.handoffActive = true
        traceFrozen = true
        let entryID = recordingEntryID
        let voiceID = recordingVoiceID
        handoffTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if let id = voiceID, self.session.model.listen.isOnItsWay(id) {
                if case .recording(var r) = self.stage.occupant, r.phase != .understanding {
                    r.phase = .understanding; r.pendingTail = ""; r.transcript = Self.frozen(r)
                    self.stage.occupant = .recording(r)
                }
                let deadline = Date().addingTimeInterval(Self.understandLimit)
                while self.session.model.listen.isOnItsWay(id), Date() < deadline {
                    try? await Task.sleep(for: .milliseconds(50))
                    if Task.isCancelled { return }
                }
                #if DEBUG
                if DebugScenes.pauseFraction("understanding") != nil { return }      // screenshots: hold "Understanding"
                #endif
                self.finishHandoff(pulse: true)
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
            if Task.isCancelled { return }
            #if DEBUG
            if DebugScenes.pauseFraction("handoff") != nil { return }      // 截图：冻结在交接中
            #endif
            let discarded: Bool = { if let id = entryID { return self.session.entry(id) == nil || self.session.discardedVoiceID == id } else { return false } }()
            if !discarded {
                try? await Task.sleep(for: .seconds(HomeMetrics.handoffDelay - 0.25))
                if Task.isCancelled { return }
            }
            self.finishHandoff(pulse: !discarded)
        }
    }

    private func finishHandoff(pulse doPulse: Bool) {
        recordingEntryID = nil
        recordingVoiceID = nil
        stage.handoffActive = false
        stage.displacedByRecording = nil
        traceFrozen = false
        apply(.recordingHandedOff)
        syncTrace()
        if doPulse { pulse() }
        updateScale()
    }

    /// The longest the Stage says "Understanding" (a whole-file transcription after a failed live caption can take this long).
    static let understandLimit: TimeInterval = 20

    /// The words as they were when it ended: the unconfirmed tail joins them (it is what was said).
    static func frozen(_ r: StageRecording) -> String { r.transcript + r.pendingTail }

    // MARK: 审批

    private func syncApprovals() {
        let list = session.pendingApprovalsSorted
        let ids = Set(list.map(\.id))
        for (i, p) in list.enumerated() where !knownApprovals.contains(p.id) {
            knownApprovals.insert(p.id)
            apply(.approvalArrived(stageApproval(p, position: i + 1, count: list.count)))
        }
        for id in knownApprovals.subtracting(ids) {
            knownApprovals.remove(id)
            apply(.approvalResolved(id: id))
        }
        if case .approval(var a) = stage.occupant, let i = list.firstIndex(where: { $0.id == a.id }), a.position != i + 1 || a.count != list.count {
            a.position = i + 1; a.count = list.count
            stage.occupant = .approval(a)
        }
    }

    private func stageApproval(_ p: PendingItem, position: Int, count: Int) -> StageApproval {
        var s = p.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let last = s.last, !"?？.。!！".contains(last) { s += TextScript.containsCJK(s) ? "？" : "?" }
        return StageApproval(id: p.id, sentence: s, risk: p.risk, agent: p.agent, createdAt: p.since, expiresAt: p.expiresAt, position: position, count: count)
    }

    // MARK: 本机 agent 的运行

    /// `LocalAgent` 说此刻该占 Stage 的那次运行 -> 仲裁器。运行离开（用户放下）-> `runCleared`。
    private func syncRun() {
        if let r = session.localAgent.stageRun {
            shownRunID = r.id
            apply(.runUpdated(r))
        } else if let id = shownRunID {
            shownRunID = nil
            apply(.runCleared(id: id))
        }
    }

    // MARK: Ask

    private func syncAsks() {
        for e in session.entries {
            guard case .slip(let s) = e, case .ask = s.payload, !knownAsks.contains(s.id) else { continue }
            knownAsks.insert(s.id)
            startAsk(s.id)
        }
        if let id = stage.currentAskID { updateAsk(id) }
        for case .answer(let a) in stage.waiting { if let id = a.entryID { updateAsk(id) } }
    }

    private func startAsk(_ id: String) {
        guard let snap = AskSnapshot.read(id, session: session) else { return }
        stage.currentAskID = id
        stage.scaleSize = StageScale.answerFloor
        let o = snap.occupant(session: session, stopped: stage.stoppedAsks.contains(id))
        switch o {
        case .answer(let a): apply(.askStarted(a)); if a.phase == .done { busyAsks.remove(id) } else { busyAsks.insert(id) }
        case .notice(let n): apply(.notice(n))
        default: break
        }
    }

    private func owns(_ id: String) -> Bool {
        switch stage.occupant {
        case .answer(let a): return a.entryID == id
        case .notice(let n):
            switch n.kind { case .askOffline, .askFailed, .askNone: return stage.currentAskID == id; default: return false }
        default: return false
        }
    }

    private func updateAsk(_ id: String) {
        guard let snap = AskSnapshot.read(id, session: session) else { return }
        let new = snap.occupant(session: session, stopped: stage.stoppedAsks.contains(id))
        var finished = false
        if case .answer(let a) = new {
            let busy: Bool
            switch a.phase { case .thinking, .streaming: busy = true; default: busy = false }
            if busyAsks.contains(id), !busy { finished = true }
            if busy { busyAsks.insert(id) } else { busyAsks.remove(id) }
        } else if busyAsks.contains(id) { finished = true; busyAsks.remove(id) }

        if owns(id) {
            switch (stage.occupant, new) {
            case (.answer, .answer), (.notice, .notice): if stage.occupant != new { stage.occupant = new }
            case (_, .answer(let a)): apply(.askStarted(a))
            case (_, .notice(let n)): apply(.notice(n))
            default: break
            }
        } else if let i = stage.waiting.firstIndex(where: { if case .answer(let a) = $0 { a.entryID == id } else { false } }) {
            if stage.waiting[i] != new { stage.waiting[i] = new }
        }
        if finished { apply(.askFinished) }
    }

    // MARK: 对话回答（chat 模式）

    private func chatOccupant(_ t: ChatThread.Turn) -> StageOccupant {
        func answer(_ phase: StageAnswer.Phase) -> StageOccupant {
            .answer(StageAnswer(entryID: t.id, question: t.question, text: t.answer, phase: phase, redactedCount: t.redacted))
        }
        switch t.phase {
        case .thinking: return answer(.thinking(step: 3, notes: 0))
        case .streaming: return answer(.streaming)
        case .done: return answer(.done)
        case .stopped: return answer(.stopped)
        case .failed(let f):
            switch f {
            case .noModel: return .notice(StageNotice(kind: .askFailed, title: .home("chat.nomodel"), detail: .home("chat.nomodel.sub")))
            case .offline: return .notice(StageNotice(kind: .askOffline, title: .home("chat.offline"), actions: [.init(title: .home("retry"), id: "retryChat")]))
            default: return .notice(StageNotice(kind: .askFailed, title: .home("chat.fail"), detail: .home("chat.fail.sub"), actions: [.init(title: .home("retry"), id: "retryChat")]))
            }
        }
    }

    private func syncChat() {
        guard let t = session.chat.current else { return }
        let new = chatOccupant(t)
        let busy = t.phase == .thinking || t.phase == .streaming
        if t.id != shownChatID {
            shownChatID = t.id
            stage.currentAskID = t.id
            stage.scaleSize = StageScale.answerFloor
            if busy { busyChats.insert(t.id) } else { busyChats.remove(t.id) }
            switch new {
            case .answer(let a): apply(.askStarted(a))
            case .notice(let n): apply(.notice(n))
            default: break
            }
            return
        }
        let finished = busyChats.contains(t.id) && !busy
        if busy { busyChats.insert(t.id) } else { busyChats.remove(t.id) }
        switch (stage.occupant, new) {
        case (.answer(let cur), .answer) where cur.entryID == t.id:
            if stage.occupant != new { stage.occupant = new }
        case (.answer(let cur), .notice(let n)) where cur.entryID == t.id:
            apply(.notice(n))
        default:
            if let i = stage.waiting.firstIndex(where: { if case .answer(let a) = $0 { a.entryID == t.id } else { false } }), case .answer = new, stage.waiting[i] != new {
                stage.waiting[i] = new
            }
        }
        if finished { apply(.askFinished) }
    }

    // MARK: 任务草稿 / 排队

    private func syncTasks() {
        for e in session.entries {
            guard case .slip(let s) = e, case .task(let p) = s.payload, !knownTasks.contains(s.id) else { continue }
            knownTasks.insert(s.id)
            let agent = p.agent ?? ""
            let title = s.title ?? ""
            switch p.state {
            case .draft:
                apply(.notice(StageNotice(kind: .taskDraft, title: .text(title),
                                          detail: agent.isEmpty ? .home("task.for.any", .int(p.trust)) : .home("task.for", .text(agent), .int(p.trust)),
                                          actions: [.init(title: .home("task.send"), id: "send:" + p.taskID), .init(title: .home("task.edit"), id: "edit:" + p.taskID)])))
            case .queued:
                apply(.notice(StageNotice(kind: .taskQueued, title: .text(title), detail: .home("unpaired.queued"),
                                          actions: [.init(title: .home("pair"), id: "pair")])))
            default: break
            }
        }
    }

    // MARK: 通知（权限 / 保存失败）

    private func syncNotices() {
        // 第一次按 mic：直接弹系统框（不在页内再出一条预热话轮，规格 5.7）。
        for e in session.entries.reversed().prefix(6) {
            if case .slip(let s) = e, s.kind == .permission, case .mark(let m) = s.payload, m.key == "mic", m.state == "needed",
               !knownMarks.contains(s.id), let p = HiPermission(rawValue: "mic") {
                knownMarks.insert(s.id)
                PermissionCoordinator.shared.continueTapped(p)
            }
        }
        var denied = session.notice == .micDenied
        for e in session.entries.reversed().prefix(6) {
            if case .slip(let s) = e, s.kind == .permission, case .mark(let m) = s.payload, m.key == "mic", m.state == "denied", !knownMarks.contains(s.id) {
                knownMarks.insert(s.id); denied = true
            }
        }
        // Every press while the mic is off says so again (round 5): before, the line appeared once per launch and later presses
        // looked like a dead button.
        if session.micDeniedTick != micDeniedTick { micDeniedTick = session.micDeniedTick; micNoticeShown = false; denied = denied || micDeniedTick > 0 }
        if denied, !micNoticeShown {
            micNoticeShown = true
            apply(.notice(Self.micNotice))
        }
        if session.notice == .cameraDenied {
            session.notice = nil
            apply(.notice(Self.cameraNotice))
        }
        if session.notice == .saveFailed {
            apply(.notice(StageNotice(kind: .saveFailed, title: .home("save.fail"), actions: [.init(title: .home("retry"), id: "retrySave")])))
        } else if let n = session.notice {
            switch n {
            case .nothingToPaste, .cameraUnavailable, .voiceStartFailed, .noSpace:
                if let k = n.threadKey { session.model.toaster.show(V3.thread(k)) }
                session.notice = nil
            case .text(let t): session.model.toaster.show(t); session.notice = nil
            default: break
            }
        }
    }

    static let cameraNotice = StageNotice(kind: .cameraDenied, title: .home("camera.off"), detail: .home("camera.off.sub"), actions: [.init(title: .home("openSettings"), id: "openSettings")])
    static let micNotice = StageNotice(kind: .micDenied, title: .home("mic.off"), detail: .home("mic.off.sub"), actions: [.init(title: .home("openSettings"), id: "openSettings")])

    // MARK: 问候

    private func syncGreeting() {
        // 首次的问候带着一个没人渲染的动作（switchToChinese）：以前因此整句被跳过，首次打开的 Home 是一片空白，意图规格 9 的那一句也从不出现。
        guard let g = session.greeting, g.action == .none || g.isFirstRun, stage.occupant == .none, stage.waiting.isEmpty, !stage.interacted else { return }
        let args: [V4Sentence.Arg] = g.args.map { a in switch a { case .int(let n): .int(n); case .text(let s): .text(s) } }
        let first = g.isFirstRun || (session.entries.isEmpty && ((try? session.store.vault.count()) ?? 0) == 0)
        apply(.greeting(first ? .home("first.hi") : V4Sentence(table: .home, key: g.key, args: args)))
    }

    // MARK: Trace / 字号

    private func syncTrace() {
        guard !traceFrozen else { return }
        var t = TraceMaker.latest(session.entries, session: session)
        // 答案排在审批后面：Trace 说 `Asking…` / `Answer ready`（规格 5.5）。
        if case .approval = stage.occupant, let id = stage.readyAnswerID, stage.waiting.isEmpty {
            t = TraceItem(id: "ready", entryID: id, glyph: .ask, text: .home("trace.ready"), at: session.now)
        } else if case .approval = stage.occupant, case .answer(let a)? = stage.waiting.first(where: { if case .answer = $0 { true } else { false } }) {
            switch a.phase {
            case .thinking, .streaming: t = TraceItem(id: "asking", entryID: a.entryID, glyph: .sending, text: .home("trace.asking"), at: session.now)
            default: t = TraceItem(id: "ready", entryID: a.entryID, glyph: .ask, text: .home("trace.ready"), at: session.now)
            }
        }
        if stage.trace != t { stage.trace = t }
    }

    private func updateScale() {
        let identity: String
        var text = ""
        var floor = StageRole.display
        switch stage.occupant {
        case .answer(let a): identity = "answer:" + (a.entryID ?? ""); text = a.text; floor = StageScale.answerFloor
        case .recording: identity = "recording"
            if case .recording(let r) = stage.occupant { text = r.transcript + r.pendingTail }
        case .approval(let a): identity = "approval:" + a.id; stage.scaleSize = StageScale.role(for: a.sentence, measure: StageMeasure.measure); lastIdentity = identity; return
        case .run(let r): identity = "run:" + r.id; text = r.result; floor = StageScale.answerFloor
        case .notice: identity = "notice"
        case .greeting: identity = "greeting"
        case .none: identity = "none"
        }
        if identity != lastIdentity { lastIdentity = identity; stage.scaleSize = floor }
        stage.scaleSize = StageScale.next(current: stage.scaleSize, text: text, floor: floor, measure: StageMeasure.measure)
    }

    // MARK: 用户动作（视图调用）

    /// 用户发出了新输入（Keep / Ask / Hand）：Stage 上完成的东西让位，Trace 的字形闪一下对勾。
    func userSent(pulse doPulse: Bool = true) {
        stage.interacted = true
        session.localAgent.releaseFinished()       // 已结束的运行让位；还在跑的继续占着
        stage.preview = nil
        stage.sourcesOpen = false
        micNoticeShown = false
        apply(.userSent)
        if doPulse { pulse() }
        updateScale()
    }

    func pulse() {
        pulseTask?.cancel()
        syncTrace()
        guard let id = stage.trace?.id else { return }
        stage.keptPulse = id
        pulseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            if !Task.isCancelled { self?.stage.keptPulse = nil }
        }
    }

    /// `square`：停止显示后续流式文字，答案保留当前内容（规格 5.4）。
    func stopAsk() {
        guard let id = stage.currentAskID else { return }
        if id.hasPrefix(StageMapper.chatPrefix) { session.chat.stop(id); syncChat(); return }
        stage.stoppedAsks.insert(id)
        updateAsk(id)
    }

    func decided(_ id: String) { sync() }
}

