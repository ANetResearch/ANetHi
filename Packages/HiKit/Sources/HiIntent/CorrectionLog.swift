import Foundation

// 公开 API（规格 §8.5）：
//   PersonalBias     每个模式一个偏置（logit 增量）。`record(predicted:chosen:)`：b[chosen] += 0.1，b[predicted] -= 0.1，夹到 [-1, 1]；
//                    `decayed(days:)`：整体乘 0.98^天数（按天连续衰减，不是阶梯）。
//   CorrectionRecord {body, predicted, chosen, at}：日志里的一行。
//   CorrectionLog(url:clock:)  追加式 JSONL（Application Support/intent-corrections.jsonl，不出手机、不进备份）。
//                    偏置不单独存：启动时重放日志（逐条先衰减再累加），`currentBias()` 再衰减到“现在”。
//                    `record` 追加一行并更新内存；`reset()` 删文件并清零（设置 > 隐私 > “Reset intent learning”）。
// 时钟可注入（测试用）。线程安全（NSLock）。

public struct PersonalBias: Sendable, Equatable {
    public static let step = 0.1
    public static let limit = 1.0
    public static let dailyDecay = 0.98
    public static let zero = PersonalBias()

    public private(set) var values: [IntentMode: Double] = [:]

    public init() {}

    public subscript(mode: IntentMode) -> Double { values[mode] ?? 0 }

    /// 用户把 predicted 改成了 chosen。相同则不变。
    public mutating func record(predicted: IntentMode, chosen: IntentMode) {
        guard predicted != chosen else { return }
        values[chosen] = clamp(self[chosen] + Self.step)
        values[predicted] = clamp(self[predicted] - Self.step)
    }

    public mutating func decay(days: Double) {
        guard days > 0 else { return }
        let f = pow(Self.dailyDecay, days)
        for k in values.keys { values[k] = clamp((values[k] ?? 0) * f) }
    }

    public func decayed(days: Double) -> PersonalBias {
        var b = self
        b.decay(days: days)
        return b
    }

    private func clamp(_ v: Double) -> Double { min(Self.limit, max(-Self.limit, v)) }
}

public struct CorrectionRecord: Codable, Equatable, Sendable {
    public var body: String
    public var predicted: IntentMode
    public var chosen: IntentMode
    public var at: Date

    public init(body: String, predicted: IntentMode, chosen: IntentMode, at: Date) {
        self.body = body
        self.predicted = predicted
        self.chosen = chosen
        self.at = at
    }
}

public final class CorrectionLog: @unchecked Sendable {
    public let url: URL
    private let clock: @Sendable () -> Date
    private let lock = NSLock()
    private var bias = PersonalBias()
    private var biasAt: Date?

    public init(url: URL, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.url = url
        self.clock = clock
        replay()
    }

    /// 现在生效的偏置（已衰减到当前时刻）。
    public func currentBias() -> PersonalBias {
        lock.withLock {
            guard let at = biasAt else { return bias }
            return bias.decayed(days: Self.days(from: at, to: clock()))
        }
    }

    /// 记录一次改判；predicted == chosen 时什么也不做并返回 false。
    @discardableResult
    public func record(body: String, predicted: IntentMode, chosen: IntentMode) throws -> Bool {
        guard predicted != chosen else { return false }
        let now = Self.wholeSeconds(clock())
        let rec = CorrectionRecord(body: body, predicted: predicted, chosen: chosen, at: now)
        return try lock.withLock {
            try append(rec)
            apply(rec)
            return true
        }
    }

    /// 日志里所有可解析的行（按写入顺序）。
    public func records() -> [CorrectionRecord] {
        lock.withLock { Self.read(url) }
    }

    /// 删除日志并清零偏置。
    public func reset() {
        lock.withLock {
            try? FileManager.default.removeItem(at: url)
            bias = PersonalBias()
            biasAt = nil
        }
    }

    // MARK: 内部

    private func replay() {
        lock.withLock {
            bias = PersonalBias()
            biasAt = nil
            for r in Self.read(url) { apply(r) }
        }
    }

    private func apply(_ r: CorrectionRecord) {
        if let at = biasAt { bias.decay(days: Self.days(from: at, to: r.at)) }
        bias.record(predicted: r.predicted, chosen: r.chosen)
        biasAt = r.at
    }

    private func append(_ r: CorrectionRecord) throws {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var line = try enc.encode(r)
        line.append(0x0A)
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: url.path) {
            guard fm.createFile(atPath: url.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            var u = url
            var rv = URLResourceValues()
            rv.isExcludedFromBackup = true
            try? u.setResourceValues(rv)
        }
        let h = try FileHandle(forWritingTo: url)
        defer { try? h.close() }
        try h.seekToEnd()
        try h.write(contentsOf: line)
    }

    private static func read(_ url: URL) -> [CorrectionRecord] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return data.split(separator: 0x0A, omittingEmptySubsequences: true).compactMap { try? dec.decode(CorrectionRecord.self, from: Data($0)) }
    }

    private static func days(from a: Date, to b: Date) -> Double {
        max(0, b.timeIntervalSince(a)) / 86_400
    }

    private static func wholeSeconds(_ d: Date) -> Date {
        Date(timeIntervalSince1970: d.timeIntervalSince1970.rounded(.down))
    }
}
