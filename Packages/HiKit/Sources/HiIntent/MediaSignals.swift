import Foundation

// 公开 API（规格 §7）：
//   MediaSignals            一个附件（图片 / 视频）的离线信号：OCR 文字 + 场景词（<= 3）。缓存在附件上，发送时只读。
//   SceneMapper             Vision `ClassifyImageRequest` 的标签 -> §4 的场景词表（固定查表），再叠加 OCR 启发式：
//                           code（>= 3 行带代码标点）、error（error / exception / failed / 错误 / 失败 / 异常 / traceback）、
//                           chat（>= 3 行短句带时间或名字：消息截图）、receipt（>= 2 行价格 + 合计类词）。
//   MediaOCR                OCR 行的整理：空白折叠、按行去重（视频关键帧合并）、近似重复帧的判定。
// 纯函数、可测；Vision / AVFoundation 在 App 侧（`MediaAnalyzer`），这里不依赖它们。

public struct MediaSignals: Sendable, Equatable {
    /// 去重后的 OCR 文字（行用换行连接；序列化时 DecisionSerializer 再规范化与截断）。
    public var ocr: String
    public var scene: [SceneKind]
    /// 分析了几帧（图片 1，视频 <= 6）。
    public var frames: Int
    /// Barcode / QR payloads read on the device (round 6, photo question): a link to open, or a code to keep.
    public var codes: [String]
    /// How many faces Vision found: a count only. Faces are never identified, compared or stored.
    public var faces: Int
    /// Vision found the outline of a document (paper, a receipt, a page) in a photo.
    public var document: Bool

    public init(ocr: String = "", scene: [SceneKind] = [], frames: Int = 1, codes: [String] = [], faces: Int = 0, document: Bool = false) {
        self.ocr = ocr
        self.scene = scene
        self.frames = frames
        self.codes = codes
        self.faces = faces
        self.document = document
    }

    public static let empty = MediaSignals(ocr: "", scene: [], frames: 0)
    public var isEmpty: Bool { ocr.isEmpty && scene.isEmpty && codes.isEmpty }
}

public enum MediaOCR {
    /// 视频关键帧的时间点（秒）：第一帧、最后一帧、其间均匀分布，至多 `maxFrames`（规格 §7：6）。时长 <= 0 只取第一帧；很短的视频帧数更少。
    public static func keyframeTimes(duration: Double, maxFrames: Int = 6) -> [Double] {
        guard duration.isFinite, duration > 0.05, maxFrames > 1 else { return [0] }
        let n = min(maxFrames, max(2, Int(duration.rounded(.up))))
        let last = max(0, duration - 0.05)
        return (0..<n).map { i in n == 1 ? 0 : last * Double(i) / Double(n - 1) }
    }

    /// 一行文字：空白折叠、首尾去空白。
    public static func cleanLine(_ s: String) -> String {
        s.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\u{00A0}" || $0 == "\u{3000}" }).joined(separator: " ")
    }

    public static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { cleanLine(String($0)) }.filter { !$0.isEmpty }
    }

    /// 多段 OCR（图片 / 关键帧）合并：按行去重，保留首次出现的顺序。
    public static func join(_ parts: [String]) -> String {
        var seen = Set<String>()
        var out: [String] = []
        for part in parts {
            for l in lines(part) {
                let key = l.lowercased()
                if seen.insert(key).inserted { out.append(l) }
            }
        }
        return out.joined(separator: "\n")
    }

    /// 与已留下的某一帧几乎一样（行集合重合 >= 90%，或都没有字）-> 视为重复帧。
    public static func isNearDuplicate(_ a: String, of b: String) -> Bool {
        let la = Set(lines(a).map { $0.lowercased() }), lb = Set(lines(b).map { $0.lowercased() })
        if la.isEmpty && lb.isEmpty { return true }
        if la.isEmpty || lb.isEmpty { return false }
        let inter = Double(la.intersection(lb).count)
        return inter / Double(min(la.count, lb.count)) >= 0.9 && inter / Double(max(la.count, lb.count)) >= 0.6
    }

    /// 关键帧的 OCR 文字：跳过与前面某一帧近似重复的，剩下的按行合并。
    public static func dedupeFrames(_ frames: [String]) -> [String] {
        var kept: [String] = []
        for f in frames where !kept.contains(where: { isNearDuplicate(f, of: $0) }) { kept.append(f) }
        return kept
    }
}

public enum SceneMapper {
    /// 视频 / 图片最终最多这么多个场景词（同 DecisionSerializer.sceneLimit）。
    public static let limit = DecisionSerializer.sceneLimit
    /// 分类置信度下限：低于它不看。
    public static let minConfidence: Double = 0.25

    /// Apple 图像分类词表（英文标识符）的固定映射。按子串匹配，先匹配到的场景优先；一个标识符只归一个场景。
    static let table: [(SceneKind, [String])] = [
        (.receipt, ["receipt", "invoice", "bill", "ticket"]),
        (.document, ["document", "text", "paper", "handwriting", "whiteboard", "blackboard", "book", "menu", "newspaper", "magazine", "poster", "sign", "letter", "form", "page", "screenshot", "slide", "presentation"]),
        (.person, ["people", "person", "adult", "child", "baby", "face", "portrait", "selfie", "crowd", "man", "woman", "boy", "girl", "toddler", "teen"]),
        (.food, ["food", "meal", "dish", "fruit", "vegetable", "dessert", "cake", "drink", "beverage", "coffee", "tea", "pizza", "salad", "noodle", "sushi", "bread", "snack", "seafood", "meat", "breakfast", "lunch", "dinner"]),
        (.place, ["outdoor", "landscape", "building", "city", "street", "mountain", "beach", "sky", "river", "lake", "forest", "park", "road", "bridge", "skyline", "architecture", "structure", "garden", "sea", "ocean", "sunset", "field", "tower", "station", "airport", "room", "interior", "indoor"]),
        (.product, ["product", "bottle", "electronics", "device", "clothing", "furniture", "shoe", "bag", "watch", "toy", "gadget", "appliance", "package", "box", "tool", "cosmetic", "jewelry", "phone", "laptop", "computer", "camera", "headphone", "vehicle", "car", "bicycle"]),
    ]

    /// 一个分类标识符 -> 场景。没有命中 nil。
    public static func scene(forLabel label: String) -> SceneKind? {
        let l = label.lowercased()
        for (scene, words) in table where words.contains(where: { l.contains($0) }) { return scene }
        return nil
    }

    /// 分类结果（按置信度高到低或任意序）-> 场景词（按置信度，去重）。
    public static func scenes(fromLabels labels: [(identifier: String, confidence: Double)]) -> [SceneKind] {
        var out: [SceneKind] = []
        for (id, c) in labels.sorted(by: { $0.confidence > $1.confidence }) where c >= minConfidence {
            if let s = scene(forLabel: id), !out.contains(s) { out.append(s) }
        }
        return out
    }

    // MARK: OCR 启发式

    private static let codeChars: Set<Character> = ["{", "}", ";", "(", ")", "=", "[", "]", "<", ">", "#", "\\", "_", "$", "|", "&"]
    private static let codeWords = ["func ", "def ", "import ", "return ", "class ", "var ", "let ", "const ", "function", "public ", "private ", "println", "console.", "=>", "::", "->", "#include", "self.", "this."]
    private static let errorWords = ["error", "exception", "failed", "failure", "traceback", "fatal", "stack trace", "segmentation fault", "cannot ", "could not", "undefined", "denied",
                                     "错误", "失败", "异常", "崩溃", "无法", "出错", "报错"]
    private static let totalWords = ["total", "subtotal", "tax", "amount due", "change due", "合计", "小计", "实付", "应付", "总计", "金额", "发票", "找零", "订单"]

    /// `code`：>= 3 行带代码标点（或关键字）。
    public static func looksLikeCode(_ lines: [String]) -> Bool {
        lines.filter { l in
            l.filter { codeChars.contains($0) }.count >= 2 || codeWords.contains { l.contains($0) }
        }.count >= 3
    }

    public static func looksLikeError(_ text: String) -> Bool {
        let l = text.lowercased()
        return errorWords.contains { l.contains($0) }
    }

    /// `chat`：>= 3 行短句，其中有时间（10:32 / 下午 3:05）或「名字：」式前缀。
    public static func looksLikeChat(_ lines: [String]) -> Bool {
        let short = lines.filter { $0.unicodeScalars.count <= 40 }
        guard short.count >= 3 else { return false }
        let timeRx = #"^\s*(上午|下午|晚上|早上|昨天|今天|am|pm)?\s*\d{1,2}[:：]\d{2}(\s*(am|pm))?\s*$|\b\d{1,2}[:：]\d{2}\b"#
        let timed = short.filter { $0.range(of: timeRx, options: [.regularExpression, .caseInsensitive]) != nil }.count
        let named = short.filter { l in
            guard let i = l.firstIndex(where: { $0 == ":" || $0 == "：" }) else { return false }
            let n = l.distance(from: l.startIndex, to: i)
            return n >= 1 && n <= 12 && l.index(after: i) < l.endIndex
        }.count
        return timed >= 2 || named >= 3
    }

    public static func looksLikeReceipt(_ lines: [String], _ text: String) -> Bool {
        let l = text.lowercased()
        guard totalWords.contains(where: { l.contains($0) }) else { return false }
        let priced = lines.filter { $0.range(of: #"[¥￥$€£]\s?\d|\d+[.,]\d{2}\b"#, options: .regularExpression) != nil }.count
        return priced >= 2
    }

    /// OCR 启发式给出的场景词（优先级：error > code > receipt > chat；正文多时补 document）。
    public static func heuristics(ocr: String) -> [SceneKind] {
        let ls = MediaOCR.lines(ocr)
        guard !ls.isEmpty else { return [] }
        var out: [SceneKind] = []
        if looksLikeError(ocr) { out.append(.error) }
        if looksLikeCode(ls) { out.append(.code) }
        if looksLikeReceipt(ls, ocr) { out.append(.receipt) }
        if looksLikeChat(ls) { out.append(.chat) }
        if out.isEmpty, ls.count >= 6 { out.append(.document) }
        return out
    }

    /// 分类标签 + OCR 启发式 -> 至多 3 个场景词。启发式（更具体）排在前面；没有任何信号返回空（调用方可用 `.other`）。
    public static func scenes(labels: [(identifier: String, confidence: Double)], ocr: String) -> [SceneKind] {
        var out = heuristics(ocr: ocr)
        for s in scenes(fromLabels: labels) where !out.contains(s) { out.append(s) }
        return Array(out.prefix(limit))
    }

    /// 多个附件 / 关键帧的场景词合并：按出现顺序去重，至多 3 个。
    public static func merge(_ lists: [[SceneKind]]) -> [SceneKind] {
        var out: [SceneKind] = []
        for l in lists { for s in l where !out.contains(s) { out.append(s) } }
        return Array(out.prefix(limit))
    }
}
