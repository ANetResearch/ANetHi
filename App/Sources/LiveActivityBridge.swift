import ActivityKit
import Foundation
import HiCore
import Observation
import OSLog
import WidgetKit

private let laLog = Logger(subsystem: "chat.anet.hi", category: "liveactivity")

/// Live Activity / 控件状态的 App 侧桥（design ux-v2 §10.2–10.3）。
/// - 录音：开始 / 结束 Live Activity，转写文字 ≤1 次 / 2 秒推送；同步控制中心「录一段」开关状态。
/// - Agent（ANet 电脑任务）：观察指令中心，`进行中` 任务与 `待批` 审批各一张卡；**未配对时永不启动**；T3 生效显示倒计时 + 收回。
///   harness 的运行（`hrun_` 影子任务）不在这里：它们由 `PresenceBridge` 的那一张 Live Activity 呈现（文档 17 §7.1，D6）。
///   只要那一张在，这里就不再起第二张（ANet 任务卡等它结束后再出现）。
/// - 小组件快照（最近 3 条 + 待办数）。
@MainActor
final class LiveActivityBridge {
    static let shared = LiveActivityBridge()

    private var recording: Activity<CaptureActivityAttributes>?
    private var recordingState: CaptureActivityAttributes.ContentState?
    private var lastTranscript = ""
    private var lastPush = Date.distantPast
    private var pendingPush: Task<Void, Never>?
    private var agent: [String: Activity<AgentActivityAttributes>] = [:]
    private var agentLast: [String: AgentActivityAttributes.ContentState] = [:]
    private weak var hub: CommandHub?

    var enabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    // MARK: 录音

    /// The recording Live Activity is up (requested by an earlier step of the same start, e.g. the Action Button's).
    var isRecordingActivityUp: Bool { recording != nil }

    /// Returns what happened, for the Action Button diagnostic: "started", "already", "disabled" or the request's error.
    @discardableResult
    func recordingStarted(at start: Date) -> String {
        HiShared.recordingSince = start
        ControlCenter.shared.reloadControls(ofKind: HiShared.recordKind)
        guard recording == nil else { return "already" }
        guard enabled else { return "disabled" }
        let st = CaptureActivityAttributes.ContentState(startedAt: start)
        recordingState = st
        lastTranscript = ""
        recordingStale = start.addingTimeInterval(Self.recordingStaleAfter)
        do {
            recording = try Activity.request(attributes: .init(mode: .voice), content: .init(state: st, staleDate: recordingStale))
            return "started"
        } catch {
            laLog.error("recording activity not started: \(error.localizedDescription, privacy: .public)")
            return "error: " + String(describing: error).prefix(80)
        }
    }

    /// 兜底：录音被杀 / 崩溃后锁屏上的计时不能一直走。到点系统把它标为过期。
    private static let recordingStaleAfter: TimeInterval = 2 * 3600
    private var recordingStale: Date?

    /// 启动时：结束所有没有对应录音器的录音 Live Activity（上次进程被杀 / 崩溃遗留）。
    func endOrphanedRecordings() {
        let keep = recording?.id
        for a in Activity<CaptureActivityAttributes>.activities where a.id != keep {
            nonisolated(unsafe) let act = a
            Task { await act.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// 实时转写最近一行。合并推送：距上次 <2 秒则延后到 2 秒边界。
    func updateTranscript(_ text: String) {
        let line = Self.lastLine(text)
        guard recording != nil, line != lastTranscript else { return }
        lastTranscript = line
        let wait = 2 - Date().timeIntervalSince(lastPush)
        if wait <= 0 { push() } else if pendingPush == nil {
            pendingPush = Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                self?.pendingPush = nil; self?.push()
            }
        }
    }

    private func push() {
        guard let a = recording, var st = recordingState else { return }
        st.transcript = lastTranscript
        recordingState = st; lastPush = Date()
        nonisolated(unsafe) let act = a
        let stale = recordingStale
        Task { await act.update(.init(state: st, staleDate: stale)) }
    }

    func recordingEnded() {
        HiShared.recordingSince = nil
        ControlCenter.shared.reloadControls(ofKind: HiShared.recordKind)
        pendingPush?.cancel(); pendingPush = nil
        guard let a = recording else { return }
        recording = nil; recordingState = nil; recordingStale = nil
        nonisolated(unsafe) let act = a
        Task { await act.end(nil, dismissalPolicy: .immediate) }
    }

    /// 只保留最后一行、最多 60 字（锁屏只有一行半的空间）。
    static func lastLine(_ s: String) -> String {
        let t = s.split(whereSeparator: \.isNewline).last.map(String.init) ?? s
        let c = t.trimmingCharacters(in: .whitespaces)
        return c.count > 60 ? "…" + c.suffix(59) : c
    }

    // MARK: Agent / 审批

    func attach(_ hub: CommandHub) {
        self.hub = hub
        observePushTokens()
        endOrphanedRecordings()
        observe()
        observeRuns()
        reconcile()
    }

    /// A run of Hi that starts or stops asking changes the count: rewrite the widget's snapshot (the Live Activities are not touched).
    private func observeRuns() {
        withObservationTracking {
            _ = LocalAgent.shared.runs
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if let hub = self.hub { self.writeSnapshot(hub) }
                self.observeRuns()
            }
        }
    }

    private func observe() {
        guard let hub else { return }
        withObservationTracking {
            _ = hub.revision; _ = hub.pending; _ = hub.isPaired
        } onChange: { [weak self] in
            Task { @MainActor in self?.reconcile(); self?.observe() }
        }
    }

    /// 一张 agent 的 Live Activity 在显示（`PresenceBridge`）时，这里不再起第二张。
    var presenceActive: () -> Bool = { PresenceBridge.shared.hasActivity }

    func reconcile() {
        guard let hub else { return }
        writeSnapshot(hub)
        guard hub.isPaired, enabled, !presenceActive() else { endAllAgent(); return }     // 未配对：永不启动
        let now = Date()
        let running = ((try? hub.vault.tasks(states: [.sent, .running])) ?? []).filter { !$0.isHarnessInternal }
        let waiting = ((try? hub.vault.approvals(states: [.waiting])) ?? []).filter { $0.expiresAt > now && !$0.taskID.hasPrefix("hrun_") }
        var want: [String: AgentActivityAttributes.ContentState] = [:]
        var names: [String: String?] = [:]
        for t in running {
            let step = t.steps.last(where: { $0.state == .running || $0.state == .waiting })?.title ?? t.steps.last?.title ?? t.title
            want[t.id] = .init(phase: .running, stage: String(localized: "Working", bundle: .main.hi, locale: .hi, comment: "Live Activity stage"), text: step,
                               autopilotUntil: autopilot(hub, t.id, now))
            names[t.id] = t.agent
        }
        for a in waiting.sorted(by: { $0.createdAt < $1.createdAt }) {     // 同任务多次审批合并为最新一条
            let t = hub.task(a.taskID)
            want[a.taskID] = .init(phase: .approve, stage: String(localized: "Needs you", bundle: .main.hi, locale: .hi, comment: "Live Activity stage"), text: a.summary,
                                   risk: a.risk, approvalID: a.id, expiresAt: a.expiresAt, autopilotUntil: autopilot(hub, a.taskID, now))
            names[a.taskID] = t?.agent
        }
        for (id, st) in want where agentLast[id] != st {
            agentLast[id] = st
            if let act = agent[id] {
                nonisolated(unsafe) let a = act
                Task { await a.update(.init(state: st, staleDate: st.expiresAt)) }
            } else if let act = requestAgentActivity(taskID: id, agent: names[id] ?? nil, state: st) {
                agent[id] = act
                followPushToken(act, runID: id)
            }
        }
        for id in agent.keys where want[id] == nil { end(id) }
    }

    /// Asks for an update token only when push is wanted (design 18 section 7.3 item 5): `pushType: .token` needs the push entitlement, and a
    /// build or a person without it gets the plain activity, exactly as before.
    private func requestAgentActivity(taskID: String, agent: String?, state: AgentActivityAttributes.ContentState) -> Activity<AgentActivityAttributes>? {
        let attrs = AgentActivityAttributes(taskID: taskID, agent: agent)
        let content = ActivityContent(state: state, staleDate: state.expiresAt)
        if PushCenter.shared.wantsLiveActivityTokens, let a = try? Activity.request(attributes: attrs, content: content, pushType: .token) { return a }
        return try? Activity.request(attributes: attrs, content: content)
    }

    // MARK: Push tokens (Live Activities)

    private var tokenWatchers: [String: Task<Void, Never>] = [:]
    private var pushToStartWatcher: Task<Void, Never>?

    /// The update token of one activity: registered with the relay as it arrives and whenever iOS replaces it. An activity lives 12 hours at
    /// most (8 plus 4 on the lock screen), which is also the relay's cap on a token's life.
    private func followPushToken(_ act: Activity<AgentActivityAttributes>, runID: String) {
        guard PushCenter.shared.wantsLiveActivityTokens else { return }
        tokenWatchers[runID]?.cancel()
        nonisolated(unsafe) let a = act
        tokenWatchers[runID] = Task { @MainActor in
            for await token in a.pushTokenUpdates {
                PushCenter.shared.liveActivityToken(runID: runID, token: token, ttl: Self.activityLife)
            }
        }
    }

    private static let activityLife = 12 * 3600

    /// iOS 17.2+: a token that lets the relay START an activity while the app is not running. Reported once per change; the next
    /// registration carries it as `la_start_token`.
    private func observePushTokens() {
        if pushToStartWatcher == nil, PushCenter.shared.wantsLiveActivityTokens {
            pushToStartWatcher = Task { @MainActor in
                for await token in Activity<AgentActivityAttributes>.pushToStartTokenUpdates { PushCenter.shared.pushToStartToken(token) }
            }
        }
        // Activities that outlived the process: follow their tokens again (the dictionary above only knows the ones this process made).
        for a in Activity<AgentActivityAttributes>.activities where tokenWatchers[a.attributes.taskID] == nil { followPushToken(a, runID: a.attributes.taskID) }
    }

    private func autopilot(_ hub: CommandHub, _ taskID: String, _ now: Date) -> Date? {
        guard let g = hub.grant(forTask: taskID), g.isActive(at: now) else { return nil }
        return g.expiresAt
    }

    private func end(_ id: String) {
        agentLast[id] = nil
        tokenWatchers.removeValue(forKey: id)?.cancel()
        PushCenter.shared.liveActivityEnded(runID: id)
        guard let act = agent.removeValue(forKey: id) else { return }
        nonisolated(unsafe) let a = act
        Task { await a.end(nil, dismissalPolicy: .immediate) }
    }

    private func endAllAgent() { for id in Array(agent.keys) { end(id) } }

    // MARK: Widget 快照

    private func writeSnapshot(_ hub: CommandHub) {
        let titles = ((try? hub.vault.recent(limit: 3)) ?? []).map { $0.title }.filter { !$0.isEmpty }
        let snap = HiShared.Snapshot(titles: titles, pending: Self.currentNeedsYouCount(hub.pending), updatedAt: Date())
        guard snap.titles != HiShared.snapshot?.titles || snap.pending != HiShared.snapshot?.pending else { return }
        HiShared.snapshot = snap
        WidgetCenter.shared.reloadTimelines(ofKind: "chat.anet.hi.widget")
    }

    /// The Needs you count of the widget (ia-spec 3.2.1, 3.9, rule C5): the same three sources as the Home tab badge, each request
    /// once: approvals not decided on this phone, questions of the computers, and runs of Hi that ask the owner. Queued tasks are
    /// not requests and are not counted.
    static func needsYouCount(_ pending: [PendingItem], decided: Set<String> = [], askingRuns: [String] = []) -> Int {
        let approvals = pending.filter { $0.kind == .approval && !decided.contains($0.id) }.map(\.id)
        let questions = pending.filter { $0.kind == .clarify }.map(\.id)
        return NeedsYou.phoneCount(approvals: approvals, inboxQuestions: questions, hiQuestions: askingRuns)
    }

    /// Ids of the runs of Hi that ask the owner a question: the third source of the count.
    static func askingRunIDs(_ runs: [LocalAgent.Run]) -> [String] {
        runs.compactMap { r -> String? in
            if case .asking = r.phase { return r.id }
            return nil
        }
    }

    /// The count of this phone now, from the hub's requests and the runs of Hi.
    static func currentNeedsYouCount(_ pending: [PendingItem]) -> Int {
        needsYouCount(pending, askingRuns: askingRunIDs(LocalAgent.shared.runs))
    }

    /// 新记忆写入后刷新小组件（不依赖指令中心）。
    func refreshSnapshot(vault: Vault, pending: Int) {
        let titles = ((try? vault.recent(limit: 3)) ?? []).map { $0.title }.filter { !$0.isEmpty }
        let snap = HiShared.Snapshot(titles: titles, pending: pending, updatedAt: Date())
        guard snap.titles != HiShared.snapshot?.titles || snap.pending != HiShared.snapshot?.pending else { return }
        HiShared.snapshot = snap
        WidgetCenter.shared.reloadTimelines(ofKind: "chat.anet.hi.widget")
    }
}
