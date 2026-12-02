import Foundation

// 鉴敏 → 脱敏 → 复敏（docs/design/ANetHi-privacy.md）。
// 映射表只留在手机上；外发的只有 ⟦KIND_n⟧ 占位符。
// 本文件是无 Core ML 依赖的核心层（扩展也可链接）；金融模型检测器另在主 App 里实现 Detector 协议接入。

// MARK: - 类别

public enum PrivacyFamily: String, Sendable, Codable, CaseIterable {
    case credential, identity, finance, health, contact
}

public enum PrivacyKind: String, Sendable, Codable, CaseIterable {
    case apiKey = "KEY", secret = "SECRET"
    case idCard = "ID", passport = "PASSPORT", name = "NAME", address = "ADDR"
    case bankCard = "CARD", account = "ACCT", money = "AMOUNT", finText = "FIN"
    case phone = "PHONE", email = "EMAIL", ipv4 = "IP"

    public var family: PrivacyFamily {
        switch self {
        case .apiKey, .secret: .credential
        case .idCard, .passport, .name, .address: .identity
        case .bankCard, .account, .money, .finText: .finance
        case .phone, .email, .ipv4: .contact
        }
    }

    /// 财务 / 身份 / 凭据 / 健康：受"敏感类别脱敏后也可发送"开关控制。
    public var isSensitiveCategory: Bool { family != .contact }

    /// 合并重叠 span 时的优先级（大者胜）：credential > identity > ACCT/CARD > PHONE/EMAIL > AMOUNT > 其余金融。
    var priority: Int {
        switch self {
        case .apiKey, .secret: 100
        case .idCard, .passport: 90
        case .bankCard, .account: 80
        case .name, .address: 70
        case .phone, .email: 60
        case .ipv4: 50
        case .money: 40
        case .finText: 30
        }
    }
}

// MARK: - Span / Detector

public enum DetectorID: String, Sendable, Codable { case regex, financeModel, pii, lexicon }

/// 半开区间，UTF-16 偏移（与 NSString/NSRange 一致）。
public struct PrivacySpan: Sendable, Hashable {
    public var range: Range<Int>
    public var kind: PrivacyKind
    public var confidence: Float
    public var source: DetectorID

    public init(range: Range<Int>, kind: PrivacyKind, confidence: Float = 1, source: DetectorID) {
        self.range = range; self.kind = kind; self.confidence = confidence; self.source = source
    }
}

public protocol PrivacyDetector: Sendable {
    var id: DetectorID { get }
    /// 纯函数；不得持有或外发 text。
    func detect(_ text: String) async throws -> [PrivacySpan]
}

/// 规则层：正则 + 校验位（Luhn、中国身份证 ISO 7064 MOD 11-2）。同步可用（扩展、shim）。
public struct RegexDetector: PrivacyDetector {
    public let id = DetectorID.regex
    public var kinds: Set<PrivacyKind>

    public init(kinds: Set<PrivacyKind> = Set(PrivacyKind.allCases)) { self.kinds = kinds }

    static let patterns: [(PrivacyKind, NSRegularExpression)] = [
        (.apiKey, #"\b(?:sk|pk|rk|ak)-[A-Za-z0-9_\-]{16,}\b|\bgh[pousr]_[A-Za-z0-9]{30,}\b|\bAKIA[0-9A-Z]{16}\b|\bxox[baprs]-[A-Za-z0-9\-]{10,}\b|\beyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\b"#),
        (.secret, #"(?i)(?:password|passwd|pwd|密码|口令|验证码|PIN|CVV)\s*[:：=是为]?\s*([^\s，,。;；]{4,64})"#),
        (.email, #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#),
        (.idCard, #"(?<![0-9A-Za-z])\d{17}[\dXx](?![0-9A-Za-z])"#),
        (.passport, #"(?<![A-Za-z0-9])[EG]\d{8}(?![A-Za-z0-9])"#),
        (.bankCard, #"(?<!\d)(?:\d[ \-]?){12,18}\d(?!\d)"#),
        (.phone, #"(?<!\d)(?:\+?86[ \-]?)?1[3-9]\d[ \-]?\d{4}[ \-]?\d{4}(?!\d)|(?<!\d)0\d{2,3}-\d{7,8}(?!\d)"#),
        (.ipv4, #"(?<![\d.])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![\d.])"#),
        (.money, #"(?:¥|￥|\$|USD|RMB|CNY|HK\$)\s?\d[\d,]*(?:\.\d+)?(?:\s?[万亿kKmMwW])?|\d[\d,]*(?:\.\d+)?\s?(?:万元|亿元|元|块钱|万美元|美元|万|亿)(?![\p{Han}a-zA-Z])"#),
    ].compactMap { k, p in (try? NSRegularExpression(pattern: p)).map { (k, $0) } }

    public func detect(_ text: String) async throws -> [PrivacySpan] { detectSync(text) }

    public func detectSync(_ text: String) -> [PrivacySpan] {
        let ns = text as NSString
        var out: [PrivacySpan] = []
        for (kind, re) in Self.patterns where kinds.contains(kind) {
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                // secret 只遮值（第 1 组），保留"密码："这类前导词，便于模型理解上下文。
                let r = (kind == .secret && m.numberOfRanges > 1 && m.range(at: 1).location != NSNotFound) ? m.range(at: 1) : m.range
                let s = ns.substring(with: r)
                switch kind {
                case .idCard: guard Self.validCNID(s) else { continue }
                case .bankCard:
                    let digits = s.filter(\.isNumber)
                    guard digits.count >= 13, Self.luhn(digits) else { continue }
                case .money: guard s.contains(where: \.isNumber) else { continue }
                default: break
                }
                out.append(.init(range: r.location..<(r.location + r.length), kind: kind, source: .regex))
            }
        }
        return out
    }

    static func luhn(_ digits: String) -> Bool {
        var sum = 0
        for (i, c) in digits.reversed().enumerated() {
            guard var d = c.wholeNumberValue else { return false }
            if i % 2 == 1 { d *= 2; if d > 9 { d -= 9 } }
            sum += d
        }
        return sum % 10 == 0
    }

    static func validCNID(_ s: String) -> Bool {
        let chars = Array(s.uppercased())
        guard chars.count == 18 else { return false }
        let w = [7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2]
        var sum = 0
        for i in 0..<17 { guard let d = chars[i].wholeNumberValue else { return false }; sum += d * w[i] }
        let check = Array("10X98765432")[sum % 11]
        return chars[17] == check
    }
}

// MARK: - 合并

public enum SpanMerger {
    /// 重叠时：优先级高者胜；同优先级取更长者。结果按位置排序且互不重叠。
    public static func merge(_ spans: [PrivacySpan]) -> [PrivacySpan] {
        let ranked = spans.sorted {
            if $0.kind.priority != $1.kind.priority { return $0.kind.priority > $1.kind.priority }
            return $0.range.count > $1.range.count
        }
        var kept: [PrivacySpan] = []
        for s in ranked where !kept.contains(where: { $0.range.overlaps(s.range) }) { kept.append(s) }
        return kept.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }
}

// MARK: - 会话

public struct SensitivePolicy: Sendable, Codable, Hashable {
    /// 敏感类别（财务/身份/健康）脱敏后是否可发送。默认开（产品决定）。凭据永远只以占位符形式出现。
    public var sendRedactedSensitive: Bool = true
    public init(sendRedactedSensitive: Bool = true) { self.sendRedactedSensitive = sendRedactedSensitive }
}

public struct PrivacyFinding: Sendable, Hashable {
    public var kind: PrivacyKind
    public var original: String
    public var placeholder: String
    public init(kind: PrivacyKind, original: String, placeholder: String) { self.kind = kind; self.original = original; self.placeholder = placeholder }
}

public struct OutboundViolation: Error, CustomStringConvertible {
    public var kind: PrivacyKind
    public var description: String { String(localized: "Outbound check blocked: the request still contains unredacted \(kind.rawValue)", bundle: Bundle.module.hi, locale: .hi, comment: "Error shown when the pre-send privacy check finds unredacted sensitive data. The argument is a short kind code such as KEY or ID.") }
}

/// 会话级：同一原文在整个会话里映射到同一占位符（多轮对话、多条记忆一致）。复敏只在手机上做。
public final class RedactionSession: @unchecked Sendable {
    public struct Result: Sendable {
        public var text: String
        public var findings: [PrivacyFinding]
        public var spans: [PrivacySpan]
        let table: [String: String]
        /// 用占位符还原原文（只在手机上调用）。
        public func rehydrate(_ s: String) -> String { RedactionSession.rehydrate(s, table: table) }
        public var hasSensitive: Bool { findings.contains { $0.kind.isSensitiveCategory } }
    }

    public let policy: SensitivePolicy
    private let detectors: [any PrivacyDetector]
    private let lock = NSLock()
    private var byOriginal: [String: String] = [:]      // canonical original → placeholder
    private var byPlaceholder: [String: String] = [:]   // placeholder → original
    private var counters: [PrivacyKind: Int] = [:]
    private var findingsAll: [PrivacyFinding] = []
    /// Opt-in (set by `init(restoring:)`): replace originals seen earlier before running the detectors (Doc12 s8.2). Off by default so
    /// that the existing callers (`HiBrain`, `Redactor`, the Share extension) keep their exact behaviour.
    private var knownFirst = false
    private var newFindingHandler: (@Sendable (PrivacyFinding) -> Void)?

    public init(policy: SensitivePolicy = .init(), detectors: [any PrivacyDetector] = [RegexDetector()]) {
        self.policy = policy
        self.detectors = detectors
    }

    /// Rebuilds a session from persisted findings (creation order): placeholders stay identical and the counters continue the sequence,
    /// so a restored session never re-issues `⟦PHONE_1⟧` for a different number. Enables the known-originals-first pass.
    public convenience init(policy: SensitivePolicy = .init(), detectors: [any PrivacyDetector] = [RegexDetector()], restoring: [PrivacyFinding], knownFirst: Bool = true) {
        self.init(policy: policy, detectors: detectors)
        for f in restoring {
            byOriginal[Self.canonical(f.original, kind: f.kind)] = f.placeholder
            byPlaceholder[f.placeholder] = f.original
            findingsAll.append(f)
            if let n = Self.index(of: f.placeholder, kind: f.kind) { counters[f.kind] = max(counters[f.kind] ?? 0, n) }
        }
        self.knownFirst = knownFirst
    }

    /// `⟦KIND_n⟧` -> n
    static func index(of placeholder: String, kind: PrivacyKind) -> Int? {
        let prefix = "⟦\(kind.rawValue)_"
        guard placeholder.hasPrefix(prefix), placeholder.hasSuffix("⟧") else { return nil }
        return Int(placeholder.dropFirst(prefix.count).dropLast())
    }

    public var findings: [PrivacyFinding] { lock.withLock { findingsAll } }

    /// All findings in creation order (what the harness persists).
    public var snapshot: [PrivacyFinding] { lock.withLock { findingsAll } }

    /// Called once per NEW original, after the session's lock is released and before `redact` returns, so a persisted table is on disk
    /// before the placeholder can leave the device.
    public var onNewFinding: (@Sendable (PrivacyFinding) -> Void)? {
        get { lock.withLock { newFindingHandler } }
        set { lock.withLock { newFindingHandler = newValue } }
    }

    public func redact(_ text: String) async throws -> Result {
        var spans: [PrivacySpan] = []
        for d in detectors { spans += try await d.detect(text) }
        return apply(mergeWithKnown(spans, text), to: text)
    }

    /// 同步版本：只用规则层（扩展与旧 API）。
    public func redactSync(_ text: String) -> Result {
        let spans = detectors.compactMap { $0 as? RegexDetector }.flatMap { $0.detectSync(text) }
        return apply(mergeWithKnown(spans, text), to: text)
    }

    /// Default path: `SpanMerger.merge(spans)`, unchanged. With `knownFirst`, spans of originals seen before win over detector spans.
    private func mergeWithKnown(_ spans: [PrivacySpan], _ text: String) -> [PrivacySpan] {
        let known: [PrivacyFinding] = lock.withLock { knownFirst ? findingsAll : [] }
        guard !known.isEmpty else { return SpanMerger.merge(spans) }
        let ks = Self.knownSpans(known, in: text)
        guard !ks.isEmpty else { return SpanMerger.merge(spans) }
        let rest = spans.filter { s in !ks.contains { $0.range.overlaps(s.range) } }
        return (ks + SpanMerger.merge(rest)).sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// Occurrences of known originals, longest original first, never overlapping. Digit-like kinds match formatted variants
    /// (`138 1234 5678` for `13812345678`), e-mail ignores case; everything else is an exact match.
    static func knownSpans(_ known: [PrivacyFinding], in text: String) -> [PrivacySpan] {
        let ns = text as NSString
        var out: [PrivacySpan] = []
        for f in known.sorted(by: { $0.original.count > $1.original.count }) where !f.original.isEmpty {
            let pattern: String
            var options: NSString.CompareOptions = []
            switch f.kind {
            case .phone, .bankCard, .idCard:
                let digits = f.original.filter { $0.isNumber || $0 == "X" || $0 == "x" }
                guard digits.count >= 4 else { continue }
                pattern = digits.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "[ \\-]?")
                options = []
                guard let re = try? NSRegularExpression(pattern: "(?<![0-9A-Za-z])" + pattern + "(?![0-9A-Za-z])", options: [.caseInsensitive]) else { continue }
                for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                    let r = m.range.location..<(m.range.location + m.range.length)
                    if !out.contains(where: { $0.range.overlaps(r) }) { out.append(.init(range: r, kind: f.kind, source: .lexicon)) }
                }
                continue
            case .email: options = [.caseInsensitive]
            default: break
            }
            var search = NSRange(location: 0, length: ns.length)
            while search.length > 0 {
                let r = ns.range(of: f.original, options: options, range: search)
                if r.location == NSNotFound { break }
                let rr = r.location..<(r.location + r.length)
                if !out.contains(where: { $0.range.overlaps(rr) }) { out.append(.init(range: rr, kind: f.kind, source: .lexicon)) }
                search = NSRange(location: r.location + max(r.length, 1), length: ns.length - r.location - max(r.length, 1))
            }
        }
        return out
    }

    private func apply(_ spans: [PrivacySpan], to text: String) -> Result {
        var created: [PrivacyFinding] = []
        var handler: (@Sendable (PrivacyFinding) -> Void)?
        defer { if let handler { for f in created { handler(f) } } }
        lock.lock(); defer { lock.unlock() }
        handler = newFindingHandler
        let ns = text as NSString
        var out = ""
        var cursor = 0
        var found: [PrivacyFinding] = []
        for s in spans {
            out += ns.substring(with: NSRange(location: cursor, length: s.range.lowerBound - cursor))
            let original = ns.substring(with: NSRange(location: s.range.lowerBound, length: s.range.count))
            let key = Self.canonical(original, kind: s.kind)
            let ph: String
            if let p = byOriginal[key] { ph = p } else {
                counters[s.kind, default: 0] += 1
                ph = "⟦\(s.kind.rawValue)_\(counters[s.kind]!)⟧"
                byOriginal[key] = ph
                byPlaceholder[ph] = original
                findingsAll.append(.init(kind: s.kind, original: original, placeholder: ph))
                created.append(findingsAll[findingsAll.count - 1])
            }
            if !found.contains(where: { $0.placeholder == ph }) { found.append(.init(kind: s.kind, original: original, placeholder: ph)) }
            out += ph
            cursor = s.range.upperBound
        }
        out += ns.substring(from: cursor)
        return Result(text: out, findings: found, spans: spans, table: byPlaceholder)
    }

    public func rehydrate(_ s: String) -> String { Self.rehydrate(s, table: lock.withLock { byPlaceholder }) }

    public func makeStreamRehydrator() -> StreamRehydrator { StreamRehydrator(table: lock.withLock { byPlaceholder }) }

    /// 外发复检：请求体里不得出现任何已知原文；不得出现规则层能识别的高危值。
    public func verifyOutbound(_ texts: [String]) throws {
        let known = lock.withLock { findingsAll }
        let high: Set<PrivacyKind> = [.apiKey, .secret, .idCard, .bankCard, .passport]
        let rd = RegexDetector(kinds: high)
        for t in texts {
            for f in known where f.original.count >= 4 && t.contains(f.original) { throw OutboundViolation(kind: f.kind) }
            if let s = rd.detectSync(t).first { throw OutboundViolation(kind: s.kind) }
        }
    }

    static func canonical(_ s: String, kind: PrivacyKind) -> String {
        switch kind {
        case .phone, .bankCard, .idCard: kind.rawValue + ":" + s.filter { $0.isNumber || $0 == "X" || $0 == "x" }.uppercased()
        case .email: kind.rawValue + ":" + s.lowercased()
        default: kind.rawValue + ":" + s
        }
    }

    static func rehydrate(_ s: String, table: [String: String]) -> String {
        guard s.contains("⟦") else { return s }
        var out = s
        for (ph, orig) in table where out.contains(ph) { out = out.replacingOccurrences(of: ph, with: orig) }
        return out
    }
}

/// 流式复敏：占位符可能被拆在两个 delta 之间。未闭合的 "⟦…" 先缓冲（最多 24 字符），闭合后再还原输出。
public struct StreamRehydrator: Sendable {
    let table: [String: String]
    private var pending = ""
    static let maxHold = 24

    init(table: [String: String]) { self.table = table }

    public mutating func feed(_ delta: String) -> String {
        pending += delta
        var emit = ""
        while let open = pending.firstIndex(of: "⟦") {
            emit += pending[..<open]
            let rest = pending[open...]
            if let close = rest.firstIndex(of: "⟧") {
                let ph = String(rest[...close])
                emit += table[ph] ?? ph
                pending = String(rest[rest.index(after: close)...])
            } else {
                if rest.count > Self.maxHold { emit += rest; pending = "" }
                else { pending = String(rest) }
                return emit
            }
        }
        emit += pending
        pending = ""
        return emit
    }

    public mutating func finish() -> String {
        defer { pending = "" }
        return pending
    }
}

// MARK: - 兼容 shim（旧 API）

public struct Redactor: Sendable {
    public typealias Kind = PrivacyKind
    public typealias Result = RedactionSession.Result
    public var kinds: Set<Kind>

    public init(kinds: Set<Kind> = Set(Kind.allCases)) { self.kinds = kinds }

    /// 每次调用一个新会话；多轮请用 RedactionSession。
    public func redact(_ text: String) -> Result {
        RedactionSession(detectors: [RegexDetector(kinds: kinds)]).redactSync(text)
    }
}

// MARK: - 「看发给模型的版本」

extension RedactionSession {
    /// 长按条 → `看发给模型的版本`：对当前文字做一次全新会话的确定性脱敏渲染（占位符编号从 1 起）。
    /// 结果只用于显示，不入库（§9.4：映射表永不入库）。
    public static func modelView(of text: String, detectors: [any PrivacyDetector] = [RegexDetector()]) async -> (text: String, redacted: Int) {
        let s = RedactionSession(detectors: detectors)
        guard let r = try? await s.redact(text) else { return (text, 0) }
        return (r.text, r.findings.count)
    }
}
