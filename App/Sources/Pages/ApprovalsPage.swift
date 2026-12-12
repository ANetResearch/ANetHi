import HiCore
import HiDesign
import Observation
import SwiftUI

@MainActor @Observable
final class PageApprovalsModel {
    struct Resolved: Identifiable, Hashable {
        var id: String
        var summary: String
        var state: ApprovalRecord.State
        var at: Date
    }
    /// 待批准项所属任务的信任档（`T1`）。
    var trust: [String: Int] = [:]
    /// 本机 agent 的审批（所属任务是内核的 `hrun_` 影子任务）。
    var local: Set<String> = []
    var resolved: [Resolved] = []
    var loaded = false

    func load(_ session: NoteSession) async {
        let vault = session.store.vault
        let since = session.now.addingTimeInterval(-30 * 86_400)
        let ids = session.pendingApprovalsSorted.map(\.id)
        let (tr, res, loc) = await Task.detached { () -> ([String: Int], [Resolved], Set<String>) in
            var map: [String: Int] = [:]
            var loc: Set<String> = []
            for id in ids {
                if InboxRefs.isInbox(request: id) { continue }      // an Inbox's approval: its agent's trust levels are not ANetHi's
                if let a = (try? vault.approval(id: id)) ?? nil {
                    if a.taskID.hasPrefix("hrun_") { loc.insert(id) }
                    if let t = (try? vault.task(id: a.taskID)) ?? nil { map[id] = t.trust }
                }
            }
            let rows = ((try? vault.approvals(states: [.allowed, .denied, .expired], from: since)) ?? [])
                .map { Resolved(id: $0.id, summary: $0.summary, state: $0.state, at: $0.decidedAt ?? $0.expiresAt) }
                .sorted { $0.at > $1.at }
            return (map, rows, loc)
        }.value
        trust = tr; resolved = res; local = loc; loaded = true
    }
}

/// Approvals 页（规格 8.2）：系统的记录。待批准的在上（与 Stage 仲裁器同一顺序），已处理的按天折叠在下。
/// 低风险：一个明确的 Approve 按钮（远离麦克风位）；高风险：按住 1.2 秒。没有任何计时器会替你批准或拒绝。
struct ApprovalsPage: View {
    let session: NoteSession
    @State private var model = PageApprovalsModel()
    @State private var open: Set<String> = []

    var body: some View {
        let _ = LanguageModel.shared.current
        let pending = session.pendingApprovalsSorted
        let questions = session.waiting.filter { $0.kind == .clarify }      // ANet Inbox questions (phase 4.1)
        PageScaffold(session: session, title: V4.menu("approvals")) {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    if pending.isEmpty && questions.isEmpty {
                        ShEmpty {
                            ShEmptyHeader {
                                ShEmptyMedia(.icon(.checkCheck))
                                ShEmptyTitle(V4.pages("approvals.none"))
                            }
                        }
                        .frame(maxWidth: .infinity).padding(.top, 24)
                    } else {
                        ShItemGroup(spacing: 8) {
                            ForEach(pending) { item in
                                PendingRow(session: session, item: item, trust: model.trust[item.id], isLocal: model.local.contains(item.id)) { Task { await model.load(session) } }
                            }
                            ForEach(questions) { item in InboxQuestionRow(session: session, item: item) }
                        }
                    }
                    if !model.resolved.isEmpty { resolvedSection }
                }
                .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 8).padding(.bottom, 48)
            }
            .scrollIndicators(.hidden)
        }
        .task(id: pending.map(\.id)) { await model.load(session) }
    }

    // MARK: 已处理（按天）

    private var resolvedSection: some View {
        let cal = session.calendar
        let byDay = Dictionary(grouping: model.resolved) { cal.startOfDay(for: $0.at) }
        let days = byDay.keys.sorted(by: >)
        return VStack(alignment: .leading, spacing: 4) {
            PageLabel(V4.pages("approvals.resolved"))
            ShAccordion(openIDs: $open) {
                ForEach(days, id: \.self) { day in
                    let rows = byDay[day] ?? []
                    ShAccordionItem(id: "r\(Int(day.timeIntervalSince1970))") {
                        HStack(spacing: 8) {
                            Text(PageFormat.dayLabel(day, now: session.now, calendar: cal)).hiType(.caption, strong: true).foregroundStyle(Color.sh.mutedForeground)
                            Text("\(rows.count)").hiType(.meta).monospacedDigit().foregroundStyle(Color.sh.mutedForeground)   // lint-ui:allow
                            Spacer(minLength: 0)
                        }
                        .accessibilityElement(children: .combine)
                    } content: {
                        ShItemGroup(spacing: 2) {
                            ForEach(rows) { r in
                                ShItem(variant: .default, size: .xs) {
                                    ShItemContent { ShItemTitle(r.summary) }
                                    ShItemActions { ShBadge(Self.label(r.state), variant: .secondary) }
                                }
                            }
                        }
                        .padding(.bottom, 8)
                    }
                }
            }
        }
    }

    static func label(_ s: ApprovalRecord.State) -> String {
        switch s {
        case .allowed: V4.pages("approval.allowed")
        case .denied: V4.pages("approval.denied")
        case .expired: V4.pages("approval.expired")
        case .waiting: V4.pages("task.waiting")
        }
    }
}

// MARK: - 一条待批准

private struct PendingRow: View {
    let session: NoteSession
    let item: PendingItem
    let trust: Int?
    let isLocal: Bool
    let onDecided: () -> Void
    @State private var busy = false

    private var risky: Bool { item.risk >= 2 }

    /// An ANet Inbox request of medium risk at most that offers scope `session` (contract 1.2): "Allow for this session".
    private var offersSession: Bool {
        guard !risky, InboxRefs.isInbox(request: item.id), let inbox = session.hub?.inbox else { return false }
        return inbox.scopes(for: item.id, channel: .inApp).contains(.session)
    }

    var body: some View {
        ShItem(variant: .outline, size: .default) {
            ShItemContent {
                Text(MarkdownPlain.line(item.title)).hiType(.callout, script: .of(item.title)).foregroundStyle(Color.sh.foreground).fixedSize(horizontal: false, vertical: true)
                Text(detail).hiType(.caption, script: .of(detail)).foregroundStyle(Color.sh.mutedForeground)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { actions }
                    VStack(alignment: .leading, spacing: 8) { actions }
                }
                .padding(.top, 8)
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var actions: some View {
        if risky {
            HoldToApproveButton(title: V4.pages("approve.hold"), menu: session.menu) { decide(true) }
        } else {
            ShButton(V4.pages("approve"), variant: .default, size: .sm) { decide(true) }
        }
        if offersSession {
            ShButton(V4.node("inbox.action.session"), variant: .outline, size: .sm) { decide(true, scope: .session) }
        }
        ShButton(V4.pages("deny"), variant: .ghost, size: .sm) { decide(false) }
    }

    private var detail: String {
        var parts: [String] = []
        if isLocal { parts.append(V4.pages("approval.where.phone")) }
        if InboxRefs.isInbox(request: item.id), let a = item.agent { parts.append(a) }       // which agent, on which computer
        if risky { parts.append(V4.pages("risk.high")) }
        if let t = trust { parts.append("T\(t)") }
        if let exp = item.expiresAt { parts.append(V4.pages("approvals.expires", PageFormat.compact(exp.timeIntervalSince(session.now)))) }
        return parts.joined(separator: " · ")
    }

    private func decide(_ allow: Bool, scope: ApprovalScope = .once) {
        guard !busy else { return }
        busy = true
        if allow { Haptics.success() }
        Task {
            if InboxRefs.isInbox(request: item.id), let hub = session.hub {
                // The Inbox decides: say when the answer did not go through (the request then stays here, undecided).
                let o = await hub.resolve(item.id, allow ? .allow : .deny, scope: allow ? scope : .once, channel: .inApp)
                if case .refused(let r) = o { PresenceWiring.toast(V4.node(r == .unavailable ? "inbox.unreachable" : "inbox.refused")) }
                session.refreshToday()
            } else {
                await session.decide(item.id, allow: allow)
            }
            busy = false
            onDecided()
        }
    }
}

// MARK: - 按住批准（规格 2.6：`ShProgress(.ring)` 在 1.2 秒内 0 → 1，触感渐密，完成 success，松手取消）

struct HoldToApproveButton: View {
    let title: String
    let menu: MenuState
    let onConfirm: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var progress: Double = 0
    @State private var ticker: Task<Void, Never>?
    @State private var armed = false

    static let duration = 1.2

    init(title: String, menu: MenuState, onConfirm: @escaping () -> Void) {
        self.title = title; self.menu = menu; self.onConfirm = onConfirm
        #if DEBUG
        _progress = State(initialValue: DebugScenes.pauseFraction("hold-approve") ?? 0)
        #endif
    }

    var body: some View {
        ShButton(variant: .outline, size: .default, action: {}) {
            HStack(spacing: 8) {
                ShProgress(value: progress, style: .ring(diameter: 18))
                Text(armed ? V4.pages("approve.again") : title)
            }
        }
        .allowsHitTesting(false)
        .overlay {
            Color.clear.contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in begin() }.onEnded { _ in cancel() })
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(armed ? V4.pages("approve.again") : title)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { activateAssistive() }
    }

    private func begin() {
        guard ticker == nil else { return }
        menu.holdingApprove = true
        let start = ProcessInfo.processInfo.systemUptime
        ticker = Task { @MainActor in
            var last = 0.0
            while !Task.isCancelled {
                let t = ProcessInfo.processInfo.systemUptime - start
                let p = min(1, t / Self.duration)
                progress = p
                if t - last >= 0.14 - 0.10 * p { if !reduce { Haptics.select() }; last = t }
                if p >= 1 {
                    Haptics.success()
                    finish()
                    onConfirm()
                    return
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func cancel() {
        guard ticker != nil else { return }
        ticker?.cancel()
        finish()
        withAnimation(Motion.td.smoothOut(Motion.td.quick)) { progress = 0 }
    }

    private func finish() {
        ticker = nil
        menu.holdingApprove = false
    }

    /// VoiceOver / Switch Control：两步确认（第一次激活 → 标签变「再点一次确认」，第二次才执行）。
    private func activateAssistive() {
        if armed { armed = false; onConfirm(); return }
        armed = true
        Task { @MainActor in try? await Task.sleep(for: .seconds(5)); armed = false }
    }
}
