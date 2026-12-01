import HiCore
import HiDesign
import SwiftUI

/// 审批条（§5.15）：一句话讲清 动作 · 对象 · 风险；`拒绝` 在左（安全侧）。
/// 低风险：`允许一次 ▾`（本任务都允许 / 限时允许）。高风险与 P0 原文外发：只有 `HiHoldToConfirm` 按住 0.6s，不弹二次框、不做滑动批准。
/// 过期 = 拒绝，永不自动批准。没有「总是允许」。
struct ApprovalSlipView: View {
    enum Mode: Equatable { case idle, confirmTask, pickDuration, busy }

    let slip: SlipModel
    let hub: CommandHub
    @State private var mode: Mode
    @State private var decided: ApprovalRecord.State?
    @State private var showPreview = false
    @State private var authFailed = false

    init(slip: SlipModel, hub: CommandHub, mode: Mode = .idle) {
        self.slip = slip; self.hub = hub
        _mode = State(initialValue: mode)
    }

    private var p: ApprovalPayload? { if case .approve(let p) = slip.payload { p } else { nil } }
    private var record: ApprovalRecord? { hub.approval(slip.id) }
    private var info: ApprovalPayloadInfo { record.map { ApprovalPayloadInfo.decode($0.payload) } ?? ApprovalPayloadInfo() }
    private var state: ApprovalRecord.State { decided ?? p?.state ?? .waiting }
    private var isHold: Bool { p.map { ApprovalPolicy.requiresHold(risk: $0.risk, kind: $0.kind) } ?? false }
    private var isRaw: Bool { p?.kind == .p0raw }

    var body: some View {
        if let p {
            Group {
                if state == .waiting {
                    HiSlip(label: "APPROVE", sub: hub.agentName(forTask: p.taskID), stamp: .waiting) { waitingContent(p) } actions: { actions(p) }
                } else {
                    HiSlip(label: "APPROVE", sub: hub.agentName(forTask: p.taskID), stamp: stamp(state)) { settledContent(p) }
                }
            }
        }
    }

    private func stamp(_ s: ApprovalRecord.State) -> HiStampKind {
        switch s { case .waiting: .waiting; case .allowed: .allowed; case .denied: .denied; case .expired: .expired }
    }

    // MARK: 待批

    private func waitingContent(_ p: ApprovalPayload) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(slip.title ?? "").hi(.note).foregroundStyle(Color.sh.foreground)
                .fixedSize(horizontal: false, vertical: true)
            if let d = info.detail, !d.isEmpty { Text(d).ckMargin().fixedSize(horizontal: false, vertical: true) }
            if isRaw { rawBlock(p) }
            CKRow(cL("Risk")) {
                HStack(spacing: 8) {
                    CKCells(filled: min(3, max(0, p.risk) + 1), total: 3)
                    Text(riskText(p.risk)).hi(.margin).foregroundStyle(Color.sh.foreground).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !isRaw, let pv = info.preview, !pv.isEmpty { previewBlock(pv) }
            Text(CKFormat.expiresIn(p.expiresAt)).ckMargin()
        }
    }

    private func riskText(_ r: Int) -> String {
        let level = r >= 2 ? cL("High") : (r == 1 ? cL("Medium") : cL("Low"))
        if let why = info.reason, !why.isEmpty { return level + " · " + why }
        return level
    }

    /// P0：绑定具体记忆，原文离开这部手机；单独成条，不与其他审批合并。
    private func rawBlock(_ p: ApprovalPayload) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(cL("The original text of this leaves the phone:")).ckMargin(true).fixedSize(horizontal: false, vertical: true)
            ForEach(Array(hub.memoryTitles(p.memoryRefs).enumerated()), id: \.offset) { _, t in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Icon(.lock, size: 11).foregroundStyle(Color.sh.mutedForeground)
                    Text(t).hi(.margin).foregroundStyle(Color.sh.foreground).lineLimit(2)
                }
            }
        }
    }

    private func previewBlock(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { Motion.animate(Motion.smooth) { showPreview.toggle() } } label: {
                HStack(spacing: 4) {
                    Text(cL("See the redacted version")).hi(.margin)
                    Icon(.chevronDown, size: 10).rotationEffect(.degrees(showPreview ? 180 : 0))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Color.sh.mutedForeground)
                .frame(minHeight: 22).hiHitArea(vertical: 11)
            }
            .buttonStyle(.plain)
            .accessibilityValue(showPreview ? cL("Expanded") : cL("Collapsed"))
            if showPreview {
                Text(text).hi(.margin).foregroundStyle(Color.sh.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: ShRadius.sm).fill(Color.sh.muted.opacity(0.5)))
                    .transition(.opacity)
            }
        }
    }

    // MARK: 动作

    @ViewBuilder private func actions(_ p: ApprovalPayload) -> some View {
        switch mode {
        case .idle, .busy:
            HiChip(cL("Deny"), style: .outline, disabled: mode == .busy) { decide(.deny, .once) }
            Spacer(minLength: 8)
            if isHold {
                HiHoldToConfirm(cL("Hold to allow")) { decide(.allow, .once) }
            } else {
                AllowSplit(disabled: mode == .busy,
                           once: { decide(.allow, .once) },
                           forTask: { Motion.animate(Motion.smooth) { mode = .confirmTask } },
                           forAWhile: { Motion.animate(Motion.smooth) { mode = .pickDuration } })
            }
        case .confirmTask:
            VStack(alignment: .leading, spacing: 8) {
                Text(cL("Hi stops asking for this task, until it ends. Original text, payments and deletes still ask."))
                    .ckMargin(true).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    HiChip(cL("Back"), style: .outline) { Motion.animate(Motion.smooth) { mode = .idle } }
                    Spacer(minLength: 8)
                    HiChip(cL("Allow for this task"), style: .primary) { decide(.allow, .task) }
                }
            }
        case .pickDuration:
            VStack(alignment: .leading, spacing: 8) {
                Text(cL("Allow this kind of request for how long? Needs Face ID.")).ckMargin(true).fixedSize(horizontal: false, vertical: true)
                if authFailed { Text(cL("Not confirmed.")).ckMargin() }
                HStack(spacing: 8) {
                    HiChip(cL("Back"), style: .outline) { Motion.animate(Motion.smooth) { mode = .idle; authFailed = false } }
                    Spacer(minLength: 8)
                    HiChip(cL("1 h"), style: .primary) { decide(.allow, .timed, 3600) }
                    HiChip(cL("4 h"), style: .primary) { decide(.allow, .timed, 4 * 3600) }
                    HiChip(cL("24 h"), style: .primary) { decide(.allow, .timed, 24 * 3600) }
                }
            }
        }
    }

    private func decide(_ d: ApprovalDecision, _ scope: ApprovalScope, _ duration: TimeInterval = 3600) {
        guard mode != .busy else { return }
        let prev = mode
        mode = .busy
        Task {
            let out = await hub.resolve(slip.id, d, scope: scope, channel: .inApp, timedFor: duration)
            switch out {
            case .applied(let s):
                Motion.animate(Motion.smoothOut(Motion.fast)) { decided = s; mode = .idle }
                HiHaptics.impactLight()
            case .refused(let why):
                switch why {
                case .expired: Motion.animate(Motion.smoothOut(Motion.fast)) { decided = .expired }; mode = .idle
                case .authFailed: authFailed = true; mode = prev
                default: mode = .idle
                }
            }
        }
    }

    // MARK: 已处理

    private func settledContent(_ p: ApprovalPayload) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(slip.title ?? "").hi(.note).foregroundStyle(Color.sh.foreground)
                .fixedSize(horizontal: false, vertical: true)
            Text(settledLine(p)).ckMargin()
        }
    }

    private func settledLine(_ p: ApprovalPayload) -> String {
        switch state {
        case .allowed:
            switch record?.scope ?? p.scope {
            case .once: cL("Allowed once")
            case .task: cL("Allowed for this task")
            case .timed: cL("Allowed for a while")
            }
        case .denied: cL("Denied")
        case .expired: cL("Expired, counted as denied")
        case .waiting: ""
        }
    }
}

/// `允许一次 | ▾`：左半允许一次，右半打开 `本任务都允许 / 限时允许`。没有「总是允许」。
struct AllowSplit: View {
    let disabled: Bool
    let once: () -> Void
    let forTask: () -> Void
    let forAWhile: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: once) {
                Text(cL("Allow once")).hi(.margin).lineLimit(1)
                    .padding(.horizontal, 10).frame(minHeight: 26)
                    .hiHitArea(vertical: 9)
            }
            .buttonStyle(.plain)
            Rectangle().fill(Color.sh.primaryForeground.opacity(0.3)).frame(width: 1, height: 14)
            Menu {
                Button(cL("Allow for this task"), action: forTask)
                Button(cL("Allow for a while"), action: forAWhile)
            } label: {
                Icon(.chevronDown, size: 12)
                    .padding(.horizontal, 8).frame(minHeight: 26)
                    .hiHitArea(vertical: 9)
            }
            .accessibilityLabel(cL("More ways to allow"))
        }
        .foregroundStyle(Color.sh.primaryForeground)
        .background(RoundedRectangle(cornerRadius: ShRadius.sm).fill(Color.sh.primary))
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
    }
}
