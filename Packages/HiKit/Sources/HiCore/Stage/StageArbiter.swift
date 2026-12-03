import Foundation

/// 谁占 Stage（规格 5.5）。纯函数、可测。WP2 拥有。
/// 事件由视图层 / 会话翻译而来；仲裁器只回答「现在谁在 Stage、谁被挤成 Trace、谁在排队」。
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
    /// 本机 agent 的一次运行有了新状态（开始、换了一步、结束）。同一个 id 反复到达是更新，不是新占用者。
    case runUpdated(StageRun)
    /// 这次运行离开 Stage（用户 Keep / 关掉 / 又发了新输入）。
    case runCleared(id: String)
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
        a.sorted(by: before)
    }

    static func before(_ a: StageApproval, _ b: StageApproval) -> Bool {
        a.risk != b.risk ? a.risk > b.risk : (a.createdAt != b.createdAt ? a.createdAt < b.createdAt : a.id < b.id)
    }

    /// 答案正在思考 / 流式（审批不打断它）。
    static func isBusyAnswer(_ o: StageOccupant) -> Bool {
        if case .answer(let a) = o {
            switch a.phase { case .thinking, .streaming: return true; default: return false }
        }
        return false
    }

    static func isAnswer(_ o: StageOccupant) -> Bool { if case .answer = o { true } else { false } }

    /// 还在进行的运行：像录音 / 审批一样不被 Keep / Ask 悄悄挤掉，只会排到后面。
    static func isActiveRun(_ o: StageOccupant) -> Bool { if case .run(let r) = o { r.isActive } else { false } }

    static func isRun(_ o: StageOccupant, id: String) -> Bool { if case .run(let r) = o { r.id == id } else { false } }

    /// 把 `r` 放进队列：同 id 的替换，没有则追加。
    static func queue(_ r: StageRun, in waiting: [StageOccupant]) -> [StageOccupant] {
        var w = waiting
        if let i = w.firstIndex(where: { isRun($0, id: r.id) }) { w[i] = .run(r) } else { w.append(.run(r)) }
        return w
    }

    static func headApproval(_ waiting: [StageOccupant]) -> StageApproval? {
        waiting.compactMap { o -> StageApproval? in if case .approval(let a) = o { a } else { nil } }.min(by: before)
    }

    /// 排队里下一个：审批（按队列顺序）先于其余（答案先于通知）。
    static func promote(_ waiting: [StageOccupant]) -> (next: StageOccupant, rest: [StageOccupant])? {
        if let head = headApproval(waiting) {
            var rest = waiting
            if let i = rest.firstIndex(of: .approval(head)) { rest.remove(at: i) }
            return (.approval(head), rest)
        }
        if let next = waiting.max(by: { $0.rank < $1.rank }) {
            var rest = waiting
            if let i = rest.firstIndex(of: next) { rest.remove(at: i) }
            return (next, rest)
        }
        return nil
    }

    /// 5.5 全表。
    /// - 录音永不被挤；审批只让位给录音；思考 / 流式中的答案不被审批打断（等 `askFinished`）。
    /// - 审批到达时当前占用者 -> Trace（`demoted`）；审批被录音 / 流式挡住时排队，**不丢**。
    public static func resolve(current: StageOccupant, waiting: [StageOccupant] = [], event: StageEvent) -> StageDecision {
        switch event {
        case .recordingStarted(let r):
            // 录音取走 Stage。当前若是审批：回到队列（不丢）；其余变 Trace。
            if case .approval = current { return StageDecision(occupant: .recording(r), waiting: waiting + [current]) }
            if isActiveRun(current) { return StageDecision(occupant: .recording(r), waiting: waiting + [current]) }
            return StageDecision(occupant: .recording(r), demoted: current == .none ? nil : current, waiting: waiting)

        case .recordingHandedOff:
            guard case .recording = current else { return StageDecision(occupant: current, waiting: waiting) }
            if let p = promote(waiting) { return StageDecision(occupant: p.next, demoted: current, waiting: p.rest) }
            return StageDecision(occupant: .none, demoted: current)

        case .approvalArrived(let a):
            switch current {
            case .recording:
                return StageDecision(occupant: current, waiting: waiting + [.approval(a)])
            case .approval(let cur):
                // 已有一个审批在 Stage：风险高 / 更早的在前，另一个排队。
                if before(a, cur) { return StageDecision(occupant: .approval(a), waiting: waiting + [current]) }
                return StageDecision(occupant: current, waiting: waiting + [.approval(a)])
            default:
                if isBusyAnswer(current) { return StageDecision(occupant: current, waiting: waiting + [.approval(a)]) }
                // 运行停在审批上：审批占 Stage，运行在后面排队（批准后回来），不变成 Trace。
                if isActiveRun(current) { return StageDecision(occupant: .approval(a), waiting: waiting + [current]) }
                return StageDecision(occupant: .approval(a), demoted: current == .none ? nil : current, waiting: waiting)
            }

        case .approvalResolved(let id):
            if case .approval(let a) = current, a.id == id {
                if let p = promote(waiting) { return StageDecision(occupant: p.next, waiting: p.rest) }
                return StageDecision(occupant: .none)
            }
            // 排队里的那条被处理（过期 / 别处决定）：只出队。
            let rest = waiting.filter { if case .approval(let a) = $0 { a.id != id } else { true } }
            return StageDecision(occupant: current, waiting: rest)

        case .askStarted(let ans):
            switch current {
            case .recording:
                return StageDecision(occupant: current, waiting: waiting + [.answer(ans)])
            case .approval:
                // 提问在审批期间被允许：答案排在审批后面（Trace 显示 `Asking…`，由调用方处理）。
                return StageDecision(occupant: current, waiting: waiting.filter { !isAnswer($0) } + [.answer(ans)])
            default:
                if isActiveRun(current) { return StageDecision(occupant: .answer(ans), waiting: waiting + [current]) }
                return StageDecision(occupant: .answer(ans), demoted: current == .none ? nil : current, waiting: waiting)
            }

        case .askFinished:
            // 流式期间到达的审批现在接管；答案变成 Trace `Answer ready`（Peek 读它）。
            if isAnswer(current), let head = headApproval(waiting) {
                var rest = waiting
                if let i = rest.firstIndex(of: .approval(head)) { rest.remove(at: i) }
                return StageDecision(occupant: .approval(head), demoted: current, waiting: rest)
            }
            return StageDecision(occupant: current, waiting: waiting)

        case .notice(let n):
            switch current {
            case .recording, .approval: return StageDecision(occupant: current, waiting: waiting + [.notice(n)])
            default:
                if isActiveRun(current) { return StageDecision(occupant: .notice(n), waiting: waiting + [current]) }
                return StageDecision(occupant: .notice(n), demoted: current == .none ? nil : current, waiting: waiting)
            }

        case .greeting(let g):
            // 问候只在 Stage 空时出现（冷启），从不挤别人。
            if case .none = current { return StageDecision(occupant: .greeting(g), waiting: waiting) }
            return StageDecision(occupant: current, waiting: waiting)

        case .userSent:
            // 录音 / 审批在场：Keep / Ask 都允许，Stage 不变（5.5 第 5、6 行）。
            switch current {
            case .recording, .approval: return StageDecision(occupant: current, waiting: waiting)
            default:
                if isActiveRun(current) { return StageDecision(occupant: current, waiting: waiting) }      // 运行还在跑：Keep / Ask 不把它挤掉
                if let p = promote(waiting) { return StageDecision(occupant: p.next, demoted: current == .none ? nil : current, waiting: p.rest) }
                return StageDecision(occupant: .none, demoted: current == .none ? nil : current)
            }

        case .runUpdated(let r):
            // 已在队列里：只更新队列里的那份（审批 / 录音还占着 Stage）。
            if waiting.contains(where: { isRun($0, id: r.id) }) { return StageDecision(occupant: current, waiting: queue(r, in: waiting)) }
            switch current {
            case .run(let cur) where cur.id == r.id:
                return StageDecision(occupant: .run(r), waiting: waiting)
            case .recording, .approval:
                return StageDecision(occupant: current, waiting: queue(r, in: waiting))
            default:
                // 流式 / 思考中的答案不被打断：运行排队，答案结束后用户下一次动作时再出来。
                if isBusyAnswer(current) { return StageDecision(occupant: current, waiting: queue(r, in: waiting)) }
                return StageDecision(occupant: .run(r), demoted: current == .none ? nil : current, waiting: waiting)
            }

        case .runCleared(let id):
            if isRun(current, id: id) {
                if let p = promote(waiting) { return StageDecision(occupant: p.next, waiting: p.rest) }
                return StageDecision(occupant: .none)
            }
            return StageDecision(occupant: current, waiting: waiting.filter { !isRun($0, id: id) })
        }
    }
}
