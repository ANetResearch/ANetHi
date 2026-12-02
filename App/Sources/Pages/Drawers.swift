import HiCore
import HiDesign
import Observation
import SwiftUI

// MARK: - Calendar Drawer（规格 8.1：`ShDrawer(.6)` + `ShCalendar`；有笔记的日子 4 pt 点；选日 → Memory 滚到那天）

struct CalendarDrawer: View {
    let session: NoteSession
    @State private var model = PageMemoryModel()
    @State private var selection: Date?

    init(session: NoteSession) {
        self.session = session
        _selection = State(initialValue: session.now)
    }

    private var marked: Set<DateComponents> {
        Set(model.index.days.keys.map { session.calendar.dateComponents([.year, .month, .day], from: $0) })
    }

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(spacing: 0) {
            ShDrawerHeader { ShDrawerTitle(V4.menu("calendar")) }
            ShCalendar(selection: $selection, markedDays: marked, calendar: session.calendar)
                .padding(.horizontal, HomeMetrics.contentInset)
            Spacer(minLength: 0)
        }
        .task { await model.load(session) }
        .onChange(of: selection) { _, d in
            guard let d else { return }
            let day = session.calendar.startOfDay(for: d)
            guard model.index.days[day] != nil else { Haptics.select(); return }      // 没有笔记的日子：不动
            Haptics.tap()
            session.menu.dismissDrawer { session.navigate(.memory(day: day)) }
        }
    }
}

// MARK: - Search Drawer（`ShDrawer(.95)` + `ShCommand`；最后一行永远是 Ask Hi）

@MainActor @Observable
final class PageSearchModel {
    var hits: [MemoryHit] = []
    var searching = false
    var settled = false

    func run(_ text: String, session: NoteSession) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { hits = []; searching = false; settled = false; return }
        let q = MemoryQuery.parse(trimmed, now: session.now, calendar: session.calendar)
        searching = true
        var found: [MemoryHit]
        if !q.terms.isEmpty {
            found = await session.search(q.terms, range: q.range, limit: 60)
        } else if q.isSearch {
            // 只有日期 / 类型词：没有关键词可走 FTS，取范围内最近的记忆
            let vault = session.store.vault
            let upper = q.range?.upperBound, lower = q.range?.lowerBound
            let items = await Task.detached { () -> [MemoryItem] in
                let rows = (try? vault.recent(limit: 3000, before: upper.map { $0.addingTimeInterval(1) })) ?? []
                return rows.filter { lower == nil || $0.capturedAt >= lower! }
            }.value
            found = items.map { MemoryHit(id: $0.id, at: $0.capturedAt, kind: $0.kind, text: $0.userText ?? $0.title ?? $0.contentText ?? "") }
        } else {
            found = await session.search(trimmed, limit: 60)
        }
        if !q.kinds.isEmpty {
            let allowed = Set(q.kinds.map { (k: MemoryQuery.Kind) -> MemoryItem.Kind in
                switch k { case .voice: .voice; case .shot: .screenshot; case .link: .link }
            })
            found = found.filter { allowed.contains($0.kind) }
        }
        guard !Task.isCancelled else { return }
        hits = Array(found.prefix(60))
        searching = false
        settled = true
    }
}

struct SearchDrawer: View {
    let session: NoteSession
    @State private var query: String
    @State private var model = PageSearchModel()

    init(session: NoteSession, initialQuery: String) {
        self.session = session
        _query = State(initialValue: initialQuery)
    }

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let _ = LanguageModel.shared.current
        let cal = session.calendar
        let byDay = Dictionary(grouping: model.hits) { cal.startOfDay(for: $0.at) }
        ShCommand(query: $query, placeholder: V4.pages("search.placeholder")) {
            ForEach(byDay.keys.sorted(by: >), id: \.self) { day in
                ShCommandGroup(heading: PageFormat.dayLabel(day, now: session.now, calendar: cal)) {
                    ForEach(byDay[day] ?? []) { h in
                        ShCommandItem(icon: PageFormat.kindIcon(h.kind), title: h.text.isEmpty ? PageFormat.kindName(h.kind) : String(h.text.prefix(80)).replacingOccurrences(of: "\n", with: " "),
                                      trailing: PageFormat.time(h.at)) { open(h) }
                    }
                }
            }
            if model.settled && model.hits.isEmpty { ShCommandEmpty(V4.pages("search.empty")) }
            if !trimmed.isEmpty {
                ShCommandSeparator()
                ShCommandItem(icon: .quote, title: V4.pages("search.ask", trimmed)) { ask(trimmed) }
            }
        }
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(120))          // 去抖
            guard !Task.isCancelled else { return }
            await model.run(query, session: session)
        }
        .onChange(of: model.hits.count) { _, n in
            if n > 0 { AccessibilityNotification.Announcement(V4.pages("search.results", n)).post() }
        }
    }

    /// 选中结果：关抽屉 → 去 Memory → 展开那一天 → 打开 Peek。
    private func open(_ h: MemoryHit) {
        let menu = session.menu
        menu.dismissDrawer {
            if menu.destination != .memory { menu.go(.memory) }
            menu.memoryDay = h.at
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                menu.present(.peek(h.id))
            }
        }
    }

    /// Ask instead：关抽屉 → 回首页 → 当作 Ask 发出（`.ask` 路由由 HomeStage 消费）。
    private func ask(_ q: String) {
        let menu = session.menu
        menu.dismissDrawer {
            if menu.destination != .home { menu.go(.home) }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                session.navigate(.ask(q))
            }
        }
    }
}

// MARK: - Pair Drawer（`ShDrawer(.6)` + `ShInputOTP`；错误抖动 + `ShFieldError`）

/// 配对。真正的握手（ANet 网络）还不存在，所以：Release 里提交只会诚实地说「配对还没开放，任务先留在这台手机上」；
/// DEBUG 里 `123456` 走演示客户端，别的码走「无效」分支（抖动 + 错误文案），供截图与测试。
struct PairDrawer: View {
    let session: NoteSession
    @State private var code = ""
    @State private var invalid = false
    @State private var soon = false
    @State private var busy = false

    static let length = 6

    init(session: NoteSession) {
        self.session = session
        #if DEBUG
        if DebugScenes.launch.scene == "pair-error-shake" { _code = State(initialValue: "000000"); _invalid = State(initialValue: true) }
        #endif
    }

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(spacing: 0) {
            ShDrawerHeader {
                ShDrawerTitle(V4.pages("pair.title"))
                ShDrawerDescription(V4.pages("pair.desc"))
            }
            VStack(alignment: .leading, spacing: 12) {
                ShInputOTP(value: $code, length: Self.length, isInvalid: invalid)
                    .onChange(of: code) { _, _ in invalid = false; soon = false }
                if invalid { ShFieldError(V4.pages("pair.invalid")) }
                if soon {
                    ShAlert(V4.pages("pair.soon.t"), message: V4.pages("pair.soon.d"), icon: .info)
                }
            }
            .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 8)
            Spacer(minLength: 0)
            ShDrawerFooter {
                ShButton(V4.menu("pair"), variant: .default, loading: busy) { submit() }
                    .disabled(code.count < Self.length)
            }
        }
    }

    private func submit() {
        guard code.count == Self.length, !busy else { return }
        #if DEBUG
        if code == "123456" {
            busy = true
            Task {
                if let hub = session.hub { hub.setClient(DemoANetClient(vault: session.store.vault, script: CommandStrings.demoScript)) }
                session.debugPaired = true
                busy = false
                session.menu.dismissDrawer()
                session.model.toaster.show(V4.pages("pair.ok", "Mac mini"), kind: .success)
            }
            return
        }
        invalid = true
        #else
        soon = true
        Haptics.tap()
        #endif
    }
}

// MARK: - Licences Drawer（P1：`ShTable` 两列；lieflat 只是风格参考）

struct LicencesDrawer: View {
    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(spacing: 0) {
            ShDrawerHeader { ShDrawerTitle(V4.pages("about.licences")) }
            ScrollView {
                ShTable(caption: V4.pages("lic.source"), columns: [ShTableColumn(title: V4.pages("lic.col.notice")), ShTableColumn(title: V4.pages("lic.col.licence"), alignment: .trailing)]) {
                    ShTableRow(["Lucide", "ISC"])
                    ShTableRow(["Geist", "SIL OFL 1.1"])
                    ShTableRow(["shadcn/ui", "MIT"])
                    ShTableRow(["morphicons", "MIT"])
                    ShTableRow(["transitions.dev", V4.pages("lic.params")])
                    ShTableRow(["lieflat-charts", V4.pages("lic.style") + " · PolyForm NC 1.0.0"])
                }
                .padding(.horizontal, HomeMetrics.contentInset).padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
    }
}
