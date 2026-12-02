import Foundation

/// 无模型时的规则标题（R3：时间线上没有"未命名"）。有 LLM 时由 HiLLM 覆盖为更好的标题。
public enum Titler {
    public static func title(for item: MemoryItem) -> String {
        if let t = firstLine(item.userText) { return t }
        if let u = item.url, let host = URL(string: u)?.host {
            if let t = firstLine(item.contentText) { return t }
            return host + (URL(string: u)?.path.isEmpty == false ? URL(string: u)!.path : "")
        }
        if let t = firstLine(item.contentText) { return t }
        switch item.kind {
        case .voice: return String(localized: "Voice", bundle: Bundle.module.hi, locale: .hi, comment: "Default title of a voice memory")
        case .screenshot: return String(localized: "Screenshot", bundle: Bundle.module.hi, locale: .hi, comment: "Default title of a screenshot memory")
        case .screenNarration: return String(localized: "Screen narration", bundle: Bundle.module.hi, locale: .hi, comment: "Default title of a screen recording with narration")
        case .photo: return String(localized: "Photo", bundle: Bundle.module.hi, locale: .hi, comment: "Default title of a photo memory")
        case .file: return item.assets.first.map { ($0.path as NSString).lastPathComponent } ?? String(localized: "File", bundle: Bundle.module.hi, locale: .hi, comment: "Default title of a file memory")
        case .link: return String(localized: "Link", bundle: Bundle.module.hi, locale: .hi, comment: "Default title of a link memory")
        case .text: return String(localized: "Text", bundle: Bundle.module.hi, locale: .hi, comment: "Default title of a text memory")
        case .agentResult: return String(localized: "Agent result", bundle: Bundle.module.hi, locale: .hi, comment: "Default title of a result returned by an Agent")
        }
    }

    public static func firstLine(_ s: String?, max: Int = 40) -> String? {
        guard let s else { return nil }
        let line = s.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        guard let line else { return nil }
        return line.count > max ? String(line.prefix(max)) + "…" : line
    }
}
