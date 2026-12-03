import Foundation
import HiTokenizer

// 公开 API：
//   JevConfig             jev.json 的解码（规格 §5 + TRAIN 流的扩展字段 prefix_ids / suffix_ids / max_len / truncate / sha256）。
//   JevModelFiles         模型目录里三个文件的位置（HiIntent.mlpackage 或已编译的 HiIntent.mlmodelc、tokenizer.json、jev.json）。
//   JevTokenizer          前缀 id + 正文（GemmaBPETokenizer）+ 后缀 id，按 jev.json 的规则截断；pad / 选形状在 JevDecider 里。
// 纯 Foundation：Linux 上也能编译（Core ML 部分在 JevDecider.swift，`#if canImport(CoreML)`）。

public struct JevConfig: Codable, Sendable, Equatable {
    public struct Head: Codable, Sendable, Equatable {
        public var name: String
        public var labels: [String]
        public var temperature: Double
    }

    public var version: Int
    public var backbone: String
    public var layersUsed: Int
    public var quant: String
    public var prefix: String
    public var suffix: String
    public var prefixIDs: [Int32]
    public var suffixIDs: [Int32]
    public var padID: Int32
    public var shapes: [Int]
    public var maxLen: Int
    public var truncate: String
    public var heads: [Head]
    public var thresholds: [String: Double]
    public var sha256: [String: String]
    /// 多函数包（一个 mlpackage 里每个形状一个静态函数，权重共享）：形状 -> 函数名，例如 {"64": "L64", "128": "L128", "256": "L256"}。
    /// 缺省 = 单函数包（EnumeratedShapes），行为不变。静态形状让 GPU / ANE 不会在形状切换时重新特化（MODEL-V2 报告）。
    public var functions: [String: String]?

    enum CodingKeys: String, CodingKey {
        case version, backbone, quant, prefix, suffix, shapes, truncate, heads, thresholds, sha256, functions
        case layersUsed = "layers_used"
        case prefixIDs = "prefix_ids"
        case suffixIDs = "suffix_ids"
        case padID = "pad_id"
        case maxLen = "max_len"
    }

    public static func load(from url: URL) throws -> JevConfig {
        try JSONDecoder().decode(JevConfig.self, from: Data(contentsOf: url))
    }

    public func head(_ name: String) -> Head? { heads.first { $0.name == name } }

    /// mlpackage 的 sha256（jev.json 里的值）；界面上只显示前 12 位。
    public var modelSHA: String { sha256["HiIntent.mlpackage"] ?? "" }
    public var shortModelSHA: String { String(modelSHA.prefix(12)) }

    /// 校验与代码里的枚举一致（标签顺序就是 Core ML 输出的列顺序）、截断规则是本实现支持的那一条。
    public func validate() throws {
        func check(_ name: String, _ labels: [String]) throws {
            guard head(name)?.labels == labels else { throw JevError.badConfig("head \(name) labels") }
        }
        try check("mode", IntentMode.allCases.map(\.rawValue))
        try check("where", TaskPlace.allCases.map(\.rawValue))
        try check("affirm", AffirmLabel.allCases.map(\.rawValue))
        guard !shapes.isEmpty, shapes == shapes.sorted(), shapes.last == maxLen else { throw JevError.badConfig("shapes / max_len") }
        if let functions, !shapes.allSatisfy({ functions[String($0)] != nil }) { throw JevError.badConfig("functions must name one function per shape") }
        guard truncate.contains("body_ids[:\(JevTokenizer.keepHead)] + body_ids[-("), maxLen > prefixIDs.count + suffixIDs.count + JevTokenizer.keepHead else {
            throw JevError.badConfig("truncate rule")
        }
    }
}

public enum JevError: Error, Equatable, CustomStringConvertible {
    case missingFile(String)
    case badConfig(String)
    case badOutput(String)

    public var description: String {
        switch self {
        case .missingFile(let f): "missing \(f)"
        case .badConfig(let m): "bad jev.json: \(m)"
        case .badOutput(let m): "bad model output: \(m)"
        }
    }
}

public struct JevModelFiles: Sendable, Equatable {
    public var directory: URL
    public var jevJSON: URL { directory.appendingPathComponent("jev.json") }
    public var tokenizerJSON: URL { directory.appendingPathComponent("tokenizer.json") }
    public var package: URL { directory.appendingPathComponent("HiIntent.mlpackage") }
    public var compiled: URL { directory.appendingPathComponent("HiIntent.mlmodelc") }

    public init(directory: URL) { self.directory = directory }

    public var isComplete: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: jevJSON.path) && fm.fileExists(atPath: tokenizerJSON.path)
            && (fm.fileExists(atPath: package.path) || fm.fileExists(atPath: compiled.path))
    }
}

public struct JevTokens: Sendable, Equatable {
    /// 前缀 + 正文 + 后缀（已按 max_len 截断），未 pad。
    public var ids: [Int32]
    /// 正文 token 数（截断前）。
    public var bodyCount: Int
    public var truncated: Bool
}

public final class JevTokenizer: Sendable {
    /// jev.json `truncate`：超长时保留正文开头 64 个 token + 末尾若干个。
    static let keepHead = 64

    public let config: JevConfig
    let bpe: GemmaBPETokenizer

    public init(config: JevConfig, tokenizerURL: URL) throws {
        try config.validate()
        self.config = config
        bpe = try GemmaBPETokenizer(contentsOf: tokenizerURL)
    }

    public convenience init(files: JevModelFiles) throws {
        try self.init(config: try JevConfig.load(from: files.jevJSON), tokenizerURL: files.tokenizerJSON)
    }

    /// 序列化后的正文（`DecisionContext.body`）→ 模型输入 id。
    public func tokens(forBody body: String) -> JevTokens {
        let bodyIDs = bpe.encode(body)
        let p = config.prefixIDs, s = config.suffixIDs
        let room = config.maxLen - p.count - s.count
        guard bodyIDs.count > room else { return JevTokens(ids: p + bodyIDs + s, bodyCount: bodyIDs.count, truncated: false) }
        let tail = room - Self.keepHead
        let kept = Array(bodyIDs.prefix(Self.keepHead)) + Array(bodyIDs.suffix(tail))
        return JevTokens(ids: p + kept + s, bodyCount: bodyIDs.count, truncated: true)
    }

    public func tokens(for ctx: DecisionContext) -> JevTokens { tokens(forBody: ctx.body) }

    /// 仅测试用：前后缀字符串按特殊 token 匹配后应与 jev.json 固定的 id 一致。
    public func prefixSuffixMatchConfig() -> Bool {
        bpe.encode(config.prefix, parseSpecial: true) == config.prefixIDs && bpe.encode(config.suffix, parseSpecial: true) == config.suffixIDs
    }
}
