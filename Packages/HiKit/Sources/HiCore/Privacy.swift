import Foundation

/// 鉴敏 → 脱敏 → 复敏。映射表只留在手机上；外发的只有占位符。
/// v0：规则检测（手机号、邮箱、身份证、银行卡、API 密钥、IP、金额）。后续接本地模型做实体级鉴敏。
public struct Redactor: Sendable {
    public struct Finding: Sendable, Hashable {
        public var kind: Kind
        public var original: String
        public var placeholder: String
    }

    public enum Kind: String, Sendable, CaseIterable {
        case apiKey = "KEY", email = "EMAIL", idCard = "ID", bankCard = "CARD", phone = "PHONE", ipv4 = "IP", money = "AMOUNT"

        /// 敏感类别（财务 / 身份 / 凭据）。用户可在设置里关掉"脱敏后仍可发给模型"。
        public var isSensitiveCategory: Bool { [.idCard, .bankCard, .money, .apiKey].contains(self) }
    }

    public struct Result: Sendable {
        public var text: String
        public var findings: [Finding]
        /// 用占位符还原原文（只在手机上调用）。
        public func rehydrate(_ s: String) -> String {
            findings.reduce(s) { $0.replacingOccurrences(of: $1.placeholder, with: $1.original) }
        }
    }

    /// 顺序重要：先匹配更具体的模式。
    static let patterns: [(Kind, String)] = [
        (.apiKey, #"\b(?:sk|pk|rk|ak)-[A-Za-z0-9_\-]{16,}\b|\bgh[pousr]_[A-Za-z0-9]{30,}\b|\bAKIA[0-9A-Z]{16}\b"#),
        (.email, #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#),
        (.idCard, #"(?<!\d)\d{17}[\dXx](?!\d)"#),
        (.bankCard, #"(?<!\d)(?:\d[ \-]?){15,18}\d(?!\d)"#),
        (.phone, #"(?<!\d)(?:\+?86[ \-]?)?1[3-9]\d{9}(?!\d)"#),
        (.ipv4, #"(?<!\d)(?:\d{1,3}\.){3}\d{1,3}(?!\d)"#),
        (.money, #"(?:¥|￥|\$|USD|RMB)\s?\d[\d,]*(?:\.\d+)?(?:\s?[万亿kKmM])?|\d[\d,]*(?:\.\d+)?\s?(?:万元|亿元|元|万美元|美元)"#),
    ]

    public var kinds: Set<Kind>

    public init(kinds: Set<Kind> = Set(Kind.allCases)) { self.kinds = kinds }

    public func redact(_ text: String) -> Result {
        var out = text
        var findings: [Finding] = []
        var counters: [Kind: Int] = [:]
        var seen: [String: String] = [:]
        for (kind, pattern) in Self.patterns where kinds.contains(kind) {
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            let ns = out as NSString
            let matches = re.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed()
            for m in matches {
                let original = ns.substring(with: m.range)
                if original.hasPrefix("⟦") { continue }
                let ph: String
                if let p = seen[original] { ph = p } else {
                    counters[kind, default: 0] += 1
                    ph = "⟦\(kind.rawValue)_\(counters[kind]!)⟧"
                    seen[original] = ph
                    findings.append(.init(kind: kind, original: original, placeholder: ph))
                }
                out = (out as NSString).replacingCharacters(in: m.range, with: ph)
            }
        }
        return Result(text: out, findings: findings)
    }
}
