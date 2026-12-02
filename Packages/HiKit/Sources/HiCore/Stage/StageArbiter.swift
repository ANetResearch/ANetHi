import Foundation

/// 谁占 Stage（规格 5.5）。纯函数、可测。WP2 拥有，补全 5.5 每一行与队列顺序；WP0 只给签名与最小优先级逻辑。
public enum StageEvent: Equatable, Sendable {
    case recordingStarted(StageRecording)
    /// 松手后 1.2 s 交接结束（录音让位）。
    case recordingHandedOff
    case approvalArrived(StageApproval)
    case approvalResolved(id: String)
    case askStarted(StageAnswer)
    case askFinished
    case notice(StageNotice)
    case greeting(V4Sentence)
    /// 用户发送了新输入（当前 Stage 内容变 Trace）。
    case userSent
}

public struct StageDecision: Equatable, Sendable {
    /// 新的 Stage 占用者。
    public var occupant: StageOccupant
    /// 被挤下来、应变成 Trace 的旧占用者（nil = 不变）。
    public var demoted: StageOccupant?
    /// 排队等待（录音中到达的审批；审批期间完成的答案）。
    public var waiting: [StageOccupant]
    public init(occupant: StageOccupant, demoted: StageOccupant? = nil, waiting: [StageOccupant] = []) {
        self.occupant = occupant; self.demoted = demoted; self.waiting = waiting
    }
}

public enum StageArbiter {
    /// 审批队列顺序：风险降序，再创建时间升序（确定）。
    public static func orderedApprovals(_ a: [StageApproval]) -> [StageApproval] {
        a.sorted { $0.risk != $1.risk ? $0.risk > $1.risk : ($0.createdAt != $1.createdAt ? $0.createdAt < $1.createdAt : $0.id < $1.id) }
    }

    /// 最小实现：高优先级占用者不被低优先级挤掉；其余替换。WP2 替换为 5.5 全表。
    public static func resolve(current: StageOccupant, waiting: [StageOccupant] = [], event: StageEvent) -> StageDecision {
        func incoming(_ o: StageOccupant) -> StageDecision {
            if current.rank > o.rank || (current.rank == 5 && o.rank != 5) { return StageDecision(occupant: current, waiting: waiting + [o]) }
            return StageDecision(occupant: o, demoted: current == .none ? nil : current, waiting: waiting)
        }
        switch event {
        case .recordingStarted(let r): return incoming(.recording(r))
        case .approvalArrived(let a): return incoming(.approval(a))
        case .askStarted(let a): return incoming(.answer(a))
        case .notice(let n): return incoming(.notice(n))
        case .greeting(let g): return incoming(.greeting(g))
        case .recordingHandedOff, .approvalResolved, .askFinished, .userSent:
            if let next = waiting.max(by: { $0.rank < $1.rank }) {
                var rest = waiting; if let i = rest.firstIndex(of: next) { rest.remove(at: i) }
                return StageDecision(occupant: next, demoted: nil, waiting: rest)
            }
            return StageDecision(occupant: .none, demoted: current == .none ? nil : current)
        }
    }
}
