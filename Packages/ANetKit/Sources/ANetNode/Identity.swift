import Foundation
import ANetWire

/// What `NodeIdentity.check` finds (spec 1.5a item 4).
public enum IdentityCheck: Equatable, Sendable {
    case fresh                 // nothing anywhere: create lazily
    case reinstall             // keychain items, no database: the old AID cannot be resumed
    case keysMissing           // database, no keys: never regenerate under the same AID
    case mismatch              // tip key, install id or recovery commitment disagree
    case unavailable           // -25308 or a locked database: do nothing, retry after first unlock
    case ok
}

/// Identity creation and signing over a `Keystore` and the node database (Doc10 4.4, spec 1.5, 1.5a).
struct NodeIdentity {
    let keystore: Keystore
    let store: NodeStore
    let random: RandomSource

    /// Write, read back, compare (spec 1.5a item 1). The Keychain implementation already reads back; this also covers the others.
    func putVerified(_ name: KeyName, _ value: [UInt8]) throws {
        try keystore.put(name, Data(value))
        guard let back = try keystore.get(name), Array(back) == value else { throw KeystoreError.readBackMismatch }
    }

    func seed(_ name: KeyName) throws -> [UInt8]? { try keystore.get(name).map { Array($0) } }

    // MARK: check (pure over the two stores)

    static func check(keystore: Keystore, store: NodeStore) -> IdentityCheck {
        let sign: Data?, rs: Data?, install: Data?
        do { sign = try keystore.get(.signCurrent); rs = try keystore.get(.rs); install = try keystore.get(.install) }
        catch { return .unavailable }
        let kel: [SignedEvent]
        do { kel = try store.readKEL() }
        catch is KELDecodeFailure { return .mismatch }
        catch { return .unavailable }                      // a read error never means "empty": nothing is created or wiped
        let haveKeys = sign != nil || rs != nil || install != nil
        if kel.isEmpty {
            return haveKeys ? .reinstall : .fresh
        }
        guard let sign, let rs, let install else { return .keysMissing }
        guard store.kvText("install_id") == Hex.encode(Array(install)) else { return .mismatch }
        guard let tip = kel.last, let tipKey = tip.event.keys.first, (try? Ed25519.publicKey(seed: Array(sign))) == tipKey else { return .mismatch }
        let aid = kel[0].eventID
        // The tip must still commit to the keys we hold: k1 before the witness rot, the recovery seed after it.
        let want: [UInt8]?
        if tip.event.seq == 0 {
            guard let k1 = try? keystore.get(.k1) else { return .keysMissing }
            want = (try? Ed25519.publicKey(seed: Array(k1))).map { sha256($0) }
        } else {
            want = try? RecoverySeed.nextDigest(rs: Array(rs), aid: aid, seq: tip.event.seq + 1)
        }
        guard let want, want == tip.event.nextDigest else { return .mismatch }
        return .ok
    }

    // MARK: create

    /// Generate -> write -> read back -> only then sign and persist the icp (spec 1.5a item 1). Never called in response to an error.
    func create(now: UInt64, name: String) throws -> (aid: String, kel: [SignedEvent]) {
        let rs = random.bytes(32), k0 = random.bytes(32), k1 = random.bytes(32), install = random.bytes(16)
        try putVerified(.install, install)
        try putVerified(.rs, rs)
        try putVerified(.k0, k0)
        try putVerified(.k1, k1)
        try putVerified(.signCurrent, k0)
        let icp = try KELBuilder.inception(k0Pub: Ed25519.publicKey(seed: k0), nextDigest: sha256(Ed25519.publicKey(seed: k1)), ts: now, toad: KELBuilder.toadAgent) {
            try Ed25519.sign(seed: k0, message: $0)
        }
        try store.db.transaction {
            try store.appendKEL(icp)
            try store.kvSet("install_id", Hex.encode(install))
            try store.kvSet("node_name", name)
        }
        return (icp.eventID, [icp])
    }

    /// Deletes every `chat.anet.hi.node` item. Only for the two explicit paths of the table in 1.5a (reinstall, "Reset identity").
    func wipeKeys() throws {
        for n in try keystore.names(prefix: "") { try keystore.delete(n) }
    }

    // MARK: signing

    var kel: [SignedEvent] { store.ownKEL() }
    var aid: String? { kel.first?.eventID }

    /// The signer of the current tip (seq 0 with k0 before the witness rot is adopted, seq 1 with k1 after).
    func currentSigner() throws -> SeedSigner {
        guard let aid, let tip = kel.last else { throw NodeError.identityKeysMissing }
        guard let s = try seed(.signCurrent) else { throw NodeError.identityKeysMissing }
        return SeedSigner(aid: aid, keyStateSeq: tip.event.seq, seed: s)
    }

    var isWitnessed: Bool { guard let tip = kel.last else { return false }; return tip.event.toad == 1 && !(tip.event.witnesses.first ?? "").isEmpty }
    var witness: String? { kel.last?.event.witnesses.first }

    /// Doc10 4.4: the first rot, naming the hub as witness. `ts` within 5 minutes of the hub clock; rebuilt (never reused) when refused.
    func prepareWitnessRot(hubAID: String, now: UInt64) throws -> SignedEvent {
        guard let icp = kel.first, kel.count == 1 else { throw NodeError.invalid("the identity already has a witness") }
        guard let rs = try seed(.rs), let k1 = try seed(.k1) else { throw NodeError.identityKeysMissing }
        let next = try RecoverySeed.nextDigest(rs: rs, aid: icp.eventID, seq: 2)
        // KEL timestamps never go back: an icp made while the clock was ahead delays the rot until the clock has caught up (the hub's
        // `kel_ts_out_of_window` keeps it out until then).
        return try KELBuilder.witnessDesignation(icp: icp, k1Seed: k1, next: next, witness: hubAID, ts: max(now, icp.event.ts + 1))
    }

    /// The signer a registration of [icp, rot1] uses: k1 at seq 1.
    func rotSigner(aid: String) throws -> SeedSigner {
        guard let k1 = try seed(.k1) else { throw NodeError.identityKeysMissing }
        return SeedSigner(aid: aid, keyStateSeq: 1, seed: k1)
    }

    /// The hub accepted [icp, rot1]: persist the rot, make k1 the current key, drop k0 (spec 1.5).
    func adoptRot(_ rot: SignedEvent) throws {
        guard let k1 = try seed(.k1) else { throw NodeError.identityKeysMissing }
        // Order matters for a kill between steps: KEL first, then the signing key, then k0. `repair` finishes whatever was interrupted.
        try store.db.transaction { try store.appendKEL(rot) }
        try putVerified(.signCurrent, k1)
        try keystore.delete(.k0)
    }

    /// Finishes an interrupted `adoptRot`: the tip is the rot (seq 1) but sign.current still holds k0 or k0 is still stored.
    /// Idempotent; touches nothing unless the rot is in the KEL and k1 matches its key.
    static func repair(keystore: Keystore, store: NodeStore) {
        guard let kel = try? store.readKEL(), let tip = kel.last, tip.event.seq == 1, let tipKey = tip.event.keys.first,
              let k1 = try? keystore.get(.k1), (try? Ed25519.publicKey(seed: Array(k1))) == tipKey else { return }
        if let sign = try? keystore.get(.signCurrent), Array(sign) != Array(k1) { try? keystore.put(.signCurrent, k1) }
        if (try? keystore.get(.k0)) != nil { try? keystore.delete(.k0) }
    }
}
