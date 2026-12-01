import Foundation

/// XLM-R（SentencePiece Unigram）分词器的最小 Swift 实现，带回到原文的 UTF-16 偏移。
/// 与 HuggingFace tokenizers 对齐：Precompiled(nmt_nfkc) 规范化 → WhitespaceSplit → Metaspace(▁, always) →
/// Unigram Viterbi → <s> … </s>；再按裁剪词表把旧 id 映射为新 id（不在词表中的 → <unk>）。
/// 资源由 scripts/privacy/export_tokenizer.py 生成（xlmr-tok.bin），金样本 golden.json 做逐 token 比对。
public final class XLMRTokenizer: Sendable {
    public struct Encoding: Sendable, Equatable {
        public var ids: [Int32]
        /// 每个 token 在原文中的 UTF-16 半开区间；特殊 token 为 0..<0。
        public var offsets: [Range<Int>]
    }

    public enum LoadError: Error { case badFormat(String) }

    let charsmap: PrecompiledCharsmap
    let pieces: [String: (id: Int32, score: Float)]
    let maxPieceScalars: Int
    let unkID: Int32
    let minScore: Float
    /// 旧 id → 新 id（裁剪词表）；空表示不裁剪。
    let remap: [Int32]
    public let bosID: Int32
    public let eosID: Int32
    public let padID: Int32
    public let unkNewID: Int32

    public init(contentsOf url: URL) throws {
        var r = ByteReader(data: try Data(contentsOf: url, options: .mappedIfSafe))
        guard r.bytes(4) == Data("HITK".utf8) else { throw LoadError.badFormat("magic") }
        guard r.u32() == 1 else { throw LoadError.badFormat("version") }
        let vocabSize = Int(r.u32())
        unkID = Int32(r.u32())
        minScore = r.f32()
        charsmap = try PrecompiledCharsmap(r.bytes(Int(r.u32())))
        var dict = [String: (id: Int32, score: Float)](minimumCapacity: vocabSize)
        var maxLen = 1
        for i in 0..<vocabSize {
            let len = Int(r.u16())
            let s = String(decoding: r.bytes(len), as: UTF8.self)
            let score = r.f32()
            if i > 3 { dict[s] = (Int32(i), score) }        // 0–3 是特殊 token，不参与切分
            maxLen = max(maxLen, s.unicodeScalars.count)
        }
        pieces = dict
        maxPieceScalars = min(maxLen, 48)
        let keepCount = Int(r.u32())
        var remap = [Int32](repeating: -1, count: keepCount > 0 ? vocabSize : 0)
        for newID in 0..<keepCount { remap[Int(r.u32())] = Int32(newID) }
        let unkNew = keepCount > 0 ? remap[Int(unkID)] : unkID
        for i in remap.indices where remap[i] < 0 { remap[i] = unkNew }
        self.remap = remap
        unkNewID = unkNew
        bosID = keepCount > 0 ? remap[0] : 0
        padID = keepCount > 0 ? remap[1] : 1
        eosID = keepCount > 0 ? remap[2] : 2
    }

    func mapID(_ old: Int32) -> Int32 { remap.isEmpty ? old : remap[Int(old)] }

    public func encode(_ text: String, addSpecialTokens: Bool = true) -> Encoding {
        var ids: [Int32] = []
        var offs: [Range<Int>] = []
        if addSpecialTokens { ids.append(bosID); offs.append(0..<0) }
        let norm = charsmap.normalize(text)
        for word in Self.whitespaceSplit(norm) {
            // Metaspace(prepend always)：每个词前加 ▁，对齐到词首字符。
            var w: [NormScalar] = [NormScalar(scalar: "\u{2581}", range: word[0].range)]
            w += word
            for (pieceID, range) in viterbi(w) {
                ids.append(mapID(pieceID)); offs.append(range)
            }
        }
        if addSpecialTokens { ids.append(eosID); offs.append(0..<0) }
        return Encoding(ids: ids, offsets: offs)
    }

    static func whitespaceSplit(_ s: [NormScalar]) -> [[NormScalar]] {
        var out: [[NormScalar]] = []
        var cur: [NormScalar] = []
        for x in s {
            if x.scalar.properties.isWhitespace { if !cur.isEmpty { out.append(cur); cur = [] } } else { cur.append(x) }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    /// Unigram 最优切分。未登录字符：分数 = minScore - 10（与 HF kUnkPenalty 一致），连续 unk 合并。
    func viterbi(_ w: [NormScalar]) -> [(Int32, Range<Int>)] {
        let n = w.count
        let unkScore = minScore - 10
        var best = [Float](repeating: -.infinity, count: n + 1)
        var back = [(start: Int, id: Int32)](repeating: (0, -1), count: n + 1)
        best[0] = 0
        let scalars = w.map(\.scalar)
        for i in 0..<n where best[i] > -.infinity {
            var hasSingle = false
            var key = String.UnicodeScalarView()
            for j in i..<min(n, i + maxPieceScalars) {
                key.append(scalars[j])
                if let p = pieces[String(key)] {
                    if j == i { hasSingle = true }
                    let s = best[i] + p.score
                    if s > best[j + 1] { best[j + 1] = s; back[j + 1] = (i, p.id) }
                }
            }
            if !hasSingle {
                let s = best[i] + unkScore
                if s > best[i + 1] { best[i + 1] = s; back[i + 1] = (i, unkID) }
            }
        }
        var segs: [(Int, Int, Int32)] = []
        var k = n
        while k > 0 { let b = back[k]; segs.append((b.start, k, b.id)); k = b.start }
        segs.reverse()
        // 合并连续 unk
        var fused: [(Int, Int, Int32)] = []
        for s in segs {
            if s.2 == unkID, let last = fused.last, last.2 == unkID { fused[fused.count - 1].1 = s.1 } else { fused.append(s) }
        }
        return fused.map { a, b, id in
            let lo = w[a..<b].map(\.range.lowerBound).min() ?? 0
            let hi = w[a..<b].map(\.range.upperBound).max() ?? lo
            return (id, lo..<hi)
        }
    }
}

/// 规范化后的一个 Unicode 标量，及其在原文中的 UTF-16 区间。
struct NormScalar: Sendable {
    var scalar: Unicode.Scalar
    var range: Range<Int>
}

/// SentencePiece precompiled charsmap（darts-clone 双数组 trie + 规范化字符串池），移植自 HF spm_precompiled。
struct PrecompiledCharsmap: Sendable {
    let trie: [UInt32]
    let normalized: [UInt8]

    init(_ data: Data) throws {
        let bytes = [UInt8](data)
        guard bytes.count >= 4 else { throw XLMRTokenizer.LoadError.badFormat("charsmap") }
        let trieSize = Int(UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24)
        let n = trieSize / 4
        var t = [UInt32](repeating: 0, count: n)
        for i in 0..<n {
            let o = 4 + i * 4
            t[i] = UInt32(bytes[o]) | UInt32(bytes[o + 1]) << 8 | UInt32(bytes[o + 2]) << 16 | UInt32(bytes[o + 3]) << 24
        }
        trie = t
        normalized = Array(bytes[(4 + trieSize)...])
    }

    private func commonPrefixFirst(_ key: [UInt8]) -> Int? {
        var pos = 0
        var unit = trie[pos]
        pos ^= Self.offset(unit)
        for c in key {
            if c == 0 { break }
            pos ^= Int(c)
            guard pos < trie.count else { return nil }
            unit = trie[pos]
            if Self.label(unit) != UInt32(c) { return nil }
            pos ^= Self.offset(unit)
            if Self.hasLeaf(unit) { return Int(Self.value(trie[pos])) }
        }
        return nil
    }

    static func hasLeaf(_ u: UInt32) -> Bool { (u >> 8) & 1 == 1 }
    static func value(_ u: UInt32) -> UInt32 { u & ((1 << 31) - 1) }
    static func label(_ u: UInt32) -> UInt32 { u & ((1 << 31) | 0xFF) }
    static func offset(_ u: UInt32) -> Int { Int((u >> 10) << ((u & (1 << 9)) >> 6)) }

    /// 返回规范化串；nil 表示不变。
    func transform(_ chunk: String) -> String? {
        guard let idx = commonPrefixFirst(Array(chunk.utf8)), idx < normalized.count else { return nil }
        var end = idx
        while end < normalized.count, normalized[end] != 0 { end += 1 }
        return String(decoding: normalized[idx..<end], as: UTF8.self)
    }

    /// 按字素簇规范化，并记录每个输出标量对应的原文 UTF-16 区间。
    func normalize(_ text: String) -> [NormScalar] {
        var out: [NormScalar] = []
        var u16 = 0
        for g in text {
            let gs = String(g)
            let gLen = gs.utf16.count
            if gs.utf8.count < 6, let rep = transform(gs) {
                for s in rep.unicodeScalars { out.append(.init(scalar: s, range: u16..<(u16 + gLen))) }
                u16 += gLen
                continue
            }
            for sc in gs.unicodeScalars {
                let l = String(sc).utf16.count
                if let rep = transform(String(sc)) {
                    for s in rep.unicodeScalars { out.append(.init(scalar: s, range: u16..<(u16 + l))) }
                } else {
                    out.append(.init(scalar: sc, range: u16..<(u16 + l)))
                }
                u16 += l
            }
        }
        return out
    }
}

struct ByteReader {
    let data: Data
    var pos: Int = 0
    init(data: Data) { self.data = data }
    mutating func bytes(_ n: Int) -> Data { defer { pos += n }; return data.subdata(in: (data.startIndex + pos)..<(data.startIndex + pos + n)) }
    mutating func u16() -> UInt16 { let b = bytes(2); return UInt16(b[b.startIndex]) | UInt16(b[b.startIndex + 1]) << 8 }
    mutating func u32() -> UInt32 { let b = [UInt8](bytes(4)); return UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24 }
    mutating func f32() -> Float { Float(bitPattern: u32()) }
}
