import Foundation
import HiCore
import Observation
import SwiftUI

/// 抽屉里的内容（规格 4.4 / 6.4 / 6.5）。栈顶显示；栈深 > 1 时抽屉头出现返回键。
enum HomeDrawer: Equatable, Identifiable {
    /// Trace / Memory 行的 Peek：一条的完整内容。
    case peek(entryID: String)
    /// 合并的 Trace（`Kept 3 notes`）：列出被合并的条。
    case peekList(ids: [String])
    /// 引用来源（`askID` 的第 `index` 个来源，下标 = `AskPayload.citations`）。
    case source(askID: String, index: Int)
    /// What was sent。
    case sent(askID: String)
    /// 高风险批准的 VoiceOver 确认走 `ShAlertDialog`，不在这里。
    var id: String {
        switch self {
        case .peek(let e): "peek:" + e
        case .peekList(let ids): "list:" + ids.joined(separator: ",")
        case .source(let a, let i): "source:\(a):\(i)"
        case .sent(let a): "sent:" + a
        }
    }
}

/// UX v4 Home 的视图状态（WP0 创建壳；**WP2 拥有**）。`NoteSession.stage` 持有它。
/// 形状约定：Stage 恰有一个占用者；Trace 至多一行（A2）。`StageDriver` 写 `occupant / trace / waiting`，视图只读。
@MainActor @Observable
final class StageState {
    init() {}

    // MARK: 契约字段（冻结）
    /// 当前 Stage 占用者（`StageArbiter` 的输出）。
    var occupant: StageOccupant = .none {
        didSet {    // 离开审批时清掉按住状态，否则 isHolding 卡 true 会永久锁住菜单手势
            if case .approval = occupant {} else if isHolding || holdProgress != 0 { isHolding = false; holdProgress = 0 }
        }
    }
    /// 唯一的一行 Trace；`nil` = 没有可追溯的东西。
    var trace: TraceItem?
    /// 因更高优先级而排队的占用者（录音期间到达的审批等）。
    var waiting: [StageOccupant] = []
    /// 夹具 / 未配对时审批的本地决定（id → 允许？）；`NoteSession.decide` 写。
    var localDecisions: [String: Bool] = [:]

    // MARK: Home 视图态
    /// 抽屉栈。
    var drawers: [HomeDrawer] = []
    var topDrawer: HomeDrawer? { drawers.last }
    func open(_ d: HomeDrawer) { drawers.append(d) }
    func closeDrawer() { _ = drawers.popLast() }
    func closeAllDrawers() { drawers = [] }

    /// Trace 字形短暂变成对勾的那一条（规格 S3：1.5 s 后回原字形）。
    var keptPulse: String?
    /// 松手后 1.2 s 的交接中（转写还留在 Stage 上）。
    var handoffActive = false
    /// 刚批准、对勾可见 0.6 s 的审批 id。
    var approvedLinger: String?
    /// 此刻在 Stage 上的 Ask 的条 id（答案 / 思考 / 通知）。
    var currentAskID: String?
    /// 审批接管时被挤下来的答案（Trace 说 `Answer ready`，Peek 读它）。
    var readyAnswerID: String?
    /// 字号只降不升：`StageScale.next`。随占用者换而复位。
    var scaleSize: StageSize = .stage
    /// 引用预览卡（点了哪个角标）。`HomeStage` 在整页层画 `ShHoverCard`（不被 Stage 滚动区裁切）。
    struct MarkerPreview: Equatable { var occurrence: Int; var display: Int; var info: CitationInfo; var askID: String; var index: Int }
    var preview: MarkerPreview?
    var markerOccurrence: Int? { preview?.occurrence }
    /// 来源行展开。
    var sourcesOpen = false
    /// 用户点了 `square`：停止显示后续流式文字（规格 5.4）。
    var stoppedAsks: Set<String> = []
    /// 本次启动里用户已用过的输入（问候不再出现）。
    var interacted = false
    /// 答案长按菜单 / 发送长按菜单 / 附件菜单。
    var answerMenuOpen = false
    var sendMenuOpen = false
    var attachMenuOpen = false
    /// 删除（忘掉）确认。
    var forgetTarget: String?
    /// 发送意图覆盖（长按主按钮选的）。`nil` = 用预测。
    var intentOverride: SendIntent?
    /// 高风险批准的 VoiceOver 确认框。
    var confirmApproval: String?
    /// 审批按住进度（0...1），按住期间菜单手势锁定（A13）。
    var holdProgress: Double = 0
    var isHolding = false

    /// 场景 / 夹具的显式请求（`StageDriver` 在下一次同步里消费；不依赖谁先启动）。
    var requestedOccupant: (StageOccupant, [StageOccupant])?
    var requestedAskID: String?

    /// 直接给 Stage 一个占用者（场景 / 夹具用；经仲裁器的路径在 `StageDriver`）。
    func present(_ o: StageOccupant, waiting w: [StageOccupant] = []) {
        occupant = o; waiting = w
        scaleSize = .stage
    }
}

// MARK: - Ask 快照

/// 一次 Ask 的完整读法（条 + Vault 里的回答全文）。视图与驱动共用。
struct AskSnapshot: Equatable {
    var id: String
    var question: String
    var answer: String
    var state: AskRecord.State
    var failure: String?
    var citations: [CitationModel]
    var used: Int
    var redacted: Int
    var blocked: Int
    var model: String
    var at: Date

    @MainActor static func read(_ id: String, session: NoteSession) -> AskSnapshot? {
        guard let e = session.entry(id), case .slip(let s) = e, case .ask(let p) = s.payload else { return nil }
        let full = ((try? session.store.vault.ask(id: id)) ?? nil)?.answer
        return AskSnapshot(id: id, question: p.question, answer: full ?? s.body ?? "", state: p.state, failure: p.failure, citations: p.citations,
                           used: p.used, redacted: p.redacted, blocked: p.blocked, model: p.model, at: s.at)
    }

    /// 在 Stage 上的样子：答案，或一条通知（离线 / 失败 / 没找到）。
    @MainActor func occupant(session: NoteSession, stopped: Bool) -> StageOccupant {
        switch state {
        case .searching:
            return .answer(answerValue(.thinking(step: citations.isEmpty ? 1 : 2, notes: max(used, citations.count))))
        case .streaming:
            if stopped { return .answer(answerValue(.stopped)) }
            return .answer(answerValue(answer.isEmpty ? .thinking(step: 3, notes: max(used, citations.count)) : .streaming))
        case .done:
            if answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let n = (try? session.store.vault.count()) ?? 0
                return .notice(StageNotice(kind: .askNone, title: .home("ask.none"), detail: .home("ask.none.sub", .int(n))))
            }
            return .answer(answerValue(.done))
        case .local:
            let titles = citations.prefix(3).map(\.title).filter { !$0.isEmpty }
            return .notice(StageNotice(kind: .askOffline, title: .home("offline.ask"), detail: titles.isEmpty ? nil : .text(titles.joined(separator: " · "))))
        case .failed:
            if failure == AskFailure.offline.rawValue {
                return .notice(StageNotice(kind: .askOffline, title: .home("offline.ask")))
            }
            return .notice(StageNotice(kind: .askFailed, title: .home("ask.fail"), detail: .home("ask.fail.sub"),
                                       actions: [.init(title: .home("retry"), id: "retry")]))
        }
    }

    private func answerValue(_ phase: StageAnswer.Phase) -> StageAnswer {
        StageAnswer(entryID: id, question: question, text: answer, phase: phase, citationIDs: citations.map(\.id),
                    usedCount: used, redactedCount: redacted, blockedCount: blocked, isLocal: state == .local)
    }
}
