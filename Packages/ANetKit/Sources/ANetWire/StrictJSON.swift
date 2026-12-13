// Port of ANetCore internal/strictjson (v0.17.1). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

/// A JSON parser for decoders that must refuse what a lenient parser repairs (CORE-E7): invalid UTF-8, a lone surrogate escape, a
/// duplicate member name, U+0000 in a string or member name, anything after the value but whitespace. Number literals are kept as
/// written so that the caller applies exact type rules (`uint`).
public indirect enum StrictJSON: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(String)
    case string(String)
    case array([StrictJSON])
    /// Members in document order (names are unique).
    case object([(String, StrictJSON)])

    public static let maxSafeInteger: UInt64 = (1 << 53) - 1
    static let maxDepth = 32

    public static func == (a: StrictJSON, b: StrictJSON) -> Bool {
        switch (a, b) {
        case (.null, .null): return true
        case (.bool(let x), .bool(let y)): return x == y
        case (.number(let x), .number(let y)): return x == y
        case (.string(let x), .string(let y)): return x == y
        case (.array(let x), .array(let y)): return x == y
        case (.object(let x), .object(let y)): return x.count == y.count && zip(x, y).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        default: return false
        }
    }

    public struct ParseError: Error, Equatable, CustomStringConvertible, Sendable {
        public let detail: String
        public var description: String { "strictjson: \(detail)" }
    }

    /// Parses exactly one JSON value, optionally surrounded by whitespace.
    public static func parse(_ b: [UInt8]) throws -> StrictJSON {
        guard String(validating: b, as: UTF8.self) != nil else { throw ParseError(detail: "not valid UTF-8") }
        var p = Parser(b: b)
        p.ws()
        let v = try p.value(depth: 0)
        p.ws()
        guard p.i == b.count else { throw ParseError(detail: "data after the value") }
        return v
    }

    // MARK: accessors

    /// Names are compared by their UTF-8 bytes, as Go compares strings (Swift `==` is canonical equivalence).
    public func member(_ name: String) -> StrictJSON? {
        guard case .object(let m) = self else { return nil }
        return m.first { $0.0.utf8.elementsEqual(name.utf8) }?.1
    }

    /// Byte equality of two strings.
    public static func same(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }
    public var memberNames: [String] { if case .object(let m) = self { return m.map(\.0) }; return [] }
    public var text: String? { if case .string(let s) = self { return s }; return nil }
    public var items: [StrictJSON]? { if case .array(let a) = self { return a }; return nil }
    public var isObject: Bool { if case .object = self { return true }; return false }
    /// A non-negative integer written without sign, fraction or exponent, at most 2^53 - 1.
    public var uint: UInt64? {
        guard case .number(let n) = self, !n.isEmpty, n.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }), let v = UInt64(n), v <= StrictJSON.maxSafeInteger else { return nil }
        return v
    }
    public var bool: Bool? { if case .bool(let v) = self { return v }; return nil }

    struct Parser {
        let b: [UInt8]
        var i = 0

        mutating func ws() { while i < b.count, [0x20, 0x09, 0x0a, 0x0d].contains(b[i]) { i += 1 } }
        func err(_ d: String) -> ParseError { ParseError(detail: d) }

        mutating func value(depth: Int) throws -> StrictJSON {
            guard depth <= StrictJSON.maxDepth else { throw err("nested too deep") }
            guard i < b.count else { throw err("unexpected end") }
            switch b[i] {
            case UInt8(ascii: "{"): return try object(depth: depth)
            case UInt8(ascii: "["): return try array(depth: depth)
            case UInt8(ascii: "\""): return .string(try string())
            case UInt8(ascii: "t"): try literal("true"); return .bool(true)
            case UInt8(ascii: "f"): try literal("false"); return .bool(false)
            case UInt8(ascii: "n"): try literal("null"); return .null
            case UInt8(ascii: "-"), 0x30...0x39: return .number(try number())
            default: throw err("unexpected byte \(b[i])")
            }
        }

        mutating func literal(_ s: String) throws {
            let u = Array(s.utf8)
            guard b.count - i >= u.count, Array(b[i..<(i + u.count)]) == u else { throw err("bad literal") }
            i += u.count
        }

        mutating func number() throws -> String {
            let start = i
            if b[i] == UInt8(ascii: "-") { i += 1 }
            guard i < b.count else { throw err("bad number") }
            if b[i] == 0x30 { i += 1 }
            else if (0x31...0x39).contains(b[i]) { while i < b.count, (0x30...0x39).contains(b[i]) { i += 1 } }
            else { throw err("bad number") }
            if i < b.count, b[i] == UInt8(ascii: ".") {
                i += 1
                guard i < b.count, (0x30...0x39).contains(b[i]) else { throw err("bad number") }
                while i < b.count, (0x30...0x39).contains(b[i]) { i += 1 }
            }
            if i < b.count, b[i] == UInt8(ascii: "e") || b[i] == UInt8(ascii: "E") {
                i += 1
                if i < b.count, b[i] == UInt8(ascii: "+") || b[i] == UInt8(ascii: "-") { i += 1 }
                guard i < b.count, (0x30...0x39).contains(b[i]) else { throw err("bad number") }
                while i < b.count, (0x30...0x39).contains(b[i]) { i += 1 }
            }
            return String(decoding: b[start..<i], as: UTF8.self)
        }

        mutating func hex4() throws -> UInt32 {
            guard b.count - i >= 4 else { throw err("bad escape") }
            var v: UInt32 = 0
            for k in 0..<4 {
                let c = b[i + k]
                let d: UInt32
                switch c {
                case 0x30...0x39: d = UInt32(c - 0x30)
                case 0x61...0x66: d = UInt32(c - 0x61 + 10)
                case 0x41...0x46: d = UInt32(c - 0x41 + 10)
                default: throw err("bad escape")
                }
                v = v << 4 | d
            }
            i += 4
            return v
        }

        mutating func string() throws -> String {
            i += 1   // opening quote
            var out = [UInt8]()
            while true {
                guard i < b.count else { throw err("unterminated string") }
                let c = b[i]
                if c == UInt8(ascii: "\"") { i += 1; break }
                if c < 0x20 { throw err("control character in a string") }
                if c != UInt8(ascii: "\\") { out.append(c); i += 1; continue }
                i += 1
                guard i < b.count else { throw err("bad escape") }
                let e = b[i]; i += 1
                switch e {
                case UInt8(ascii: "\""): out.append(0x22)
                case UInt8(ascii: "\\"): out.append(0x5c)
                case UInt8(ascii: "/"): out.append(0x2f)
                case UInt8(ascii: "b"): out.append(0x08)
                case UInt8(ascii: "f"): out.append(0x0c)
                case UInt8(ascii: "n"): out.append(0x0a)
                case UInt8(ascii: "r"): out.append(0x0d)
                case UInt8(ascii: "t"): out.append(0x09)
                case UInt8(ascii: "u"):
                    var cp = try hex4()
                    if (0xdc00...0xdfff).contains(cp) { throw err("lone low surrogate escape") }
                    if (0xd800...0xdbff).contains(cp) {
                        guard b.count - i >= 6, b[i] == 0x5c, b[i + 1] == UInt8(ascii: "u") else { throw err("lone high surrogate escape") }
                        i += 2
                        let lo = try hex4()
                        guard (0xdc00...0xdfff).contains(lo) else { throw err("lone high surrogate escape") }
                        cp = 0x10000 + ((cp - 0xd800) << 10) + (lo - 0xdc00)
                    }
                    guard let sc = Unicode.Scalar(cp) else { throw err("bad escape") }
                    out.append(contentsOf: Array(String(Character(sc)).utf8))
                default: throw err("bad escape")
                }
            }
            if out.contains(0) { throw err("U+0000 in a string") }
            return String(decoding: out, as: UTF8.self)
        }

        mutating func array(depth: Int) throws -> StrictJSON {
            i += 1
            var a: [StrictJSON] = []
            ws()
            if i < b.count, b[i] == UInt8(ascii: "]") { i += 1; return .array(a) }
            while true {
                ws()
                a.append(try value(depth: depth + 1))
                ws()
                guard i < b.count else { throw err("unterminated array") }
                if b[i] == UInt8(ascii: ",") { i += 1; continue }
                if b[i] == UInt8(ascii: "]") { i += 1; return .array(a) }
                throw err("bad array")
            }
        }

        mutating func object(depth: Int) throws -> StrictJSON {
            i += 1
            var m: [(String, StrictJSON)] = []
            var names = Set<[UInt8]>()
            ws()
            if i < b.count, b[i] == UInt8(ascii: "}") { i += 1; return .object(m) }
            while true {
                ws()
                guard i < b.count, b[i] == UInt8(ascii: "\"") else { throw err("member name is not a string") }
                let k = try string()
                guard names.insert(Array(k.utf8)).inserted else { throw err("duplicate member \"\(k)\"") }
                ws()
                guard i < b.count, b[i] == UInt8(ascii: ":") else { throw err("missing colon") }
                i += 1
                ws()
                m.append((k, try value(depth: depth + 1)))
                ws()
                guard i < b.count else { throw err("unterminated object") }
                if b[i] == UInt8(ascii: ",") { i += 1; continue }
                if b[i] == UInt8(ascii: "}") { i += 1; return .object(m) }
                throw err("bad object")
            }
        }
    }
}
