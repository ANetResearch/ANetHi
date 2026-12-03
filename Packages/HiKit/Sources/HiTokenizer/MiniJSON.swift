import Foundation

/// 极小的 JSON 解析器，只为读 HF `tokenizer.json`。
/// 不用 JSONSerialization 的原因：它把对象键桥接成 Swift `String`，而 Swift `String` 的相等 / 哈希按 Unicode 规范等价
/// （如 U+F900 与 U+8C48、`e\u{301}` 与 `é` 会被当成同一个键），裁剪词表里这类词条会被悄悄合并。
/// 这里字符串一律保留为 UTF-8 字节数组，键按字节比较。
enum MiniJSON {
    enum Value {
        case object([(key: [UInt8], value: Value)])
        case array([Value])
        case string([UInt8])
        case number(Double)
        case bool(Bool)
        case null

        subscript(key: String) -> Value? {
            guard case .object(let kv) = self else { return nil }
            let k = Array(key.utf8)
            return kv.first { $0.key == k }?.value
        }

        var array: [Value]? { if case .array(let a) = self { a } else { nil } }
        var bytes: [UInt8]? { if case .string(let s) = self { s } else { nil } }
        var string: String? { bytes.map { String(decoding: $0, as: UTF8.self) } }
        var int: Int? { if case .number(let d) = self { Int(exactly: d) } else { nil } }
        var bool: Bool? { if case .bool(let b) = self { b } else { nil } }
        var isNull: Bool { if case .null = self { true } else { false } }
    }

    struct ParseError: Error, CustomStringConvertible {
        let message: String
        let offset: Int
        var description: String { "JSON: \(message) @\(offset)" }
    }

    static func parse(_ data: [UInt8]) throws -> Value {
        var p = Parser(b: data)
        p.skipWS()
        let v = try p.value()
        p.skipWS()
        guard p.i == data.count else { throw ParseError(message: "trailing data", offset: p.i) }
        return v
    }

    private struct Parser {
        let b: [UInt8]
        var i = 0
        init(b: [UInt8]) { self.b = b }

        mutating func skipWS() {
            while i < b.count, b[i] == 0x20 || b[i] == 0x0A || b[i] == 0x0D || b[i] == 0x09 { i += 1 }
        }

        func err(_ m: String) -> ParseError { ParseError(message: m, offset: i) }

        mutating func value() throws -> Value {
            guard i < b.count else { throw err("eof") }
            switch b[i] {
            case UInt8(ascii: "{"):
                i += 1
                var kv: [(key: [UInt8], value: Value)] = []
                skipWS()
                if i < b.count, b[i] == UInt8(ascii: "}") { i += 1; return .object(kv) }
                while true {
                    skipWS()
                    guard i < b.count, b[i] == UInt8(ascii: "\"") else { throw err("object key") }
                    let k = try str()
                    skipWS()
                    guard i < b.count, b[i] == UInt8(ascii: ":") else { throw err("colon") }
                    i += 1
                    skipWS()
                    kv.append((k, try value()))
                    skipWS()
                    guard i < b.count else { throw err("eof") }
                    if b[i] == UInt8(ascii: ",") { i += 1; continue }
                    if b[i] == UInt8(ascii: "}") { i += 1; return .object(kv) }
                    throw err("object sep")
                }
            case UInt8(ascii: "["):
                i += 1
                var arr: [Value] = []
                skipWS()
                if i < b.count, b[i] == UInt8(ascii: "]") { i += 1; return .array(arr) }
                while true {
                    skipWS()
                    arr.append(try value())
                    skipWS()
                    guard i < b.count else { throw err("eof") }
                    if b[i] == UInt8(ascii: ",") { i += 1; continue }
                    if b[i] == UInt8(ascii: "]") { i += 1; return .array(arr) }
                    throw err("array sep")
                }
            case UInt8(ascii: "\""):
                return .string(try str())
            case UInt8(ascii: "t"): try lit("true"); return .bool(true)
            case UInt8(ascii: "f"): try lit("false"); return .bool(false)
            case UInt8(ascii: "n"): try lit("null"); return .null
            default:
                let s = i
                while i < b.count, b[i] == UInt8(ascii: "-") || b[i] == UInt8(ascii: "+") || b[i] == UInt8(ascii: ".")
                    || b[i] == UInt8(ascii: "e") || b[i] == UInt8(ascii: "E") || (b[i] >= 0x30 && b[i] <= 0x39) { i += 1 }
                guard i > s, let d = Double(String(decoding: b[s..<i], as: UTF8.self)) else { throw err("number") }
                return .number(d)
            }
        }

        mutating func lit(_ s: String) throws {
            let u = Array(s.utf8)
            guard i + u.count <= b.count, Array(b[i..<i + u.count]) == u else { throw err("literal") }
            i += u.count
        }

        mutating func hex4() throws -> UInt32 {
            guard i + 4 <= b.count else { throw err("\\u") }
            var v: UInt32 = 0
            for k in 0..<4 {
                let c = b[i + k]
                let d: UInt32
                switch c {
                case 0x30...0x39: d = UInt32(c) - 0x30
                case 0x41...0x46: d = UInt32(c) - 0x41 + 10
                case 0x61...0x66: d = UInt32(c) - 0x61 + 10
                default: throw err("hex")
                }
                v = v << 4 | d
            }
            i += 4
            return v
        }

        mutating func str() throws -> [UInt8] {
            i += 1   // opening quote
            var out: [UInt8] = []
            while i < b.count {
                let c = b[i]
                if c == UInt8(ascii: "\"") { i += 1; return out }
                if c != UInt8(ascii: "\\") { out.append(c); i += 1; continue }
                i += 1
                guard i < b.count else { break }
                let e = b[i]; i += 1
                switch e {
                case UInt8(ascii: "n"): out.append(0x0A)
                case UInt8(ascii: "t"): out.append(0x09)
                case UInt8(ascii: "r"): out.append(0x0D)
                case UInt8(ascii: "b"): out.append(0x08)
                case UInt8(ascii: "f"): out.append(0x0C)
                case UInt8(ascii: "/"): out.append(0x2F)
                case UInt8(ascii: "\\"): out.append(0x5C)
                case UInt8(ascii: "\""): out.append(0x22)
                case UInt8(ascii: "u"):
                    var cp = try hex4()
                    if (0xD800...0xDBFF).contains(cp), i + 6 <= b.count, b[i] == UInt8(ascii: "\\"), b[i + 1] == UInt8(ascii: "u") {
                        let save = i
                        i += 2
                        let lo = try hex4()
                        if (0xDC00...0xDFFF).contains(lo) { cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00) } else { i = save }
                    }
                    let sc = Unicode.Scalar(cp) ?? "\u{FFFD}"
                    out.append(contentsOf: Array(String(Character(sc)).utf8))
                default: throw err("escape")
                }
            }
            throw err("unterminated string")
        }
    }
}
