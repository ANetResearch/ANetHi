import HiCore
import HiDesign
import Observation
import SwiftUI

/// Insights 的数据：全部来自本机库（`memoryStubs` / `asks` / `tasks`），没有网络、没有编造的分类。
@MainActor @Observable
final class PageInsightsModel {
    var loaded = false
    var total = 0
    /// 最近 30 天每天的条数（旧 → 新）。
    var perDay: [(Date, Double)] = []
    var busiestWeekday: Int?
    /// 最近 7 天（旧 → 新）。
    var week: [(label: String, value: Int)] = []
    var weekTotal = 0
    var mix: [(String, Int)] = []
    var redacted = 0
    var blocked = 0
    var tasksDone = 0
    var tasksFailed = 0

    func load(_ session: NoteSession) async {
        let vault = session.store.vault
        let cal = session.calendar
        let now = session.now
        let since = cal.date(byAdding: .day, value: -30, to: now) ?? now
        let (stubs, asks, tasks) = await Task.detached { () -> ([Vault.MemoryStub], [AskRecord], [TaskRecord]) in
            ((try? vault.memoryStubs()) ?? [], (try? vault.asks(from: since)) ?? [], (try? vault.tasks(from: since)) ?? [])
        }.value
        total = stubs.count

        let today = cal.startOfDay(for: now)
        var counts: [Date: Int] = [:]
        for s in stubs { counts[cal.startOfDay(for: s.at), default: 0] += 1 }
        perDay = (0..<30).reversed().compactMap { i in
            cal.date(byAdding: .day, value: -i, to: today).map { ($0, Double(counts[$0] ?? 0)) }
        }
        var byWeekday: [Int: Int] = [:]
        for (d, n) in counts where d >= since { byWeekday[cal.component(.weekday, from: d), default: 0] += n }
        busiestWeekday = byWeekday.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key

        let days = (0..<7).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
        week = days.map { (label: $0.formatted(.dateTime.weekday(.abbreviated).locale(.hi)), value: counts[$0] ?? 0) }
        weekTotal = week.reduce(0) { $0 + $1.value }

        var kinds: [String: Int] = [:]
        for s in stubs {
            switch s.kind {
            case .voice, .screenNarration: kinds[V4.pages("kind.voice"), default: 0] += 1
            case .screenshot: kinds[V4.pages("kind.shot"), default: 0] += 1
            case .text: kinds[V4.pages("kind.text"), default: 0] += 1
            default: kinds[V4.pages("kind.other"), default: 0] += 1
            }
        }
        mix = kinds.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map { ($0.key, $0.value) }

        let live = asks.filter { $0.deletedAt == nil }
        redacted = live.reduce(0) { $0 + $1.redactedCount }
        blocked = live.reduce(0) { $0 + $1.blockedCount }
        tasksDone = tasks.filter { $0.state == .done }.count
        tasksFailed = tasks.filter { $0.state == .failed }.count
        loaded = true
    }
}

/// Insights 页（规格 8.1 / 10：I1–I5）。每张图是 lieflat 四件套（结论标题 / 图例 / 图 / 来源线）+ 可切成表。
struct InsightsPage: View {
    let session: NoteSession
    @State private var model = PageInsightsModel()

    var body: some View {
        let _ = LanguageModel.shared.current
        PageScaffold(session: session, title: V4.menu("insights")) {
            ScrollView {
                VStack(alignment: .leading, spacing: 36) {
                    if model.loaded && model.total == 0 {
                        ShEmpty {
                            ShEmptyHeader {
                                ShEmptyMedia(.icon(.chartNoAxesColumn))
                                ShEmptyTitle(V4.pages("insights.empty.t"))
                                ShEmptyDescription(V4.pages("insights.empty.d"))
                            }
                        }
                        .frame(maxWidth: .infinity).padding(.top, 48)
                    } else if model.loaded {
                        cards
                    } else {
                        ShSkeleton(width: 200, height: 20).opacity(0.4)
                    }
                }
                .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 12).padding(.bottom, 56)
            }
            .scrollIndicators(.hidden)
        }
        .task(id: session.entries.count) { await model.load(session) }
    }

    @ViewBuilder private var cards: some View {
        weekCard
        busiestCard
        mixCard
        redactionCard
        if model.tasksDone + model.tasksFailed > 0 { tasksCard }
    }

    // I2：这周留下了几样
    private var weekCard: some View {
        ChartWithTable(
            title: V4.pages("insights.week", model.weekTotal), subtitle: nil,
            source: V4.pages("insights.source.phone"), index: 0
        ) {
            HiRungBars(rows: model.week, unit: MemoryPage.unit(for: model.week.map(\.value).max() ?? 1))
        } table: {
            ShTable(columns: [ShTableColumn(title: V4.pages("table.day")), ShTableColumn(title: V4.pages("table.notes"), alignment: .trailing, mono: true)]) {
                ForEach(Array(model.week.enumerated()), id: \.offset) { _, r in ShTableRow([r.label, "\(r.value)"]) }
            }
        }
    }

    // I1：30 天的起伏
    private var busiestCard: some View {
        ChartWithTable(
            title: busiestTitle, subtitle: nil,
            source: V4.pages("insights.source.30"), index: 1
        ) {
            HiHairlineLine(points: model.perDay, highlightWeekday: model.busiestWeekday)
        } table: {
            ShTable(columns: [ShTableColumn(title: V4.pages("table.day")), ShTableColumn(title: V4.pages("table.notes"), alignment: .trailing, mono: true)]) {
                ForEach(Array(model.perDay.suffix(7).reversed().enumerated()), id: \.offset) { _, p in
                    ShTableRow([PageFormat.dayShort(p.0), "\(Int(p.1))"])
                }
            }
        }
    }

    private var busiestTitle: String {
        guard let wd = model.busiestWeekday else { return V4.pages("insights.quiet") }
        let cal = session.calendar
        // 取一个落在该星期几的日期来格式化名称（随 App 内语言）。
        let day = model.perDay.map(\.0).first { cal.component(.weekday, from: $0) == wd } ?? session.now
        var name = day.formatted(.dateTime.weekday(.wide).locale(.hi))
        if LanguageModel.shared.current == .en { name += "s" }
        return V4.pages("insights.busiest", name)
    }

    // I3：留下的东西，什么占多数
    private var mixCard: some View {
        let total = max(1, model.mix.reduce(0) { $0 + $1.1 })
        let top = model.mix.first
        let pct = top.map { Int((Double($0.1) / Double(total) * 100).rounded()) } ?? 0
        let kind = (top?.0 ?? "").lowercased()
        return ChartWithTable(
            title: V4.pages("insights.mix", pct, kind),
            subtitle: model.mix.map(\.0).joined(separator: " · "),
            source: V4.pages("insights.source.phone"), index: 2
        ) {
            HiDotWaffle(parts: model.mix)
        } table: {
            ShTable(columns: [ShTableColumn(title: V4.pages("table.kind")), ShTableColumn(title: V4.pages("table.notes"), alignment: .trailing, mono: true)]) {
                ForEach(Array(model.mix.enumerated()), id: \.offset) { _, r in ShTableRow([r.0, "\(r.1)"]) }
            }
        }
    }

    // I4：被替换的细节（只有数量；映射表从不入库）
    private var redactionCard: some View {
        let n = model.redacted + model.blocked
        return ChartWithTable(
            title: n == 0 ? V4.pages("insights.redacted.none") : V4.pages("insights.redacted", n),
            subtitle: nil, source: V4.pages("insights.source.redacted"), index: 3
        ) {
            HiRungBars(rows: [(V4.pages("redact.replaced"), model.redacted), (V4.pages("redact.blocked"), model.blocked)], unit: 1)
        } table: {
            ShTable(columns: [ShTableColumn(title: V4.pages("table.kind")), ShTableColumn(title: V4.pages("table.notes"), alignment: .trailing, mono: true)]) {
                ShTableRow([V4.pages("redact.replaced"), "\(model.redacted)"])
                ShTableRow([V4.pages("redact.blocked"), "\(model.blocked)"])
            }
        }
    }

    // I5：完成与失败
    private var tasksCard: some View {
        ChartWithTable(
            title: V4.pages("insights.tasks", model.tasksDone, model.tasksFailed), subtitle: nil,
            source: V4.pages("insights.source.30"), index: 4
        ) {
            HiRungBars(rows: [(V4.pages("task.done"), model.tasksDone), (V4.pages("task.failed"), model.tasksFailed)], unit: 1)
        } table: {
            ShTable(columns: [ShTableColumn(title: V4.pages("table.kind")), ShTableColumn(title: V4.pages("table.notes"), alignment: .trailing, mono: true)]) {
                ShTableRow([V4.pages("task.done"), "\(model.tasksDone)"])
                ShTableRow([V4.pages("task.failed"), "\(model.tasksFailed)"])
            }
        }
    }
}
