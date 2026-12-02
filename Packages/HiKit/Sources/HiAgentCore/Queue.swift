import Foundation

public enum QueueMode: String, Sendable, Codable { case all, oneAtATime }

/// Steering / follow-up queue. The in-memory one is pi's `PendingMessageQueue`; HiAgent supplies a persisted one (Doc12 s5.3).
public protocol PendingQueue: Sendable {
    func enqueue(_ message: AgentMessage) async
    /// Removes and returns what the mode selects (pi `drain`).
    func drain() async -> [AgentMessage]
    func peek() async -> [AgentMessage]
    func clear() async
    func hasItems() async -> Bool
    var mode: QueueMode { get async }
    func setMode(_ m: QueueMode) async
}

public actor InMemoryQueue: PendingQueue {
    private var messages: [AgentMessage] = []
    private var _mode: QueueMode
    public init(mode: QueueMode = .oneAtATime) { _mode = mode }
    public var mode: QueueMode { _mode }
    public func setMode(_ m: QueueMode) { _mode = m }
    public func enqueue(_ message: AgentMessage) { messages.append(message) }
    public func hasItems() -> Bool { !messages.isEmpty }
    public func peek() -> [AgentMessage] {
        if _mode == .all { return messages }
        return messages.first.map { [$0] } ?? []
    }
    public func drain() -> [AgentMessage] {
        let d = peek()
        messages.removeFirst(d.count)
        return d
    }
    public func clear() { messages = [] }
}
