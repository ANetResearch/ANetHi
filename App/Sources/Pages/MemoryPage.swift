import HiCore
import HiDesign
import SwiftUI
import UIKit

/// Memory 页（规格 8.1）：搜索入口、一张 Rung Bars 总览、按天分组的手风琴（今天展开；最近 14 天按天，更早按月）。
/// 行点按 → Peek 抽屉；长按或 More → Copy / Share / Forget。The Notes segment of the Memory tab (ia-spec 3.7): Search is pushed,
/// the calendar is a drawer, 日期定位走 `.memory(day:)` 路由。
struct MemoryPage: View {
    let session: NoteSession
    @State private var model = PageMemoryModel()
    @State private var open: Set<String> = []
    @State private var forgetting: MemoryItem?
    @Environment(\.hiPageChrome) private var chrome

    private var cal: Calendar { session.calendar }

    var body: some View {
        let _ = LanguageModel.shared.current
        PageScaffold(session: session, title: V4.menu("memory")) {
            ShButton(icon: .calendarDays, variant: .ghost, size: .iconSm) { session.menu.present(.calendar) }
                .accessibilityLabel(V4.menu("calendar"))
        } content: {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        // In the Memory tab the header has Search (3.1, 3.7): one way to search, not two.
                        if chrome == .pushed { searchField }
                        if model.loaded && model.index.total == 0 {
                            emptyState
                        } else if model.loaded {
                            summary
                            groups
                        } else {
                            skeleton
                        }
                    }
                    .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 8).padding(.bottom, 48)
                }
                .scrollIndicators(.hidden)
                .onChange(of: session.menu.memoryDay, initial: true) { _, day in reveal(day, proxy: proxy) }
                .onChange(of: model.loaded) { _, _ in reveal(session.menu.memoryDay, proxy: proxy) }
            }
        }
        .task(id: session.entries.count) { await model.load(session); openDefault() }
        .shAlertDialog(
            isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
            title: V4.pages("forget.q"), description: V4.pages("forget.d"), cancel: V4.pages("common.cancel"),
            action: ShAlertAction(V4.pages("forget"), role: .destructive) { confirmForget() })
    }

    // MARK: 搜索入口（只读输入组；点按打开 Search Drawer）

    private var searchField: some View {
        ShButton(variant: .outline, size: .lg, fill: true, action: { session.menu.openSearch() }) {
            HStack(spacing: 8) {
                Icon(.search, size: 16).foregroundStyle(Color.sh.mutedForeground)
                Text(V4.pages("memory.search")).hiType(.callout).foregroundStyle(Color.sh.mutedForeground)
                Spacer(minLength: 0)
            }
        }
        .accessibilityLabel(V4.pages("memory.search"))
    }

    // MARK: 总览（M1）

    private var summary: some View {
        let ordered = model.kindCounts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.rawValue < $1.key.rawValue }
        let rows = ordered.prefix(6).map { (label: PageFormat.kindName($0.key), value: $0.value) }
        let unit = Self.unit(for: rows.map(\.value).max() ?? 1)
        return ChartWithTable(
            title: V4.pages("memory.summary", model.index.total, model.thisWeek),
            subtitle: rows.map(\.label).joined(separator: " · "),
            source: V4.pages("memory.source", PageFormat.time(model.updatedAt ?? session.now))
        ) {
            HiRungBars(rows: rows, unit: unit)
        } table: {
            ShTable(columns: [ShTableColumn(title: V4.pages("table.kind")), ShTableColumn(title: V4.pages("table.notes"), alignment: .trailing, mono: true)]) {
                ForEach(rows, id: \.label) { ShTableRow([$0.label, "\($0.value)"]) }
            }
        }
    }

    /// 一级 = N 条笔记：取让最长一行不超过 ~20 级的最小「整」数（规格示例 10）。
    static func unit(for maxValue: Int) -> Int {
        for u in [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000] where (maxValue + u - 1) / u <= 20 { return u }
        return 1000
    }

    // MARK: 分组（最近 14 天按天；更早按月）

    private struct Grouping {
        var recent: [(day: Date, count: Int)] = []
        var months: [(start: Date, count: Int, days: [(day: Date, count: Int)])] = []
    }

    private func grouping() -> Grouping {
        let today = cal.startOfDay(for: session.now)
        let cutoff = cal.date(byAdding: .day, value: -13, to: today) ?? today
        var g = Grouping()
        let all = model.index.days.sorted { $0.key > $1.key }
        g.recent = all.filter { $0.key >= cutoff }.map { ($0.key, $0.value) }
        var byMonth: [Date: [(day: Date, count: Int)]] = [:]
        for (d, n) in all where d < cutoff {
            let m = cal.dateInterval(of: .month, for: d)?.start ?? d
            byMonth[m, default: []].append((d, n))
        }
        g.months = byMonth.map { (start: $0.key, count: $0.value.reduce(0) { $0 + $1.count }, days: $0.value.sorted { $0.day > $1.day }) }
            .sorted { $0.start > $1.start }
        return g
    }

    @ViewBuilder private var groups: some View {
        let g = grouping()
        ShAccordion(openIDs: $open) {
            ForEach(g.recent, id: \.day) { d in
                ShAccordionItem(id: Self.dayID(d.day)) {
                    dayTrigger(PageFormat.dayLabel(d.day, now: session.now, calendar: cal), d.count, primary: cal.isDate(d.day, inSameDayAs: session.now))
                } content: { dayRows(d.day, count: d.count) }
                .id(Self.dayID(d.day))
            }
            ForEach(g.months, id: \.start) { m in
                ShAccordionItem(id: Self.monthID(m.start)) {
                    monthTrigger(PageFormat.monthLabel(m.start), m.count)
                } content: {
                    ShAccordion(openIDs: $open) {
                        ForEach(m.days, id: \.day) { d in
                            ShAccordionItem(id: Self.dayID(d.day)) {
                                dayTrigger(PageFormat.dayLabel(d.day, now: session.now, calendar: cal), d.count, primary: false)
                            } content: { dayRows(d.day, count: d.count) }
                            .id(Self.dayID(d.day))
                        }
                    }
                    .padding(.leading, 8)
                }
                .id(Self.monthID(m.start))
            }
        }
    }

    private func dayTrigger(_ label: String, _ count: Int, primary: Bool) -> some View {
        HStack(spacing: 8) {
            Text(label).hiType(.caption, strong: true, script: .of(label)).foregroundStyle(primary ? Color.sh.foreground : Color.sh.mutedForeground)
            Text(count.formatted(.number.locale(.hi))).hiType(.meta).monospacedDigit().foregroundStyle(Color.sh.mutedForeground)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func monthTrigger(_ label: String, _ count: Int) -> some View {
        HStack(spacing: 8) {
            Text(label).hiType(.caption, strong: true, script: .of(label)).foregroundStyle(Color.sh.mutedForeground)
            Text(count.formatted(.number.locale(.hi))).hiType(.meta).monospacedDigit().foregroundStyle(Color.sh.mutedForeground)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func dayRows(_ day: Date, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let rows = model.items[day] {
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, m in
                    MemoryRow(item: m, duration: model.durations[m.id], session: session, autoOpen: i == 0 && day == model.index.days.keys.max(), onForget: { forgetting = m })
                }
            } else {
                ForEach(0..<min(count, 3), id: \.self) { _ in ShSkeleton(height: 36).padding(.vertical, 4) }
            }
        }
        .padding(.bottom, 12)
        .task { await model.loadDay(day, session: session) }
    }

    // MARK: 空 / 载入

    private var emptyState: some View {
        VStack(spacing: 24) {
            VStack(spacing: 10) {
                ForEach([0.62, 0.44, 0.28], id: \.self) { w in
                    HStack { ShSkeleton(height: 10).frame(maxWidth: .infinity).scaleEffect(x: w, anchor: .leading); Spacer(minLength: 0) }
                }
            }
            .opacity(0.4).accessibilityHidden(true)
            ShEmpty {
                ShEmptyHeader {
                    ShEmptyMedia(.icon(.bookOpenText))
                    ShEmptyTitle(V4.pages("memory.empty.t"))
                    ShEmptyDescription(V4.pages("memory.empty.d"))
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: 12) {
            ShSkeleton(width: 220, height: 20)
            ShSkeleton(height: 10)
            ShSkeleton(height: 10).padding(.trailing, 80)
            ShSkeleton(height: 10).padding(.trailing, 160)
        }
        .opacity(0.4)
    }

    // MARK: 展开 / 定位

    static func dayID(_ d: Date) -> String { "d\(Int(d.timeIntervalSince1970))" }
    static func monthID(_ d: Date) -> String { "m\(Int(d.timeIntervalSince1970))" }

    /// 第一次载入：展开最近有内容的那天（通常是今天）。
    private func openDefault() {
        guard open.isEmpty, session.menu.memoryDay == nil, let latest = model.index.days.keys.max() else { return }
        open.insert(Self.dayID(latest))
    }

    /// `.memory(day:)` / 日历 / 搜索结果：展开那一天（更早的先展开所在月）并滚到。
    private func reveal(_ day: Date?, proxy: ScrollViewProxy) {
        guard let day, model.loaded else { return }
        let d = cal.startOfDay(for: day)
        let today = cal.startOfDay(for: session.now)
        let cutoff = cal.date(byAdding: .day, value: -13, to: today) ?? today
        if d < cutoff, let m = cal.dateInterval(of: .month, for: d)?.start { open.insert(Self.monthID(m)) }
        open.insert(Self.dayID(d))
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation(Motion.td.smoothOut(Motion.td.slow)) { proxy.scrollTo(Self.dayID(d), anchor: .top) }
            session.menu.memoryDay = nil
        }
    }

    // MARK: 忘记

    private func confirmForget() {
        guard let m = forgetting else { return }
        forgetting = nil
        let day = cal.startOfDay(for: m.capturedAt)
        session.delete(m.id)
        model.invalidate(day)
        Task {
            await model.load(session)
            await model.loadDay(day, session: session)
        }
        session.model.toaster.show(V4.pages("toast.forgotten"), action: (V4.pages("common.undo"), {
            session.undoDelete(m.id)
            Task { @MainActor in
                model.invalidate(day)
                await model.load(session)
                await model.loadDay(day, session: session)
            }
        }))
    }
}

// MARK: - 一行记忆

private struct MemoryRow: View {
    let item: MemoryItem
    let duration: TimeInterval?
    let session: NoteSession
    let autoOpen: Bool
    let onForget: () -> Void
    @State private var menu = false

    private var text: String {
        let t = [item.userText, item.contentText, item.title].compactMap { $0 }.first { !$0.isEmpty } ?? ""
        // The agent's words are Markdown: copied and shared as text (the owner's own words stay exactly as written).
        return item.userText == nil && (item.entry == .agent || item.kind == .agentResult) ? MarkdownPlain.text(t) : t
    }
    private func copy() {
        UIPasteboard.general.string = text
        Haptics.tap()
        session.model.toaster.show(V4.pages("toast.copied"))
    }

    var body: some View {
        HStack(spacing: 0) {
            ShItem(variant: .default, size: .xs, action: { session.menu.present(.peek(item.id)) }) {
                ShItemMedia(.icon(PageFormat.kindIcon(item.kind)))
                ShItemContent { ShItemTitle(PageFormat.rowTitle(item, duration: duration)) }
                ShItemActions {
                    Text(PageFormat.time(item.capturedAt)).hiType(.caption).monospacedDigit().foregroundStyle(Color.sh.mutedForeground)
                }
            }
            // The long-press menu is also one tap away (ia-spec 3.7: no gesture is the only way to an action).
            ShButton(icon: .ellipsis, variant: .ghost, size: .iconSm) { menu = true }
                .accessibilityLabel(V4.shell("nav.more"))
        }
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in menu = true })
        .shDropdownMenu(isPresented: $menu) {
            ShDropdownMenuItem(icon: .copy, title: V4.pages("copy")) { copy() }
            ShDropdownMenuItem(icon: .share, title: V4.pages("share")) { PageShare.present(text) }
            ShDropdownMenuSeparator()
            ShDropdownMenuItem(icon: .trash, title: V4.pages("forget"), role: .destructive) { onForget() }
        }
        .task {
            #if DEBUG
            if autoOpen, DebugScenes.launch.scene == "memory-row-menu" { try? await Task.sleep(for: .milliseconds(900)); menu = true }
            #endif
        }
        .accessibilityAction(named: Text(V4.pages("copy"))) { copy() }
        .accessibilityAction(named: Text(V4.pages("share"))) { PageShare.present(text) }
        .accessibilityAction(named: Text(V4.pages("forget"))) { onForget() }
    }
}
