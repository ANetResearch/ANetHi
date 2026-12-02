import HiCore
import HiDesign
import SwiftUI
import UIKit

/// 话轮动作的执行者（文字动作、审批、长按菜单）。引擎行为沿用 v2：保存先于确认、未配对永远 QUEUED、高风险只能按住（或 VoiceOver 确认框）。
@MainActor @Observable
final class ThreadActions {
    unowned let session: NoteSession
    var state: ThreadState { session.thread }

    init(session: NoteSession) { self.session = session }

    // MARK: 命令

    func perform(_ c: ThreadCommand) {
        let hub = session.hub
        switch c {
        case .none: break
        case .undoDelete(let id): session.undoDelete(id)
        case .undoSetting(let e, let k, let f, let t):
            if !session.isFixture { SettingsLedger.shared.undo(eventID: e, key: k, from: f, to: t) }
            ConversationHaptics.light()
        case .retryVoice(let id): session.retryVoice(id)
        case .retrySave(let id): session.retrySave(id)
        case .pairNow: session.navigate(.pairing)
        case .sendTask(let id):
            guard let hub, let rec = hub.task(id) else { state.localTaskSending.insert(id); return }
            Task {
                let draft = TaskDraft(id: id, sourceMemoryID: rec.sourceMemoryID, text: rec.title, agent: rec.agent, trust: rec.trust, dueAt: rec.dueAt)
                _ = await hub.submit(draft)
                ConversationHaptics.soft()
                session.refreshToday()
            }
        case .editTask(let id):
            let text = hub?.task(id)?.title ?? (session.entry(id).flatMap { e in if case .slip(let s) = e { s.title } else { nil } } ?? "")
            state.editTask = .init(id: id, text: text)
        case .sendAllQueued: if let hub { Task { await hub.sendAllQueued(); session.refreshToday() } }
        case .review: state.reviewOpen = true
        case .openTasks: session.navigate(.tab(.tasks))
        case .openMemory, .moreFromMemories: session.navigate(.tab(.memory))
        case .allow(let id): decide(id, allow: true, scope: .once)
        case .deny(let id): decide(id, allow: false, scope: .once)
        case .retryAsk(let id): session.redoAsk(id)
        case .askWithoutMemory(let id): session.redoAsk(id)
        case .turnOnCloud:
            if !session.isFixture { _ = SettingsLedger.shared.change(.cloudAsk, to: "on") }
            session.refreshToday()
        case .openResult(let rid):
            if let m = (try? session.store.vault.get(id: rid)) ?? nil {
                state.resultSheet = .init(id: rid, text: m.userText ?? m.contentText ?? m.title)
            }
        case .dismissTask(let id): session.markSeen(id)
        case .retryTask(let id): if let hub { Task { _ = await hub.retry(taskID: id); session.refreshToday() } }
        case .openSettings: PermissionCoordinator.shared.openSettings()
        case .permAllow(let k): if let p = HiPermission(rawValue: k) { PermissionCoordinator.shared.continueTapped(p) }
        case .permNotNow(let k): if let p = HiPermission(rawValue: k) { PermissionCoordinator.shared.notNow(p) }
        case .switchLanguage: session.setLanguage(session.language.other)
        case .collapseDigest(let id): withAnimation(Motion.smooth) { _ = state.expandedDigests.remove(id) }
        case .toggleSent(let id):
            if let e = session.entry(id), case .slip(let s) = e, case .ask(let p) = s.payload { session.showSent(id, text: p.question) }
        }
    }

    // MARK: 审批

    func decide(_ id: String, allow: Bool, scope: ApprovalScope) {
        guard !state.busyApprovals.contains(id) else { return }
        guard let hub = session.hub, !session.isFixture else {
            withAnimation(ConversationMotion.animation(.approvalIn, reduceMotion: ConversationMotion.forceReduceMotion)) {
                state.localDecisions[id] = allow ? .allowed : .denied
            }
            return
        }
        state.busyApprovals.insert(id)
        Task {
            _ = await hub.resolve(id, allow ? .allow : .deny, scope: scope, channel: .inApp)
            state.busyApprovals.remove(id)
            session.refreshToday()
        }
    }

    // MARK: 长按菜单

    @ViewBuilder func menu(for item: ThreadItem, text: String?) -> some View {
        if let id = item.entryID {
            if let text, !text.isEmpty {
                Button { self.session.copy(id) } label: { Text(verbatim: V3.thread("menu.copy")) }
                Button { self.state.selectText = .init(id: id, text: self.session.fullText(id) ?? text) } label: { Text(verbatim: V3.thread("menu.select")) }
            }
            Button { self.session.pin(id, !item.pinned) } label: { Text(verbatim: V3.thread(item.pinned ? "menu.unpin" : "menu.pin")) }
            if let text, !text.isEmpty { ShareLink(item: self.session.shareString(id)) { Text(verbatim: V3.thread("menu.share")) } }
            Button { self.session.toggleInfo(id) } label: { Text(verbatim: V3.thread("menu.info")) }
            if case .hi(let b) = item.content, case .approval(let a) = b.kind, a.state == .waiting, !a.isHigh {
                Button { self.decide(a.id, allow: true, scope: .task) } label: { Text(verbatim: V3.thread("menu.allowtask")) }
            }
            Button(role: .destructive) { self.session.delete(id) } label: { Text(verbatim: V3.thread("menu.delete")) }
        }
    }
}

private struct ThreadActionsKey: EnvironmentKey {
    static let defaultValue: ThreadActions? = nil
}
private struct ThreadModelKey: EnvironmentKey {
    static let defaultValue: ThreadModel? = nil
}
private struct ViewportHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat = 600
}

extension EnvironmentValues {
    var threadActions: ThreadActions? {
        get { self[ThreadActionsKey.self] }
        set { self[ThreadActionsKey.self] = newValue }
    }
    var threadModel: ThreadModel? {
        get { self[ThreadModelKey.self] }
        set { self[ThreadModelKey.self] = newValue }
    }
    /// 线程视口高度（hero 容器 = 0.4 × 它）。
    var threadViewportHeight: CGFloat {
        get { self[ViewportHeightKey.self] }
        set { self[ViewportHeightKey.self] = newValue }
    }
}
