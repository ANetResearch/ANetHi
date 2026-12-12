import HiCore
import HiDesign
import SwiftUI

extension PageAgentsModel.Agent {
    /// 在线 = 已配对且 10 分钟内有动静。（引擎没有心跳；这是诚实的近似。）
    func isOnline(paired: Bool, now: Date) -> Bool {
        guard paired, let s = lastSeen else { return false }
        return now.timeIntervalSince(s) < 600
    }
}

/// Agents 页（规格 8.2）：配对的代理。一行一个，点开是 Agent Drawer（信任 T0–T3）。
/// 未配对且没有代理：`ShEmpty` + `Pair`。
struct AgentsPage: View {
    let session: NoteSession
    @State private var model = PageAgentsModel()
    @State private var asTable = false
    @State private var node = NodeModel.shared

    var body: some View {
        let _ = LanguageModel.shared.current
        let paired = session.isPaired
        let agents = model.agents
        PageScaffold(session: session, title: V4.menu("agents")) {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    onThisPhone
                    VStack(alignment: .leading, spacing: 20) {
                        HiTextStack(.caption, above: .caption) {
                            PageLabel(V4.pages("agents.computers.label"))
                            Text(V4.pages("computers.how")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if node.isAvailable { thisPhone }
                        if model.loaded && agents.isEmpty {
                            ShEmpty {
                                ShEmptyHeader {
                                    ShEmptyMedia(.icon(.laptop))
                                    ShEmptyTitle(V4.pages("agents.empty.t"))
                                    ShEmptyDescription(V4.pages("agents.empty.d"))
                                }
                                if !paired { ShEmptyContent { ShButton(V4.menu("pair"), variant: .outline) { session.menu.present(.pair) } } }
                            }
                            .frame(maxWidth: .infinity).padding(.top, 8)
                        } else if model.loaded {
                            let online = agents.filter { $0.isOnline(paired: paired, now: session.now) }.count
                            Text(V4.pages("agents.summary", agents.count, online))
                                .hiType(.body, strong: true).foregroundStyle(Color.sh.foreground)
                                .accessibilityAddTraits(.isHeader)
                            if asTable { table(agents, paired: paired) } else { list(agents, paired: paired) }
                            footer
                        }
                    }
                }
                .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 8).padding(.bottom, 48)
            }
            .scrollIndicators(.hidden)
        }
        .task(id: "\(session.entries.count)-\(session.hub?.revision ?? 0)") { await model.load(session) }
    }

    // MARK: 在本机（意图规格 11）：本机 agent 能做什么、现在行不行、最近做了什么

    @ViewBuilder private var onThisPhone: some View {
        let agent = session.localAgent
        let ready = agent.isAvailable
        let level = AgentTrust.level(for: LocalAgent.trustName)
        let recent = Array(agent.runs.prefix(3))
        VStack(alignment: .leading, spacing: 12) {
            PageLabel(V4.pages("agents.phone.label"))
            ShItem(variant: .outline, size: .sm, action: { session.menu.present(.agent(LocalAgent.trustName)) }) {
                ShItemMedia(.icon(.smartphone))
                ShItemContent {
                    ShItemTitle(V4.pages("local.title"))
                    ShItemDescription(V4.pages("local.what"), lines: 3)
                }
                ShItemActions {
                    ShBadge(V4.pages(ready ? "local.state.ready" : "local.state.needs"), variant: ready ? .secondary : .outline)
                    if level != 1 { ShBadge("T\(level)", variant: .outline) }
                    Icon(.chevronRight, size: 16).foregroundStyle(Color.sh.mutedForeground)
                }
            }
            .accessibilityElement(children: .combine)
            HiTextStack(paragraphs: .caption) {
                Text(V4.pages(ready ? "local.how" : "local.needs.d")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                    .fixedSize(horizontal: false, vertical: true)
                if recent.isEmpty && ready {
                    Text(V4.pages("local.runs.none")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !recent.isEmpty {
                PageLabel(V4.pages("local.runs")).padding(.top, 4)
                ShItemGroup(spacing: 4) {
                    ForEach(recent) { r in
                        ShItem(variant: .default, size: .xs, action: { session.menu.present(.task(r.id)) }) {
                            ShItemMedia(.icon(r.v4Icon))
                            ShItemContent { ShItemTitle(r.text) }
                            ShItemActions { ShBadge(V4.pages(r.v4StateKey), variant: r.v4BadgeVariant) }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    /// "This phone" (spec 5.1). Only exists while the node does; with the harness off the page is exactly as before.
    private var thisPhone: some View {
        ShItem(variant: .outline, size: .sm, action: { session.menu.present(.node) }) {
            ShItemMedia(.icon(.smartphone))
            ShItemContent {
                ShItemTitle(V4.node("node.title"))
                ShItemDescription("\(node.stateSentence) · \(node.backgroundLine(now: session.now))", lines: 2)
            }
            ShItemActions {
                Icon(.chevronRight, size: 16).foregroundStyle(Color.sh.mutedForeground)
            }
        }
        .accessibilityElement(children: .combine)
        .task { await node.refresh() }
    }

    private func status(_ a: PageAgentsModel.Agent, paired: Bool) -> String {
        if a.isOnline(paired: paired, now: session.now) { return V4.pages("agent.online") }
        guard let s = a.lastSeen else { return V4.pages("agent.offline") }
        return V4.pages("agent.last", PageFormat.relative(s, now: session.now))
    }

    private func list(_ agents: [PageAgentsModel.Agent], paired: Bool) -> some View {
        ShItemGroup(spacing: 8) {
            ForEach(agents) { a in
                let level = AgentTrust.level(for: a.name)
                ShItem(variant: .outline, size: .sm, action: { session.menu.present(.agent(a.name)) }) {
                    ShAvatar(size: 32) { Icon(.bot, size: 16).foregroundStyle(Color.sh.mutedForeground) }
                    ShItemContent {
                        ShItemTitle(a.name)
                        ShItemDescription(status(a, paired: paired))
                    }
                    ShItemActions {
                        if level != 1 { ShBadge("T\(level)", variant: .outline) }
                        Icon(.chevronRight, size: 16).foregroundStyle(Color.sh.mutedForeground)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // A1：3 列表（AGENT / TRUST / SEEN）
    private func table(_ agents: [PageAgentsModel.Agent], paired: Bool) -> some View {
        ShTable(caption: V4.pages("agents.source"), columns: [
            ShTableColumn(title: V4.pages("agents.col.agent")),
            ShTableColumn(title: V4.pages("agents.col.trust"), alignment: .trailing, mono: true),
            ShTableColumn(title: V4.pages("agents.col.seen"), alignment: .trailing),
        ]) {
            ForEach(agents) { a in
                ShTableRow([a.name, "T\(AgentTrust.level(for: a.name))", a.lastSeen.map { PageFormat.relative($0, now: session.now) } ?? "–"])
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !asTable { PageLabel(V4.pages("agents.source")) }
            ShButton(variant: .ghost, size: .sm, action: { Motion.animate(Motion.td.smoothOut(Motion.td.fast)) { asTable.toggle() } }) {
                MorphIcon(asTable ? .chartNoAxesColumn : .table2, size: 16).foregroundStyle(Color.sh.mutedForeground)
                Text(asTable ? V4.pages("agents.show.list") : V4.pages("chart.table")).foregroundStyle(Color.sh.mutedForeground)
            }
            .padding(.leading, -12)      // 幽灵按钮自带 12 pt 内边距：与上面的标签共用左边
            .accessibilityLabel(asTable ? V4.pages("agents.show.list") : V4.pages("chart.table"))
        }
    }
}

// MARK: - Agent Drawer：信任 T0–T3

struct AgentDrawer: View {
    let session: NoteSession
    let name: String
    @State private var model = PageAgentsModel()
    @State private var level = 1
    @State private var raising: Int?
    @State private var t3Setup = false
    @State private var scope: Set<ActionCategory> = [.send]
    @State private var duration: TimeInterval = 3600
    @State private var unavailable = false
    @State private var t3Until: Date?

    private var agent: PageAgentsModel.Agent? { model.agents.first { $0.name == name } }
    /// 本机 agent 的抽屉：同一套信任档，没有「最近在线 / 队列」。
    private var isLocal: Bool { name == LocalAgent.trustName }
    private var displayName: String { isLocal ? V4.pages("local.title") : name }

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(spacing: 0) {
            ShDrawerHeader {
                HStack(spacing: 12) {
                    ShAvatar(size: 32) { Icon(isLocal ? .smartphone : .bot, size: 16).foregroundStyle(Color.sh.mutedForeground) }
                    HiTextStack(.title, above: .caption) {
                        ShDrawerTitle(displayName)
                        ShDrawerDescription(headerStatus)
                    }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if isLocal { Text(V4.pages("local.how")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true) } else { details }
                    if t3Setup { t3Section } else { trustSection }
                }
                .padding(.horizontal, HomeMetrics.contentInset).padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
        .task {
            await model.load(session)
            normalize()
        }
        .shAlertDialog(
            isPresented: Binding(get: { raising != nil }, set: { if !$0 { raising = nil } }),
            title: V4.pages("trust.raise.q", displayName), description: V4.pages("trust.t2.d"), cancel: V4.pages("common.cancel"),
            action: ShAlertAction(V4.pages("common.confirm")) { if let r = raising { apply(r) }; raising = nil })
    }

    private var headerStatus: String {
        if isLocal { return V4.pages(session.localAgent.isAvailable ? "local.state.ready" : "local.state.needs") }
        guard let a = agent else { return V4.pages("agent.offline") }
        if a.isOnline(paired: session.isPaired, now: session.now) { return V4.pages("agent.online") }
        return a.lastSeen.map { V4.pages("agent.last", PageFormat.relative($0, now: session.now)) } ?? V4.pages("agent.offline")
    }

    // A2：详情表
    private var details: some View {
        let a = agent
        return ShTable(caption: V4.pages("agent.source"), columns: [ShTableColumn(title: V4.pages("table.detail")), ShTableColumn(title: V4.pages("table.value"), alignment: .trailing, mono: true)]) {
            ShTableRow([V4.pages("agent.since"), a?.firstSeen.map { PageFormat.dayShort($0) } ?? "–"])
            ShTableRow([V4.pages("agent.seen"), a?.lastSeen.map { PageFormat.relative($0, now: session.now) } ?? "–"])
            ShTableRow([V4.pages("agent.queue"), "\(a?.queued ?? 0)"])
        }
    }

    // MARK: 信任

    private var trustSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                MorphIcon(level >= 2 ? .lockOpen : .lock, size: 16).foregroundStyle(Color.sh.mutedForeground)
                PageLabel(V4.pages("trust.title"))
            }
            ShToggleGroup(
                selection: Binding(get: { level }, set: { request($0) }),
                items: Self.levelItems, variant: .outline, size: .default)
            HiTextStack(paragraphs: .caption) {
                Text(V4.pages("trust.s\(level)")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                    .fixedSize(horizontal: false, vertical: true)
                if level == 3, let until = t3Until {
                    Text(V4.pages("trust.t3.until", PageFormat.time(until))).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                }
                if unavailable {
                    Text(V4.pages("trust.t3.unavailable")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                }
                Text(V4.pages("trust.never")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if level >= 2 {
                ShButton(V4.pages("trust.takeback"), variant: .ghost) { apply(1) }
            }
        }
    }

    // T3：Face ID 之后选范围和期限（≤ 24 h，没有永久 T3）
    private var t3Section: some View {
        VStack(alignment: .leading, spacing: 20) {
            ShField(V4.pages("trust.scope")) {
                ShToggleGroupMulti(selection: $scope, items: Self.scopeItems, variant: .outline, size: .default)
            }
            ShField(V4.pages("trust.expiry")) {
                ShToggleGroup(selection: $duration, items: Self.expiryItems, variant: .outline, size: .default)
            }
            Text(V4.pages("trust.never")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                ShButton(V4.pages("common.cancel"), variant: .ghost) { Motion.animate { t3Setup = false } }
                Spacer(minLength: 0)
                ShButton(V4.pages("common.confirm"), variant: .default) { grantT3() }
                    .disabled(scope.isEmpty)
            }
        }
    }

    static let levelItems: [(Int, String, LucideIcon?)] = (0...3).map { ($0, "T\($0)", nil) }
    static var scopeItems: [(ActionCategory, String, LucideIcon?)] { ActionCategory.allCases.map { ($0, scopeName($0), nil) } }
    static var expiryItems: [(TimeInterval, String, LucideIcon?)] { [(3600, V4.pages("dur.1h"), nil), (8 * 3600, V4.pages("dur.8h"), nil), (24 * 3600, V4.pages("dur.24h"), nil)] }

    static func scopeName(_ c: ActionCategory) -> String {
        switch c {
        case .send: V4.pages("scope.send")
        case .calendar: V4.pages("scope.calendar")
        case .files: V4.pages("scope.files")
        }
    }

    // MARK: 规则（`TrustChange`：降档免费；T2 确认一次；T3 = Face ID + 范围 + 期限）

    private func request(_ new: Int) {
        guard new != level else { return }
        unavailable = false
        switch TrustChange.from(TrustLevel(clamping: level), to: TrustLevel(clamping: new)) {
        case .free: apply(new)
        case .confirm: raising = new
        case .strong:
            guard DeviceAuth.isAvailable else { unavailable = true; return }
            let reason = V4.pages("trust.faceid", displayName)
            Task {
                if await DeviceAuth.system(reason) { Motion.animate { t3Setup = true } } else { Haptics.error() }
            }
        }
    }

    private func apply(_ new: Int) {
        Motion.animate(Motion.td.smoothOut(Motion.td.fast)) { level = new; t3Setup = false }
        AgentTrust.set(new, for: name)
        if new < 3 { HiSharedDefaults.store.removeObject(forKey: Self.expKey(name)); t3Until = nil }
        if new >= 2 { Haptics.success() } else { Haptics.tap() }
    }

    private func grantT3() {
        let expiry = TrustGrant.clampedExpiry(from: session.now, duration: duration)
        AgentTrust.set(3, for: name)
        HiSharedDefaults.store.set(expiry, forKey: Self.expKey(name))
        HiSharedDefaults.store.set(scope.map(\.rawValue).sorted(), forKey: "agent.t3scope." + name)
        Motion.animate(Motion.td.smoothOut(Motion.td.fast)) { level = 3; t3Setup = false; t3Until = expiry }
        Haptics.success()
    }

    static func expKey(_ name: String) -> String { "agent.t3exp." + name }

    /// 打开时：T3 过期自动回到 T1。
    private func normalize() {
        var l = AgentTrust.level(for: name)
        if l == 3 {
            if let exp = HiSharedDefaults.store.object(forKey: Self.expKey(name)) as? Date {
                if exp <= session.now { AgentTrust.set(1, for: name); l = 1 } else { t3Until = exp }
            }
        }
        level = l
        #if DEBUG
        if DebugScenes.launch.scene == "trust-t3-scope" { t3Setup = true }
        if DebugScenes.launch.scene == "trust-confirm-t2" { raising = 2 }
        #endif
    }
}
