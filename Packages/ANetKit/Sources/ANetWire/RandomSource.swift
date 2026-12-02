import Foundation

/// All randomness enters ANetWire through this protocol (spec 1.7 item 5). Production passes `SystemRandom`;
/// tests pass a deterministic source.
public protocol RandomSource: Sendable {
    func bytes(_ count: Int) -> [UInt8]
}

public struct SystemRandom: RandomSource {
    public init() {}
    public func bytes(_ count: Int) -> [UInt8] {
        var g = SystemRandomNumberGenerator()
        return (0..<count).map { _ in UInt8.random(in: 0...255, using: &g) }
    }
}

/// Deterministic source for tests and vectors: a fixed stream of bytes consumed in order, then zeros.
public final class FixedRandom: RandomSource, @unchecked Sendable {
    private var buf: [UInt8]
    private let lock = NSLock()
    public init(_ bytes: [UInt8]) { buf = bytes }
    public func bytes(_ count: Int) -> [UInt8] {
        lock.lock(); defer { lock.unlock() }
        let n = min(count, buf.count)
        var out = Array(buf.prefix(n)); buf.removeFirst(n)
        if out.count < count { out += [UInt8](repeating: 0, count: count - out.count) }
        return out
    }
}
