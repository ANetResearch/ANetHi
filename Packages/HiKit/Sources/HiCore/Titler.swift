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
        case .voice: return "语音"
        case .screenshot: return "截屏"
        case .screenNarration: return "录屏讲解"
        case .photo: return "照片"
        case .file: return item.assets.first.map { ($0.path as NSString).lastPathComponent } ?? "文件"
        case .link: return "链接"
        case .text: return "文字"
        case .agentResult: return "Agent 结果"
        }
    }

    public static func firstLine(_ s: String?, max: Int = 40) -> String? {
        guard let s else { return nil }
        let line = s.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        guard let line else { return nil }
        return line.count > max ? String(line.prefix(max)) + "…" : line
    }
}
