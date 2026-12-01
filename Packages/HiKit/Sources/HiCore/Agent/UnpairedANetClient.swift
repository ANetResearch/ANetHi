import Foundation

/// 今天的现实（§11.1）：ANet 未实现、未配对。`submit` 一律抛 `.notPaired`，UI 落到 `QUEUED`。
/// 不产生任何事件；不存在 SENT / RUNNING 的路径。
public struct UnpairedANetClient: ANetClient {
    public init() {}
    public var isPaired: Bool { false }
    public func agents() async throws -> [AgentInfo] { [] }
    public func submit(_ task: TaskSubmission) async throws -> RemoteTaskID { throw ANetError.notPaired }
    public func cancel(_ id: RemoteTaskID) async throws { throw ANetError.notPaired }
    public func decide(_ approval: ApprovalID, _ decision: ApprovalDecision) async throws { throw ANetError.notPaired }
    public var events: AsyncStream<ANetEvent> { AsyncStream { $0.finish() } }
}
