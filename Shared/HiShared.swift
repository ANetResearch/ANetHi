import ActivityKit
import Foundation
import HiCore

// App 与 Widget / Share 扩展共同编译的最小公共层（design ux-v2 §10）。
// Intent 本体在 App/Sources/Intents/（扩展目标按需引入）；这里只放数据契约与运行时钩子。

/// 扩展 / Live Activity 的文案：按 App 内语言查表（§10.4），不跟系统语言。缺 key 时返回 key（= 英文）。
nonisolated func hiL(_ key: String) -> String { Bundle.main.hi.localizedString(forKey: key, value: nil, table: nil) }

/// 录音 / 录屏进行中的 Live Activity（灵动岛 + 锁屏，§10.2）。
nonisolated struct CaptureActivityAttributes: ActivityAttributes {
    enum Mode: String, Codable, Hashable { case voice, screen }

    struct ContentState: Codable, Hashable {
        var startedAt: Date
        var paused: Bool = false
        /// 实时转写最近一行（≤1 次/2 秒更新，§10.2）。
        var transcript: String = ""
    }

    var mode: Mode
}

/// Agent 任务 / 审批 Live Activity（§10.3）。未配对时永不启动。
nonisolated struct AgentActivityAttributes: ActivityAttributes {
    enum Phase: String, Codable, Hashable { case running, approve }

    struct ContentState: Codable, Hashable {
        var phase: Phase
        /// 阶段（进行中 / 等待…），已本地化。
        var stage: String
        /// 当前步骤 / 审批的一句话动作，已本地化、已脱敏。
        var text: String
        /// 0 低 / 1 中 / 2 高（仅审批）。
        var risk: Int = 0
        var approvalID: String?
        /// 审批过期时间。
        var expiresAt: Date?
        /// T3 生效到期（倒计时 + 收回）。
        var autopilotUntil: Date?
    }

    var taskID: String
    var agent: String?
}

/// App 进程里注册的运行时；扩展进程里为 nil（钩子都不存在）。
/// 控件 / 快捷指令 / Live Activity 触发的 Intent 在 App 进程里执行时通过它调用录音器、指令中心等。
@MainActor
final class HiRuntime {
    static let shared = HiRuntime()
    var startVoice: (@MainActor (MemoryEntrySource) async throws -> Void)?
    var stopVoice: (@MainActor () async -> Void)?
    /// "Ask Hi" (Action Button / Control / Back Tap / Siri): listening starts, or (while listening) ends. Round 5.
    /// `fromControl`: the Ask Hi control ran it (the Action Button's Controls entry, or Control Center), not Siri or a shortcut.
    var listen: (@MainActor (_ fromControl: Bool) async -> Void)?
    var ingestScreenshots: (@MainActor () async throws -> Int)?
    /// 远程表面（锁屏 / LA）上的审批：`allow == true` 仅「允许一次」，高风险由指令中心拒绝（needsHold）。
    var decideApproval: (@MainActor (_ id: String, _ allow: Bool) async -> Bool)?
    var revokeAutopilot: (@MainActor (_ taskID: String) -> Void)?
    /// 文字入流（先落盘后返回）。nil = App 未运行，调用方改写 spool。
    var submitText: (@MainActor (String) async -> Void)?
    /// 立即收 spool（Intent 在后台写入文件后）。
    var drainSpool: (@MainActor () -> Void)?
    /// 问 Hi：返回已脱敏管线产出的短答（与 App 内 Ask 同一管线）。
    var ask: (@MainActor (String) async -> String?)?
    /// Agent presence (Live Activity Pause / Resume / Stop). nil = the agent runtime is not registered (buttons do nothing).
    var presence: (any AgentPresenceControlling)?
    /// "note" / "tell" / "ask:<q>" / "approval:<id>"…，App 前台后消费。
    var pendingRoute: String?
}

enum MemoryEntrySource: String { case control, actionButton = "action_button", shortcut, app }

/// 控制中心控件读的跨进程小状态（App Group UserDefaults）。
enum HiShared {
    static var defaults: UserDefaults? { UserDefaults(suiteName: HiPaths.appGroup) }
    static let recordKind = "chat.anet.hi.control.record"
    static let lockKind = "chat.anet.hi.control.lock"
    static let listenKind = "chat.anet.hi.control.listen"

    /// 录音开始时间；nil = 未在录。
    static var recordingSince: Date? {
        get { defaults?.object(forKey: "hi.recording.since") as? Date }
        set { if let newValue { defaults?.set(newValue, forKey: "hi.recording.since") } else { defaults?.removeObject(forKey: "hi.recording.since") } }
    }
    /// 小组件用的快照（最近 3 条标题 + 待办数），由 App 写、Widget 读。
    struct Snapshot: Codable, Hashable {
        var titles: [String]
        var pending: Int
        var updatedAt: Date
    }
    static var snapshot: Snapshot? {
        get { defaults?.data(forKey: "hi.widget.snapshot").flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) } }
        set { defaults?.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "hi.widget.snapshot") }
    }
}
