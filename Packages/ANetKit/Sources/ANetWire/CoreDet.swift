// Port of ANetCore coredet/coredet.go, coredet/null.go (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

/// CoreDet-CBOR: RFC 8949 section 4.2 with the suite restrictions (no tags, no floats, no indefinite lengths, no undefined,
/// unsigned integer map keys sorted numerically, no duplicates, no trailing bytes, valid UTF-8).
public enum CoreDet {
    static let maxDepth = 32

    // MARK: encode
    public static func encode(_ v: CBOR) throws -> Data { Data(try encodeBytes(v)) }

    public static func encodeBytes(_ v: CBOR) throws -> [UInt8] {
        var out = [UInt8](); out.reserveCapacity(64)
        try write(v, &out, depth: 0)
        return out
    }

    static func head(_ major: UInt8, _ n: UInt64, _ out: inout [UInt8]) {
        let m = major << 5
        switch n {
        case 0..<24: out.append(m | UInt8(n))
        case 24..<256: out.append(m | 24); out.append(UInt8(n))
        case 256..<65536: out.append(m | 25); out.append(UInt8(n >> 8)); out.append(UInt8(n & 0xff))
        case 65536..<(1 << 32):
            out.append(m | 26); for s in stride(from: 24, through: 0, by: -8) { out.append(UInt8((n >> UInt64(s)) & 0xff)) }
        default:
            out.append(m | 27); for s in stride(from: 56, through: 0, by: -8) { out.append(UInt8((n >> UInt64(s)) & 0xff)) }
        }
    }

    private static func write(_ v: CBOR, _ out: inout [UInt8], depth: Int) throws {
        guard depth <= maxDepth else { throw WireError.cbor("nesting too deep") }
        switch v {
        case .uint(let n): head(0, n, &out)
        case .negint(let n): head(1, n, &out)
        case .bytes(let d): head(2, UInt64(d.count), &out); out.append(contentsOf: d)
        case .text(let s): let u = Array(s.utf8); head(3, UInt64(u.count), &out); out.append(contentsOf: u)
        case .array(let a): head(4, UInt64(a.count), &out); for e in a { try write(e, &out, depth: depth + 1) }
        case .map(let m):
            head(5, UInt64(m.count), &out)
            for k in m.keys.sorted() { head(0, k.n, &out); try write(m[k]!, &out, depth: depth + 1) }
        case .bool(let b): out.append(b ? 0xf5 : 0xf4)
        case .null: out.append(0xf6)
        }
    }

    // MARK: decode
    /// Decode one item and refuse everything the profile refuses. `null` is refused unless `allowNull`.
    public static func decodeStrict(_ b: Data, allowNull: Bool = false) throws -> CBORItem {
        try decodeStrict(Array(b), allowNull: allowNull)
    }

    public static func decodeStrict(_ b: [UInt8], allowNull: Bool = false) throws -> CBORItem {
        var d = Decoder(b: b, allowNull: allowNull)
        let item = try d.item(depth: 0)
        guard d.i == b.count else { throw WireError.cbor("\(b.count - d.i) bytes after the data item") }
        return item
    }

    /// decodeStrict plus `encode(decode(b)) == b` (CORE-E2). With the strict rules above this can only fail for an item
    /// the decoder accepted but the encoder spells differently; it is kept as the explicit guard the spec asks for.
    public static func decodeCanonical(_ b: Data, allowNull: Bool = false) throws -> CBORItem {
        let item = try decodeStrict(b, allowNull: allowNull)
        guard try encodeBytes(item.value) == item.raw else { throw WireError.cbor("not canonical") }
        return item
    }

    /// Strict decode that reads one item and returns how many bytes it used (for embedded values), without a trailing check.
    struct Decoder {
        let b: [UInt8]
        let allowNull: Bool
        var i = 0
        init(b: [UInt8], allowNull: Bool) { self.b = b; self.allowNull = allowNull }

        mutating func need(_ n: Int) throws {
            guard n >= 0, b.count - i >= n else { throw WireError.cbor("truncated") }
        }

        mutating func readArg(_ ai: UInt8) throws -> UInt64 {
            switch ai {
            case 0..<24: return UInt64(ai)
            case 24: try need(1); let v = UInt64(b[i]); i += 1; guard v >= 24 else { throw WireError("non-canonical", "non-shortest head") }; return v
            case 25:
                try need(2); let v = UInt64(b[i]) << 8 | UInt64(b[i + 1]); i += 2
                guard v >= 256 else { throw WireError("non-canonical", "non-shortest head") }; return v
            case 26:
                try need(4); var v: UInt64 = 0; for k in 0..<4 { v = v << 8 | UInt64(b[i + k]) }; i += 4
                guard v >= 65536 else { throw WireError("non-canonical", "non-shortest head") }; return v
            case 27:
                try need(8); var v: UInt64 = 0; for k in 0..<8 { v = v << 8 | UInt64(b[i + k]) }; i += 8
                guard v >= (1 << 32) else { throw WireError("non-canonical", "non-shortest head") }; return v
            case 31: throw WireError.cbor("indefinite length")
            default: throw WireError.cbor("reserved additional information \(ai)")
            }
        }

        mutating func item(depth: Int) throws -> CBORItem {
            guard depth <= CoreDet.maxDepth else { throw WireError.cbor("nesting too deep") }
            try need(1)
            let start = i
            let ib = b[i]; i += 1
            let major = ib >> 5, ai = ib & 0x1f
            func finish(_ v: CBOR, _ el: [CBORItem] = [], _ en: [CBORKey: CBORItem] = [:]) -> CBORItem {
                CBORItem(raw: Array(b[start..<i]), value: v, elements: el, entries: en)
            }
            switch major {
            case 0: return finish(.uint(try readArg(ai)))
            case 1: return finish(.negint(try readArg(ai)))
            case 2, 3:
                let n = try readArg(ai)
                guard n <= UInt64(b.count - i) else { throw WireError.cbor("truncated") }
                let s = Array(b[i..<(i + Int(n))]); i += Int(n)
                if major == 2 { return finish(.bytes(Data(s))) }
                guard let str = String(validating: s, as: UTF8.self) else { throw WireError.cbor("invalid UTF-8") }
                return finish(.text(str))
            case 4:
                let n = try readArg(ai)
                guard n <= UInt64(b.count - i) else { throw WireError.cbor("truncated") }   // each element needs >= 1 byte
                var els = [CBORItem](); els.reserveCapacity(Int(n))
                for _ in 0..<Int(n) { els.append(try item(depth: depth + 1)) }
                return finish(.array(els.map(\.value)), els)
            case 5:
                let n = try readArg(ai)
                guard n <= UInt64(b.count - i) / 2 else { throw WireError.cbor("truncated") }
                var entries = [CBORKey: CBORItem](); var last: UInt64?
                var vals = [CBORKey: CBOR]()
                for _ in 0..<Int(n) {
                    try need(1)
                    let kb = b[i]
                    guard kb >> 5 == 0 else { throw WireError.cbor("map key is not an unsigned integer") }
                    i += 1
                    let k = try readArg(kb & 0x1f)
                    if let l = last { guard k > l else { throw k == l ? WireError.cbor("duplicate map key") : WireError("non-canonical", "map keys not sorted") } }
                    last = k
                    let v = try item(depth: depth + 1)
                    entries[CBORKey(k)] = v; vals[CBORKey(k)] = v.value
                }
                return finish(.map(vals), [], entries)
            case 6: throw WireError.cbor("tag")
            default:
                switch ai {
                case 20: return finish(.bool(false))
                case 21: return finish(.bool(true))
                case 22:
                    guard allowNull else { throw WireError.cbor("null where a typed value must stand") }
                    return finish(.null)
                case 23: throw WireError.cbor("undefined")
                case 25, 26, 27: throw WireError.cbor("float not supported")
                case 31: throw WireError.cbor("break outside indefinite item")
                default: throw WireError.cbor("unsupported simple value")
                }
            }
        }
    }
}

extension CoreDet {
    /// Encode a map whose values are already encoded items (raw bytes kept as received).
    public static func encodeRawMap(_ m: [UInt64: [UInt8]]) -> [UInt8] {
        var out = [UInt8]()
        head(5, UInt64(m.count), &out)
        for k in m.keys.sorted() { head(0, k, &out); out.append(contentsOf: m[k]!) }
        return out
    }
    /// Length of `encodeRawMap(m)` without building it.
    public static func encodedRawMapLength(_ m: [UInt64: [UInt8]]) -> Int {
        var n = Padme.headLen(UInt64(m.count))
        for (k, v) in m { n += Padme.headLen(k) + v.count }
        return n
    }
    public static func bstr(_ b: [UInt8]) -> [UInt8] { var o = [UInt8](); head(2, UInt64(b.count), &o); o += b; return o }
    public static func text(_ s: String) -> [UInt8] { let u = Array(s.utf8); var o = [UInt8](); head(3, UInt64(u.count), &o); o += u; return o }
    public static func uint(_ n: UInt64) -> [UInt8] { var o = [UInt8](); head(0, n, &o); return o }
    public static let null: [UInt8] = [0xf6]
}
