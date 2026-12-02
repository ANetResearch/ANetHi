import Foundation

/// UX v3 §2.4 年龄模型：一条规则，纯函数（可单测）。
///
/// - Hi 话轮的年龄 = 比它新的「实质性」Hi 话轮个数（确认语 `Kept.` 与系统行不算）。你的话轮的年龄 = 比它新的你的话轮个数。
/// - 年龄 0 的实质性 Hi 话轮是 hero（仅当它来自最近 12 小时，`heroEligible`）；年龄 1–2 为 `hi`；>= 3 为 `hiOld`。
/// - 确认语恒为 `hi`，相对最新实质性话轮年龄 >= 3 时降为 `hiOld`。
/// - 待办话轮（任务草稿、审批、澄清、权限预热）**永不变老**：墨色恒 1.0，字号不低于 `hi`。
/// - 辅助字号（`flatten`）：字号不分档（只靠墨色区分年龄）。
public struct TierInput: Equatable, Sendable {
    public enum Speaker: Sendable { case hi, you }
    public var id: String
    public var speaker: Speaker
    /// 实质性 Hi 话轮：问候、Ask 回答、任务 / 审批陈述、摘要、错误。确认语为 false。
    public var substantive: Bool
    /// 等你处理（永不变老）。
    public var pending: Bool
    /// 允许成为 hero（来自最近 12 小时）。
    public var heroEligible: Bool
    public init(id: String, speaker: Speaker, substantive: Bool = true, pending: Bool = false, heroEligible: Bool = true) {
        self.id = id; self.speaker = speaker; self.substantive = substantive; self.pending = pending; self.heroEligible = heroEligible
    }
}

public enum TurnTier: Hashable, Sendable { case hero, hi, hiOld, you, youOld }

public struct TierResult: Equatable, Sendable {
    /// 墨色 / 语义档位。
    public var tier: TurnTier
    /// 字号档位（辅助字号下压平为 hi / you）。
    public var sizeTier: TurnTier
    /// 待办：墨色 1.0。
    public var fullInk: Bool
    public var age: Int
    public init(tier: TurnTier, sizeTier: TurnTier, fullInk: Bool, age: Int) {
        self.tier = tier; self.sizeTier = sizeTier; self.fullInk = fullInk; self.age = age
    }
}

public enum ThreadTiers {
    public static func assign(_ inputs: [TierInput], flatten: Bool = false) -> [String: TierResult] {
        var out: [String: TierResult] = [:]
        out.reserveCapacity(inputs.count)
        var hiAge = 0, youAge = 0
        for t in inputs.reversed() {
            var tier: TurnTier
            var age: Int
            switch t.speaker {
            case .you:
                age = youAge
                tier = age >= 2 ? .youOld : .you
                youAge += 1
            case .hi:
                age = hiAge
                if t.substantive {
                    if age == 0, t.heroEligible { tier = .hero }
                    else if age <= 2 { tier = .hi }
                    else { tier = .hiOld }
                    hiAge += 1
                } else {
                    tier = age >= 3 ? .hiOld : .hi
                }
            }
            var fullInk = false
            if t.pending, t.speaker == .hi {
                fullInk = true
                if tier == .hiOld { tier = .hi }
            }
            var size = tier
            if flatten, tier != .hero { size = (t.speaker == .you) ? .you : .hi }
            out[t.id] = TierResult(tier: tier, sizeTier: size, fullInk: fullInk, age: age)
        }
        return out
    }
}
