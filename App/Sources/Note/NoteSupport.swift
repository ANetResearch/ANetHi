import HiCore
import HiDesign
import ImageIO
import SwiftUI
import UIKit

// MARK: - 本地化（String Catalog 表 "Note"；源码写英文，译文在 App/Resources/Note.xcstrings）

/// 取 Note 表内文案。带参数的用 `nF`（键里写 `%lld` / `%@`）。
func nL(_ key: String.LocalizationValue, comment: StaticString = "") -> String {
    String(localized: key, table: "Note", bundle: .main.hi, locale: .hi, comment: comment)
}

/// 带格式参数：键为带 `%lld` / `%@` 的英文原文（字面量，不做字符串插值，便于 xcstrings 对键）。
func nF(_ key: String.LocalizationValue, _ args: CVarArg...) -> String {
    String(format: String(localized: key, table: "Note", bundle: .main.hi, locale: .hi), locale: .hi, arguments: args)
}

// MARK: - 模型 → HiDesign 映射

extension SourceIcon {
    var lucide: LucideIcon {
        switch self {
        case .mic: .mic
        case .image: .image
        case .link: .link
        case .clipboard: .clipboard
        case .camera: .camera
        case .share: .share2
        case .monitorPlay: .monitorPlay
        case .bot: .bot
        case .penLine: .penLine
        case .file: .fileText
        case .search: .search
        case .settings: .settings
        case .shield: .shieldCheck
        case .lock: .lock
        }
    }
}

extension StampKind {
    var hi: HiStampKind {
        switch self {
        case .saved: .saved
        case .done: .done
        case .waiting: .waiting
        case .allowed: .allowed
        case .denied: .denied
        case .queued: .queued
        case .draft: .draft
        case .running: .running
        case .live: .live
        case .retry: .retry
        case .notSaved: .notSaved
        case .failed: .failed
        case .expired: .expired
        case .dup: .dup
        case .local: .local
        }
    }
}

// MARK: - 日分段

/// 一日：折线 + 其下的行。`LazyVStack(pinnedViews: .sectionHeaders)` 以日为 section（§9.5）。
struct DaySection: Identifiable {
    var id: String
    var day: DayBreak?
    var rows: [StreamEntry]

    static func build(_ entries: [StreamEntry]) -> [DaySection] {
        var out: [DaySection] = []
        for e in entries {
            if case .dayBreak(let d) = e {
                out.append(DaySection(id: d.id, day: d, rows: []))
            } else {
                if out.isEmpty { out.append(DaySection(id: "day_none", day: nil, rows: [])) }
                out[out.count - 1].rows.append(e)
            }
        }
        return out
    }
}

// MARK: - 文案生成

enum NoteFormat {
    static func zh() -> Bool { LanguageModel.shared.current == .zhHans }

    /// 折叠日摘要 `3 语音 4 截图`（来自 SQL 聚合的计数）。
    static func daySummary(_ c: DayCounts) -> String? {
        var parts: [String] = []
        if c.voice > 0 { parts.append(nF("%lld voice", c.voice)) }
        if c.shot + c.photo > 0 { parts.append(nF("%lld shots", c.shot + c.photo)) }
        if c.link > 0 { parts.append(nF("%lld links", c.link)) }
        if c.ask > 0 { parts.append(nF("%lld asks", c.ask)) }
        if c.task > 0 { parts.append(nF("%lld tasks", c.task)) }
        return parts.isEmpty ? nil : parts.prefix(2).joined(separator: " ")
    }

    /// DAY NOTE 正文：`7 条 · 待办 1 · 未完成任务 0`（确定性本机计数）。
    static func dayNote(_ n: DayNoteCounts) -> String {
        nF("%lld items · %lld waiting · %lld open tasks", n.entries, n.pending, n.unfinishedTasks)
    }

    static func weekday(_ d: Date) -> String { d.formatted(.dateTime.weekday(.wide)) }

    static func duration(_ t: TimeInterval?) -> String? {
        guard let t else { return nil }
        let s = max(0, Int(t.rounded()))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
    }

    static func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

    /// `11-27 语音 · 会议`
    static func citationTitle(_ c: CitationModel) -> String {
        var parts: [String] = []
        if let at = c.at { parts.append(at.formatted(.dateTime.month(.twoDigits).day(.twoDigits))) }
        if let k = c.kind {
            switch k {
            case .voice: parts.append(nL("Voice"))
            case .screenshot: parts.append(nL("Shot"))
            case .photo: parts.append(nL("Photo"))
            case .link: parts.append(nL("Link"))
            case .text: parts.append(nL("Text"))
            case .file: parts.append(nL("File"))
            case .screenNarration: parts.append(nL("Show & Tell"))
            case .agentResult: parts.append(nL("Result"))
            }
        }
        let head = parts.joined(separator: " ")
        return c.title.isEmpty ? head : head + " · " + c.title
    }

    /// `NOV 24 – 30`
    static func rangeText(_ a: Date?, _ b: Date?) -> String {
        guard let a, let b else { return nL("All time") }
        let cal = Calendar.current
        let f: (Date) -> String = { d in
            zh() ? d.formatted(.dateTime.month(.defaultDigits).day()) : d.formatted(.dateTime.month(.abbreviated).day()).uppercased()
        }
        if cal.isDate(a, inSameDayAs: b) { return f(a) }
        if cal.isDate(a, equalTo: b, toGranularity: .month) && !zh() {
            return f(a) + " – " + String(cal.component(.day, from: b))
        }
        return f(a) + " – " + f(b)
    }

    static func modelName(_ raw: String) -> String? {
        let r = raw.lowercased()
        if r.isEmpty { return nil }
        if r.contains("deepseek") { return "DeepSeek" }
        return raw
    }

    /// 本机规则：文本里有命令动词时才出现 `交给 Agent` chip（§5.4）。
    static func looksLikeCommand(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard t.count >= 2 else { return false }
        for p in ["发", "约", "订", "提醒", "整理", "帮我", "安排", "预约", "转发", "回复", "通知"] where t.hasPrefix(p) || t.contains("，" + p) || t.contains("," + p) || t.contains("把") && t.contains(p) { return true }
        for p in ["send ", "book ", "remind ", "schedule ", "draft ", "email ", "reply ", "arrange ", "forward ", "order "] where t.hasPrefix(p) || t.contains(" " + p) { return true }
        return false
    }

    /// 问句里的时间词 → 可编辑时间范围。
    static func parseRange(_ q: String, now: Date = Date(), calendar cal: Calendar = .current) -> ClosedRange<Date>? {
        let t = q.lowercased()
        let startToday = cal.startOfDay(for: now)
        func endOf(_ d: Date) -> Date { cal.date(byAdding: .day, value: 1, to: d)!.addingTimeInterval(-1) }
        if t.contains("今天") || t.contains("today") { return startToday...endOf(startToday) }
        if t.contains("昨天") || t.contains("yesterday") {
            let y = cal.date(byAdding: .day, value: -1, to: startToday)!
            return y...endOf(y)
        }
        if t.contains("上周") || t.contains("last week") {
            var iv = cal.dateInterval(of: .weekOfYear, for: now)!
            iv = DateInterval(start: cal.date(byAdding: .day, value: -7, to: iv.start)!, duration: iv.duration)
            return iv.start...iv.end.addingTimeInterval(-1)
        }
        if t.contains("本周") || t.contains("这周") || t.contains("this week") {
            let iv = cal.dateInterval(of: .weekOfYear, for: now)!
            return iv.start...iv.end.addingTimeInterval(-1)
        }
        if t.contains("上个月") || t.contains("上月") || t.contains("last month") {
            let m = cal.dateInterval(of: .month, for: cal.date(byAdding: .month, value: -1, to: now)!)!
            return m.start...m.end.addingTimeInterval(-1)
        }
        return nil
    }
}

// MARK: - 缩略图（ImageIO 降采样 + NSCache ≤64MB，§9.5）

final class ThumbCache: @unchecked Sendable {
    static let shared = ThumbCache()
    private let cache = NSCache<NSString, UIImage>()
    init() { cache.totalCostLimit = 64 * 1024 * 1024 }

    func cached(_ key: String) -> UIImage? { cache.object(forKey: key as NSString) }

    func load(url: URL, maxPixel: CGFloat) async -> UIImage? {
        let key = "\(url.path)#\(Int(maxPixel))"
        if let hit = cache.object(forKey: key as NSString) { return hit }
        let img: UIImage? = await Task.detached(priority: .utility) {
            guard !Task.isCancelled,
                  let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
            return UIImage(cgImage: cg)
        }.value
        if let img { cache.setObject(img, forKey: key as NSString, cost: Int(img.size.width * img.size.height * img.scale * img.scale * 4)) }
        return img
    }
}

/// 缩略图：有文件则降采样加载，否则占位（用既有 token 画几条线，仅在素材缺失/加载中出现）。
struct NoteThumb: View {
    @Environment(NoteViewModel.self) private var vm
    @Environment(\.displayScale) private var scale
    let path: String?
    let seed: String
    var side: CGFloat = 56
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ThumbPlaceholder(seed: seed)
            }
        }
        .frame(width: side, height: side)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.sh.border, lineWidth: 1) }
        .task(id: path) {
            guard let path else { return }
            let url = vm.store.vault.filesDirectory.appendingPathComponent(path)
            if let hit = ThumbCache.shared.cached("\(url.path)#\(Int(side * scale))") { image = hit; return }
            image = await ThumbCache.shared.load(url: url, maxPixel: side * max(scale, 3))
        }
        .accessibilityHidden(true)
    }
}

struct ThumbPlaceholder: View {
    let seed: String
    var body: some View {
        let h = stableHash(seed)
        ZStack(alignment: .topLeading) {
            Color.sh.muted
            VStack(alignment: .leading, spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(Color.sh.border).frame(width: 18 + CGFloat(h % 20), height: 4)
                RoundedRectangle(cornerRadius: 2).fill(Color.sh.border).frame(width: 30, height: 4)
                RoundedRectangle(cornerRadius: 2).fill(Color.sh.border).frame(width: 14 + CGFloat((h >> 3) % 16), height: 4)
                RoundedRectangle(cornerRadius: 2).fill(Color.sh.border.opacity(0.7)).frame(width: 36, height: 12)
            }
            .padding(8)
        }
    }
}

/// 稳定的假波形（已完成语音；没有真实采样时按 id 生成）。
func noteWaveform(seed: String, count: Int = 40) -> [Float] {
    var s = UInt64(truncatingIfNeeded: stableHash(seed)) | 1
    return (0..<count).map { i in
        s = s &* 6364136223846793005 &+ 1442695040888963407
        let r = Float((s >> 33) & 0xFF) / 255
        return 0.2 + 0.6 * abs(sin(Float(i) * 0.5)) * (0.4 + 0.6 * r)
    }
}

/// 进程间稳定的哈希（Swift 的 hashValue 每次启动不同；占位缩略图/波形需要稳定）。
func stableHash(_ s: String) -> Int {
    var h: UInt64 = 5381
    for b in s.utf8 { h = (h &* 33) &+ UInt64(b) }
    return Int(truncatingIfNeeded: h & 0x7FFF_FFFF_FFFF)
}
