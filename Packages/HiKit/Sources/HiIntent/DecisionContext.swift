import Foundation

// 公开 API（规格 §4）：
//   DecisionContext            判别的输入；Codable，JSON 键与 Python 训练端完全一致（via, stage, stage_age, last, last_age, agents, att, ocr, scene, link, text）。
//   DecisionContext.body       §4.1 的序列化文本（模型前后缀不在这里，在 jev.json 里）。
//   DecisionContext.attachments(_:)  由 (类型, 数量) 生成规范的 att 数组。
//   DecisionSerializer         规范化 / 截断的纯函数，供 body 与其他调用方复用。
// 缺省值：缺失的键解码为缺省，便于旧数据与手写 fixture。

public struct DecisionContext: Codable, Equatable, Sendable {
    public var via: InputVia
    public var stage: StageKind
    public var stageAge: AgeBucket
    /// 上一次发送的模式；nil = 规格里的 `none`。
    public var last: IntentMode?
    public var lastAge: AgeBucket
    public var agents: AgentAvailability
    /// 条目为 `image`、`screenshot`、`video`、`link`、`file`、`audio`，数量大于 1 时带 `*N`。
    public var att: [String]
    public var ocr: String
    /// 至多 3 个 SceneKind 的原始值。
    public var scene: [String]
    /// `域名 · 标题`。
    public var link: String
    public var text: String

    public init(
        via: InputVia = .typed,
        stage: StageKind = .empty,
        stageAge: AgeBucket = .old,
        last: IntentMode? = nil,
        lastAge: AgeBucket = .old,
        agents: AgentAvailability = .unavailable,
        att: [String] = [],
        ocr: String = "",
        scene: [String] = [],
        link: String = "",
        text: String = ""
    ) {
        self.via = via
        self.stage = stage
        self.stageAge = stageAge
        self.last = last
        self.lastAge = lastAge
        self.agents = agents
        self.att = att
        self.ocr = ocr
        self.scene = scene
        self.link = link
        self.text = text
    }

    enum CodingKeys: String, CodingKey {
        case via, stage, last, agents, att, ocr, scene, link, text
        case stageAge = "stage_age"
        case lastAge = "last_age"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        via = try c.decodeIfPresent(InputVia.self, forKey: .via) ?? .typed
        stage = try c.decodeIfPresent(StageKind.self, forKey: .stage) ?? .empty
        stageAge = try c.decodeIfPresent(AgeBucket.self, forKey: .stageAge) ?? .old
        if let l = try c.decodeIfPresent(String.self, forKey: .last), l != "none" {
            guard let m = IntentMode(rawValue: l) else {
                throw DecodingError.dataCorruptedError(forKey: .last, in: c, debugDescription: "unknown mode \(l)")
            }
            last = m
        } else {
            last = nil
        }
        lastAge = try c.decodeIfPresent(AgeBucket.self, forKey: .lastAge) ?? .old
        agents = try c.decodeIfPresent(AgentAvailability.self, forKey: .agents) ?? .unavailable
        att = try c.decodeIfPresent([String].self, forKey: .att) ?? []
        ocr = try c.decodeIfPresent(String.self, forKey: .ocr) ?? ""
        scene = try c.decodeIfPresent([String].self, forKey: .scene) ?? []
        link = try c.decodeIfPresent(String.self, forKey: .link) ?? ""
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(via, forKey: .via)
        try c.encode(stage, forKey: .stage)
        try c.encode(stageAge, forKey: .stageAge)
        try c.encode(last?.rawValue ?? "none", forKey: .last)
        try c.encode(lastAge, forKey: .lastAge)
        try c.encode(agents, forKey: .agents)
        try c.encode(att, forKey: .att)
        try c.encode(ocr, forKey: .ocr)
        try c.encode(scene, forKey: .scene)
        try c.encode(link, forKey: .link)
        try c.encode(text, forKey: .text)
    }

    /// 规范的 att 数组：按词表顺序，数量 > 1 写成 `kind*N`；数量 <= 0 的类型丢弃。
    public static func attachments(_ counts: [(AttachmentKind, Int)]) -> [String] {
        var merged: [AttachmentKind: Int] = [:]
        for (k, n) in counts where n > 0 { merged[k, default: 0] += n }
        return AttachmentKind.allCases.compactMap { k in
            guard let n = merged[k] else { return nil }
            return n > 1 ? "\(k.rawValue)*\(n)" : k.rawValue
        }
    }

    /// §4.1 序列化。逐字节稳定，由 serialize-golden.jsonl 守护。
    public var body: String { DecisionSerializer.body(for: self) }
}

/// §4.1 的实现。全部按 Unicode 标量（unicodeScalars）计长与截断，不按字素簇，也不依赖 Character 比较。
public enum DecisionSerializer {
    public static let ocrLimit = 160
    public static let linkLimit = 80
    public static let textLimit = 240
    public static let textHead = 180
    public static let textTail = 59
    public static let sceneLimit = 3

    /// 规范化（规格 §4.1 + 规格 §12 的补充决定）：
    /// 1. NFC；2. 去掉首尾的空白（空格、Tab、CR、LF、U+00A0、U+3000）；
    /// 3. `\r\n`、`\r`、`\n` -> ` / `；4. Tab、U+00A0、U+3000 -> 空格；5. 连续空格折叠为一个；
    /// 6. （仅 ocr）`"` -> `'`。
    public static func normalize(_ s: String, replacingQuotes: Bool = false) -> String {
        let scalars = Array(s.precomposedStringWithCanonicalMapping.unicodeScalars)
        func isEdgeSpace(_ u: Unicode.Scalar) -> Bool {
            u == " " || u == "\t" || u == "\r" || u == "\n" || u.value == 0xA0 || u.value == 0x3000
        }
        var start = 0
        var end = scalars.count
        while start < end, isEdgeSpace(scalars[start]) { start += 1 }
        while end > start, isEdgeSpace(scalars[end - 1]) { end -= 1 }

        var out = String.UnicodeScalarView()
        var lastWasSpace = false
        func putSpace() {
            if !lastWasSpace { out.append(" "); lastWasSpace = true }
        }
        func put(_ u: Unicode.Scalar) {
            out.append(u)
            lastWasSpace = false
        }
        var i = start
        while i < end {
            let u = scalars[i]
            if u == "\r" || u == "\n" {
                if u == "\r", i + 1 < end, scalars[i + 1] == "\n" { i += 1 }
                putSpace(); put("/"); putSpace()
            } else if u == " " || u == "\t" || u.value == 0xA0 || u.value == 0x3000 {
                putSpace()
            } else if replacingQuotes, u == "\"" {
                put("'")
            } else {
                put(u)
            }
            i += 1
        }
        return String(out)
    }

    /// 前 n 个标量。
    public static func prefix(_ s: String, scalars n: Int) -> String {
        let a = s.unicodeScalars
        guard a.count > n else { return s }
        var v = String.UnicodeScalarView()
        v.append(contentsOf: a.prefix(n))
        return String(v)
    }

    /// 后 n 个标量。
    public static func suffix(_ s: String, scalars n: Int) -> String {
        let a = s.unicodeScalars
        guard a.count > n else { return s }
        var v = String.UnicodeScalarView()
        v.append(contentsOf: a.suffix(n))
        return String(v)
    }

    public static func scalarCount(_ s: String) -> Int { s.unicodeScalars.count }

    /// text：规范化后若超过 240 个标量 -> 前 180 + `…` + 后 59。
    public static func text(_ raw: String) -> String {
        let t = normalize(raw)
        guard scalarCount(t) > textLimit else { return t }
        return prefix(t, scalars: textHead) + "\u{2026}" + suffix(t, scalars: textTail)
    }

    /// ocr：规范化（含引号替换）后取前 160 个标量。
    public static func ocr(_ raw: String) -> String {
        prefix(normalize(raw, replacingQuotes: true), scalars: ocrLimit)
    }

    /// link：规范化后取前 80 个标量。
    public static func link(_ raw: String) -> String {
        prefix(normalize(raw), scalars: linkLimit)
    }

    /// att：解析 `kind` / `kind*N`，同类相加，丢弃词表外或 N < 1 的条目，按词表顺序输出（N > 1 写 `*N`）。
    public static func attTokens(_ att: [String]) -> [String] {
        var counts: [(AttachmentKind, Int)] = []
        for item in att {
            let parts = item.split(separator: "*", maxSplits: 1, omittingEmptySubsequences: false)
            guard let first = parts.first, let kind = AttachmentKind(rawValue: String(first)) else { continue }
            var n = 1
            if parts.count == 2 {
                guard let v = Int(parts[1]), v >= 1 else { continue }
                n = v
            }
            counts.append((kind, n))
        }
        return DecisionContext.attachments(counts)
    }

    /// scene：只留词表内的，去重（保留首次出现的顺序），至多 3 个。
    public static func sceneTokens(_ scene: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for s in scene where SceneKind(rawValue: s) != nil && !seen.contains(s) {
            seen.insert(s)
            out.append(s)
            if out.count == sceneLimit { break }
        }
        return out
    }

    public static func body(for ctx: DecisionContext) -> String {
        let stage = ctx.stage == .empty ? "none" : "\(ctx.stage.rawValue)/\(ctx.stageAge.rawValue)"
        let last = ctx.last.map { "\($0.rawValue)/\(ctx.lastAge.rawValue)" } ?? "none"
        var lines = ["via=\(ctx.via.rawValue) stage=\(stage) last=\(last) agents=\(ctx.agents.rawValue)"]

        var parts: [String] = []
        let attList = attTokens(ctx.att)
        if !attList.isEmpty { parts.append("att=" + attList.joined(separator: ",")) }
        let ocrText = Self.ocr(ctx.ocr)
        if !ocrText.isEmpty { parts.append("ocr=\"\(ocrText)\"") }
        let sceneList = sceneTokens(ctx.scene)
        if !sceneList.isEmpty { parts.append("scene=" + sceneList.joined(separator: ",")) }
        if !parts.isEmpty { lines.append(parts.joined(separator: " ")) }

        let linkText = Self.link(ctx.link)
        if !linkText.isEmpty { lines.append("link=\(linkText)") }
        lines.append("msg=\(Self.text(ctx.text))")
        return lines.joined(separator: "\n")
    }
}
