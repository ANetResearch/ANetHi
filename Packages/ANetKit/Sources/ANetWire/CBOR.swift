// Port of ANetCore coredet/coredet.go, coredet/null.go (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

/// The CBOR value model of the wire. Map keys are unsigned integers only (every wire object uses them).
public indirect enum CBOR: Sendable, Equatable {
    case uint(UInt64)
    /// `negint(n)` encodes the integer `-1 - n`.
    case negint(UInt64)
    case bytes(Data)
    case text(String)
    case array([CBOR])
    case map([CBORKey: CBOR])
    case bool(Bool)
    case null

    public static func bstr(_ b: [UInt8]) -> CBOR { .bytes(Data(b)) }
    public static func int(_ v: Int) -> CBOR { v >= 0 ? .uint(UInt64(v)) : .negint(UInt64(-1 - v)) }
}

public struct CBORKey: Hashable, Comparable, Sendable, ExpressibleByIntegerLiteral {
    public let n: UInt64
    public init(_ n: UInt64) { self.n = n }
    public init(integerLiteral value: UInt64) { n = value }
    public static func < (a: CBORKey, b: CBORKey) -> Bool { a.n < b.n }
}

/// A decoded item that keeps the exact bytes of itself and of every child (spec 3.1 decoder rule 1): signature preimages copy values
/// "as received", and re-encoding a decoded value is not equivalent for unknown extension keys.
public struct CBORItem: Sendable, Equatable {
    public let raw: [UInt8]
    public let value: CBOR
    public let elements: [CBORItem]
    public let entries: [CBORKey: CBORItem]

    public var rawData: Data { Data(raw) }

    // MARK: typed accessors (each throws a WireError, never traps)
    public func uint() throws -> UInt64 { if case .uint(let v) = value { return v }; throw WireError.cbor("expected uint") }
    public func negint() throws -> UInt64 { if case .negint(let v) = value { return v }; throw WireError.cbor("expected negint") }
    public func text() throws -> String { if case .text(let v) = value { return v }; throw WireError.cbor("expected text") }
    public func bytes() throws -> [UInt8] { if case .bytes(let v) = value { return Array(v) }; throw WireError.cbor("expected bytes") }
    public func bool() throws -> Bool { if case .bool(let v) = value { return v }; throw WireError.cbor("expected bool") }
    public func array() throws -> [CBORItem] { if case .array = value { return elements }; throw WireError.cbor("expected array") }
    public func map() throws -> [CBORKey: CBORItem] { if case .map = value { return entries }; throw WireError.cbor("expected map") }
    public var isNull: Bool { if case .null = value { return true }; return false }

    /// bytes of an exact length
    public func bytes(count: Int) throws -> [UInt8] {
        let b = try bytes()
        guard b.count == count else { throw WireError.cbor("expected \(count) bytes, got \(b.count)") }
        return b
    }
    /// An integer that fits an Int-like unsigned range (uint only).
    public func uint(max: UInt64) throws -> UInt64 {
        let v = try uint()
        guard v <= max else { throw WireError.cbor("uint \(v) above \(max)") }
        return v
    }
}

/// Typed view of a decoded map with the closed-key-space rules of spec 3.1 decoder rule 3.
public struct CBORObject: Sendable {
    public let entries: [CBORKey: CBORItem]
    public init(_ item: CBORItem) throws { entries = try item.map() }
    public init(entries: [CBORKey: CBORItem]) { self.entries = entries }

    public subscript(_ k: UInt64) -> CBORItem? { entries[CBORKey(k)] }
    public func require(_ k: UInt64, _ error: @autoclosure () -> WireError) throws -> CBORItem {
        guard let v = entries[CBORKey(k)] else { throw error() }
        return v
    }
    /// Every key below 64 must be in `known`; keys >= 64 are kept and ignored.
    public func requireUnderstood(_ known: Set<UInt64>, _ error: (UInt64) -> WireError) throws {
        for k in entries.keys.sorted() where k.n < Limits.firstIgnorableKey && !known.contains(k.n) { throw error(k.n) }
    }
    /// Closed object: any key not in `known` is an error (including >= 64).
    public func requireClosed(_ known: Set<UInt64>, _ error: (UInt64) -> WireError) throws {
        for k in entries.keys.sorted() where !known.contains(k.n) { throw error(k.n) }
    }
}
