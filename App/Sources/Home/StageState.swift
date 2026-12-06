import Foundation
import HiCore
import HiIntent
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
    /// A history row or folded result the stream has no entry for (a local run, a chat turn): its words and Hi's (round 6).
    case record(id: String)
    /// 高风险批准的 VoiceOver 确认走 `ShAlertDialog`，不在这里。
    var id: String {
        switch self {
        case .peek(let e): "peek:" + e
        case .peekList(let ids): "list:" + ids.joined(separator: ",")
        case .source(let a, let i): "source:\(a):\(i)"
        case .sent(let a): "sent:" + a
        case .record(let r): "record:" + r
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
            if occupant.identityKey != oldValue.identityKey { occupantSince = clock() }
        }
    }
    /// 现在这个占用者上台的时间（意图判别的 `stage_age`）。换了占用者（种类或 id）才更新；同一个占用者内容变化（流式）不算。
    private(set) var occupantSince = Date()
    /// 时钟（会话注入 `session.now`，夹具里是固定时钟）。
    var clock: () -> Date = { Date() }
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
    /// 松手后 1.2 s 的交接中（转写还留在 Stage 上）。Round 7: while the words are being understood, the hand-off lasts until the
    /// router has acted (`StageDriver.beginHandoff`).
    var handoffActive = false
    /// Round 7: what the recording took the Stage from (an approval or a running task waits meanwhile) and since when. What was said
    /// answers it, so the said context reads it, not the recording (`NoteSession.saidContext`).
    var displacedByRecording: (occupant: StageOccupant, since: Date)?
    /// Debug counters / UI tests: how many times the Stage has shown "Understanding" (its animation outruns XCUITest's snapshots).
    var understandingShownCount = 0
    /// 刚批准、对勾可见 0.6 s 的审批 id。
    var approvedLinger: String?
    /// 此刻在 Stage 上的 Ask 的条 id（答案 / 思考 / 通知）。
    var currentAskID: String?
    /// 审批接管时被挤下来的答案（Trace 说 `Answer ready`，Peek 读它）。
    var readyAnswerID: String?
    /// 字号只降不升：`StageScale.next`。随占用者换而复位。
    var scaleSize: StageRole = .display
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
    /// 模式词菜单 / 发送后 `Change` 的菜单。
    var modeMenuOpen = false
    var changeMenuOpen = false
    /// reply 到审批：Approve / Deny 里预选哪个（来自 affirm 头；用户仍要自己点，自然语言从不批准）。
    /// 对审批回了一句话：`choice` 只决定哪个按钮是主样式（nil = 不变）；`said` 在审批下面复述，说明点之前不会执行。
    struct ApprovalPreselect: Equatable { var id: String; var choice: AffirmLabel?; var said: String }
    var approvalPreselect: ApprovalPreselect?
    /// 路由请求 `StageDriver` 把审批带到前台（消费后清空）。
    var requestedApprovalFocus: String?
    /// 路由请求把某个回答（`ask_…` / `chat_…`）从 Stage 清掉（撤销 / Change；消费后清空）。
    var requestedClear: String?
    /// 高风险批准的 VoiceOver 确认框。
    var confirmApproval: String?
    /// 审批按住进度（0...1），按住期间菜单手势锁定（A13）。
    var holdProgress: Double = 0
    var isHolding = false

    /// 场景 / 夹具的显式请求（`StageDriver` 在下一次同步里消费；不依赖谁先启动）。
    var requestedOccupant: (StageOccupant, [StageOccupant])?
    var requestedAskID: String?

    // MARK: Folding finished results (round 6, owner item 4)

    /// Fold state per result id (run id / ask id / chat id). Rules: `ResultFold` (HiCore, tested).
    var folds: [String: ResultFold] = [:]

    /// The finished result on the Stage that folds (a run's result or report, a long answer), nil when the occupant is not one.
    var foldableID: String? {
        switch occupant {
        case .run(let r):
            guard r.phase == .done, !r.noteLookupPending, ResultFold.folds(text: r.result, hasDocument: r.noteID != nil) else { return nil }
            return r.id
        case .answer(let a):
            guard a.phase == .done || a.phase == .stopped, let id = a.entryID, ResultFold.folds(text: a.text, hasDocument: false) else { return nil }
            return id
        default: return nil
        }
    }

    func isFolded(_ id: String?) -> Bool { id.flatMap { folds[$0]?.folded } ?? false }

    /// Feeds the fold rules. Only the result on the Stage takes signals (a result that left the Stage is history already).
    func foldSignal(_ s: ResultFold.Signal, id: String? = nil) {
        guard let id = id ?? foldableID else { return }
        var f = folds[id] ?? ResultFold(id: id)
        f.apply(s)
        if folds[id] != f { folds[id] = f }
    }

    /// Ids on the Stage now and queued behind it: the history leaves them out (the present is not repeated above itself).
    var presentIDs: Set<String> {
        var out = Set<String>()
        for o in [occupant] + waiting {
            switch o {
            case .answer(let a): if let id = a.entryID { out.insert(id) }
            case .run(let r): out.insert(r.id)
            default: break
            }
        }
        return out
    }

    /// 直接给 Stage 一个占用者（场景 / 夹具用；经仲裁器的路径在 `StageDriver`）。
    func present(_ o: StageOccupant, waiting w: [StageOccupant] = []) {
        occupant = o; waiting = w
        scaleSize = .display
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

extension StageOccupant {
    /// 占用者的身份：种类 + id。同一个占用者内容变化不改变它（`StageState.occupantSince` 用）。
    var identityKey: String {
        switch self {
        case .none: "none"
        case .greeting: "greeting"
        case .notice(let n): "notice:" + n.kind.rawValue
        case .answer(let a): "answer:" + (a.entryID ?? "")
        case .approval(let a): "approval:" + a.id
        case .recording: "recording"
        case .run(let r): "run:" + r.id
        }
    }
}
