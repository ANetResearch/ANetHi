import HiCore
import HiDesign
import Observation
import SwiftUI

/// Memory 页的数据（索引 + 查询结果）。索引来自 `Vault.memoryStubs()`（只读时间戳，不解 JSON），在后台线程汇总。
@MainActor @Observable
final class MemoryModel {
    var index: MemoryIndex = .empty
    var indexLoaded = false
    var hits: [MemoryHit] = []
    var query = MemoryQuery(terms: "", range: nil, kinds: [], isQuestion: false, raw: "")
    var isSearching = false
    /// 最近一次查询耗时（毫秒；验收「5000 条 <= 300 ms」）。
    var lastMillis = 0

    func loadIndex(_ session: NoteSession) async {
        let vault = session.store.vault
        let cal = session.calendar
        let dates = await Task.detached { ((try? vault.memoryStubs()) ?? []).map(\.at) }.value
        index = MemoryIndex.build(dates: dates, calendar: cal)
        indexLoaded = true
    }

    func run(_ text: String, session: NoteSession) async {
        let q = MemoryQuery.parse(text, now: session.now, calendar: session.calendar)
        query = q
        guard q.isSearch else { hits = []; isSearching = false; return }
        isSearching = true
        let t0 = ContinuousClock.now
        var found: [MemoryHit]
        if !q.terms.isEmpty {
            found = await session.search(q.terms, range: q.range, limit: 60)
        } else {
            // 只有日期 / 类型词：没有关键词可走 FTS，取范围内最近的记忆
            let vault = session.store.vault
            let upper = q.range?.upperBound
            let lower = q.range?.lowerBound
            let items = await Task.detached { () -> [MemoryItem] in
                let rows = (try? vault.recent(limit: 3000, before: upper.map { $0.addingTimeInterval(1) })) ?? []
                return rows.filter { lower == nil || $0.capturedAt >= lower! }
            }.value
            found = items.map { MemoryHit(id: $0.id, at: $0.capturedAt, kind: $0.kind, text: $0.userText ?? $0.title ?? $0.contentText ?? "") }
        }
        if !q.kinds.isEmpty {
            let allowed = Set(q.kinds.map(Self.kind))
            found = found.filter { allowed.contains($0.kind) }
        }
        guard !Task.isCancelled else { return }
        hits = Array(found.prefix(60))
        isSearching = false
        let d = ContinuousClock.now - t0
        lastMillis = Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000)
    }

    static func kind(_ k: MemoryQuery.Kind) -> MemoryItem.Kind {
        switch k { case .voice: .voice; case .shot: .screenshot; case .link: .link }
    }
}

/// Memory 页内容（§6.4）：搜索框 + 月份索引 / 查询结果 / 月视图。**唯一的查找入口。**
struct MemoryTab: View {
    let session: NoteSession
    @State private var model = MemoryModel()
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var dts

    private var shell: ShellState { session.shell }

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(alignment: .leading, spacing: 0) {
            if let month = shell.memoryMonth {
                monthDetail(month)
            } else {
                field
                if shell.memoryQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                    monthsIndex
                } else {
                    results
                }
            }
        }
        .task { await model.loadIndex(session) }
        .task(id: shell.memoryQuery) {
            let text = shell.memoryQuery
            if text.trimmingCharacters(in: .whitespaces).isEmpty { model.hits = []; model.query = MemoryQuery.parse("", now: session.now, calendar: session.calendar); return }
            try? await Task.sleep(for: .milliseconds(120))        // 去抖
            guard !Task.isCancelled else { return }
            await model.run(text, session: session)
        }
        .sheet(isPresented: Binding(get: { shell.showDatePicker }, set: { shell.showDatePicker = $0 })) { DatePickSheet(session: session, index: model.index) }
    }

    // MARK: 搜索框

    private var field: some View {
        VStack(alignment: .leading, spacing: 0) {
            HairlineRule()
            HStack(spacing: 8) {
                TextField("", text: Binding(get: { shell.memoryQuery }, set: { shell.memoryQuery = $0 }),
                          prompt: Text(verbatim: V3.strip("memory.search")).foregroundStyle(Color.sh.mutedForeground))
                    .conversationFont(.composer)
                    .foregroundStyle(Color.sh.foreground)
                    .focused($focused)
                    .submitLabel(.search)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: 56)
                    .accessibilityLabel(V3.strip("a11y.memory.field"))
                if !shell.memoryQuery.isEmpty {
                    Button { shell.memoryQuery = "" } label: {
                        Icon(.x, size: 18).foregroundStyle(Color.sh.mutedForeground).frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(V3.strip("memory.clear"))
                }
            }
            HairlineRule()
        }
        .padding(.bottom, 8)
    }

    // MARK: 月份索引

    private var monthsIndex: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.index.months.isEmpty {
                if model.indexLoaded {
                    Text(verbatim: V3.strip("memory.empty")).conversationText(.hi).padding(.top, 16)
                }
            } else {
                ForEach(model.index.months) { m in
                    SentenceRow(StripFormat.month(m.start), value: m.count.formatted(.number.locale(.hi))) {
                        withAnimation(Motion.smoothOut(Motion.fast)) { shell.memoryMonth = m.start }
                    }
                }
            }
            TextAction(V3.strip("memory.pick"), underlined: true) { shell.showDatePicker = true }
                .padding(.top, 20)
        }
    }

    // MARK: 月视图

    @ViewBuilder private func monthDetail(_ month: Date) -> some View {
        let days = model.index.days(in: month, calendar: session.calendar)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(days) { d in
                SentenceRow("\(StripFormat.day(d.start)) · \(V3.format("memory.things", .strip, d.count))") {
                    session.shell.backToNote()
                    session.jumpToDay(d.start)
                }
            }
        }
    }

    // MARK: 结果

    private var results: some View {
        let q = model.query
        return VStack(alignment: .leading, spacing: 0) {
            if let r = q.range {
                Text(verbatim: StripFormat.rangeCaption(r, calendar: session.calendar)).conversationText(.caption).padding(.vertical, 8)
            }
            if !q.kinds.isEmpty {
                HStack(spacing: 12) {
                    Text(verbatim: V3.format("memory.showing", .strip, q.kinds.map(StripFormat.kindName).joined(separator: ", "))).conversationText(.caption)
                    TextAction(V3.strip("memory.clear"), secondary: true, underlined: false) { shell.memoryQuery = q.terms + (q.range == nil ? "" : "") }
                }
            }
            if q.isQuestion && !q.raw.isEmpty { askInstead.padding(.top, 4) }
            if model.hits.isEmpty && !model.isSearching && q.isSearch {
                Text(verbatim: V3.format("memory.none", .strip, q.raw)).conversationText(.hi).padding(.top, 12).padding(.bottom, 8)
                if !q.isQuestion { askInstead }
            }
            ForEach(model.hits) { h in
                Button {
                    session.shell.backToNote()
                    session.jump(to: h.id)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: StripFormat.day(h.at)).conversationText(.day)
                        Text(verbatim: h.text.isEmpty ? " " : h.text).conversationText(.hi, ink: 1.0)
                            .lineLimit(3).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityElement(children: .combine)
                HairlineRule()
            }
            if !model.hits.isEmpty {
                Text(verbatim: V3.format("memory.results", .strip, model.hits.count)).conversationText(.caption)
                    .padding(.top, 12).accessibilityHidden(true)
                Button { askInsteadAction() } label: {
                    Text(verbatim: V3.strip("memory.notmeant")).conversationText(.caption).underline().frame(minHeight: 44, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
        }
        .onChange(of: model.hits.count) { _, n in
            if n > 0 { AccessibilityNotification.Announcement(V3.format("memory.results", .strip, n)).post() }
        }
    }

    private var askInstead: some View {
        TextAction(V3.strip("memory.askinstead")) { askInsteadAction() }
    }

    /// 回到便笺，把问题当 Ask 直接发出（§6.4）。
    private func askInsteadAction() {
        let text = shell.memoryQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        session.shell.backToNote()
        shell.memoryQuery = ""
        session.ask(text)
    }
}

/// `Pick a date`：原生图形日历（墨色 tint）。选日 + `Go to this day` 回到便笺该日。
struct DatePickSheet: View {
    let session: NoteSession
    let index: MemoryIndex
    @State private var date: Date
    @Environment(\.dismiss) private var dismiss

    init(session: NoteSession, index: MemoryIndex) {
        self.session = session; self.index = index
        _date = State(initialValue: session.now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(verbatim: V3.strip("memory.pick.title")).conversationText(.heroM)
            DatePicker("", selection: $date, in: ...session.now, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .tint(Color.sh.foreground)
                .environment(\.locale, .hi)
            HStack {
                TextAction(V3.strip("memory.go")) {
                    let d = date
                    dismiss()
                    session.shell.showDatePicker = false
                    session.shell.backToNote()
                    session.jumpToDay(d)
                }
                Spacer()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24).padding(.top, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .conversationPaper()
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .hiLanguage()
    }
}
