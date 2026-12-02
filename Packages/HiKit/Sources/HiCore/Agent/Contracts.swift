import Foundation
import Observation

// 跨工作包契约（design ux-v2 §9.4 / §11.1）。WP3 的流与页眉只依赖这里的声明；
// WP4 在 Agent/ 的其它文件里实现（CommandHub、UnpairedANetClient、DemoANetClient …），不要改本文件的签名。

// MARK: 待办夹

/// 待办夹 / 页眉计数读取的一项（待批 > 待澄清 > QUEUED，§5.11）。
public struct PendingItem: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable, Hashable { case approval, clarify, queued }
    /// 对应流里条的 id（appr_ / task_），点击跳转到该条。
    public var id: String
    public var kind: Kind
    public var title: String
    public var agent: String?
    /// 0 低 / 1 中 / 2 高（仅审批有意义）。
    public var risk: Int
    public var since: Date
    /// 审批过期时间（待办夹显示倒计时）。
    public var expiresAt: Date?
    public init(id: String, kind: Kind, title: String, agent: String? = nil, risk: Int = 0, since: Date, expiresAt: Date? = nil) {
        self.id = id; self.kind = kind; self.title = title; self.agent = agent; self.risk = risk; self.since = since; self.expiresAt = expiresAt
    }
}

// MARK: CommandCenter（WP4 实现 CommandHub）

public typealias TaskState = TaskRecord.State
public typealias ApprovalScope = ApprovalRecord.Scope
public enum ApprovalDecision: String, Sendable, Hashable { case allow, deny }

public struct TaskDraft: Identifiable, Hashable, Sendable {
    public var id: String
    public var sourceMemoryID: String?
    public var text: String
    public var agent: String?
    public var trust: Int
    public var dueAt: Date?
    public init(id: String = Vault.newID("task"), sourceMemoryID: String? = nil, text: String, agent: String? = nil, trust: Int = 1, dueAt: Date? = nil) {
        self.id = id; self.sourceMemoryID = sourceMemoryID; self.text = text; self.agent = agent; self.trust = trust; self.dueAt = dueAt
    }
}

@MainActor
public protocol CommandCenter: AnyObject, Observable {
    /// 驱动待办夹与 header 计数。
    var pending: [PendingItem] { get }
    func draftTask(from memoryID: String?, text: String) -> TaskDraft
    /// 未配对 → `.queued`。
    func submit(_ draft: TaskDraft) async -> TaskState
    func decide(_ approvalID: String, _ d: ApprovalDecision, scope: ApprovalScope) async
}

// MARK: ANetClient（WP4 实现 Unpaired/Demo）

public typealias RemoteTaskID = String
public typealias ApprovalID = String

public struct AgentInfo: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

public struct TaskSubmission: Hashable, Sendable {
    public var taskID: String
    public var text: String
    public var agent: String?
    public var trust: Int
    public var dueAt: Date?
    /// 已脱敏的上下文记忆 id。
    public var memoryRefs: [String]
    public init(taskID: String, text: String, agent: String? = nil, trust: Int = 1, dueAt: Date? = nil, memoryRefs: [String] = []) {
        self.taskID = taskID; self.text = text; self.agent = agent; self.trust = trust; self.dueAt = dueAt; self.memoryRefs = memoryRefs
    }
}

public enum ANetEvent: Sendable {
    case step(taskID: String, title: String, state: TaskStep.State)
    case approvalRequested(ApprovalRecord)
    case finished(taskID: String, resultMemoryID: String?)
    case failed(taskID: String, reason: String)
    case inbound(InboundTask)                                    // a peer asked this phone to do something
    case delivery(taskID: String, DeliveryState)
}

public enum ANetError: Error, Sendable, Equatable { case notPaired, unavailable, rejected(String) }

public protocol ANetClient: Sendable {
    var isPaired: Bool { get }
    func agents() async throws -> [AgentInfo]
    func submit(_ task: TaskSubmission) async throws -> RemoteTaskID
    func cancel(_ id: RemoteTaskID) async throws
    func decide(_ approval: ApprovalID, _ decision: ApprovalDecision) async throws
    var events: AsyncStream<ANetEvent> { get }
}
