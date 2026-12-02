import Foundation

/// Memory 页「按月索引」与月视图（§6.4）：从 `Vault.memoryStubs()` 的时间汇总，不读 JSON。
public struct MemoryIndex: Sendable, Equatable {
    public struct Month: Sendable, Equatable, Identifiable {
        public var start: Date
        public var count: Int
        public var id: Date { start }
    }
    public struct Day: Sendable, Equatable, Identifiable {
        public var start: Date
        public var count: Int
        public var id: Date { start }
    }
    /// 新 -> 旧。
    public var months: [Month]
    public var days: [Date: Int]
    public var total: Int

    public static let empty = MemoryIndex(months: [], days: [:], total: 0)

    public static func build(dates: [Date], calendar: Calendar) -> MemoryIndex {
        var days: [Date: Int] = [:]
        var months: [Date: Int] = [:]
        for t in dates {
            let d = calendar.startOfDay(for: t)
            days[d, default: 0] += 1
            if let m = calendar.dateInterval(of: .month, for: d)?.start { months[m, default: 0] += 1 }
        }
        return MemoryIndex(months: months.map { Month(start: $0.key, count: $0.value) }.sorted { $0.start > $1.start }, days: days, total: dates.count)
    }

    /// 某月里有内容的日子（新 -> 旧）。
    public func days(in month: Date, calendar: Calendar) -> [Day] {
        guard let iv = calendar.dateInterval(of: .month, for: month) else { return [] }
        return days.filter { $0.key >= iv.start && $0.key < iv.end }.map { Day(start: $0.key, count: $0.value) }.sorted { $0.start > $1.start }
    }
}
