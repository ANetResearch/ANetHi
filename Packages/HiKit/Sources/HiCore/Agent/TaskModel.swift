import Foundation

// 任务侧的纯逻辑（design ux-v2 §5.13 / §5.14 / §11.2）。无 UI、无 IO，可单测。

/// 信任档位（§11.2）。T1 是默认，**不显示**徽标。
public enum TrustLevel: Int, Sendable, Hashable, Comparable, CaseIterable {
    case lookOnly = 0, askEveryStep = 1, trustedForTask = 2, autopilot = 3
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    public init(clamping v: Int) { self = TrustLevel(rawValue: min(3, max(0, v))) ?? .askEveryStep }
    /// 任务条/草稿条是否显示 `HiTrustMeter`（缺省 T1 不显示以省噪）。
    public var showsMeter: Bool { self != .askEveryStep }
}

/// 信任升降的规则（§5.13）：降档零摩擦；升 T2 需确认；升 T3 需 Face ID + 范围 + 到期。
public enum TrustChange: Sendable, Hashable {
    case free            // 降档或不变
    case confirm         // 升到 T2：确认一次
    case strong          // 升到 T3：Face ID + 范围 + 到期
    public static func from(_ old: TrustLevel, to new: TrustLevel) -> TrustChange {
        if new <= old { return .free }
        return new == .autopilot ? .strong : (new == .trustedForTask ? .confirm : .free)
    }
}

/// T3 的动作类别（Agent × 动作类别）。外发原文 / 付款 / 删除**永远不在此列**（§11.2「永不自动」）。
public enum ActionCategory: String, Codable, Sendable, Hashable, CaseIterable {
    case send, calendar, files
}

/// T3 授权：限定任务 × Agent × 类别 × 到期（≤24h，无永久 T3）。
public struct TrustGrant: Codable, Sendable, Hashable {
    public static let maxDuration: TimeInterval = 24 * 3600
    public var taskID: String
    public var agent: String?
    public var categories: [ActionCategory]
    public var expiresAt: Date
    public init(taskID: String, agent: String?, categories: [ActionCategory], expiresAt: Date) {
        self.taskID = taskID; self.agent = agent; self.categories = categories; self.expiresAt = expiresAt
    }
    /// 把到期时间夹到 `now + 24h` 以内（至少 1 分钟）。
    public static func clampedExpiry(from now: Date, duration: TimeInterval) -> Date {
        now.addingTimeInterval(min(max(60, duration), maxDuration))
    }
    public func isActive(at now: Date) -> Bool { expiresAt > now }
    public func covers(agent: String?, category: String?, at now: Date) -> Bool {
        guard isActive(at: now), let c = category.flatMap(ActionCategory.init(rawValue:)), categories.contains(c) else { return false }
        return self.agent == nil || self.agent == agent
    }
}

public extension TaskRecord {
    /// 进行中（未到终态）。
    var isOpen: Bool { [.draft, .queued, .sent, .running].contains(state) }
    /// 可取消（已下发）。
    var canCancel: Bool { state == .sent || state == .running }
    /// 到终态的任务条可长按删除（仅隐藏记录）。
    var canDelete: Bool { [.done, .failed, .cancelled].contains(state) }
    var trustLevel: TrustLevel { TrustLevel(clamping: trust) }

    /// 折叠态显示的当前一行：等待中的步 > 运行中的步 > 最后一步。
    var currentStep: TaskStep? {
        steps.first { $0.state == .waiting } ?? steps.first { $0.state == .running } ?? steps.last
    }
    var doneStepCount: Int { steps.filter { $0.state == .done }.count }
}

/// 一次 `submit` 的决议（纯函数，便于单测「未配对不会出现 SENT/RUNNING」）。
public enum SubmitResolution: Sendable, Equatable {
    case sent, queued, failed(String)

    public static func resolve(paired: Bool, error: ANetError?) -> SubmitResolution {
        guard paired else { return .queued }
        switch error {
        case nil: return .sent
        case .notPaired?, .unavailable?: return .queued
        case .rejected(let r)?: return .failed(r)
        }
    }
    public var taskState: TaskState {
        switch self { case .sent: .sent; case .queued: .queued; case .failed: .failed }
    }
}

/// 从命令文字里取到期日（`NSDataDetector`，本机、同步）。
public enum DueDateDetector {
    public static func detect(in text: String, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
        let ns = text as NSString
        guard let m = det.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)), let d = m.date else { return nil }
        // 只取未来（含今天）；已过去的日期多半是历史叙述，不当作到期日。
        return d >= calendar.startOfDay(for: now) ? d : nil
    }
}
