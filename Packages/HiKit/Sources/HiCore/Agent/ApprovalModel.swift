import Foundation

// 审批侧的纯逻辑（design ux-v2 §5.15 / §11.2）。

/// 审批载荷（`ApprovalRecord.payload` 的 JSON，已脱敏）。字段均可缺省；解析失败退回空载荷。
public struct ApprovalPayloadInfo: Codable, Sendable, Hashable {
    /// 动作类别（send / calendar / files …）；T2/T3 的自动放行只对已知类别生效。
    public var category: String?
    /// 一行细节：`内容 14 行 · 附件 demo.key (2.1 MB)`。由 Agent 以用户语言给出。
    public var detail: String?
    /// 风险原因：`对外发送`。
    public var reason: String?
    /// 脱敏后的将发出内容（`看脱敏后版本`）。
    public var preview: String?
    public init(category: String? = nil, detail: String? = nil, reason: String? = nil, preview: String? = nil) {
        self.category = category; self.detail = detail; self.reason = reason; self.preview = preview
    }
    public static func decode(_ json: String) -> ApprovalPayloadInfo {
        (try? JSONDecoder().decode(ApprovalPayloadInfo.self, from: Data(json.utf8))) ?? ApprovalPayloadInfo()
    }
    public func encoded() -> String {
        guard let d = try? JSONEncoder().encode(self) else { return "{}" }
        return String(decoding: d, as: UTF8.self)
    }
}

/// 谁在批准：App 内 vs 锁屏 / Live Activity / 通知等系统表面。
public enum ApprovalChannel: Sendable, Hashable { case inApp, remoteSurface }

public enum ApprovalRefusal: Sendable, Hashable {
    case notFound, notWaiting
    /// 已过期（已落为 EXPIRED，视同拒绝）。
    case expired
    /// 高风险只能在 App 内按住确认；远程表面不能批准。
    case needsHold
    /// 该审批不允许这个范围（高风险 / P0 只能「允许一次」）。
    case scopeNotAllowed
    /// Face ID / 密码失败或不可用。
    case authFailed
    /// 传输失败：允许没送达 Agent，不记为已允许。
    case unavailable
}

public enum ApprovalOutcome: Sendable, Hashable {
    case applied(ApprovalRecord.State)
    case refused(ApprovalRefusal)
    public var isApplied: Bool { if case .applied = self { true } else { false } }
}

public enum ApprovalPolicy {
    /// 高风险（≥2）或 P0 原文外发：必须按住 0.6s，且只允许「允许一次」。
    public static func requiresHold(risk: Int, kind: ApprovalRecord.Kind) -> Bool { risk >= 2 || kind == .p0raw }
    public static func requiresHold(_ a: ApprovalRecord) -> Bool { requiresHold(risk: a.risk, kind: a.kind) }

    /// 可选范围。没有「总是允许」（枚举里就没有）。
    public static func allowedScopes(_ a: ApprovalRecord) -> [ApprovalScope] {
        requiresHold(a) ? [.once] : [.once, .task, .timed]
    }

    /// 审批是否已到期（含边界）。
    public static func isExpired(_ a: ApprovalRecord, now: Date) -> Bool { a.state == .waiting && a.expiresAt <= now }

    /// T2 / T3 是否自动放行这条新到的审批。永不自动：高风险、P0。
    public static func autoScope(task: TaskRecord, approval: ApprovalRecord, grant: TrustGrant?, now: Date) -> ApprovalScope? {
        guard !requiresHold(approval), approval.state == .waiting, approval.expiresAt > now else { return nil }
        let info = ApprovalPayloadInfo.decode(approval.payload)
        switch task.trustLevel {
        case .trustedForTask: return .task
        case .autopilot:
            guard let grant, grant.taskID == task.id, grant.covers(agent: task.agent, category: info.category, at: now) else { return nil }
            return .timed
        default: return nil
        }
    }
}

/// 连续 3 次对同类请求选「允许一次」→ 一次性建议「本任务内放行」（§11.2）。
public enum OneOffSuggestion {
    public static let threshold = 3
    /// - Parameter decided: 同类（同 category）已处理的审批，按时间升序。
    public static func shouldSuggest(decided: [ApprovalRecord]) -> Bool {
        let last = decided.suffix(threshold)
        guard last.count == threshold else { return false }
        return last.allSatisfy { $0.state == .allowed && $0.scope == .once && !ApprovalPolicy.requiresHold($0) }
    }
}
