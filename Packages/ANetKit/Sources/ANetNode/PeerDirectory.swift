import Foundation
import ANetWire

// Finding a peer's verified KEL and key set (Doc10 8.3): the stored copy while it has a usable key, else the directory bucket.

extension ANetNode {
    /// POST /directory:bucket for `aid`'s hash prefix and open the one box that opens under that AID (Doc10 8.3).
    func directoryLookup(aid: String) async throws -> DirEntry {
        guard let hub else { throw NodeError.notConfigured }
        let h = try DirBox.hash(aid: aid)
        let bits = max(0, min(dirMaxBits, 10))
        let prefix = try DirBox.prefix(h: h, bits: bits)
        var cursor: String?
        var partial = false
        for _ in 0..<8 {
            var body: [String: Any] = ["prefix": B64URL.encode(prefix), "bits": bits]
            if let c = cursor { body["cursor"] = c }
            let r = try await hub.anonymous(method: "POST", path: "/directory:bucket", json: JSONBody(body), timeout: 12).ok()
            guard let j = r.json else { throw HubError(status: r.status, reason: "bad_directory_answer", body: r.body) }
            for e in (j["entries"] as? [[String: Any]]) ?? [] {
                guard let hs = e["h"] as? String, let hb = B64URL.decodeStrict(hs, count: 32), hb == h, let bs = e["box"] as? String, let box = B64URL.decodeStrict(bs) else { continue }
                if let entry = try? DirBox.open(aid: aid, h: h, box: box) { return entry }
            }
            partial = partial || ((j["partial"] as? Bool) ?? false)
            cursor = j["next"] as? String
            if cursor == nil || cursor!.isEmpty { break }
        }
        throw NodeError.noUsableKeys(partial ? "directory_partial" : "recipient_unknown")
    }

    /// The peer's KEL and verified key set with a key usable now. Stored copies first; `force` (after `kid_stale`) goes to the directory.
    func peerKeys(for aid: String, force: Bool) async throws -> (kel: [SignedEvent], set: EncKeySet) {
        let t = now
        func fromStored(kelB: [SignedEvent], keys: [UInt8]?) -> (kel: [SignedEvent], set: EncKeySet)? {
            guard !kelB.isEmpty, let keys, let signed = try? SignedEncKeySet.unmarshal(keys),
                  let set = try? KeySets.verify(signed, expectAID: aid, kel: kelB, now: t), (try? KeySets.select(set, now: t)) != nil else { return nil }
            return (kelB, set)
        }
        let peer = store.peer(aid)
        if !force, let p = peer, let r = fromStored(kelB: p.kel, keys: p.keyset) { return r }
        if !force, let h = (try? store.db.query("SELECT kel, keys FROM held WHERE from_aid=? ORDER BY created_at DESC LIMIT 1", [.text(aid)]))?.first,
           let kel = try? Envelope.parseKEL(h.blob(0)), let r = fromStored(kelB: kel, keys: h.optBlob(1)) { return r }
        let entry = try await directoryLookup(aid: aid)
        let kel = try Envelope.parseKEL(entry.kel)
        let states = try KEL.replay(kel)
        guard states.last?.aid == aid else { throw NodeError.noUsableKeys("directory entry names another AID") }
        let signed = try SignedEncKeySet.unmarshal(entry.keys)
        let set = try KeySets.verify(signed, expectAID: aid, kel: kel, now: t)
        _ = try KeySets.select(set, now: t)
        if let p = peer {
            let merged = (try? KEL.merge(stored: p.kel, incoming: kel, now: t).use) ?? p.kel
            _ = try? store.db.exec("UPDATE peer SET kel=?, keyset=?, keyset_seq=?, keys_checked_at=? WHERE aid=?",
                               [.blob((try? KELCodec.marshal(merged)) ?? []), .blob(entry.keys), .u(set.seq), .u(t), .text(aid)])
            return (merged, set)
        }
        return (kel, set)
    }
}
