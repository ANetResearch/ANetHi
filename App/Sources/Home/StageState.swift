import Foundation
import HiCore
import Observation

/// UX v4 Home 的视图状态（WP0 创建壳；**WP2 拥有**，之后自由增加存储属性）。`NoteSession.stage` 持有它。
/// 形状约定：Stage 恰有一个占用者；Trace 至多一行（A2）。
@MainActor @Observable
final class StageState {
    init() {}

    /// 当前 Stage 占用者（`StageArbiter` 的输出）。
    var occupant: StageOccupant = .none
    /// 唯一的一行 Trace；`nil` = 没有可追溯的东西。
    var trace: TraceItem?
    /// 因更高优先级而排队的占用者（录音期间到达的审批等）。
    var waiting: [StageOccupant] = []
    /// 夹具 / 未配对时审批的本地决定（id → 允许？）；`NoteSession.decide` 写。
    var localDecisions: [String: Bool] = [:]
}
