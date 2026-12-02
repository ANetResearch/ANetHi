// Port of ANetCore identity/identity.go, identity/extend.go (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

public enum KeyStatus: String, Sendable { case active, rotated, deactivated }

public struct KeyState: Equatable, Sendable {
    public var aid = ""
    /// Signing key of this state (the key the event introduced); empty for the dip's own state.
    public var currentKey: [UInt8]? = nil
    public var keyStateSeq: UInt64 = 0
    public var status: KeyStatus = .active
    public var lastEventID = ""
    public var toad: UInt64 = 0
    public var witness = ""
    public var supersededAt: UInt64 = 0
    public var retiredUrgently = false
}

public enum KEL {
    static func err(_ s: String) -> WireError { WireError.badKEL(s) }

    /// Validate a KEL against the KEL v2 rules and return the KeyState after each event (index i = state at seq i).
    public static func replay(_ kel: [SignedEvent]) throws -> [KeyState] {
        guard !kel.isEmpty else { throw err("identity: empty KEL") }
        var states = [KeyState](); states.reserveCapacity(kel.count)
        var prior = KeyState()
        var committed: [UInt8] = []
        var lastTS: UInt64 = 0
        for (i, se) in kel.enumerated() {
            let e = se.event
            guard e.kelType == KeyEvent.kelType else { throw KeyEvent.errKELv1 }
            if i == 0 {
                try checkInception(e)
            } else {
                guard e.aid == prior.aid else { throw err("identity: event AID mismatch") }
                guard e.seq == prior.keyStateSeq + 1 else { throw err("identity: non-monotonic seq \(e.seq) after \(prior.keyStateSeq)") }
                guard e.prev == prior.lastEventID else { throw err("identity: broken prev linkage") }
                guard prior.status != .deactivated else { throw err("identity: event after deactivation") }
                guard e.type == EventType.rotation || e.type == EventType.deactivation else { throw err("identity: unsupported event type \"\(e.type)\"") }
                try checkShape(e)
                guard e.ts > lastTS else { throw err("identity: event ts must be greater than the previous event's") }
                if e.type == EventType.rotation { try checkRotation(e, prior) } else { try checkDeactivation(e) }
                guard sha256(e.keys[0]) == committed else { throw err("identity: \(e.type) key does not match pre-committed digest") }
            }
            let pre = try e.preimage()
            let id = CID.dagCBOR(pre)
            guard se.eventID == id else { throw err("identity: event_id is not the CID of the event") }
            guard se.sig.count == 64 else { throw err("identity: event signature is not 64 bytes") }
            guard Ed25519.verify(pub: e.keys[0], message: pre, sig: se.sig) else {
                throw err(e.type == EventType.inception ? "identity: icp not self-signed by its key" : "identity: \(e.type) not signed by the key it reveals")
            }
            var next = KeyState()
            switch e.type {
            case EventType.inception:
                next = KeyState(aid: id, currentKey: e.keys[0], keyStateSeq: 0, status: .active, lastEventID: id, toad: e.toad ?? 0)
                committed = e.nextDigest
            case EventType.rotation:
                next = KeyState(aid: prior.aid, currentKey: e.keys[0], keyStateSeq: e.seq, status: .active, lastEventID: id, toad: prior.toad)
                if e.witnesses.count == 1 { next.witness = e.witnesses[0] }
                committed = e.nextDigest
            default:
                next = KeyState(aid: prior.aid, currentKey: nil, keyStateSeq: e.seq, status: .deactivated, lastEventID: id, toad: prior.toad, witness: prior.witness)
                committed = []
            }
            lastTS = e.ts
            prior = next
            states.append(next)
        }
        // markSuperseded: state i is replaced by event i+1
        if states.count > 1 {
            for i in 0..<(states.count - 1) {
                let e = kel[i + 1].event
                if states[i].status == .active { states[i].status = .rotated }
                states[i].supersededAt = e.ts
                states[i].retiredUrgently = e.type == EventType.deactivation || e.emergency
            }
        }
        return states
    }

    static func checkShape(_ e: KeyEvent) throws {
        guard e.threshold == 1 else { throw err("identity: kt must be 1") }
        guard e.keys.count == 1, e.keys[0].count == 32 else { throw err("identity: \(e.type) needs exactly one 32-byte Ed25519 key") }
        guard !SmallOrder.isSmallOrder(e.keys[0]) else { throw err("identity: \(e.type) key is a point of small order") }
        guard e.ts != 0 else { throw err("identity: event ts must be greater than 0") }
    }

    static func checkInception(_ e: KeyEvent) throws {
        guard e.type == EventType.inception else { throw err("identity: first event must be icp") }
        guard e.seq == 0 else { throw err("identity: icp seq must be 0") }
        guard e.aid.isEmpty, e.prev.isEmpty else { throw err("identity: icp must not carry aid or prev") }
        try checkShape(e)
        guard e.nextDigest.count == 32 else { throw err("identity: icp needs a 32-byte next-key digest") }
        guard let t = e.toad else { throw err("identity: icp must carry toad") }
        guard t == 0 || t == 1 else { throw err("identity: toad must be 0 or 1") }
        guard e.witnesses.isEmpty else { throw err("identity: icp must not carry witnesses") }
        guard !e.emergency else { throw err("identity: icp must not carry emergency") }
    }

    static func checkRotation(_ e: KeyEvent, _ prior: KeyState) throws {
        guard e.nextDigest.count == 32 else { throw err("identity: rot needs a 32-byte next-key digest") }
        guard let t = e.toad else { throw err("identity: rot must carry toad") }
        guard t == prior.toad else { throw err("identity: rot changes toad") }
        if prior.toad == 0 {
            guard e.witnesses.isEmpty else { throw err("identity: rot of a toad-0 identity must not carry witnesses") }
            return
        }
        if e.witnesses.isEmpty { throw err("identity: rot of a toad-1 identity must name its witness") }
        if e.witnesses.count > 1 { throw err("identity: rot must name exactly one witness") }
        if !AID.isValid(e.witnesses[0]) { throw err("identity: rot witness is not a valid AID") }
        if e.witnesses[0] == prior.aid { throw err("identity: rot names its own AID as witness") }
    }

    static func checkDeactivation(_ e: KeyEvent) throws {
        if !e.nextDigest.isEmpty { throw err("identity: dip must not carry next") }
        if !e.witnesses.isEmpty { throw err("identity: dip must not carry witnesses") }
        if e.toad != nil { throw err("identity: dip must not carry toad") }
        if e.emergency { throw err("identity: dip must not carry emergency") }
    }

    /// The AID a KEL replays to.
    public static func replayedAID(_ kel: [SignedEvent]) throws -> String {
        guard let last = try replay(kel).last else { throw err("identity: empty KEL") }
        return last.aid
    }

    /// Verify a signed object against a KEL (Go `VerifyObject`). Errors carry the Go reason in `reason`.
    public static func verifyObject(_ kel: [SignedEvent], signerAID: String, keyStateSeq: UInt64, msgTime: UInt64, preimage: [UInt8], sig: [UInt8]) throws {
        let states: [KeyState]
        do { states = try replay(kel) } catch let w as WireError { throw WireError("UNKNOWN_AID", w.detail) }
        guard let final = states.last, final.aid == signerAID else { throw WireError("UNKNOWN_AID", "KEL AID does not match signer_aid") }
        guard keyStateSeq < UInt64(states.count) else { throw WireError("KEY_STATE_DOWNGRADE", "declared key_state_seq beyond KEL") }
        let ks = states[Int(keyStateSeq)]
        guard ks.status != .deactivated else { throw WireError("REVOKED_KEY", "AID deactivated at this key_state_seq") }
        guard let key = ks.currentKey, key.count == 32 else { throw WireError("UNKNOWN_AID", "no current key at declared key_state_seq") }
        guard Ed25519.verify(pub: key, message: preimage, sig: sig) else { throw WireError("INVALID_SIGNATURE", "signature does not verify under key at key_state_seq") }
        if ks.status == .active { return }
        if msgTime == 0 { throw WireError("REVOKED_KEY", "key_state_seq retired by a later event, and the object carries no time") }
        if msgTime >= ks.supersededAt { throw WireError("REVOKED_KEY", "key_state_seq retired by a later event at or before the object's time") }
    }

    /// May something signed under `ks` still be accepted when it arrived at `arrival` (unix ms)?
    public static func retiredUsableAt(_ ks: KeyState, arrival: UInt64) -> Bool {
        switch ks.status {
        case .active: return true
        case .rotated: break
        case .deactivated: return false
        }
        let grace = ks.retiredUrgently ? 0 : Limits.rotationGraceMS
        return arrival <= ks.supersededAt || arrival - ks.supersededAt <= grace
    }

    public static func senderKeyUsable(_ ks: KeyState, arrival: UInt64) -> Bool {
        if ks.retiredUrgently { return false }
        return retiredUsableAt(ks, arrival: arrival)
    }

    // MARK: extend / merge
    public static let errRollback = "identity: KEL rollback (candidate is a strict prefix of the known KEL)"
    public static let errFork = "identity: KEL fork (the KELs disagree on a key event)"

    /// nil when `next` replays and `old` is a prefix of `next` (compared by event preimage); otherwise a fork or rollback error
    /// (reason `kel-fork` / `kel-rollback`) or the replay error.
    public static func extends(old: [SignedEvent], next: [SignedEvent]) throws {
        do { _ = try replay(next) } catch let w as WireError { throw WireError.badKEL("identity: candidate KEL does not replay: \(w.detail)") }
        let n = min(old.count, next.count)
        for i in 0..<n where try old[i].event.preimage() != next[i].event.preimage() {
            throw WireError("kel-fork", "\(errFork): event \(i) differs")
        }
        if next.count < old.count { throw WireError("kel-rollback", "\(errRollback): candidate has \(next.count) events, known KEL has \(old.count)") }
    }

    /// R-9 / R-10: refuse a new event dated later than now + 5 min (and, for the first witness, earlier than now - 5 min).
    public static func checkNewEvents(old: [SignedEvent], next: [SignedEvent], now: UInt64, isFirstWitness: ((KeyEvent) -> Bool)? = nil) throws {
        guard next.count > old.count else { return }
        for i in old.count..<next.count {
            let e = next[i].event
            if e.ts > now && e.ts - now > Limits.kelEventWindowMS {
                throw WireError("kel-from-future", "identity: new KEL event is from the future: seq \(e.seq) ts \(e.ts), now \(now)")
            }
            if let f = isFirstWitness, f(e), e.ts < now, now - e.ts > Limits.kelEventWindowMS {
                throw WireError("kel-too-old", "identity: new KEL event is too old for its witness: seq \(e.seq) ts \(e.ts), now \(now)")
            }
        }
    }

    public struct MergeResult: Sendable { public let use: [SignedEvent]; public let replace: Bool }

    /// Go `mergeKEL`: trust on first use; an extension replaces; a shorter prefix keeps the stored one; a fork throws.
    /// New events are bound by `checkNewEvents` against `now` when they replace the stored KEL.
    public static func merge(stored: [SignedEvent], incoming: [SignedEvent], now: UInt64) throws -> MergeResult {
        if stored.isEmpty {
            try checkNewEvents(old: [], next: incoming, now: now)
            return MergeResult(use: incoming, replace: true)
        }
        do {
            try extends(old: stored, next: incoming)
        } catch let w as WireError where w.reason == "kel-rollback" {
            return MergeResult(use: stored, replace: false)
        }
        let replace = incoming.count > stored.count
        if replace { try checkNewEvents(old: stored, next: incoming, now: now) }
        return MergeResult(use: incoming, replace: replace)
    }
}
