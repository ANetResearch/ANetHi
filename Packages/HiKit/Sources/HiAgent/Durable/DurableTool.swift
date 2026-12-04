import Foundation
import HiAgentCore
import HiCore

/// Wraps a tool so that every call commits its intent (final args, replay policy, idempotency key) BEFORE the effect runs
/// (pi-durable `commitIntent`, tool.ts:207). The loop stays untouched. A park is committed by the journal listener from the loop's
/// `toolParked` event; the toolResult entry and `settle` commit together there too.
struct DurableTool: HiTool {
    let inner: any HiTool
    let journal: Journal
    let runID: String
    let crash: CrashHook?
    /// Interruptible tools only (`HarnessKernelConfig.interruptibleTools`: read-only, replay-safe, slow): true once the owner paused the run.
    /// The call in flight is then cancelled and answered with the pause marker, which the journal never commits, so resume repeats it
    /// under the same idempotency key. Other tools finish their call first (doc 17 s4).
    var pausedNow: (@Sendable () -> Bool)? = nil
    /// Told the call id when the pause cut this call (`ActiveRun.markCut`): the listener drops that result by this tag, not by re-reading the flag.
    var cutByPause: (@Sendable (String) -> Void)? = nil

    var name: String { inner.name }
    var label: String { inner.label }
    var description: String { inner.description }
    var parameters: JSONSchema { inner.parameters }
    var annotations: ToolAnnotations { inner.annotations }
    var replay: ReplayPolicy { inner.replay }
    var executionMode: ToolExecutionMode? { inner.executionMode }
    var minTrust: TrustLevel { inner.minTrust }
    func prepareArguments(_ raw: JSONObject) -> JSONObject { inner.prepareArguments(raw) }

    func execute(_ call: ToolInvocation) async throws -> ToolOutcome {
        try journal.recordIntent(run: runID, call: ToolCall(id: call.toolCallId, name: inner.name, arguments: call.arguments), args: call.arguments,
                                 replay: inner.replay, idemKey: call.idempotencyKey)
        try await crash?(.afterIntent)
        let out: ToolOutcome
        if let pausedNow {
            let (o, cut) = try await Self.interruptible(inner, call, pausedNow)
            if cut { cutByPause?(call.toolCallId) }
            out = o
        } else { out = try await inner.execute(call) }
        try await crash?(.afterEffectBeforeResult)
        return out
    }

    static let pausedOutcome = ToolOutcome.result(AgentToolResult(text: HarnessKernel.pausedMarker, isError: true))

    /// Races the call against the pause flag (polled every 150 ms). The loser is cancelled (a network request in flight with it).
    /// `cut` is true when the pause won: the outcome is the pause marker.
    static func interruptible(_ inner: any HiTool, _ call: ToolInvocation, _ paused: @escaping @Sendable () -> Bool) async throws -> (outcome: ToolOutcome, cut: Bool) {
        if paused() { return (pausedOutcome, true) }
        let tool = UncheckedSendable(inner)
        return try await withThrowingTaskGroup(of: ToolOutcome?.self) { g in
            g.addTask { try await tool.value.execute(call) }
            g.addTask {
                while !paused() { try await Task.sleep(for: .milliseconds(150)) }
                return nil
            }
            defer { g.cancelAll() }
            let first = try await g.next() ?? nil
            return first.map { ($0, false) } ?? (pausedOutcome, true)
        }
    }
}
