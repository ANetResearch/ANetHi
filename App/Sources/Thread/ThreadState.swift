import Foundation
import HiCore
import Observation
import SwiftUI

/// WP1 拥有。页面级视图状态：展开的话轮、tap-reveal、单词显现进度、历史窗口、审批本地决定（夹具）、查看器 / 选择文字请求。
/// `NoteSession.thread` 持有它；WP2 / WP3 只读。
@MainActor @Observable
final class ThreadState {
    init() {
        #if DEBUG
        // 截图场景：高风险等待条保持收起（不自动展开），好拍到「条」本身。
        if let scene = DebugScenes.launch.scene, ["approval-high", "waiting-bar-high"].contains(scene) { autoExpandedHigh = true }
        #endif
    }

    /// 页面的模型与动作执行者（`ConversationPage.init` 里建一次；`ThreadState` 属于会话，所以页面重建不会重复构建）。
    @ObservationIgnored var model: ThreadModel?
    @ObservationIgnored var actions: ThreadActions?

    // MARK: 单词显现 / 落位（只给新到的话轮；翻看历史从不重放）
    /// 还在显现中的 Hi 话轮 id。
    var revealPending: Set<String> = []
    /// 递增 = 点按话轮跳到显现终点。
    var revealSkip = 0
    /// 刚到达、还在播落位动画的行。
    var landing: Set<String> = []

    // MARK: tap-reveal（§4）
    var tapRevealID: String?
    @ObservationIgnored private var tapTask: Task<Void, Never>?
    func toggleTapReveal(_ id: String) {
        tapTask?.cancel()
        if tapRevealID == id { tapRevealID = nil; return }
        tapRevealID = id
        tapTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, self?.tapRevealID == id else { return }
            self?.tapRevealID = nil
        }
    }
    func hideTapReveal() { tapTask?.cancel(); tapRevealID = nil }

    // MARK: 展开
    var expandedText: Set<String> = []
    var expandedDigests: Set<String> = []
    var expandedTranscripts: Set<String> = []

    // MARK: 滚动
    var isNearTop = true
    var farFromBottom = false
    var viewportHeight: CGFloat = 0

    // MARK: 等待行
    var reviewOpen = false
    var autoExpandedHigh = false
    /// 夹具 / 无引擎时的本地审批决定（真实引擎走 `CommandHub.resolve`）。
    var localDecisions: [String: ApprovalRecord.State] = [:]
    var busyApprovals: Set<String> = []
    var confirmAlert: ApprovalBody?

    // MARK: 任务草稿（夹具）
    var localTaskSending: Set<String> = []

    // MARK: 弹层
    var selectText: SelectTextRequest?
    var viewer: ViewerRequest?
    var editTask: EditTaskRequest?
    var resultSheet: SelectTextRequest?
    var citation: CitationRequest?

    // MARK: 问候
    enum GreetingOverride: Equatable { case auto, none, force(GreetingPolicy.Greeting) }
    /// 调试场景用：`auto` 取 `session.greeting`。
    var greetingOverride: GreetingOverride = .auto
    /// 问候出现的时刻（决定它在流里的位置）。
    var greetingAt: Date?
    var firstGreetingSeen = false
    /// 调试：把某些条显示成「没存上」。
    var debugUnsaved: Set<String> = []

    // MARK: 临时 Hi 行（不入库）
    struct ExtraLine: Equatable, Identifiable { var id: String; var at: Date; var key: String }
    var extras: [ExtraLine] = []
    var shownTips: Set<String> = []

    // MARK: 调试
    var forcedTapReveal: Int?

    struct SelectTextRequest: Identifiable, Equatable { var id: String; var text: String }
    struct ViewerRequest: Identifiable, Equatable { var id: String; var path: String?; var title: String }
    struct CitationRequest: Identifiable, Equatable { var id: String; var title: String; var text: String; var deleted: Bool }
    struct EditTaskRequest: Identifiable, Equatable { var id: String; var text: String }
}
