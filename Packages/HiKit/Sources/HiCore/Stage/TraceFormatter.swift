import Foundation

/// Trace 文案规则（规格 4.3）。WP2 拥有。
public enum TraceFormatter {
    public static let maxGraphemes = 48
    public static let coalesceWindow: TimeInterval = 8

    /// 正文预算（规格 4.5 表：`Kept: <t28>`、`You asked: <q36>`、`Queued: <t30>`、`Done: <t30>`、`Couldn't finish: <t24>`）。
    public enum Budget: Int, Sendable { case kept = 28, asked = 36, task = 30, failed = 24 }

    /// 截断到 `limit` 个字素簇 + 「…」（按 `Character`，所以 CJK / 组合字符不被劈开）。换行折成空格。
    public static func truncate(_ s: String, limit: Int = maxGraphemes) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .newlines).filter { !$0.isEmpty }.joined(separator: " ")
        guard t.count > limit else { return t }
        return String(t.prefix(limit)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// 带动词的一行 Trace 文案：`key` 是 V4Home 表里的 `trace.*`，`body` 先按预算截断再作为 `{t}` / `{q}` 参数。
    public static func sentence(_ key: String, body: String, budget: Budget) -> V4Sentence {
        // A kept report or agent note is Markdown ("# Kangguan Technology ..."): the receipt names it in plain words, never raw markup.
        .home(key, .text(truncate(MarkdownPlain.hasMarkup(body) ? MarkdownPlain.line(body) : body, limit: budget.rawValue)))
    }

    /// 同种回执 8 秒内合并（`Kept 3 notes`）。只合并「Kept」类；返回合并后的 Trace，或 nil（不可合并，调用方用 `new` 替换）。
    public static func coalesce(previous: TraceItem, new: TraceItem) -> TraceItem? {
        guard previous.glyph == new.glyph, isKept(previous), isKept(new),
              new.at.timeIntervalSince(previous.at) <= coalesceWindow, new.at >= previous.at else { return nil }
        let n = previous.count + new.count
        let ids = (previous.mergedIDs.isEmpty ? [previous.id] : previous.mergedIDs) + (new.mergedIDs.isEmpty ? [new.id] : new.mergedIDs)
        var out = new
        out.count = n; out.mergedIDs = ids
        out.text = new.glyph == .screenshot ? .home("trace.kept.shots", .int(n)) : .home("trace.kept.n", .int(n))
        return out
    }

    static func isKept(_ t: TraceItem) -> Bool { t.text.key?.hasPrefix("trace.kept") == true }
}
