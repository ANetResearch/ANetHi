import Foundation
import HiAgent
import HiCore
import Observation

/// 本机 agent（意图规格 11）：手机上的 pi 内核，由用户自己发起。
///
/// 内核（`HarnessKernel`）原先只跑从电脑经 ANet 送来的任务（`InboundTaskRouter`）；这里是第二个入口：`start` 提交一个
/// `HarnessInput(origin: .user)`，之后只是听内核的事件，把它们翻成一张 run 卡要说的话（用户的原话、一行步骤、结果）。
/// 它**不依赖** `harness.enabled`（那个开关只管 ANet 节点）：内核由 `HarnessHost.kernelEngine` 共用，按需建立。
///
/// 信任：用户自己的运行拿「这台手机」的默认信任档，封顶 T2（T3 要逐任务 Face ID，不能当默认值；与 `NoteSession.applyDefaultTrust` 同一条规则）。
/// 带附件文字（OCR）的运行标 `tainted`：截图里的文字是数据，不是指令，所以凡有副作用的工具都要问。
@MainActor @Observable
final class LocalAgent {
    static let shared = LocalAgent()

    /// `AgentTrust` 的键：存的是稳定的内部名，不是显示用的名字。
    nonisolated static let trustName = "hi.local"
    /// 保留多少条历史（内存里）。
    static let historyLimit = 30
    /// 附件文字最多带这么多字符进任务（其余被截断）。
    nonisolated static let contextLimit = 4000

    enum Phase: Equatable, Sendable {
        case working
        /// 停在一个审批上。
        case waiting
        /// agent 问了用户一个问题。
        case asking(String)
        case done
        case failed(String?)
        case stopped
        /// 暂停了（Live Activity 的 Pause，或系统卡片的 Cancel / 到期）。停在检查点，Resume 继续；不占后台时间。
        case paused
    }

    struct Run: Identifiable, Equatable, Sendable {
        /// 任务 id = 内核的 requestID（`loc_…`）。
        var id: String
        var runID: HarnessRunID?
        var text: String
        var hasContext = false
        var phase: Phase = .working
        /// 正在跑的工具（内部名）；`nil` = 模型在想 / 在写。
        var tool: String?
        var turns = 0
        /// 开始过一个可能有副作用的工具（`cancel` 据此回答「是否在任何效果之前停下」）。
        var effects = false
        var result = ""
        var startedAt: Date
        var endedAt: Date?
        var keptID: String?
        /// 运行自己存下的最后一条笔记（`capture_note`，调研报告）：Stage 上的 Open 打开它（round 5）。
        var noteID: String?
        /// 完成后还在查它有没有存笔记（`savedNote`）：查完之前卡上既不给 Open 也不给 Keep。
        var noteLookupPending = false
        /// 这次运行是否还占着（或排队等着占）Stage 的 run 卡。
        var onStage = true
        /// 已经要求暂停、但正在执行的工具调用还没结束（内核 `RunStatus.stopping`）：卡上说「正在暂停」，不说「已停在安全的位置」。
        var pausing = false

        var isActive: Bool { switch phase { case .working, .waiting, .asking, .paused: true; default: false } }
        /// 内核此刻可能在驱动它（暂停的不算）。
        var isDriving: Bool { isActive && phase != .paused }

        var stage: StageRun {
            let p: StageRun.Phase
            switch phase {
            case .working: p = .working
            case .waiting: p = .waiting
            case .asking(let q): p = .asking(question: q)
            case .done: p = .done
            case .failed(let r): p = .failed(reason: r)
            case .stopped: p = .stopped
            case .paused: p = .paused
            }
            let step: V4Sentence? = phase == .paused ? .home(pausing ? "presence.step.pausing" : "presence.step.paused")
                : isActive ? RunStepNames.sentence(tool: tool) : nil
            return StageRun(id: id, task: text, step: step, phase: p, result: result, kept: keptID != nil, noteID: phase == .done ? noteID : nil,
                            noteLookupPending: phase == .done && noteLookupPending)
        }
    }

    /// 它依赖的外界（生产环境 `LocalAgent.production`；测试放替身）。
    struct Environment {
        var engine: () -> (any HarnessEngine)?
        /// 模型客户端已配置（有 key / 自定义端点）。
        var isConfigured: () -> Bool
        /// 「这台手机」的默认信任档（0...3，已封顶）。
        var trustCap: () -> Int
        /// 内核日志里用户自己的运行，新的在前（重启后的 Tasks 页）。
        var history: () async -> [RunRecord]
        /// 把回答交给停在 `ask` 上的运行。
        var answer: (HarnessRunID, String) async -> Bool
        /// 内核眼里没结束的运行此刻的状态（暂停是 `h_control` 里的一个标记，`history` 不带它）。
        var statuses: () async -> [RunStatus] = { [] }
        /// 改方向（`HarnessControl.steer`）：run、文字、requestID（幂等键）。
        var steer: (HarnessRunID, String, String) async -> ControlResult = { _, _, _ in .notFound }
        var backgroundTime: (() -> (any BackgroundTimeProviding)?)?
        /// Runs the system paused (`SystemPauses`) and the way to resume one; they continue by themselves when Hi is opened.
        var systemPaused: () -> Set<String> = { [] }
        var clearSystemPause: (String) -> Void = { _ in }
        var resumeRun: (HarnessRunID) async -> Bool = { _ in false }
        var now: () -> Date
        /// The last note this run saved with `capture_note` that still exists (a research run's report), nil when none.
        var savedNote: (HarnessRunID) async -> String? = { _ in nil }
        /// The owner's runs in the journal, newest first, up to this many (Home's history, round 6). Never builds a kernel for an unused agent.
        var archive: (Int) async -> [RunRecord] = { _ in [] }

        static let unconfigured = Environment(engine: { nil }, isConfigured: { false }, trustCap: { 1 }, history: { [] },
                                              answer: { _, _ in false }, backgroundTime: nil, now: { Date() })
    }

    private(set) var runs: [Run] = []
    var env: Environment
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var listening: ObjectIdentifier?
    @ObservationIgnored private var bgToken: Int?
    @ObservationIgnored private var bgProvider: (any BackgroundTimeProviding)?
    @ObservationIgnored private var cancelledEarly: Set<String> = []
    /// 一次运行拿到内核的 run id 之后（`start` 的提交返回）：接线处在这里为它申请后台持续处理（`ContinuedRunController`）。
    @ObservationIgnored var onRunSubmitted: ((_ runID: HarnessRunID, _ text: String) -> Void)?
    /// 一次运行结束（done / failed / stopped）：卡片的 T4 触发点（doc 31 2.1）。
    @ObservationIgnored var onRunFinished: ((Run) -> Void)?
    /// 一次运行被 Keep 成记忆（requestID, memoryID）：它的卡片改挂到那条记忆上（doc 31 3.3）。
    @ObservationIgnored var onRunKept: ((_ requestID: String, _ memoryID: String) -> Void)?
    /// 深链 `hi://run/<id>` 到得比 `resume()` 早：先记着，运行读回来之后再放到 Stage 上。
    @ObservationIgnored private var pendingFocus: String?
    @ObservationIgnored private var didResume = false

    init(env: Environment = .unconfigured) { self.env = env }

    // MARK: 可用性

    /// 本机 agent 能不能开始一次运行：有模型可用、有内核。与「Reach this phone from my computer」无关。
    var isAvailable: Bool { env.isConfigured() && env.engine() != nil }

    /// 在跑的运行数（含等审批 / 等回答）。
    var activeCount: Int { runs.filter(\.isDriving).count }

    /// 此刻该占 Stage 的那次运行（最新的、还没被用户放下的）。
    var stageRun: StageRun? { runs.first(where: \.onStage)?.stage }

    func run(_ id: String) -> Run? { runs.first { $0.id == id } }
    /// The local id (the task's id, `HiTaskRow.id`) of the run a link names by its harness id (`hi://run/<runID>`); nil for a run this
    /// phone does not know.
    func taskID(ofRun raw: String) -> String? { runs.first { $0.runID?.raw == raw }?.id }

    /// 等用户回答的那次运行（`NoteSession.send` 把下一条文字当作回答）。
    var asking: Run? { runs.first { if case .asking = $0.phase { true } else { false } } }

    // MARK: 开始 / 停止

    /// 用户自己的运行：goal = 原话（+ 附件文字，标为数据）。返回任务 id；做不到时返回 nil（没有模型 / 没有内核 / 空文字）。
    /// 立刻返回：运行已出现在 `runs` 里，提交在后台完成；提交失败时这一条变成 `failed`。
    @discardableResult
    func start(_ text: String, context: String? = nil) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, env.isConfigured(), let engine = env.engine() else { return nil }
        let id = "loc_" + String(UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "").prefix(12))
        let ctx = context.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.contextLimit)) }.flatMap { $0.isEmpty ? nil : $0 }
        let r = Run(id: id, text: t, hasContext: ctx != nil, startedAt: env.now())
        // 新的一次占 Stage：旧的运行继续在后台，用 Tasks 页看。
        for i in runs.indices { runs[i].onStage = false }
        runs.insert(r, at: 0)
        if runs.count > Self.historyLimit { runs.removeLast(runs.count - Self.historyLimit) }
        listen(to: engine)
        beginBackgroundTime()
        let input = HarnessInput(requestID: id, origin: .user, text: Self.goal(t, context: ctx), trustCap: min(2, max(0, env.trustCap())), tainted: ctx != nil)
        Task { [weak self] in
            do {
                let rid = try await engine.submit(input)
                self?.submitted(id, rid)
            } catch {
                self?.submitFailed(id)
            }
        }
        return id
    }

    /// 内核看到的 goal。附件文字放在原话后面，明说它是数据；用户的话永远在最前、原样。
    nonisolated static func goal(_ text: String, context: String?) -> String {
        guard let context else { return text }
        return text + contextMarker + context
    }

    /// Alias of `HiToolSet.attachedContentMarker` (doc 31 2.5: the marker moved there, same value).
    nonisolated static var contextMarker: String { HiToolSet.attachedContentMarker }

    /// 从日志里的 goal 取回用户的原话（去掉附件文字）。
    nonisolated static func userText(fromGoal g: String) -> String {
        g.components(separatedBy: contextMarker).first ?? g
    }

    private func submitted(_ id: String, _ rid: HarnessRunID) {
        guard let i = runs.firstIndex(where: { $0.id == id }) else { return }
        runs[i].runID = rid
        // 提交返回之前用户已经点了 Stop。
        if cancelledEarly.remove(id) != nil, let engine = env.engine() { Task { await engine.abort(rid) } } else { onRunSubmitted?(rid, runs[i].text) }
        applyPendingFocus()
    }

    // MARK: 深链

    /// `hi://run/<runID>`（Live Activity 点按）：让这次运行的卡占 Stage。找不到时先记着（冷启动里 `resume()` 还没读回日志）。
    /// 返回 true = 已经放上去。结束了的运行也放：从「已完成」的卡点进来就是想看结果。
    @discardableResult
    func focus(runID raw: String) -> Bool {
        guard let i = runs.firstIndex(where: { $0.runID?.raw == raw }) else {
            pendingFocus = didResume ? nil : raw
            return false
        }
        for j in runs.indices { runs[j].onStage = (j == i) }
        pendingFocus = nil
        return true
    }

    private func applyPendingFocus() { if let raw = pendingFocus { focus(runID: raw) } }

    private func submitFailed(_ id: String) {
        guard let i = runs.firstIndex(where: { $0.id == id }), runs[i].isActive else { return }
        runs[i].phase = .failed("unavailable"); runs[i].endedAt = env.now()
        endBackgroundTimeIfIdle()
    }

    /// 停下一次运行。返回 true = 在任何效果之前停下（没有开始过可能有副作用的工具）；已结束的运行返回 false。
    func cancel(_ id: String) async -> Bool {
        guard let i = runs.firstIndex(where: { $0.id == id }), runs[i].isActive else { return false }
        let clean = !runs[i].effects
        let rid = runs[i].runID
        runs[i].phase = .stopped; runs[i].endedAt = env.now()
        endBackgroundTimeIfIdle()
        if let rid, let engine = env.engine() { await engine.abort(rid) } else { cancelledEarly.insert(id) }
        return clean
    }

    /// 把用户的回答交给停在 `ask` 上的运行。
    @discardableResult
    func answer(_ id: String, _ text: String) async -> Bool {
        guard let i = runs.firstIndex(where: { $0.id == id }), case .asking = runs[i].phase, let rid = runs[i].runID else { return false }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, await env.answer(rid, t) else { return false }
        if let j = runs.firstIndex(where: { $0.id == id }) { runs[j].phase = .working; runs[j].tool = nil }
        return true
    }

    /// 对在做（或暂停着）的运行说一句新指示：在下一个回合边界交给它。已结束 / 不存在 / 空文字 = false（文字回到输入框）。
    func redirect(_ id: String, _ text: String) async -> Bool {
        guard let r = run(id), r.isActive, let rid = r.runID else { return false }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        let result = await env.steer(rid, t, "steer_" + UUID().uuidString)
        return result == .applied || result == .duplicate
    }

    // MARK: Stage 交接

    /// 用户放下一次运行（Keep 之后 / 关掉 / 发了新输入）：它不再占 Stage。只放下已经结束的；在跑的继续占着。
    func release(_ id: String) {
        guard let i = runs.firstIndex(where: { $0.id == id }), !runs[i].isActive else { return }
        runs[i].onStage = false
    }

    /// 所有已结束的运行离开 Stage（`StageDriver.userSent`）。
    func releaseFinished() {
        for i in runs.indices where !runs[i].isActive && runs[i].onStage { runs[i].onStage = false }
    }

    func markKept(_ id: String, memoryID: String) {
        guard let i = runs.firstIndex(where: { $0.id == id }) else { return }
        runs[i].keptID = memoryID
        onRunKept?(id, memoryID)
    }

    // MARK: 状态流（暂停 / 继续）

    /// `PresenceBridge` 看到的每个状态。内核事件不带「暂停」：这里把它补进 run 卡（Pause、系统卡片 Cancel / 到期 -> 暂停，Resume -> 继续）。
    func noteStatus(_ s: RunStatus) {
        guard let i = index(run: s.run) ?? index(requestID: s.requestID), runs[i].isActive else { return }
        if runs[i].runID == nil { runs[i].runID = s.run }
        if s.presence == .paused { runs[i].phase = .paused; runs[i].tool = nil; runs[i].pausing = s.stopping }
        else if runs[i].phase == .paused, !s.isFinished { runs[i].phase = .working; runs[i].pausing = false }
        // "Writing the report" is a step only the status knows (the model is writing a `capture_note` call after web research; no tool runs yet).
        if runs[i].phase == .working {
            if case .tool(let name) = s.step, name == RunStepNames.writingReport { runs[i].tool = name }
            else if runs[i].tool == RunStepNames.writingReport { runs[i].tool = nil }
        }
    }

    // MARK: 内核事件

    private func listen(to engine: any HarnessEngine) {
        let key = ObjectIdentifier(engine as AnyObject)
        if listening == key, listener != nil { return }
        listener?.cancel()
        listening = key
        let stream = engine.events
        listener = Task { [weak self] in
            for await e in stream { self?.handle(e) }
        }
    }

    func handle(_ e: HarnessEvent) {
        switch e {
        case .runStarted(let rid, let req):
            if let i = index(requestID: req) { runs[i].runID = rid }
        case .toolStarted(let rid, let name):
            guard let i = index(run: rid) else { return }
            runs[i].tool = name
            if !HiToolSet.effectFreeTools.contains(name) { runs[i].effects = true }
            if runs[i].phase == .waiting || isAsking(runs[i]) { runs[i].phase = .working }
        case .progress(let rid, let done, _):
            guard let i = index(run: rid) else { return }
            runs[i].tool = nil; runs[i].turns = done
            if runs[i].phase == .waiting || isAsking(runs[i]) { runs[i].phase = .working }
        case .parked(let rid, _):
            guard let i = index(run: rid), runs[i].isActive else { return }
            runs[i].phase = .waiting
        case .runEnded(let rid, let req, let outcome):
            guard let i = index(run: rid) ?? index(requestID: req) else { return }
            if runs[i].runID == nil { runs[i].runID = rid }
            apply(outcome, at: i)
        }
    }

    private func isAsking(_ r: Run) -> Bool { if case .asking = r.phase { true } else { false } }

    private func apply(_ o: HarnessOutcome, at i: Int) {
        switch o {
        case .done(let text):
            runs[i].phase = .done; runs[i].result = text; runs[i].tool = nil; runs[i].endedAt = env.now()
        case .failed(let reason):
            if runs[i].phase == .stopped || reason == "aborted" { runs[i].phase = .stopped } else { runs[i].phase = .failed(reason) }
            runs[i].tool = nil; runs[i].endedAt = env.now()
        case .needsInput(let q):
            runs[i].phase = .asking(q); runs[i].tool = nil
        case .parked:
            runs[i].phase = .waiting
        }
        // The note a finished run saved (its report) decides between Open and Keep: neither is offered until it is known.
        if case .done = o, let rid = runs[i].runID { runs[i].noteLookupPending = true; lookUpNote(rid) }
        endBackgroundTimeIfIdle()
        if !runs[i].isActive { onRunFinished?(runs[i]) }
    }

    /// The note a finished run saved (its report): the Stage's Open (round 5). Always ends the pending state, note or not.
    private func lookUpNote(_ rid: HarnessRunID) {
        Task { [weak self] in
            guard let self else { return }
            let note = await self.env.savedNote(rid)
            guard let j = self.index(run: rid) else { return }
            self.runs[j].noteID = note
            self.runs[j].noteLookupPending = false
        }
    }

    private func index(run rid: HarnessRunID) -> Int? { runs.firstIndex { $0.runID == rid } }
    private func index(requestID: String) -> Int? { runs.firstIndex { $0.id == requestID } }

    // MARK: 重启后

    /// 启动（和回到前台）时：把内核日志里用户自己的运行读回来；还在跑 / 停着的先让内核恢复。没有运行时什么也不做（不为一个没用过的 agent 建内核）。
    func resume() async {
        defer { didResume = true; applyPendingFocus(); pendingFocus = nil }
        guard let engine = env.engine() else { return }
        let past = await env.history()
        guard !past.isEmpty else { return }
        var recovered = false
        for rec in past.prefix(Self.historyLimit).reversed() {
            if let i = index(requestID: rec.requestID) { runs[i].runID = HarnessRunID(raw: rec.id); continue }
            var r = Run(id: rec.requestID, runID: HarnessRunID(raw: rec.id), text: Self.userText(fromGoal: rec.goal), hasContext: rec.goal.contains(Self.contextMarker), startedAt: rec.startedAt)
            r.endedAt = rec.updatedAt
            switch (rec.state, rec.outcome) {
            case (.done, .done(let t)?): r.phase = .done; r.result = t
            case (.done, _): r.phase = .done
            case (.failed, .failed(let why)?): r.phase = why == "aborted" ? .stopped : .failed(why)
            case (.failed, _): r.phase = .failed(nil)
            case (_, .needsInput(let q)?): r.phase = .asking(q); r.endedAt = nil; recovered = true
            case (.parked, _): r.phase = .waiting; r.endedAt = nil; recovered = true
            case (.running, _): r.phase = .working; r.endedAt = nil; recovered = true
            }
            // 只有仍然活着的运行回到 Stage；已结束的留在 Tasks 页。
            r.onStage = r.isActive
            if r.phase == .done { r.noteID = await env.savedNote(HarnessRunID(raw: rec.id)) }
            runs.append(r)
        }
        runs.sort { $0.startedAt > $1.startedAt }
        if runs.count > Self.historyLimit { runs.removeLast(runs.count - Self.historyLimit) }
        applyPendingFocus()
        if recovered {
            // 暂停的运行在日志里仍是 running：先按内核的状态把它标成暂停，否则 Stage 上会说「在做」而什么都没在跑。
            for st in await env.statuses() { noteStatus(st) }
            listen(to: engine)
            beginBackgroundTime()
            await engine.recover()
            await continueSystemPaused()
            _ = await engine.wake(.foreground, deadline: .none)
        }
    }

    /// Owner 2026-12-05: a task the system interrupted (out of background time, or cancelled from the system UI) continues by itself
    /// when Hi is opened again. A task the owner paused in Hi is not in `systemPaused` and stays paused.
    func continueSystemPaused() async {
        let ids = env.systemPaused()
        guard !ids.isEmpty else { return }
        for id in ids {
            let rid = HarnessRunID(raw: id)
            guard let i = index(run: rid), runs[i].isActive else { env.clearSystemPause(id); continue }   // ended or gone: forget it
            guard runs[i].phase == .paused else { continue }        // not paused (yet): the next opening checks again
            if await env.resumeRun(rid) { env.clearSystemPause(id) }
        }
    }

    /// 场景切换：回到前台时让没跑完的运行继续（上次进后台被系统叫停的那些）。
    func scenePhaseChanged(active: Bool) {
        guard active, activeCount > 0, let engine = env.engine() else { return }
        beginBackgroundTime()
        Task {
            if didResume { await continueSystemPaused() }       // at launch `resume()` does it, after the runs are read back
            _ = await engine.wake(.foreground, deadline: .none)
        }
    }

    // MARK: 后台时间

    /// 有运行在跑时向系统要后台时间（`beginBackgroundTask`，约几十秒）。时间到：内核 quiesce（运行停在检查点，回到前台继续），不是失败。
    private func beginBackgroundTime() {
        guard bgToken == nil, activeCount > 0, let provider = env.backgroundTime?(), let engine = env.engine() else { return }
        bgProvider = provider
        bgToken = provider.beginTask(name: "hi.local-run", expiration: { [weak self] in
            PlaceTracker.post(.wakeEnded)                  // the card must stop saying "working" before iOS suspends us
            Task { await engine.quiesce() }
            Task { @MainActor in self?.endBackgroundTime() }
        })
    }

    private func endBackgroundTimeIfIdle() { if activeCount == 0 { endBackgroundTime() } }

    private func endBackgroundTime() {
        if let t = bgToken { bgProvider?.endTask(t) }
        bgToken = nil; bgProvider = nil
    }
}

extension LocalAgent {
    /// 生产环境：共用的内核（`HarnessHost.kernelEngine`）、设置里的模型、「这台手机」的默认信任档。
    static func production(model: AppModel) -> Environment {
        let host = HarnessHost.shared
        let time = UIKitBackgroundTime()
        return Environment(
            engine: { host.kernelEngine },
            isConfigured: { [weak model] in model?.settings.llmConfig != nil },
            trustCap: { min(2, AgentTrust.level(for: LocalAgent.trustName)) },
            history: {
                // 没用过的 agent 不为它建内核：日志文件还不存在就是没有历史。
                guard let dir = try? HiPaths.harnessDirectory(), FileManager.default.fileExists(atPath: dir.appendingPathComponent("harness.sqlite").path) else { return [] }
                return await host.kernelEngine.userRuns(limit: LocalAgent.historyLimit)
            },
            answer: { rid, text in await host.kernelEngine.answer(run: rid, text: text) },
            statuses: { await host.kernelEngine.activeStatuses() },
            steer: { rid, text, req in await host.kernelEngine.steer(rid, text: text, requestID: req) },
            backgroundTime: { time },
            systemPaused: { SystemPauses.shared.all },
            clearSystemPause: { SystemPauses.shared.remove($0) },
            resumeRun: { rid in await HiRuntime.shared.presence?.resume(runID: rid.raw) ?? false },
            now: { Date() },
            savedNote: { rid in await host.kernelEngine.savedNote(rid) },
            archive: { limit in
                guard let dir = try? HiPaths.harnessDirectory(), FileManager.default.fileExists(atPath: dir.appendingPathComponent("harness.sqlite").path) else { return [] }
                return await host.kernelEngine.userRuns(limit: limit)
            })
    }
}
