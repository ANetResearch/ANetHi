import HiCore
import SwiftUI

/// 折线日页眉（§5.2）：虚线横贯 + 居中 mono 日期与条数；兼作 sticky 导航与日历下拉入口。
/// `folded`：较早的日折叠成一行 `NOV 28 · 12 · 3 语音 4 截图 ▸`。虚线在页边线处断开。
public struct HiDayBreak: View {
    @Environment(\.dynamicTypeSize) private var dts
    let date: Date
    let count: Int
    let folded: Bool
    let summary: String?
    let onTap: () -> Void

    public init(date: Date, count: Int, folded: Bool = false, summary: String? = nil, onTap: @escaping () -> Void) {
        self.date = date; self.count = count; self.folded = folded; self.summary = summary; self.onTap = onTap
    }

    private static var zh: Bool { LanguageModel.shared.current == .zhHans }
    /// 日期一律按界面语言格式化（UX v3 §10.3 第 5 条）。
    private static func f(_ date: Date, _ style: Date.FormatStyle) -> String { date.formatted(style.locale(.hi)) }

    /// `TUE 02 DEC` / `周二 12月2日`（展开态）。
    static func longTitle(_ date: Date) -> String {
        if zh {
            return Self.f(date, .dateTime.weekday(.abbreviated)) + " " + Self.f(date, .dateTime.month(.defaultDigits).day())
        }
        let wd = Self.f(date, .dateTime.weekday(.abbreviated)).uppercased().replacingOccurrences(of: ".", with: "")
        let mo = Self.f(date, .dateTime.month(.abbreviated)).uppercased().replacingOccurrences(of: ".", with: "")
        return String(format: "%@ %02d %@", wd, Calendar.current.component(.day, from: date), mo)
    }

    /// `NOV 28` / `11月28日`（折叠态）。
    static func shortTitle(_ date: Date) -> String {
        if zh { return Self.f(date, .dateTime.month(.defaultDigits).day()) }
        let mo = Self.f(date, .dateTime.month(.abbreviated)).uppercased().replacingOccurrences(of: ".", with: "")
        return "\(mo) \(Calendar.current.component(.day, from: date))"
    }

    private var countText: String { hiL("\(count) items") }

    /// 整条走 stamp 角色（大写 mono）：日期墨色，条数/摘要 muted。
    private var titleText: Text {
        let muted = Color.sh.mutedForeground, ink = folded ? muted : Color.sh.foreground
        let head = Text(folded ? Self.shortTitle(date) : Self.longTitle(date)).foregroundColor(ink)
        let rest = ([countText] + (folded ? [summary].compactMap { $0 } : [])).joined(separator: " · ")
        return head + Text(" · ").foregroundColor(muted) + Text(Self.zh ? rest : rest.uppercased()).foregroundColor(muted)
    }

    private var spoken: String {
        Self.f(date, .dateTime.weekday(.wide).month(.wide).day()) + ", " + countText
            + (summary.map { ", " + $0 } ?? "")
    }

    public var body: some View {
        Button(action: onTap) {
            HStack(spacing: 0) {
                if dts.isAccessibilitySize {
                    Color.clear.frame(width: HiNote.gutter, height: 1)
                } else {
                    // 16 留白 + 到页边线(x=54)的虚线短桩 + 6pt 断口：折线在页边线处断开。
                    Color.clear.frame(width: HiNote.gutter, height: 1)
                    HiDashedLine().frame(width: HiNote.ruleX - HiNote.gutter)
                    Color.clear.frame(width: HiNote.contentX - HiNote.ruleX, height: 1)
                }
                HiDashedLine().frame(maxWidth: .infinity, minHeight: 1)
                HStack(spacing: 4) {
                    titleText.hi(.stamp)
                        .lineLimit(dts.isAccessibilitySize ? 3 : 1)
                        .multilineTextAlignment(.center)
                    Icon(folded ? .chevronRight : .chevronDown, size: 10).foregroundStyle(Color.sh.mutedForeground)
                }
                .padding(.horizontal, 8)
                .layoutPriority(1)
                HiDashedLine().frame(maxWidth: .infinity, minHeight: 1)
                Color.clear.frame(width: HiNote.gutter, height: 1)
            }
            .padding(.vertical, 6)
            .frame(minHeight: 32)
            .background(Color.sh.background)           // sticky 时遮住下方滚动内容
            .hiHitArea(vertical: 6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isHeader)
        .accessibilityHint(folded ? hiL("Expands this day") : hiL("Opens the calendar"))
    }
}
