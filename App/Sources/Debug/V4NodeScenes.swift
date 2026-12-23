#if DEBUG
import Foundation
import HiCore
import HiDesign
import SwiftUI

/// WP-C 拥有（规格 5.5）。夹具用 `FakeNodeControl`；启动参数 `-HiDrawer node|hub|bg|pair`. Since ia-spec 3.6 `node`, `hub` and `bg`
/// open the This phone screen (at its hub or Background part).
///
/// | 场景 | 夹具与参数 |
/// |---|---|
/// | `node-drawer` | `-HiFixture agents-3`（节点就绪，一台电脑已接受） |
/// | `node-drawer-awaiting` | `-HiFixture agents-3`（等 Hub 管理员放行，电脑还没接受） |
/// | `agents-node` | `-HiFixture agents-3`（Agents 页第一行 "This phone"） |
/// | `pair-invite` | `-HiFixture tasks-unpaired`（粘贴 / 扫描） |
/// | `pair-confirm` / `pair-confirm-unverified` | `-HiFixture tasks-unpaired`（一次确认；后者没有 Hub 身份） |
/// | `pair-waiting` | `-HiFixture tasks-unpaired`（正在加入 Hub，探测还没有结果） |
/// | `pair-notyet` | `-HiFixture tasks-unpaired`（电脑还没有接受这台手机） |
/// | `bg-drawer` / `bg-drawer-off` | `-HiFixture agents-3`（后者：系统的后台 App 刷新已关闭） |
/// | `hub-drawer` / `hub-drawer-invalid` | `-HiFixture agents-3` |
/// | `settings-network` | `-HiFixture storage-1_2gb` (This phone on the ANet tab: the network rows that left Settings, node on) |
/// | `settings-network-off` | `-HiFixture storage-1_2gb` (the same with the node off: only its switch) |
/// | `tasks-inbound` | `-HiFixture tasks-mixed`（一条来自电脑的任务在运行，一条已完成） |
/// | `approval-new-sender` | `-HiFixture approvals-history`（"New sender" 审批） |
/// | `harness-selftest` | 无夹具 |
@MainActor
enum V4NodeScenes {
    static let hubAID = "b" + String(repeating: "h", count: 58)

    static func register() {
        // WP-C C1 (spec 7.4): wake(.refresh) against FakeNodeControl with 3 inbound tasks; prints HARNESSTEST PASS/FAIL lines.
        DebugScenes.register(name: "harness-selftest") { _ in await HarnessSelfTest.run() }

        scene("node-drawer", .agents, phone: .overview, paired: true) { _ in attach(.ready) }
        scene("node-drawer-awaiting", .agents, phone: .overview, paired: true) { _ in attach(.awaitingAdmission, pairing: .awaitingTrust, polled: false) }
        scene("agents-node", .agents, paired: true) { _ in attach(.ready) }
        scene("pair-invite", .tasks, drawer: .pair, paired: false) { _ in attach(.notSetUp, peers: false) }
        scene("pair-confirm", .tasks, drawer: .pair, paired: false) { _ in attach(.notSetUp, peers: false) }
        scene("pair-confirm-unverified", .tasks, drawer: .pair, paired: false) { _ in attach(.notSetUp, peers: false) }
        scene("pair-waiting", .tasks, drawer: .pair, paired: false) { _ in attach(.joining(.register), pairing: .invited, polled: false) }
        scene("pair-notyet", .tasks, drawer: .pair, paired: false) { _ in attach(.ready, pairing: .awaitingTrust) }
        scene("bg-drawer", .agents, phone: .background, paired: true) { _ in attach(.ready) }
        scene("bg-drawer-off", .agents, phone: .background, paired: true) { _ in attach(.ready, backgroundRefresh: false) }
        scene("hub-drawer", .agents, phone: .hub, paired: true) { _ in attach(.ready) }
        scene("hub-drawer-invalid", .agents, phone: .hub, paired: true) { _ in attach(.ready) }
        scene("settings-network", .agents, phone: .overview, paired: true) { _ in attach(.ready) }
        scene("settings-agents", .settings, paired: true) { _ in attach(.ready) }
        scene("settings-network-off", .agents, phone: .overview, paired: false) { _ in NodeModel.shared.detach(); NodeModel.shared.enabled = false }
        scene("tasks-inbound", .tasks, paired: true) { s in
            attach(.ready)
            let now = s.now
            try? s.store.vault.upsert(TaskRecord(id: "in_ix1", title: "Check the build and tell me what failed", agent: "Office computer", trust: 1, state: .running,
                                                 steps: [TaskStep(title: "1/3", state: .done), TaskStep(title: "2/3", state: .running)], createdAt: now.addingTimeInterval(-300)))
            try? s.store.vault.upsert(TaskRecord(id: "in_ix0", title: "Summarise yesterday's notes", agent: "Office computer", trust: 1, state: .done,
                                                 steps: [TaskStep(title: "3/3", state: .done)], createdAt: now.addingTimeInterval(-3600)))
            s.refreshToday()
        }
        scene("approval-new-sender", .approvals, paired: true) { s in
            attach(.ready)
            let now = s.now
            try? s.store.vault.upsert(TaskRecord(id: "in_ix9", title: "New sender", agent: "Office computer", trust: 0, state: .running, createdAt: now))
            try? s.store.vault.upsert(ApprovalRecord(id: "fx_appr_newsender", taskID: "in_ix9", summary: V4.node("approval.newSender") + " · Office computer", risk: 1,
                                                     payload: ApprovalPayloadInfo(detail: V4.node("approval.newSender.d", "Office computer"), reason: nil).encoded(),
                                                     expiresAt: now.addingTimeInterval(86_400), createdAt: now))
            s.refreshToday()
        }
    }

    private static func scene(_ name: String, _ page: MenuDestination, drawer: MenuDrawer? = nil, phone: ThisPhonePart? = nil, paired: Bool,
                              _ extra: @escaping @MainActor (NoteSession) -> Void) {
        DebugScenes.register(name: name) { session in
            session.debugPaired = paired
            session.menu.destination = page
            extra(session)
            if let drawer { session.menu.drawer = drawer }
            if let phone { session.menu.openThisPhone(phone) }
        }
    }

    /// Fake node for the scenes that other WPs registered (`pair-drawer`, `pair-error-shake`).
    static func ensureFakeNode() { if !NodeModel.shared.isAvailable { attach(.notSetUp, peers: false) } }

    static func attach(_ state: NodeState, peers: Bool = true, pairing: PairingState = .active, polled: Bool = true, backgroundRefresh: Bool = true) {
        let now = Date()
        var st = NodeStatus(aid: DebugHarnessParts.ownerAID.replacingOccurrences(of: "o", with: "p"), hubURL: URL(string: "https://hub.example.org"),
                            hubAID: hubAID, state: state, lastPollAt: polled ? now.addingTimeInterval(-540) : nil,
                            keysValidThrough: now.addingTimeInterval(11 * 86_400), policy: .closed)
        if case .notSetUp = state { st.hubURL = nil; st.hubAID = nil; st.keysValidThrough = nil }
        let list = peers ? [PeerInfo(aid: DebugHarnessParts.ownerAID, name: "Office computer", role: .owner, pairing: pairing, addedAt: now.addingTimeInterval(-86_400))] : []
        let card = OwnCard(aid: st.aid ?? "", hubURL: URL(string: "https://hub.example.org")!, hubAID: hubAID, name: "iPhone")
        let node = FakeNodeControl(status: st, peers: list, card: card)
        let (stream, cont) = AsyncStream<ResidencyStatus>.makeStream(bufferingPolicy: .bufferingNewest(1))
        cont.yield(ResidencyStatus(phase: .suspended, lastDrainAt: polled ? now.addingTimeInterval(-540) : nil, backgroundRefreshAvailable: backgroundRefresh))
        NodeModel.shared.attach(node: node, residency: stream)
    }
}
#endif
