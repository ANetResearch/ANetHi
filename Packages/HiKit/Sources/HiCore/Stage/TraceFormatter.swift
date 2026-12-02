import Foundation

/// Trace 文案规则（规格 4.3）。WP2 拥有并补测试；WP0 冻结签名并给出最小实现。
public enum TraceFormatter {
    public static let maxGraphemes = 48
    public static let coalesceWindow: TimeInterval = 8

    /// 截断到 `limit` 个字素簇 + 「…」（按 `Character`，所以 CJK / 组合字符不被劈开）。
    public static func truncate(_ s: String, limit: Int = maxGraphemes) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        guard t.count > limit else { return t }
        return String(t.prefix(limit)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// 同种回执 8 秒内合并（`Kept 3 notes`）。返回合并后的 Trace，或 nil（不可合并，调用方用 `new` 替换）。
    public static func coalesce(previous: TraceItem, new: TraceItem) -> TraceItem? {
        guard previous.glyph == new.glyph, new.at.timeIntervalSince(previous.at) <= coalesceWindow, new.at >= previous.at else { return nil }
        let n = previous.count + new.count
        let ids = (previous.mergedIDs.isEmpty ? [previous.id] : previous.mergedIDs) + (new.mergedIDs.isEmpty ? [new.id] : new.mergedIDs)
        var out = new
        out.count = n; out.mergedIDs = ids
        if new.glyph == .screenshot { out.text = .home("trace.kept.shots", .int(n)) }
        else { out.text = .home("trace.kept.n", .int(n)) }
        return out
    }
}
