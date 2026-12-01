import HiCore
import HiDesign
import SwiftUI

/// 任务草稿条（§5.13）：永远出确认条至少一次。未配对：右键 `存为待发送`，没有 `SENT`/`RUNNING` 的假状态。
struct TaskDraftSlipView: View {
    enum Expansion { case none, agent, trust, trustT3 }

    let slip: SlipModel
    let hub: CommandHub
    @Environment(\.dynamicTypeSize) private var dts
    @State private var text: String
    @State private var agent: String?
    @State private var trust: Int
    @State private var agentOpen: Bool
    @State private var trustOpen: Bool
    @State private var trustStep: TrustPickerView.Step
    @State private var busy = false

    init(slip: SlipModel, hub: CommandHub, expansion: Expansion = .none) {
        self.slip = slip; self.hub = hub
        var a: String?, t = 1
        if case .task(let p) = slip.payload { a = p.agent; t = p.trust }
        _text = State(initialValue: slip.title ?? "")
        _agent = State(initialValue: a)
        _trust = State(initialValue: t)
        _agentOpen = State(initialValue: expansion == .agent)
        _trustOpen = State(initialValue: expansion == .trust || expansion == .trustT3)
        _trustStep = State(initialValue: expansion == .trustT3 ? .configT3 : .list)
    }

    private var payload: TaskPayload? { if case .task(let p) = slip.payload { p } else { nil } }
    private var record: TaskRecord? { hub.task(slip.id) }

    var body: some View {
        HiSlip(label: "TASK", sub: cL("New task"), stamp: .draft) {
            VStack(alignment: .leading, spacing: 10) {
                TextField(cL("What should Hi hand off?"), text: $text, axis: .vertical)
                    .hi(.note).foregroundStyle(Color.sh.foreground)
                    .lineLimit(1...6)
                    .submitLabel(.done)
                    .onSubmit { hub.setText(slip.id, text) }
                    .accessibilityLabel(cL("Task text"))
                Rectangle().fill(Color.sh.border).frame(height: 1)
                agentRow
                trustRow
                if let due = payload?.dueAt { CKRow(cL("Due")) { Text(CKFormat.due(due)).hi(.note) } }
                CKRow(cL("Sends")) { Text(sendsLine).hi(.note) }
                CKRow(cL("Privacy")) { Text(privacyLine).hi(.note) }
            }
            .padding(.bottom, 4)
        } actions: {
            HiChip(cL("Cancel"), style: .outline) { hub.discardDraft(slip.id) }
            Spacer(minLength: 8)
            HiChip(hub.isPaired ? cL("Send") : cL("Save as queued"), trailingIcon: hub.isPaired ? .arrowRight : nil, style: .primary,
                   disabled: busy || text.ckTrimmed.isEmpty) { commit() }
        }
        .onChange(of: slip.payload) { _, _ in
            if case .task(let p) = slip.payload { agent = p.agent; trust = p.trust }
        }
    }

    // MARK: 行

    @ViewBuilder private var agentRow: some View {
        let selectable = hub.isPaired && !hub.agents.isEmpty
        CKRow(cL("Hand to")) {
            if selectable {
                Button { Motion.animate(Motion.smooth) { agentOpen.toggle() } } label: {
                    HStack(spacing: 6) {
                        Text(CKFormat.agentTitle(agent)).hi(.note)
                        Icon(.chevronDown, size: 12).rotationEffect(.degrees(agentOpen ? 180 : 0))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Color.sh.foreground)
                    .frame(minHeight: 28).hiHitArea(vertical: 8)
                }
                .buttonStyle(.plain)
                .accessibilityValue(agentOpen ? cL("Expanded") : cL("Collapsed"))
            } else {
                Text(CKFormat.agentTitle(nil)).hi(.note).foregroundStyle(Color.sh.mutedForeground)
            }
        }
        if selectable && agentOpen {
            CKPanel {
                agentOption(cL("Any available agent"), name: nil)
                ForEach(hub.agents) { a in agentOption(CKFormat.agentTitle(a.name), name: a.name) }
            }
        }
    }

    private func agentOption(_ title: String, name: String?) -> some View {
        Button {
            agent = name; hub.setAgent(slip.id, name)
            Motion.animate(Motion.smooth) { agentOpen = false }
        } label: {
            HStack {
                Text(title).hi(.note)
                Spacer(minLength: 4)
                if agent == name { Icon(.check, size: 14) }
            }
            .foregroundStyle(Color.sh.foreground)
            .frame(minHeight: 28).hiHitArea(vertical: 8)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(agent == name ? .isSelected : [])
    }

    @ViewBuilder private var trustRow: some View {
        CKRow(cL("Trust")) {
            Button { Motion.animate(Motion.smooth) { trustOpen.toggle(); trustStep = .list } } label: {
                HStack(spacing: 6) {
                    HiTrustMeter(level: trust)
                    Icon(.chevronDown, size: 12).foregroundStyle(Color.sh.foreground).rotationEffect(.degrees(trustOpen ? 180 : 0))
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 28).hiHitArea(vertical: 8)
            }
            .buttonStyle(.plain)
            .accessibilityValue(trustOpen ? cL("Expanded") : cL("Collapsed"))
        }
        if trustOpen {
            TrustPickerView(hub: hub, taskID: slip.id, level: $trust, initialStep: trustStep) {
                Motion.animate(Motion.smooth) { trustOpen = false; trustStep = .list }
            }
        }
    }

    private var sendsLine: String {
        let n = hub.attachmentCount(forMemory: record?.sourceMemoryID)
        switch n {
        case 0: return cL("This note")
        case 1: return cL("This note + 1 file")
        default: return cL("This note + \(n) files")
        }
    }

    private var privacyLine: String {
        let n = hub.redactionCount(text)
        return n == 0 ? cL("Nothing sensitive found") : cL("Redacted \(n)")
    }

    // MARK: 动作

    private func commit() {
        let t = text.ckTrimmed
        guard !t.isEmpty, !busy else { return }
        busy = true
        hub.setText(slip.id, t)
        let draft = TaskDraft(id: slip.id, sourceMemoryID: record?.sourceMemoryID, text: t, agent: agent, trust: trust, dueAt: payload?.dueAt)
        Task {
            let st = await hub.submit(draft)
            HiHaptics.impactLight()
            if st == .failed { HiHaptics.error() }
            else { PermissionCoordinator.shared.askNotificationsAfterFirstTask() }
            busy = false
        }
    }
}
