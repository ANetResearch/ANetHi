import HiCore
import HiDesign
import Observation
import SwiftUI

/// Tasks 页的数据：任务记录来自库（与 `CommandHub` 同一张表），等待项来自 `session.waiting`（指令中心 / 夹具流）。
@MainActor @Observable
final class TasksModel {
    var running: [TaskRecord] = []
    var queued: [TaskRecord] = []
    var done: [TaskRecord] = []
    var loaded = false

    func load(_ session: NoteSession) async {
        let vault = session.store.vault
        let now = session.now
        let weekAgo = now.addingTimeInterval(-7 * 86_400)
        let (r, q, d) = await Task.detached { () -> ([TaskRecord], [TaskRecord], [TaskRecord]) in
            let run = ((try? vault.tasks(states: [.sent, .running])) ?? []).sorted { $0.updatedAt > $1.updatedAt }
            let que = ((try? vault.tasks(states: [.queued, .draft])) ?? []).sorted { $0.createdAt > $1.createdAt }
            let dn = ((try? vault.tasks(states: [.done, .failed, .cancelled], from: weekAgo)) ?? []).sorted { $0.updatedAt > $1.updatedAt }
            return (run, que, dn)
        }.value
        running = r; queued = q; done = d; loaded = true
    }
}

/// Tasks 页（§6.5）：句子式分区——Waiting for you / Running / Kept for later / Done（最近 7 天）。
/// 未配对：顶部 `Hi isn't paired yet.` + `N kept for later. Nothing has been sent.` + `Pair now`；配对后同一位置给 `Send all`。
struct TasksTab: View {
    let session: NoteSession
    @State private var model = TasksModel()

    var body: some View {
        let _ = LanguageModel.shared.current
        let waiting = session.waiting
        let paired = session.isPaired
        VStack(alignment: .leading, spacing: 0) {
            pairing(paired: paired)
            if !waiting.isEmpty {
                section("tasks.waiting")
                ForEach(waiting) { item in
                    SentenceRow(item.title, caption: caption(agent: item.agent, trust: nil, extra: waitingExtra(item))) {
                        session.shell.backToNote()
                        session.jump(to: item.id)
                    }
                }
            }
            if !model.running.isEmpty {
                section("tasks.running")
                ForEach(model.running) { t in taskRow(t) }
            }
            if !model.queued.isEmpty {
                section("tasks.kept")
                ForEach(model.queued) { t in taskRow(t) }
            }
            if !model.done.isEmpty {
                section("tasks.done")
                ForEach(model.done) { t in taskRow(t) }
            }
            if model.loaded && waiting.isEmpty && model.running.isEmpty && model.queued.isEmpty && model.done.isEmpty && paired {
                Text(verbatim: V3.strip("tasks.none")).conversationText(.hi, ink: ConversationTokens.Ink.secondaryAction)
            }
        }
        .task(id: session.entries.count) { await model.load(session) }
        .task(id: session.hub?.revision ?? 0) { await model.load(session) }
    }

    // MARK: 配对说明

    @ViewBuilder private func pairing(paired: Bool) -> some View {
        let kept = model.queued.count
        if !paired {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: V3.thread("pair.not")).conversationText(.hi)
                Text(verbatim: V3.format("tasks.unpaired", .strip, kept)).conversationText(.caption)
                TextAction(V3.thread("pair.now")) { session.shell.showPairing = true }
            }
            .padding(.bottom, 20)
        } else if kept > 0 {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: V3.format("task.paired", .thread, kept)).conversationText(.hi)
                TextAction(V3.thread("task.sendall")) {
                    Task { await session.hub?.sendAllQueued(); await model.load(session) }
                }
            }
            .padding(.bottom, 20)
        }
    }

    private func section(_ key: String) -> some View {
        Text(verbatim: V3.strip(key)).conversationText(.hiOld)
            .padding(.top, 20).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func taskRow(_ t: TaskRecord) -> some View {
        SentenceRow(t.title, caption: caption(agent: t.agent, trust: t.trust, extra: nil)) {
            session.shell.backToNote()
            session.jump(to: t.id)
        }
    }

    private func waitingExtra(_ item: PendingItem) -> String? {
        guard let exp = item.expiresAt else { return nil }
        return StripFormat.relative(exp, now: session.now)
    }

    /// `Research · Ask each time`
    private func caption(agent: String?, trust: Int?, extra: String?) -> String? {
        let parts = [agent, trust.map(StripFormat.trustShort), extra].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
