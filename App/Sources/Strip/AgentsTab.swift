import HiCore
import HiDesign
import Observation
import SwiftUI

/// 每个代理的默认信任档（0…3，规格 §7.3 的 T0…T3）。存 App Group（`agent.trust.<name>`）。
///
/// **接线（评审修复）**：`NoteSession.handToAgent` 建草稿后把这里的档设成该草稿的 `trust`（T3 封顶为 T2，因为 T3 要逐任务 Face ID）。
/// **与引擎的对应**：引擎 `TrustLevel` = lookOnly 0 / askEveryStep 1 / trustedForTask 2 / autopilot 3，信任是**每个任务**一份
/// （`TaskRecord.trust`，`CommandHub.setTrust` / `grantAutopilot`，T3 需要 Face ID + 范围 + 到期）。规格的 T0…T3 是**每个代理**的默认偏好，
/// 引擎里没有这一层，所以这里只存与展示（文案按下标取，改名不改文案），不改任务创建时的默认档。
/// T3 的「高风险仍会询问」由引擎保证：自动放行只覆盖 `ActionCategory`（send / calendar / files），外发原文、付款、删除永远不在其列（`TrustGrant.covers`，AgentTests）。
enum AgentTrust {
    static func level(for agent: String) -> Int {
        min(3, max(0, HiSharedDefaults.store.integer(forKey: "agent.trust." + agent)))
    }
    static func set(_ level: Int, for agent: String) {
        HiSharedDefaults.store.set(min(3, max(0, level)), forKey: "agent.trust." + agent)
    }
}

@MainActor @Observable
final class AgentsModel {
    struct Agent: Identifiable, Hashable {
        var id: String { name }
        var name: String
        var allowed = 0
        var denied = 0
        var lastSeen: Date?
        var runs: [TaskRecord] = []
    }
    var agents: [Agent] = []
    var loaded = false

    func load(_ session: NoteSession) async {
        let vault = session.store.vault
        let now = session.now
        let since = now.addingTimeInterval(-30 * 86_400)
        let hubNames = session.hub?.agents.map(\.name) ?? []
        let built = await Task.detached { () -> [Agent] in
            let tasks = (try? vault.tasks(from: since)) ?? []
            let appr = (try? vault.approvals(states: [.allowed, .denied], from: since)) ?? []
            var byName: [String: Agent] = [:]
            for n in hubNames { byName[n] = Agent(name: n) }
            for t in tasks {
                guard let n = t.agent, !n.isEmpty else { continue }
                var a = byName[n] ?? Agent(name: n)
                a.runs.append(t)
                a.lastSeen = max(a.lastSeen ?? .distantPast, t.updatedAt)
                byName[n] = a
            }
            let agentOf = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0.agent ?? "") })
            for a in appr {
                guard let n = agentOf[a.taskID], !n.isEmpty, var ag = byName[n] else { continue }
                if a.state == .allowed { ag.allowed += 1 } else { ag.denied += 1 }
                byName[n] = ag
            }
            return byName.values.map { var a = $0; a.runs.sort { $0.updatedAt > $1.updatedAt }; return a }.sorted { $0.name < $1.name }
        }.value
        agents = built
        loaded = true
    }
}

/// Agents 页（§6.6）：代理列表，名字 `hi` 24，caption = 信任句 + 状态。点一行进入该代理的页面（页内替换）。
struct AgentsTab: View {
    let session: NoteSession
    let model: AgentsModel

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(alignment: .leading, spacing: 0) {
            if !session.isPaired {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: V3.thread("pair.not")).conversationText(.hi)
                    TextAction(V3.thread("pair.now")) { session.shell.showPairing = true }
                }
                .padding(.bottom, 20)
            }
            ForEach(model.agents) { a in
                SentenceRow(a.name, caption: caption(a)) {
                    withAnimation(Motion.smoothOut(Motion.fast)) { session.shell.agentName = a.name }
                }
            }
            if model.agents.isEmpty && model.loaded && session.isPaired {
                Text(verbatim: V3.strip("agents.none")).conversationText(.hi, ink: ConversationTokens.Ink.secondaryAction)
            }
        }
        .task(id: session.entries.count) { await model.load(session) }
    }

    private func caption(_ a: AgentsModel.Agent) -> String {
        let trust = V3.thread("trust.t\(AgentTrust.level(for: a.name))")
        guard session.isPaired else { return trust }
        let status = a.lastSeen.map { V3.format("agents.seen", .strip, StripFormat.relative($0, now: session.now)) } ?? V3.strip("agents.online")
        return trust + " " + status
    }
}

/// 单个代理的页面（§6.6 / §7.3）：信任列表、`Recent: allowed 6, denied 1.`、最近运行（5）、配对状态。
struct AgentPage: View {
    let session: NoteSession
    let agent: AgentsModel.Agent
    @State private var level: Int

    /// 截图场景 `tab-agent-trust-t3`：直接展示「升到 T3」的待确认状态。
    private static var previewPending: Int? {
        #if DEBUG
        DebugScenes.launch.scene == "tab-agent-trust-t3" ? 3 : nil
        #else
        nil
        #endif
    }

    init(session: NoteSession, agent: AgentsModel.Agent) {
        self.session = session; self.agent = agent
        _level = State(initialValue: AgentTrust.level(for: agent.name))
    }

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(alignment: .leading, spacing: 0) {
            TrustList(
                titles: (0...3).map { V3.thread("trust.t\($0)") },
                selected: level,
                holdTitle: V3.strip("trust.hold"),
                t3Warning: V3.format("trust.t3.warn", .thread, agent.name),
                confirmTitle: { _ in V3.format("trust.confirm.q", .strip, agent.name) },
                confirmButton: V3.strip("common.confirm"),
                cancelButton: V3.strip("common.cancel"),
                previewPending: Self.previewPending
            ) { new in
                let raised = new > level
                level = new
                AgentTrust.set(new, for: agent.name)
                if raised { ConversationHaptics.success() } else { ConversationHaptics.light() }
            }
            Text(verbatim: V3.format("trust.recent", .thread, agent.allowed, agent.denied)).conversationText(.caption).padding(.top, 12)

            Text(verbatim: V3.strip("agents.runs")).conversationText(.hiOld).padding(.top, 28).padding(.bottom, 4)
            if agent.runs.isEmpty {
                Text(verbatim: V3.strip("agents.noruns")).conversationText(.hi, ink: ConversationTokens.Ink.secondaryAction).padding(.top, 8)
            } else {
                ForEach(agent.runs.prefix(5)) { t in
                    SentenceRow(t.title, caption: StripFormat.day(t.updatedAt)) {
                        session.shell.backToNote()
                        session.jump(to: t.id)
                    }
                }
            }

            Text(verbatim: V3.strip("agents.status")).conversationText(.hiOld).padding(.top, 28).padding(.bottom, 4)
            if session.isPaired {
                Text(verbatim: V3.strip("agents.paired")).conversationText(.hi)
            } else {
                Text(verbatim: V3.thread("pair.not")).conversationText(.hi)
                TextAction(V3.thread("pair.now")) { session.shell.showPairing = true }
            }
        }
    }
}
