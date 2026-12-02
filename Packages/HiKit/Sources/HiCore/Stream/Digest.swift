import Foundation

/// UX v3 §4.4：14 天之前的历史按周折成一行摘要（确定性，从标题生成，不用云）。纯函数，可单测。
public struct WeekDigest: Identifiable, Equatable, Sendable {
    /// `digest_yyyy-MM-dd`（周起始日）。
    public var id: String
    public var weekStart: Date
    /// 最多 3 个代表性标题（钉住的优先，其余按时间顺序）。
    public var titles: [String]
    /// 本周截图 / 照片张数（不逐条列标题）。
    public var pictures: Int
    public var entryCount: Int
    public init(id: String, weekStart: Date, titles: [String], pictures: Int, entryCount: Int) {
        self.id = id; self.weekStart = weekStart; self.titles = titles; self.pictures = pictures; self.entryCount = entryCount
    }
}

/// 一段连续的流：近期原样，旧周折叠成摘要（`entries` 是该周的全部条，展开时按原样呈现）。
public enum DigestPart: Equatable, Sendable {
    case recent(StreamEntry)
    case week(WeekDigest, entries: [StreamEntry])
}

public enum DigestBuilder {
    /// 之内保持逐条（含今天）。
    public static let recentDays = 14
    public static let maxTitles = 3
    public static let titleLimit = 32

    public static func weekStart(_ d: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: d)?.start ?? calendar.startOfDay(for: d)
    }

    public static func weekID(_ start: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: start)
        return String(format: "digest_%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// 把升序的条切成「旧周摘要」+「近期原样」。`dayBreak`（v3 里只作日标记）跟随所在周，不单独计数。
    public static func split(_ entries: [StreamEntry], now: Date, calendar: Calendar) -> [DigestPart] {
        let today = calendar.startOfDay(for: now)
        let cutoff = calendar.date(byAdding: .day, value: -recentDays, to: today) ?? today
        var parts: [DigestPart] = []
        var bucket: [StreamEntry] = []
        var bucketStart: Date?
        func flush() {
            guard let s = bucketStart, !bucket.isEmpty else { bucket = []; bucketStart = nil; return }
            if let d = digest(for: bucket, weekStart: s, calendar: calendar) { parts.append(.week(d, entries: bucket)) }
            else { parts.append(contentsOf: bucket.map(DigestPart.recent)) }
            bucket = []; bucketStart = nil
        }
        for e in entries {
            if e.at >= cutoff { flush(); parts.append(.recent(e)); continue }
            let ws = weekStart(e.at, calendar: calendar)
            if let b = bucketStart, b != ws { flush() }
            bucketStart = ws
            bucket.append(e)
        }
        flush()
        return parts
    }

    /// 没有任何可摘要的条（只有日标记 / 系统条）时返回 nil。
    public static func digest(for entries: [StreamEntry], weekStart: Date, calendar: Calendar) -> WeekDigest? {
        var titled: [(pinned: Bool, text: String)] = []
        var pictures = 0, n = 0
        for e in entries {
            switch e {
            case .line(let l):
                n += 1; titled.append((l.pinned, clip(l.text)))
            case .slip(let s):
                switch s.kind {
                case .shot, .photo: n += 1; pictures += 1
                case .voice, .ask, .link, .showAndTell, .file, .taskDraft, .task, .result:
                    n += 1
                    if let t = s.title ?? s.body, !t.isEmpty { titled.append((s.pinned, clip(t))) }
                default: break
                }
            case .summary(let s): n += 1; pictures += s.count
            default: break
            }
        }
        guard n > 0 else { return nil }
        var seen = Set<String>()
        let unique = titled.filter { !$0.text.isEmpty && seen.insert($0.text).inserted }
        let picked = Array((unique.filter(\.pinned) + unique.filter { !$0.pinned }).prefix(maxTitles))
        // 保持时间顺序。
        let order = Dictionary(uniqueKeysWithValues: unique.enumerated().map { ($1.text, $0) })
        let titles = picked.sorted { (order[$0.text] ?? 0) < (order[$1.text] ?? 0) }.map(\.text)
        return WeekDigest(id: weekID(weekStart, calendar: calendar), weekStart: weekStart, titles: titles, pictures: pictures, entryCount: n)
    }

    static func clip(_ s: String) -> String {
        let one = s.split(whereSeparator: \.isNewline).first.map(String.init) ?? s
        let t = one.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count > titleLimit ? String(t.prefix(titleLimit)) + "…" : t
    }
}
