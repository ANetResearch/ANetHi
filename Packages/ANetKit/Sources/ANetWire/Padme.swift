// Port of ANetCore seal/fields.go (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

public enum Padme {
    /// n rounded up so only the top floor(log2(E))+1 bits are free (Nikitin et al.). n < 2 is returned as is.
    public static func length(_ n: Int) -> Int {
        if n < 2 { return n }
        let e = Int.bitWidth - n.leadingZeroBitCount - 1          // floor(log2 n)
        let s = Int.bitWidth - e.leadingZeroBitCount               // floor(log2 e) + 1
        let mask = (1 << (e - s)) - 1
        if n > Int.max - mask { return n }
        return (n + mask) & ~mask
    }

    static func headLen(_ n: UInt64) -> Int {
        if n < 24 { return 1 }
        if n <= 0xff { return 2 }
        if n <= 0xffff { return 3 }
        if n <= 0xffff_ffff { return 5 }
        return 9
    }

    /// The zero-byte count whose byte-string encoding is `d` bytes longer than the encoding of an empty byte string, if any.
    static func padLength(for d: Int) -> Int? {
        guard d >= 0 else { return nil }
        for h in [1, 2, 3, 5, 9] {
            let n = d - (h - 1)
            if n >= 0 && headLen(UInt64(n)) == h { return n }
        }
        return nil
    }

    /// Number of zero pad bytes to put under key 21 of a Wrap whose encoding WITH an empty pad (`40`) has length `baseLen`
    /// so that the final encoded length is a Padme length. Returns (padBytes, finalLength).
    public static func applyPad(baseLen: Int) -> (pad: Int, total: Int) {
        var target = length(baseLen)
        while true {
            if let n = padLength(for: target - baseLen) { return (n, target) }
            target = length(target + 1)
        }
    }
}
