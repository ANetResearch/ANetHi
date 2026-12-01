import HiCore
import HiDesign
import SwiftUI

/// 待办夹宿主（§5.11）：固定在输入行上方、跨日 sticky。内容 = 待批（反相章）> 待澄清 > `QUEUED` 待发（折为一行）。
/// 多条待批时只展开最紧迫的一张，其余折为 `另有 2 条待批 ▸`。数据只来自 `CommandCenter.pending`，与页眉 `待办 N` 同源。
/// WP3 用法：`PendingTrayHost(center: model.commandCenter) { id in scroll(to: id) }`，放在输入行上方。
struct PendingTrayHost: View {
    let center: (any CommandCenter)?
    var onJump: (String) -> Void = { _ in }
    @State private var showAll = false

    var body: some View {
        if let center, !center.pending.isEmpty {
            let items = center.pending
            let approvals = items.filter { $0.kind == .approval }
            let clarify = items.filter { $0.kind == .clarify }
            let queued = items.filter { $0.kind == .queued }
            HiPendingTray(count: items.count) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(showAll ? approvals : Array(approvals.prefix(1))) { item in
                        TrayApprovalCard(item: item, center: center, onJump: onJump)
                            .transition(.opacity)
                    }
                    if approvals.count > 1 {
                        HiMoreRow(showAll ? cL("Show less") : cL("\(approvals.count - 1) more waiting for approval")) {
                            Motion.animate(Motion.smooth) { showAll.toggle() }
                        }
                    }
                    ForEach(clarify) { item in
                        Button { onJump(item.id) } label: {
                            Text(item.title).hi(.note).foregroundStyle(Color.sh.foreground).frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain)
                    }
                    if !queued.isEmpty { queuedRow(queued, center: center) }
                }
            }
        }
    }

    @ViewBuilder private func queuedRow(_ queued: [PendingItem], center: any CommandCenter) -> some View {
        if let hub = center as? CommandHub, hub.isPaired {
            // 配对后：不静默发送，必须用户确认（P7）。
            VStack(alignment: .leading, spacing: 6) {
                Text(cL("\(queued.count) queued")).ckMargin(true)
                HStack(spacing: 8) {
                    HiChip(cL("Review"), style: .outline) { if let f = queued.first { onJump(f.id) } }
                    HiChip(cL("Send all"), trailingIcon: .arrowRight, style: .primary) {
                        Task { await hub.sendAllQueued(); HiHaptics.impactLight() }
                    }
                }
            }
        } else {
            HiMoreRow(cL("\(queued.count) to send")) { if let f = queued.first { onJump(f.id) } }
        }
    }
}

/// 待办夹里的一张审批：**一行**——标题 + `拒绝` / `允许`；点标题跳到流里的完整审批条。
/// 高风险（risk >= 2）不允许一点就过：标题一行，下面一行按住 0.6s 才允许。更多选项（本任务都允许等）在流里的审批条上。
private struct TrayApprovalCard: View {
    let item: PendingItem
    let center: any CommandCenter
    let onJump: (String) -> Void
    @State private var busy = false
    @Environment(\.dynamicTypeSize) private var dts

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if item.risk >= 2 || dts.isAccessibilitySize {
                titleButton
                HStack(spacing: 8) { actions }
            } else {
                HStack(spacing: 8) {
                    titleButton
                    actions
                }
            }
        }
    }

    private var titleButton: some View {
        Button { onJump(item.id) } label: {
            Text(item.title).hi(.note).foregroundStyle(Color.sh.foreground)
                .multilineTextAlignment(.leading).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(item.expiresAt.map { CKFormat.expiresIn($0) } ?? "")
        .accessibilityHint(cL("Jumps to the approval in the note"))
    }

    @ViewBuilder private var actions: some View {
        HiChip(cL("Deny"), style: .outline, disabled: busy) { act(.deny) }
        if item.risk >= 2 {
            Spacer(minLength: 8)
            HiHoldToConfirm(cL("Hold to allow")) { act(.allow) }
        } else {
            HiChip(cL("Allow"), style: .primary, disabled: busy) { act(.allow) }
        }
    }

    private var label: String { item.agent.map { "\(cL("Approve")) · \($0) · \(item.title)" } ?? "\(cL("Approve")) · \(item.title)" }

    private func act(_ d: ApprovalDecision) {
        guard !busy else { return }
        busy = true
        Task {
            await center.decide(item.id, d, scope: .once)
            HiHaptics.impactLight()
            busy = false
        }
    }
}
