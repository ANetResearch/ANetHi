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
        let out = try await inner.execute(call)
        try await crash?(.afterEffectBeforeResult)
        return out
    }
}
