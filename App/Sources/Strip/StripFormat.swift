import Foundation
import HiCore

/// Strip / 标签页用的日期与文案格式化。日期一律 `.locale(.hi)`（语言跟随 App 内选择，地区跟随系统，§10.1）。
enum StripFormat {
    static func day(_ d: Date) -> String {
        d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(.hi))
    }
    static func dayShort(_ d: Date) -> String {
        d.formatted(.dateTime.day().month(.abbreviated).locale(.hi))
    }
    static func month(_ d: Date) -> String {
        d.formatted(.dateTime.month(.wide).year().locale(.hi))
    }
    static func relative(_ d: Date, now: Date) -> String {
        d.formatted(.relative(presentation: .named, unitsStyle: .wide).locale(.hi))
    }

    /// `From 24 to 30 Nov.` / `On 12 Nov.`
    static func rangeCaption(_ r: ClosedRange<Date>, calendar: Calendar) -> String {
        if calendar.isDate(r.lowerBound, inSameDayAs: r.upperBound) {
            return V3.format("memory.range.on", .strip, dayShort(r.lowerBound))
        }
        let a = r.lowerBound, b = r.upperBound
        // 同月：`24` 到 `30 Nov`；跨月 / 整月：两端都带月份
        let sameMonth = calendar.isDate(a, equalTo: b, toGranularity: .month)
        let from = sameMonth ? a.formatted(.dateTime.day().locale(.hi)) : dayShort(a)
        return V3.format("memory.range.from", .strip, from, dayShort(b))
    }

    static func kindName(_ k: MemoryQuery.Kind) -> String { V3.strip("memory.kind." + k.rawValue) }

    /// 任务 caption 里的信任简称（0…3）。
    static func trustShort(_ level: Int) -> String { V3.strip("trust.s\(min(3, max(0, level)))") }
}
