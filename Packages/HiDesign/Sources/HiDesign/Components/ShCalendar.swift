import HiCore
import SwiftUI

/// shadcn Calendar：月网格。单元 44 × 44（视觉 36）、选中 `primary`、今天 `accent`、非本月 `mutedForeground`/50 %、
/// 有笔记的日子在数字下 4 pt 点（lieflat L17 mini）。月份左右滑动在 `menuPanExclusion()` 内。
public struct ShCalendar: View {
    @Binding var selection: Date?
    let markedDays: Set<DateComponents>
    let onMonth: (Date) -> Void
    @State private var month: Date
    var calendar: Calendar

    public init(selection: Binding<Date?>, markedDays: Set<DateComponents> = [], calendar: Calendar = .autoupdatingCurrent, onMonth: @escaping (Date) -> Void = { _ in }) {
        self._selection = selection; self.markedDays = markedDays; self.onMonth = onMonth
        var c = calendar; c.locale = .hi
        self.calendar = c
        self._month = State(initialValue: c.dateInterval(of: .month, for: selection.wrappedValue ?? Date())?.start ?? Date())
    }

    public var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(month.formatted(.dateTime.month(.wide).year().locale(.hi))).hiType(.body, strong: true).foregroundStyle(Color.sh.foreground)
                    .contentTransition(.opacity)
                Spacer()
                ShButton(icon: .chevronLeft, variant: .ghost, size: .iconSm) { shift(-1) }.accessibilityLabel(adjacentLabel(-1))
                ShButton(icon: .chevronRight, variant: .ghost, size: .iconSm) { shift(1) }.accessibilityLabel(adjacentLabel(1))
            }
            .padding(.horizontal, 4)
            let cols = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
            LazyVGrid(columns: cols, spacing: 0) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, s in
                    Text(verbatim: s).hiType(.caption, script: .of(s)).foregroundStyle(Color.sh.mutedForeground).frame(height: 28)
                }
                ForEach(days(), id: \.self) { d in cell(d) }
            }
            .menuPanExclusion()
            .gesture(DragGesture(minimumDistance: 24).onEnded { v in
                if abs(v.translation.width) > abs(v.translation.height) * 1.5 { shift(v.translation.width < 0 ? 1 : -1) }
            })
        }
    }

    /// `DateComponents` 带 calendar / timeZone 字段，直接 `contains` 会因这些字段不同而失配：统一成 yyyymmdd 整数键。
    static func key(_ c: DateComponents) -> Int { (c.year ?? 0) * 10_000 + (c.month ?? 0) * 100 + (c.day ?? 0) }
    private var markedKeys: Set<Int> { Set(markedDays.map(Self.key)) }

    private var weekdaySymbols: [String] {
        let s = calendar.veryShortStandaloneWeekdaySymbols
        let f = calendar.firstWeekday - 1
        return Array(s[f...] + s[..<f])
    }

    private func days() -> [Date] {
        guard let iv = calendar.dateInterval(of: .month, for: month) else { return [] }
        let first = iv.start
        let lead = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        let start = calendar.date(byAdding: .day, value: -lead, to: first) ?? first
        return (0..<42).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    @ViewBuilder private func cell(_ d: Date) -> some View {
        let inMonth = calendar.isDate(d, equalTo: month, toGranularity: .month)
        let sel = selection.map { calendar.isDate($0, inSameDayAs: d) } ?? false
        let today = calendar.isDateInToday(d)
        let comps = calendar.dateComponents([.year, .month, .day], from: d)
        let marked = markedKeys.contains(Self.key(comps))
        Button {
            Haptics.select()
            selection = d
        } label: {
            VStack(spacing: 2) {
                Text(verbatim: "\(calendar.component(.day, from: d))").hiType(.callout, script: .latin).monospacedDigit()
                    .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                    .foregroundStyle(sel ? Color.sh.primaryForeground : (inMonth ? Color.sh.foreground : Color.sh.mutedForeground.opacity(0.5)))
                Circle().fill(marked ? (sel ? Color.sh.primaryForeground : Color.sh.foreground) : .clear).frame(width: 4, height: 4)
            }
            .frame(width: 36, height: 36)
            .background(sel ? Color.sh.primary : (today ? Color.sh.accent : .clear), in: RoundedRectangle(cornerRadius: ShRadius.md, style: .continuous))
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(d.formatted(.dateTime.day().month(.wide).year().locale(.hi)) + (marked ? "·" : ""))
        .accessibilityAddTraits(sel ? .isSelected : [])
    }

    private func adjacentLabel(_ n: Int) -> String {
        (calendar.date(byAdding: .month, value: n, to: month) ?? month).formatted(.dateTime.month(.wide).year().locale(.hi))
    }

    private func shift(_ n: Int) {
        guard let m = calendar.date(byAdding: .month, value: n, to: month) else { return }
        Motion.animate(Motion.td.smoothOut(Motion.td.fast)) { month = m }
        onMonth(m)
    }
}
