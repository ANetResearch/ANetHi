import Foundation

/// 演示脚本的文案（由 App 以当前语言提供；HiCore 里只带英文默认）。
public struct DemoScript: Sendable {
    public var agentMail = "Mail"
    public var agentCalendar = "Calendar"
    public var stepFind = "Found demo.key"
    public var stepDraft = "Drafted the email"
    public var stepSend = "Waiting to send…"
    public var stepSent = "Sent the email"
    public var approvalSummary = "Send an email to xiaolin@example.com"
    public var approvalDetail = "14 lines · attachment demo.key (2.1 MB)"
    public var approvalReason = "Sends outside"
    public var approvalPreview = "Hi ‹PERSON_1›, the demo is attached. See you Friday."
    public var p0Summary = "Send the original text of 1 memory outside"
    public var p0Detail = "The unredacted text leaves this phone"
    public var p0Reason = "Original text"
    public var resultTitle = "Sent the demo to Xiaolin"
    public var resultBody = "Sent the demo to Xiaolin (14:22)"
    public init() {}
    public static let english = DemoScript()
}

/// 仅 DEBUG / 内测（D4）：模拟 Mail Agent 的 排队 → 运行 → 待批 → 完成 脚本，用于评审与截图。
/// 时间线：step(找到文件) → step(起草) → step(等待发送, waiting) + approvalRequested →（允许）step(已发送) → 写回 RESULT 记忆 → finished；
/// 拒绝 → failed("denied")。
public final class DemoANetClient: ANetClient, @unchecked Sendable {
    public enum Scenario: Sendable, Hashable {
        /// 中风险外发邮件：`允许一次 ▾`。
        case mail
        /// 高风险（付款/删除类）：只能按住 0.6s。
        case highRisk
        /// P0 原文外发：单独成条，只能按住。
        case p0raw
    }

    public let events: AsyncStream<ANetEvent>
    private let continuation: AsyncStream<ANetEvent>.Continuation
    private let vault: Vault?
    private let script: DemoScript
    private let scenario: Scenario
    private let stepDelay: Duration
    private let approvalTTL: TimeInterval
    private let lock = NSLock()
    private var decisions: [ApprovalID: ApprovalDecision] = [:]
    private var runs: [RemoteTaskID: Task<Void, Never>] = [:]

    /// - Parameters:
    ///   - vault: 写回 RESULT 记忆用；nil 则 `finished` 不带记忆 id。
    ///   - stepDelay: 步骤间隔（测试里设 0）。
    public init(vault: Vault?, script: DemoScript = .english, scenario: Scenario = .mail,
                stepDelay: Duration = .milliseconds(1100), approvalTTL: TimeInterval = 24 * 3600) {
        let (stream, cont) = AsyncStream<ANetEvent>.makeStream(bufferingPolicy: .unbounded)
        events = stream
        continuation = cont
        self.vault = vault; self.script = script; self.scenario = scenario; self.stepDelay = stepDelay; self.approvalTTL = approvalTTL
    }

    public var isPaired: Bool { true }

    public func agents() async throws -> [AgentInfo] {
        [AgentInfo(id: "demo.mail", name: script.agentMail), AgentInfo(id: "demo.calendar", name: script.agentCalendar)]
    }

    public func submit(_ task: TaskSubmission) async throws -> RemoteTaskID {
        let id = task.taskID
        let run = Task<Void, Never> { [weak self] in
            guard let self else { return }
            await self.play(taskID: id, submission: task)
        }
        lock.withLock { runs[id] = run }
        return id
    }

    public func cancel(_ id: RemoteTaskID) async throws {
        lock.withLock { runs[id]?.cancel(); runs[id] = nil }
    }

    public func decide(_ approval: ApprovalID, _ decision: ApprovalDecision) async throws {
        lock.withLock { decisions[approval] = decision }
    }

    // MARK: 脚本

    private func pause() async { try? await Task.sleep(for: stepDelay) }

    private func play(taskID: String, submission: TaskSubmission) async {
        let s = script
        let agentName = submission.agent ?? s.agentMail
        func step(_ title: String, _ state: TaskStep.State) { continuation.yield(.step(taskID: taskID, title: title, state: state)) }

        await pause(); if Task.isCancelled { return }
        step(s.stepFind, .running); await pause(); step(s.stepFind, .done)
        if Task.isCancelled { return }
        step(s.stepDraft, .running); await pause(); step(s.stepDraft, .done)
        if Task.isCancelled { return }
        step(s.stepSend, .waiting)

        let appr = makeApproval(taskID: taskID)
        continuation.yield(.approvalRequested(appr))

        // 等用户决定（过期由 CommandHub 转成 deny 推下来）。
        var decision: ApprovalDecision?
        while decision == nil {
            if Task.isCancelled { return }
            decision = lock.withLock { decisions[appr.id] }
            if decision == nil { try? await Task.sleep(for: .milliseconds(stepDelay == .zero ? 2 : 60)) }
        }
        guard decision == .allow else {
            continuation.yield(.failed(taskID: taskID, reason: "denied"))
            return
        }
        step(s.stepSend, .done)
        step(s.stepSent, .running); await pause(); step(s.stepSent, .done)
        if Task.isCancelled { return }
        continuation.yield(.finished(taskID: taskID, resultMemoryID: writeResult(agent: agentName)))
        lock.withLock { runs[taskID] = nil }
    }

    private func makeApproval(taskID: String) -> ApprovalRecord {
        let s = script
        switch scenario {
        case .mail:
            let info = ApprovalPayloadInfo(category: ActionCategory.send.rawValue, detail: s.approvalDetail, reason: s.approvalReason, preview: s.approvalPreview)
            return ApprovalRecord(taskID: taskID, summary: s.approvalSummary, risk: 1, payload: info.encoded(), expiresAt: Date().addingTimeInterval(approvalTTL))
        case .highRisk:
            let info = ApprovalPayloadInfo(category: ActionCategory.send.rawValue, detail: s.approvalDetail, reason: s.approvalReason, preview: s.approvalPreview)
            return ApprovalRecord(taskID: taskID, summary: s.approvalSummary, risk: 2, payload: info.encoded(), expiresAt: Date().addingTimeInterval(approvalTTL))
        case .p0raw:
            let info = ApprovalPayloadInfo(category: ActionCategory.send.rawValue, detail: s.p0Detail, reason: s.p0Reason, preview: nil)
            return ApprovalRecord(taskID: taskID, summary: s.p0Summary, risk: 2, kind: .p0raw, payload: info.encoded(), expiresAt: Date().addingTimeInterval(approvalTTL))
        }
    }

    /// RESULT：作为普通记忆写回（`agentResult`；第三方内容进 contentText，不当作指令）。
    private func writeResult(agent: String) -> String? {
        guard let vault else { return nil }
        let m = MemoryItem(kind: .agentResult, entry: .agent, title: script.resultTitle, contentText: script.resultBody,
                           sourceApp: agent + " Agent", status: .ready)
        do { try vault.upsert(m); return m.id } catch { return nil }
    }
}
