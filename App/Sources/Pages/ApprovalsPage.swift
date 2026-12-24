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

/// All requests (ia-spec 3.4): every open request, oldest first, as the same cards as Home and the task screen (the task's name above
/// each), then the row *Decision history*, which pushes Settings > Privacy > Decision history (`DecisionHistoryPage`). Reached from
/// *All requests ({n})* on Home (pushed) and from the menu destination of the old shell. High risk asks to hold for 0.6 s; no timer
/// ever approves or denies by itself.
struct ApprovalsPage: View {
    let session: NoteSession
    /// Pushed from Home in the tab navigation: Back in the header instead of the menu trigger.
    var pushed = false
    @State private var requests = RequestListModel()

    var body: some View {
        let _ = LanguageModel.shared.current
        if pushed {
            VStack(spacing: 0) {
                PushedHeader(session: session, title: V4.tasks("requests.title"))
                content
            }
            .background(Color.sh.background)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("requests.screen")
        } else {
            PageScaffold(session: session, title: V4.tasks("requests.title")) { content }
        }
    }

    private var content: some View {
        let items = RequestListModel.items(session)
        let count = RequestListModel.count(session)
        return ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                if items.isEmpty {
                    ShEmpty {
                        ShEmptyHeader {
                            ShEmptyMedia(.icon(.checkCheck))
                            ShEmptyTitle(V4.tasks("requests.empty"))
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.top, 24)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(count == 1 ? V4.tasks("requests.count.one") : V4.tasks("requests.count", count))
                            .hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                        ForEach(items) { item in
                            RequestCard(session: session, item: item, info: requests.info[item.id]) { Task { await reload() } }
                        }
                    }
                }
                ShItem(variant: .default, size: .xs, action: { session.menu.push(.settingsPage(DecisionHistoryPage.routeID)) }) {
                    ShItemContent { ShItemTitle(V4.tasks("requests.history")) }
                    ShItemActions { Icon(.chevronRight, size: 16).foregroundStyle(Color.sh.mutedForeground) }
                }
                .padding(.horizontal, -HomeMetrics.rowInset)      // the row's text on the content inset, as the headings
                .accessibilityIdentifier("requests.history")
            }
            .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 8).padding(.bottom, 48)
        }
        .scrollIndicators(.hidden)
        .task(id: items.map(\.id)) { await reload() }
    }

    private func reload() async {
        await requests.load(session, items: RequestListModel.items(session))
    }
}

/// Decision history (ia-spec 3.4, 3.8): the requests answered or expired in the last 30 days, by day, newest first. A page of Settings >
/// Privacy, pushed as `Route.settingsPage(DecisionHistoryPage.routeID)`, also from the row under All requests.
struct DecisionHistoryPage: View {
    let session: NoteSession
    @State private var model = PageApprovalsModel()
    @State private var open: Set<String> = []

    /// The id of its route (`Route.settingsPage`); not a group of the Settings index (`SettingsSection`).
    static let routeID = "privacy.decisions"

    var body: some View {
        let _ = LanguageModel.shared.current
        PageScaffold(session: session, title: V4.tasks("requests.history")) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if model.loaded && model.resolved.isEmpty {
                        ShEmpty {
                            ShEmptyHeader {
                                ShEmptyMedia(.icon(.checkCheck))
                                ShEmptyTitle(V4.tasks("requests.history.empty"))
                            }
                        }
                        .frame(maxWidth: .infinity).padding(.top, 24)
                    } else {
                        resolvedSection
                    }
                }
                .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 8).padding(.bottom, 48)
            }
            .scrollIndicators(.hidden)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("decisions.screen")
        .task { await model.load(session) }
    }

    // MARK: 已处理（按天）

    private var resolvedSection: some View {
        let cal = session.calendar
        let byDay = Dictionary(grouping: model.resolved) { cal.startOfDay(for: $0.at) }
        let days = byDay.keys.sorted(by: >)
        return VStack(alignment: .leading, spacing: 4) {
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
