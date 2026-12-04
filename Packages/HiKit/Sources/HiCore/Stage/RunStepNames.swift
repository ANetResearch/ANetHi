import Foundation

/// 把内核里的工具名说成人话（意图规格 11：run 卡上唯一的一行步骤）。纯函数，文案在 V4Home 表的 `run.step.*`。
/// 没有工具在跑（模型在想 / 在写）说 `Working on it`；不认识的工具名也退回这一句，绝不把 `memory_search` 这样的原始名字露给用户。
public enum RunStepNames {
    /// 内核工具名 -> V4Home 的 key 后缀。新增工具时在这里加一行（`RunStepNamesTests` 检查所有内置工具都有名字）。
    public static let keys: [String: String] = [
        "memory_search": "search",
        "memory_read": "read",
        "capture_note": "save",
        "ask": "ask",
        "create_task": "task",
        "send_task": "send",
        "check_approvals": "approvals",
        "request_approval": "approval",
        "schedule_wake": "wake",
        "web_search": "web",
        "web_fetch": "fetch",
        // Not a tool: the model is writing a `capture_note` call after web research (`HarnessKernel` reports it as this step).
        writingReport: "report",
    ]

    /// The step "Writing the report": a run that used the web tools is composing its `capture_note` call (the long part of a research task).
    public static let writingReport = "write_report"

    /// `tool == nil`：此刻没有工具（模型在回答）。
    public static func sentence(tool: String?) -> V4Sentence {
        guard let tool, let k = keys[tool] else { return .home("run.step.think") }
        return .home("run.step." + k)
    }

    /// 内核失败原因码 -> 一句话的 key（`run.fail.*`）。未知原因给通用的一句；原因码本身不进界面。
    public static func failureKey(_ reason: String?) -> String {
        switch reason {
        case "outbound_blocked": "run.fail.blocked"
        case "turn_limit": "run.fail.limit"
        case let r? where r.contains("unavailable") || r.contains("auth") || r.contains("401") || r.contains("key"): "run.fail.model"
        case let r? where r.contains("offline") || r.contains("network") || r.contains("timed out") || r.contains("NSURLError"): "run.fail.offline"
        default: "run.fail.other"
        }
    }
}
