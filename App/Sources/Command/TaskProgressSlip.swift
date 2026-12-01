import HiCore
import HiDesign
import SwiftUI

/// 任务进度条（§5.14）：原位更新；步骤图标 MorphIcon（circle-dashed → loader → circle-help(等你) → check / x）。
/// 折叠态只显示当前一行（已完成步骤折叠为 `✓ 2 步`），轻点该行展开。完成：章 DONE，条折叠成 2 行。
struct TaskProgressSlipView: View {
    let slip: SlipModel
    let hub: CommandHub
    @State private var expanded: Bool
    @State private var cancelling = false

    init(slip: SlipModel, hub: CommandHub, expanded: Bool = false) {
        self.slip = slip; self.hub = hub
        _expanded = State(initialValue: expanded)
    }

    private var p: TaskPayload? { if case .task(let p) = slip.payload { p } else { nil } }

    private var effective: TrustLevel {
        guard let p else { return .askEveryStep }
        let l = TrustLevel(clamping: p.trust)
        guard l == .autopilot else { return l }
        return (hub.grant(forTask: slip.id)?.isActive(at: Date()) ?? false) ? .autopilot : .askEveryStep
    }

    @ViewBuilder private func slipContent(_ p: TaskPayload) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(slip.title ?? "").hi(.note).foregroundStyle(Color.sh.foreground)
                .fixedSize(horizontal: false, vertical: true)
            stateLine(p)
            steps(p)
            if effective.showsMeter { HiTrustMeter(level: effective.rawValue) }
            if effective == .autopilot, p.state == .running || p.state == .sent, let g = hub.grant(forTask: slip.id) {
                Text(cL("Autopilot until \(CKFormat.clock(g.expiresAt))")).ckMargin()
            }
        }
    }

    private func hasActions(_ p: TaskPayload) -> Bool {
        switch p.state {
        case .queued, .sent, .running, .failed: true
        case .draft, .done, .cancelled: false
        }
    }

    var body: some View {
        if let p {
            Group {
                if hasActions(p) {
                    HiSlip(label: "TASK", sub: sub(p), stamp: slip.stamp?.hi) { slipContent(p) } actions: { actions(p) }
                } else {
                    HiSlip(label: "TASK", sub: sub(p), stamp: slip.stamp?.hi) { slipContent(p) }
                }
            }
            .onChange(of: slip.stamp) { _, new in
                switch new {
                case .done?: HiHaptics.impactLight()
                case .failed?: HiHaptics.error()
                default: break
                }
            }
        }
    }

    private func sub(_ p: TaskPayload) -> String? {
        switch p.state {
        case .queued: cL("To send")
        default: p.agent
        }
    }

    // MARK: 状态行 / 步骤

    @ViewBuilder private func stateLine(_ p: TaskPayload) -> some View {
        switch p.state {
        case .cancelled: Text(cL("Cancelled")).ckMargin()
        case .queued: if let due = p.dueAt { Text(cL("Due \(CKFormat.due(due))")).ckMargin() }
        default: EmptyView()
        }
    }

    @ViewBuilder private func steps(_ p: TaskPayload) -> some View {
        let all = p.steps
        let current = TaskRecord(title: "", state: p.state, steps: all).currentStep
        let doneCount = all.filter { $0.state == .done }.count
        let collapsedDone = p.state == .done          // 完成：折叠成 2 行（标题 + `✓ n 步`）
        if !all.isEmpty {
            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(all.enumerated()), id: \.offset) { _, s in stepRow(s, emphasized: s == current) }
                }
                .transition(.opacity)
            } else if !collapsedDone, let current {
                stepRow(current, emphasized: true)
            }
            if doneCount > 0 || collapsedDone || all.count > 1 {
                Button { Motion.animate(Motion.smooth) { expanded.toggle() } } label: {
                    HStack(spacing: 4) {
                        if !expanded { Icon(.check, size: 11) }
                        Text(expanded ? cL("Hide steps") : (doneCount == 1 ? cL("1 step") : cL("\(doneCount) steps"))).hi(.margin)
                        Icon(.chevronDown, size: 10).rotationEffect(.degrees(expanded ? 180 : 0))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Color.sh.mutedForeground)
                    .frame(minHeight: 22).hiHitArea(vertical: 11)
                }
                .buttonStyle(.plain)
                .accessibilityValue(expanded ? cL("Expanded") : cL("Collapsed"))
            }
        }
    }

    private func stepRow(_ s: TaskStep, emphasized: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            CKStepIcon(state: s.state).foregroundStyle(emphasized ? Color.sh.foreground : Color.sh.mutedForeground)
            Text(s.title).hi(.margin).foregroundStyle(emphasized ? Color.sh.foreground : Color.sh.mutedForeground)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(s.title + ", " + CKStepIcon.spoken(s.state))
    }

    // MARK: 动作（最多 2 个，安全侧在左）

    @ViewBuilder private func actions(_ p: TaskPayload) -> some View {
        switch p.state {
        case .queued:
            if hub.isPaired {
                HiChip(cL("Edit"), style: .outline) { hub.editQueued(slip.id) }
                Spacer(minLength: 8)
                HiChip(cL("Send"), trailingIcon: .arrowRight, style: .primary) {
                    Task { await hub.sendQueued([slip.id]); HiHaptics.impactLight() }
                }
            } else {
                HiChip(cL("Withdraw"), style: .outline) { hub.withdraw(slip.id) }
                Spacer(minLength: 8)
                HiChip(cL("Edit"), style: .outline) { hub.editQueued(slip.id) }
            }
        case .sent, .running:
            HiChip(cL("Cancel"), style: .outline, disabled: cancelling) {
                cancelling = true
                Task { await hub.cancel(taskID: slip.id); cancelling = false }
            }
            if effective == .autopilot {
                Spacer(minLength: 8)
                HiChip(cL("Take back"), style: .outline) { hub.revokeAutopilot(taskID: slip.id) }
            }
        case .failed:
            HiChip(cL("Retry"), style: .primary) { Task { _ = await hub.retry(taskID: slip.id) } }
            Spacer(minLength: 8)
            HiChip(cL("Reassign"), style: .outline) { hub.reassign(taskID: slip.id) }
        case .draft, .done, .cancelled:
            EmptyView()
        }
    }
}
