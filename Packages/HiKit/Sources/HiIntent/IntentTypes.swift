import Foundation

// 公开 API（规格 docs/design/intent/00-spec.md §2–§4）：
//   IntentMode      七种行为模式（mode 头），标签即数据 / JSON / Swift 里的字符串。
//   TaskPlace       where 头：phone / computer（Swift 里 `where` 是关键字，故叫 TaskPlace）。
//   AffirmLabel     affirm 头：yes / no / other。
//   InputVia / StageKind / AgeBucket / AgentAvailability / AttachmentKind / SceneKind：DecisionContext 的取值表。
// 本文件只放词表，没有逻辑，保证与 Python 训练端逐字一致。

/// mode 头的七个标签。`allCases` 顺序 = jev.json 里 labels 的顺序（note, remind, recall, chat, task, reply, app）。
public enum IntentMode: String, Codable, CaseIterable, Sendable, Hashable {
    case note, remind, recall, chat, task, reply, app

    /// 低风险优先的次序（§8.2 第 3 条）：recall, chat, note, remind, reply, app, task。越靠前越安全。
    public static let safetyOrder: [IntentMode] = [.recall, .chat, .note, .remind, .reply, .app, .task]

    /// 在 `safetyOrder` 里的名次；数字小 = 更安全。
    public var safetyRank: Int { Self.safetyOrder.firstIndex(of: self) ?? Self.safetyOrder.count }
}

/// where 头（只对 task 有意义）。
public enum TaskPlace: String, Codable, CaseIterable, Sendable, Hashable {
    case phone, computer
}

/// affirm 头（只对 reply 有意义；仅用于预选，自然语言从不自行批准）。
public enum AffirmLabel: String, Codable, CaseIterable, Sendable, Hashable {
    case yes, no, other
}

public enum InputVia: String, Codable, CaseIterable, Sendable {
    case typed, voice, share, shortcut
}

/// 用户发送时 Stage 上有什么。`.empty` 的原始值是 "none"（避免与 Optional.none 混淆）。
public enum StageKind: String, Codable, CaseIterable, Sendable {
    case empty = "none"
    case answer, chat, note, approval
    case agentAsk = "agent_ask"
    case taskRunning = "task_running"
    case taskDone = "task_done"

    /// 需要 yes / no 的占用者：affirm 头只在此时起作用。
    public var wantsAffirm: Bool { self == .approval || self == .agentAsk }
}

/// 时间分桶：< 60 s now，< 10 min min，< 2 h hour，其余 old。
public enum AgeBucket: String, Codable, CaseIterable, Sendable {
    case now, min, hour, old

    /// 秒 -> 桶。负数（时钟回拨）按 now。边界：60 s 起算 min，600 s 起算 hour，7200 s 起算 old。
    public static func from(seconds: TimeInterval) -> AgeBucket {
        if seconds < 60 { return .now }
        if seconds < 600 { return .min }
        if seconds < 7200 { return .hour }
        return .old
    }

    public static func from(since earlier: Date, now: Date) -> AgeBucket {
        from(seconds: now.timeIntervalSince(earlier))
    }
}

/// 可用的 agent：本机 pi 内核 / 已配对的 ANet 电脑。`.unavailable` 的原始值是 "none"。
public enum AgentAvailability: String, Codable, CaseIterable, Sendable {
    case unavailable = "none"
    case phone, computer, both

    public var phoneCapable: Bool { self == .phone || self == .both }
    public var computerCapable: Bool { self == .computer || self == .both }

    public init(phone: Bool, computer: Bool) {
        switch (phone, computer) {
        case (true, true): self = .both
        case (true, false): self = .phone
        case (false, true): self = .computer
        case (false, false): self = .unavailable
        }
    }
}

/// 附件类型。`allCases` 顺序就是序列化时的排序（规格 §4 att 行）。
public enum AttachmentKind: String, CaseIterable, Sendable, Hashable {
    case image, screenshot, video, link, file, audio
}

/// 场景词表。
public enum SceneKind: String, CaseIterable, Sendable, Hashable {
    case document, receipt, chat, code, error, person, food, place, product, other
}
