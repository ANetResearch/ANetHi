import Foundation
import HiCore
import HiDesign
import Observation
import SwiftUI
import UIKit

// MARK: - 格式化（语言跟随 App 内选择，地区跟随系统：`.locale(.hi)`）

enum PageFormat {
    static func dayLabel(_ day: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return V4.pages("day.today") }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: y) { return V4.pages("day.yesterday") }
        let within = calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: calendar.startOfDay(for: now)).day ?? 99
        if within < 7 { return day.formatted(.dateTime.weekday(.wide).locale(.hi)) }
        return day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(.hi))
    }

    static func monthLabel(_ d: Date) -> String { d.formatted(.dateTime.month(.wide).year().locale(.hi)) }
    static func time(_ d: Date) -> String { d.formatted(.dateTime.hour().minute().locale(.hi)) }
    static func dayShort(_ d: Date) -> String { d.formatted(.dateTime.day().month(.abbreviated).locale(.hi)) }
    static func dayYear(_ d: Date) -> String { d.formatted(.dateTime.day().month(.abbreviated).year().locale(.hi)) }

    /// `0:42`
    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// `3 h` / `40 min` / `2 d`（紧凑时长，规格 8.2 `Expires in 3 h`）。
    static func compact(_ seconds: TimeInterval) -> String {
        let s = max(0, seconds)
        if s >= 86_400 { return V4.pages("dur.d", Int((s / 86_400).rounded())) }
        if s >= 3_600 { return V4.pages("dur.h", Int((s / 3_600).rounded())) }
        return V4.pages("dur.min", max(1, Int((s / 60).rounded())))
    }

    /// A duration in words for prose ("Expires in 1 day", "30 分钟后过期"): days, hours or minutes, rounded, never abbreviated.
    static func long(_ seconds: TimeInterval) -> String {
        let s = max(0, seconds)
        if s >= 86_400 { return count("dur.long.d", Int((s / 86_400).rounded())) }
        if s >= 3_600 { return count("dur.long.h", Int((s / 3_600).rounded())) }
        return count("dur.long.min", max(1, Int((s / 60).rounded())))
    }

    /// How long something has run, in hours and minutes ("2 hours", "1 hour 5 minutes", "12 minutes").
    static func elapsed(_ seconds: TimeInterval) -> String {
        let m = max(0, Int((seconds / 60).rounded()))
        let h = m / 60, rest = m % 60
        if h == 0 { return count("dur.long.min", max(1, rest)) }
        if rest == 0 { return count("dur.long.h", h) }
        return V4.pages("dur.long.hm", count("dur.long.h", h), count("dur.long.min", rest))
    }

    private static func count(_ key: String, _ n: Int) -> String { n == 1 ? V4.pages(key + ".one") : V4.pages(key, n) }

    static func relative(_ d: Date, now: Date) -> String {
        d.formatted(.relative(presentation: .named, unitsStyle: .wide).locale(.hi))
    }

    static func bytes(_ n: Int64) -> String {
        let f = ByteCountFormatter(); f.countStyle = .file; f.allowedUnits = [.useKB, .useMB, .useGB]; f.includesUnit = true
        return f.string(fromByteCount: n)
    }

    /// 紧凑数字：> 9,999 → 12.4k；真减号；locale 小数。
    static func number(_ n: Int) -> String {
        if abs(n) > 9_999 { return (Double(n) / 1_000).formatted(.number.precision(.fractionLength(0...1)).locale(.hi)) + "k" }
        return n.formatted(.number.locale(.hi))
    }

    static func kindIcon(_ k: MemoryItem.Kind) -> LucideIcon {
        switch k {
        case .voice: .audioLines
        case .text: .penLine
        case .screenshot: .scanText
        case .photo: .camera
        case .link: .link
        case .screenNarration: .screenShare
        case .agentResult: .bot
        default: .fileText
        }
    }

    /// 图例 / 来源线里的类型短名（V4Pages `kind.*`）。
    static func kindName(_ k: MemoryItem.Kind) -> String {
        switch k {
        case .voice: V4.pages("kind.voice")
        case .text: V4.pages("kind.text")
        case .screenshot: V4.pages("kind.shot")
        case .photo: V4.pages("kind.photo")
        case .link: V4.pages("kind.link")
        case .screenNarration: V4.pages("kind.tell")
        case .agentResult: V4.pages("kind.agent")
        default: V4.pages("kind.other")
        }
    }

    /// 一行记忆的标题：用户文字 > 标题 > 正文；语音无转写时 `Voice, 0:42`。
    static func rowTitle(_ m: MemoryItem, duration: TimeInterval?) -> String {
        var raw = (m.userText ?? m.title ?? m.contentText ?? "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        if m.userText == nil, m.entry == .agent || m.kind == .agentResult { raw = MarkdownPlain.line(raw) }     // the agent's words: no raw markup
        if m.kind == .voice, raw.isEmpty || raw == m.title {
            return duration.map { V4.pages("row.voice", clock($0)) } ?? V4.pages("kind.voice")
        }
        return raw.isEmpty ? kindName(m.kind) : String(raw.prefix(80))
    }
}

// MARK: - 区块标签（`caption` strong muted, sentence case：文档 35）

struct PageLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        HiText(text, .caption, strong: true, ink: .muted)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - 分享（系统分享面板：文档化的原生例外）

@MainActor
enum PageShare {
    static func present(_ text: String) {
        guard let root = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first?.rootViewController else { return }
        var top = root
        while let p = top.presentedViewController { top = p }
        let vc = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = top.view
        top.present(vc, animated: true)
    }
}

// MARK: - 图表卡：四件套 + 「Show as table」

/// `HiChartCard`（标题 / 副标题 / 图 / 来源线）+ 一个幽灵按钮在图与表之间切换（`table-2 <-> chart-no-axes-column` 变形）。
struct ChartWithTable<ChartBody: View, TableBody: View>: View {
    let title: String
    let subtitle: String?
    let source: String
    let chart: ChartBody
    let table: TableBody
    @State private var asTable = false
    @State private var shown = false
    var index = 0
    @Environment(\.accessibilityReduceMotion) private var reduce

    init(title: String, subtitle: String? = nil, source: String, index: Int = 0, @ViewBuilder chart: () -> ChartBody, @ViewBuilder table: () -> TableBody) {
        self.title = title; self.subtitle = subtitle; self.source = source; self.index = index
        self.chart = chart(); self.table = table()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HiChartCard(title: title, subtitle: subtitle, source: source) {
                if asTable { table.transition(.blurFade(blur: 0, dy: 4)) } else { chart.transition(.blurFade(blur: 0, dy: 4)) }
            }
            ShButton(variant: .ghost, size: .sm, action: {
                Motion.animate(Motion.td.smoothOut(Motion.td.fast)) { asTable.toggle() }
            }) {
                MorphIcon(asTable ? .chartNoAxesColumn : .table2, size: 16).foregroundStyle(Color.sh.mutedForeground)
                Text(asTable ? V4.pages("chart.chart") : V4.pages("chart.table")).foregroundStyle(Color.sh.mutedForeground)
            }
            .foregroundStyle(Color.sh.mutedForeground)
            .padding(.leading, -12)      // 幽灵按钮自带 12 pt 内边距：让图标与上面的说明文字共用同一条左边
            .accessibilityLabel(asTable ? V4.pages("chart.chart") : V4.pages("chart.table"))
        }
        .opacity(shown || reduce ? 1 : 0)
        .offset(y: shown || reduce ? 0 : Motion.td.d12)
        .onAppear { withAnimation(Motion.td.smoothOut(Motion.td.verySlow).delay(Double(index) * Motion.td.stagger * 2)) { shown = true } }
    }
}

// MARK: - 数据：Memory 索引 / 任务 / 代理（v3 `MemoryModel` `TasksModel` `AgentsModel` 的 v4 版，WP4 删除 Strip/ 后仍可用）

@MainActor @Observable
final class PageMemoryModel {
    var index: MemoryIndex = .empty
    var kindCounts: [MemoryItem.Kind: Int] = [:]
    var thisWeek = 0
    var loaded = false
    var updatedAt: Date?
    /// 某天（startOfDay）的条目（懒加载）。
    var items: [Date: [MemoryItem]] = [:]
    var durations: [String: TimeInterval] = [:]

    func load(_ session: NoteSession) async {
        let vault = session.store.vault
        let cal = session.calendar
        let now = session.now
        let stubs = await Task.detached { (try? vault.memoryStubs()) ?? [] }.value
        index = MemoryIndex.build(dates: stubs.map(\.at), calendar: cal)
        var counts: [MemoryItem.Kind: Int] = [:]
        for s in stubs { counts[s.kind, default: 0] += 1 }
        kindCounts = counts
        let weekAgo = cal.date(byAdding: .day, value: -7, to: now) ?? now
        thisWeek = stubs.filter { $0.at >= weekAgo }.count
        updatedAt = now
        loaded = true
    }

    func loadDay(_ day: Date, session: NoteSession) async {
        guard items[day] == nil else { return }
        let vault = session.store.vault
        let cal = session.calendar
        guard let end = cal.date(byAdding: .day, value: 1, to: day) else { return }
        let rows = await Task.detached { () -> ([MemoryItem], [String: TimeInterval]) in
            let m = ((try? vault.memories(from: day, to: end, limit: 500)) ?? []).sorted { $0.capturedAt > $1.capturedAt }
            let d = (try? vault.durations(for: m.filter { $0.kind == .voice || $0.kind == .screenNarration }.map(\.id))) ?? [:]
            return (m, d)
        }.value
        items[day] = rows.0
        for (k, v) in rows.1 { durations[k] = v }
    }

    func invalidate(_ day: Date) { items[day] = nil }
}

@MainActor @Observable
final class PageTasksModel {
    var active: [TaskRecord] = []
    var done: [TaskRecord] = []
    /// ANet Inbox sessions (contract 1.2) and the tasks that are their turns (listed under the session, not on their own).
    var sessions: [InboxSession] = []
    var turns: Set<String> = []
    var loaded = false

    func load(_ session: NoteSession) async {
        let vault = session.store.vault
        let weekAgo = session.now.addingTimeInterval(-7 * 86_400)
        let (a, d) = await Task.detached { () -> ([TaskRecord], [TaskRecord]) in
            let act = ((try? vault.tasks(states: [.draft, .queued, .sent, .running])) ?? []).sorted { $0.updatedAt > $1.updatedAt }
            let dn = ((try? vault.tasks(states: [.done, .failed, .cancelled], from: weekAgo)) ?? []).sorted { $0.updatedAt > $1.updatedAt }
            return (act, dn)
        }.value
        sessions = InboxWiring.center?.sessions() ?? []
        turns = InboxWiring.center?.turnTaskRefs() ?? []
        active = a; done = d; loaded = true
    }
}

@MainActor @Observable
final class PageAgentsModel {
    struct Agent: Identifiable, Hashable {
        var id: String { name }
        var name: String
        var lastSeen: Date?
        var queued = 0
        var runs: [TaskRecord] = []
        var firstSeen: Date?
    }
    var agents: [Agent] = []
    var loaded = false

    func load(_ session: NoteSession) async {
        let vault = session.store.vault
        let since = session.now.addingTimeInterval(-90 * 86_400)
        let hubNames = session.hub?.agents.map(\.name) ?? []
        let built = await Task.detached { () -> [Agent] in
            let tasks = (try? vault.tasks(from: since)) ?? []
            var byName: [String: Agent] = [:]
            for n in hubNames { byName[n] = Agent(name: n) }
            for t in tasks {
                guard let n = t.agent, !n.isEmpty else { continue }
                var a = byName[n] ?? Agent(name: n)
                a.runs.append(t)
                a.lastSeen = max(a.lastSeen ?? .distantPast, t.updatedAt)
                a.firstSeen = min(a.firstSeen ?? .distantFuture, t.createdAt)
                if t.state == .queued || t.state == .draft { a.queued += 1 }
                byName[n] = a
            }
            return byName.values.map { var a = $0; a.runs.sort { $0.updatedAt > $1.updatedAt }; return a }.sorted { $0.name < $1.name }
        }.value
        agents = built
        loaded = true
    }
}
