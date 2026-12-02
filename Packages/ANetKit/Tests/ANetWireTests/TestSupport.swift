import Foundation
import Testing
@testable import ANetWire

/// Loads vector files copied by scripts/sync-vectors.sh (core/) and scripts/gen-vectors.sh (generated/).
enum Vec {
    static func data(_ path: String) throws -> Data {
        guard let base = Bundle.module.resourceURL else { throw WireError.invalid("no resource bundle") }
        return try Data(contentsOf: base.appendingPathComponent("Vectors/" + path))
    }
    static func json(_ path: String) throws -> [String: Any] {
        guard let o = try JSONSerialization.jsonObject(with: data(path)) as? [String: Any] else { throw WireError.invalid("not an object: \(path)") }
        return o
    }
}

func hx(_ s: String) -> [UInt8] {
    guard let b = Hex.decode(s) else { fatalError("bad hex in test: \(s.prefix(40))") }
    return b
}
func hx(_ v: Any?) -> [UInt8] { hx(v as? String ?? "") }
func hexs(_ b: [UInt8]) -> String { Hex.encode(b) }

extension Dictionary where Key == String, Value == Any {
    func str(_ k: String) -> String { self[k] as? String ?? "" }
    func int(_ k: String) -> UInt64 { (self[k] as? NSNumber)?.uint64Value ?? 0 }
    func arr(_ k: String) -> [[String: Any]] { self[k] as? [[String: Any]] ?? [] }
    func obj(_ k: String) -> [String: Any] { self[k] as? [String: Any] ?? [:] }
    func bool(_ k: String) -> Bool { (self[k] as? NSNumber)?.boolValue ?? false }
}

/// Replays recorded signatures: signing returns the vector's signature after checking that the preimage is the one the vector recorded
/// (spike S1.1: CryptoKit signatures are randomized, so a byte-exact vector cannot be reproduced by signing again).
final class ScriptedSigner: @unchecked Sendable {
    private var script: [(pre: [UInt8], sig: [UInt8])]
    init(_ s: [(pre: [UInt8], sig: [UInt8])] = []) { script = s }
    func expect(pre: [UInt8], sig: [UInt8]) { script.append((pre, sig)) }
    func sign(_ pre: [UInt8]) throws -> [UInt8] {
        guard let i = script.firstIndex(where: { $0.pre == pre }) else { throw WireError.invalid("ScriptedSigner: unexpected preimage \(hexs(pre).prefix(80))") }
        return script[i].sig
    }
}

func seedFor(label: String) -> [UInt8] { sha256(Array(label.utf8)) }

func cm(_ s: String) -> Comment { "\(s)" }
