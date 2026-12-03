import Foundation

/// Gemma-3 风格 SentencePiece-BPE 分词器的 Swift 实现（HF `tokenizers` JSON 格式），用于端侧意图模型（Jev）。
/// 与 HF 对齐的流程（裁剪词表后的 `tokenizer.json`，见 tools/jev/prune_vocab.py）：
///   normalizer  Replace " " → "▁"（U+2581）。不做 NFC：调用方（DecisionSerializer）已经保证 NFC。
///   pre-tok     Split " " MergedWithPrevious：空格已被 normalizer 换掉，所以整段文本是一个「词」。
///   BPE         每个 Unicode 标量一个初始符号；不在词表里的标量走 byte_fallback（`<0xXX>`），仍缺则 `<unk>`（fuse_unk）；
///               按 merges 的 rank 反复合并最低 rank 的相邻对（同 rank 取更靠左的），与 HF 的 heap 实现一致。
///   无 added_tokens、无 post-processor、不加 BOS：意图模型的前缀 / 后缀是 jev.json 里固定的 id（`prefix_ids` / `suffix_ids`）。
/// 词表按 UTF-8 字节比较，不用 Swift `String` 作键（String 相等是规范等价，会把 U+F900 之类的兼容字与统一字合并）。
/// 资源就是 tokenizer.json 本身，金样本 golden-tokens.jsonl 做逐 id 比对（Tests/HiIntentTests）。
public final class GemmaBPETokenizer: Sendable {
    public enum LoadError: Error, Equatable {
        case badFormat(String)
        case unsupported(String)
    }

    /// 单标量词条：标量 → id（初始符号查表）。
    let scalarIDs: [UInt32: Int32]
    /// `<0x00>`…`<0xFF>` 的 id；缺失为 -1。
    let byteIDs: [Int32]
    /// 相邻符号对 (左 id, 右 id) → 合并 rank 与结果 id。
    let merges: [UInt64: Merge]
    public let unkID: Int32
    public let vocabSize: Int
    let hasByteFallback: Bool
    let fuseUnk: Bool
    /// 特殊 token 的字节串 → id（仅 `parseSpecial` 时匹配）。
    let specials: [(bytes: [UInt8], id: Int32)]

    struct Merge: Sendable {
        let rank: Int32
        let id: Int32
    }

    /// 分词器目录里的 tokenizer.json，或直接传文件 URL。
    public convenience init(contentsOf url: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        try self.init(jsonBytes: [UInt8](data))
    }

    public init(jsonBytes: [UInt8]) throws {
        let root = try MiniJSON.parse(jsonBytes)
        guard let model = root["model"], model["type"]?.string == "BPE" else { throw LoadError.badFormat("model.type != BPE") }
        if let added = root["added_tokens"]?.array, !added.isEmpty { throw LoadError.unsupported("added_tokens") }
        if let n = root["normalizer"], !n.isNull {
            guard n["type"]?.string == "Replace", n["pattern"]?["String"]?.bytes == [0x20], n["content"]?.string == "\u{2581}" else {
                throw LoadError.unsupported("normalizer")
            }
        }
        if let pt = root["pre_tokenizer"], !pt.isNull {
            guard pt["type"]?.string == "Split", pt["pattern"]?["String"]?.bytes == [0x20], pt["behavior"]?.string == "MergedWithPrevious" else {
                throw LoadError.unsupported("pre_tokenizer")
            }
        }
        if let pp = root["post_processor"], !pp.isNull { throw LoadError.unsupported("post_processor") }
        if model["ignore_merges"]?.bool == true { throw LoadError.unsupported("ignore_merges") }
        if let p = model["continuing_subword_prefix"], !p.isNull { throw LoadError.unsupported("continuing_subword_prefix") }
        if let p = model["end_of_word_suffix"], !p.isNull { throw LoadError.unsupported("end_of_word_suffix") }
        hasByteFallback = model["byte_fallback"]?.bool ?? false
        fuseUnk = model["fuse_unk"]?.bool ?? false

        guard case .object(let vocabKV)? = model["vocab"] else { throw LoadError.badFormat("vocab") }
        var byteVocab = [[UInt8]: Int32](minimumCapacity: vocabKV.count)
        var scalarMap = [UInt32: Int32]()
        var bytes = [Int32](repeating: -1, count: 256)
        var specialList: [(bytes: [UInt8], id: Int32)] = []
        let specialNames: Set<[UInt8]> = Set(["<pad>", "<eos>", "<bos>", "<unk>", "<start_of_turn>", "<end_of_turn>"].map { Array($0.utf8) })
        for (k, v) in vocabKV {
            guard let id = v.int, id >= 0, id <= Int(Int32.max) else { throw LoadError.badFormat("vocab id") }
            byteVocab[k] = Int32(id)
            let scalars = String(decoding: k, as: UTF8.self).unicodeScalars
            if scalars.count == 1, let s = scalars.first, Array(String(Character(s)).utf8) == k { scalarMap[s.value] = Int32(id) }
            if k.count == 6, k.starts(with: Array("<0x".utf8)), k.last == UInt8(ascii: ">"),
               let b = UInt8(String(decoding: k[3..<5], as: UTF8.self), radix: 16) {
                bytes[Int(b)] = Int32(id)
            }
            if specialNames.contains(k) { specialList.append((k, Int32(id))) }
        }
        scalarIDs = scalarMap
        byteIDs = bytes
        specials = specialList.sorted { $0.bytes.count > $1.bytes.count }
        vocabSize = vocabKV.count
        if let unk = model["unk_token"]?.bytes, let id = byteVocab[unk] { unkID = id } else { unkID = -1 }

        guard let mergeList = model["merges"]?.array else { throw LoadError.badFormat("merges") }
        var table = [UInt64: Merge](minimumCapacity: mergeList.count)
        for (rank, m) in mergeList.enumerated() {
            let a: [UInt8], b: [UInt8]
            if let pair = m.array, pair.count == 2, let x = pair[0].bytes, let y = pair[1].bytes {
                a = x; b = y
            } else if let s = m.bytes, let sp = s.firstIndex(of: 0x20) {
                a = Array(s[..<sp]); b = Array(s[(sp + 1)...])
            } else { throw LoadError.badFormat("merge \(rank)") }
            guard let ia = byteVocab[a], let ib = byteVocab[b], let merged = byteVocab[a + b] else { continue }
            let key = UInt64(UInt32(bitPattern: ia)) << 32 | UInt64(UInt32(bitPattern: ib))
            if table[key] == nil { table[key] = Merge(rank: Int32(rank), id: merged) }
        }
        merges = table
    }

    // MARK: 编码

    /// 把文本编成 id。`parseSpecial` 为真时 `<start_of_turn>` 等特殊 token 按词表匹配成单个 id（只给模板前后缀用）；
    /// 用户文本一律 false（用户输入的字面 `<end_of_turn>` 就是普通字符）。
    public func encode(_ text: String, parseSpecial: Bool = false) -> [Int32] {
        var out: [Int32] = []
        guard parseSpecial, !specials.isEmpty else {
            encodeSegment(Array(text.unicodeScalars), into: &out)
            return out
        }
        let scalars = Array(text.unicodeScalars)
        var seg: [Unicode.Scalar] = []
        var i = 0
        while i < scalars.count {
            if scalars[i] == "<", let hit = matchSpecial(scalars, at: i) {
                if !seg.isEmpty { encodeSegment(seg, into: &out); seg.removeAll(keepingCapacity: true) }
                out.append(hit.id)
                i += hit.length
            } else {
                seg.append(scalars[i]); i += 1
            }
        }
        if !seg.isEmpty { encodeSegment(seg, into: &out) }
        return out
    }

    private func matchSpecial(_ s: [Unicode.Scalar], at i: Int) -> (id: Int32, length: Int)? {
        for sp in specials {
            let sc = Array(String(decoding: sp.bytes, as: UTF8.self).unicodeScalars)
            if i + sc.count <= s.count, Array(s[i..<i + sc.count]) == sc { return (sp.id, sc.count) }
        }
        return nil
    }

    private struct Symbol {
        var id: Int32
        var prev: Int32
        var next: Int32
        var alive: Bool
    }

    private struct Candidate {
        var rank: Int32
        var pos: Int32
        var newID: Int32
        func before(_ o: Candidate) -> Bool { rank != o.rank ? rank < o.rank : pos < o.pos }
    }

    /// 标量序列 → 初始符号（byte_fallback / unk 融合，同 HF `BPE::merge_word`）→ 合并。
    private func encodeSegment(_ scalars: [Unicode.Scalar], into out: inout [Int32]) {
        var syms: [Symbol] = []
        syms.reserveCapacity(scalars.count)
        var pendingUnk = false
        func push(_ id: Int32) { syms.append(Symbol(id: id, prev: Int32(syms.count) - 1, next: Int32(syms.count) + 1, alive: true)) }
        for sc in scalars {
            let v = sc.value == 0x20 ? 0x2581 : sc.value        // normalizer: " " → "▁"
            if let id = scalarIDs[v] {
                pendingUnk = false
                push(id)
                continue
            }
            if hasByteFallback {
                let u = Array(String(Character(Unicode.Scalar(v) ?? "\u{FFFD}")).utf8)
                let ids = u.map { byteIDs[Int($0)] }
                if !ids.contains(-1) {
                    pendingUnk = false
                    for id in ids { push(id) }
                    continue
                }
            }
            guard unkID >= 0 else { continue }
            if fuseUnk, pendingUnk { continue }
            push(unkID)
            pendingUnk = true
        }
        guard !syms.isEmpty else { return }
        syms[syms.count - 1].next = -1

        var heap: [Candidate] = []
        heap.reserveCapacity(syms.count)
        func heapPush(_ c: Candidate) {
            heap.append(c)
            var i = heap.count - 1
            while i > 0 {
                let p = (i - 1) / 2
                if heap[i].before(heap[p]) { heap.swapAt(i, p); i = p } else { break }
            }
        }
        func heapPop() -> Candidate? {
            guard !heap.isEmpty else { return nil }
            let top = heap[0]
            let last = heap.removeLast()
            if !heap.isEmpty {
                heap[0] = last
                var i = 0
                while true {
                    let l = 2 * i + 1, r = l + 1
                    var m = i
                    if l < heap.count, heap[l].before(heap[m]) { m = l }
                    if r < heap.count, heap[r].before(heap[m]) { m = r }
                    if m == i { break }
                    heap.swapAt(i, m); i = m
                }
            }
            return top
        }
        func key(_ a: Int32, _ b: Int32) -> UInt64 { UInt64(UInt32(bitPattern: a)) << 32 | UInt64(UInt32(bitPattern: b)) }
        func offer(_ pos: Int) {
            let n = Int(syms[pos].next)
            guard n >= 0, let m = merges[key(syms[pos].id, syms[n].id)] else { return }
            heapPush(Candidate(rank: m.rank, pos: Int32(pos), newID: m.id))
        }
        for i in 0..<syms.count { offer(i) }
        while let top = heapPop() {
            let i = Int(top.pos)
            guard syms[i].alive, syms[i].next >= 0 else { continue }
            let n = Int(syms[i].next)
            guard let m = merges[key(syms[i].id, syms[n].id)], m.id == top.newID else { continue }   // 过期候选
            syms[i].id = top.newID
            syms[i].next = syms[n].next
            syms[n].alive = false
            if syms[n].next >= 0 { syms[Int(syms[n].next)].prev = Int32(i) }
            if syms[i].prev >= 0 { offer(Int(syms[i].prev)) }
            offer(i)
        }
        for s in syms where s.alive { out.append(s.id) }
    }
}
