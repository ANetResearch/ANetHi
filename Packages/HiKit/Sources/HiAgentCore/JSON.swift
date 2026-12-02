import Foundation

// HiAgentCore: Foundation only. Port of the pi agent core (packages/agent) to Swift. See docs/design/harness/12-pi-kernel.md.

/// A JSON value. Numbers keep their integer-ness when the source text had no fraction or exponent.
public indirect enum JSONValue: Sendable, Hashable, Codable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let b = try? c.decode(Bool.self) { self = .bool(b); return }
        if let i = try? c.decode(Int64.self) { self = .int(i); return }
        if let d = try? c.decode(Double.self) { self = .double(d); return }
        if let s = try? c.decode(String.self) { self = .string(s); return }
        if let a = try? c.decode([JSONValue].self) { self = .array(a); return }
        self = .object(try c.decode([String: JSONValue].self))
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .int(let i): try c.encode(i)
        case .double(let d): try c.encode(d)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    public static func parse(_ text: String) -> JSONValue? { parse(Data(text.utf8)) }
    public static func parse(_ data: Data) -> JSONValue? {
        // JSONDecoder rejects top-level fragments on some platforms; wrap in an array.
        guard let wrapped = try? JSONDecoder().decode([JSONValue].self, from: Data("[".utf8) + data + Data("]".utf8)), wrapped.count == 1 else { return nil }
        return wrapped[0]
    }

    /// Compact JSON text, keys sorted (stable across runs; what idempotency digests and goldens rely on).
    public var canonicalString: String {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let d = try? e.encode([self]), var s = String(data: d, encoding: .utf8) else { return "null" }
        s.removeFirst(); s.removeLast()
        return s
    }

    /// `JSON.stringify(v, null, 2)` layout (empty containers stay `{}` / `[]`), keys sorted.
    public func prettyJS(indent: String = "") -> String {
        let inner = indent + "  "
        switch self {
        case .array(let a):
            if a.isEmpty { return "[]" }
            return "[\n" + a.map { inner + $0.prettyJS(indent: inner) }.joined(separator: ",\n") + "\n" + indent + "]"
        case .object(let o):
            if o.isEmpty { return "{}" }
            let items = o.sorted { $0.key < $1.key }.map { k, v in inner + JSONValue.string(k).canonicalString + ": " + v.prettyJS(indent: inner) }
            return "{\n" + items.joined(separator: ",\n") + "\n" + indent + "}"
        default: return canonicalString
        }
    }

    public var stringValue: String? { if case .string(let s) = self { s } else { nil } }
    public var objectValue: JSONObject? { if case .object(let o) = self { o } else { nil } }
    public var arrayValue: [JSONValue]? { if case .array(let a) = self { a } else { nil } }
    public var boolValue: Bool? { if case .bool(let b) = self { b } else { nil } }
    public var intValue: Int? {
        switch self {
        case .int(let i): Int(i)
        case .double(let d) where d == d.rounded() && abs(d) < 9e15: Int(d)
        default: nil
        }
    }
    public var doubleValue: Double? {
        switch self { case .int(let i): Double(i); case .double(let d): d; default: nil }
    }
    public var isNull: Bool { if case .null = self { true } else { false } }
    public subscript(key: String) -> JSONValue? { if case .object(let o) = self { o[key] } else { nil } }

    /// Structural equality where `1` and `1.0` are the same number (golden comparison).
    public func semanticallyEqual(_ other: JSONValue) -> Bool {
        switch (self, other) {
        case (.null, .null): return true
        case (.bool(let a), .bool(let b)): return a == b
        case (.string(let a), .string(let b)): return a == b
        case (.array(let a), .array(let b)): return a.count == b.count && zip(a, b).allSatisfy { $0.semanticallyEqual($1) }
        case (.object(let a), .object(let b)):
            return a.count == b.count && a.allSatisfy { k, v in b[k].map { v.semanticallyEqual($0) } ?? false }
        default:
            if let x = doubleValue, let y = other.doubleValue { return x == y }
            return false
        }
    }
}

public typealias JSONObject = [String: JSONValue]

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral,
                     ExpressibleByNilLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByFloatLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int64) { self = .int(value) }
    public init(floatLiteral value: Double) { self = .double(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(nilLiteral: ()) { self = .null }
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSONValue)...) { self = .object(Dictionary(elements, uniquingKeysWith: { $1 })) }
}

/// Epoch milliseconds, as pi stores timestamps.
enum Millis {
    static func encode(_ d: Date) -> Double { (d.timeIntervalSince1970 * 1000).rounded() }
    static func decode(_ v: Double) -> Date { Date(timeIntervalSince1970: v / 1000) }
}
