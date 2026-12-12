// The learned-capability gate of connectivity v2 section 4.2.3 (SR-4, rev 3 N-7) and the newest-PeerCred order of section 4.2.4
// (rev 3 N-8), as the ANet daemon applies them. ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

/// Per peer X, whether the grants this identity writes to X carry the wire-4 keys (key 8, possibly empty, and key 7 when the rule-5
/// conditions hold). Pure value; the node persists it per peer.
///
/// - `yes` once any grant received from X carried key 7 or key 8 (the empty array included). It never reverts.
/// - `unknown`: every grant to X carries the keys (the probe) until a message that carried them is confirmed by X's dack; after
///   that, grants omit both keys until X's verdict. The probe never goes into a one-shot envelope.
/// - Verdict: only a grant in a message from X whose inner `ts` is later than the arrival of that confirming dack plus
///   `MaxSkewMillis` counts; if it carries neither key, the state becomes `no`.
/// - `no`: grants omit both keys; 7 days after entering `no` the state returns to `unknown` and a new probe cycle starts.
public struct GrantGate: Equatable, Sendable, Codable {
    public enum State: String, Equatable, Sendable, Codable { case unknown, yes, no }
    public static let reprobeAfterMS: UInt64 = 7 * Limits.dayMS
    public static let verdictSkewMS: UInt64 = UInt64(RelayAuth.maxSkewMillis)

    public private(set) var state: State = .unknown
    /// Arrival time of the dack that confirmed a message carrying the probe (unknown state), 0 while none.
    public private(set) var probeConfirmedAt: UInt64 = 0
    /// When the state became `no`, 0 otherwise.
    public private(set) var noSince: UInt64 = 0

    public init() {}
    public init(state: State, probeConfirmedAt: UInt64, noSince: UInt64) { self.state = state; self.probeConfirmedAt = probeConfirmedAt; self.noSince = noSince }

    /// The state at `now` after the 7-day re-probe of `no`.
    public mutating func advance(now: UInt64) {
        if state == .no, now >= noSince, now - noSince >= GrantGate.reprobeAfterMS { state = .unknown; probeConfirmedAt = 0; noSince = 0 }
    }

    /// Whether a grant written to X now carries the wire-4 keys. `oneShot`: the grant goes into a one-shot envelope.
    public mutating func carriesKeys(now: UInt64, oneShot: Bool) -> Bool {
        advance(now: now)
        switch state {
        case .yes: return true
        case .no: return false
        case .unknown: return !oneShot && probeConfirmedAt == 0
        }
    }

    /// X's dack confirmed a message whose grant carried the probe; `arrival` is when that dack arrived here.
    public mutating func probeConfirmed(arrival: UInt64) {
        if state == .unknown && probeConfirmedAt == 0 { probeConfirmedAt = max(arrival, 1) }
    }

    /// A verified grant from X arrived, in a message with inner time `innerTS`, at `now`.
    public mutating func grantReceived(carriesV2Keys: Bool, innerTS: UInt64, now: UInt64) {
        advance(now: now)
        if carriesV2Keys { state = .yes; probeConfirmedAt = 0; noSince = 0; return }
        guard state == .unknown, probeConfirmedAt != 0 else { return }
        let bound = probeConfirmedAt > UInt64.max - GrantGate.verdictSkewMS ? UInt64.max : probeConfirmedAt + GrantGate.verdictSkewMS
        if innerTS > bound { state = .no; noSince = max(now, 1); probeConfirmedAt = 0 }
    }
}

/// The ordering of PeerCreds held from one AID (section 4.2.4): the newest replaces every earlier one, "newest" by the inner message
/// time of the envelope that carried it, ties broken by the PeerCred's `exp`. An older one is ignored, so an envelope sealed before a
/// key rotation and delivered after `anet.peercred/1` cannot bring the old endpoint back.
public enum PeerCredOrder {
    /// Whether a PeerCred carried at message time `ts` with expiry `exp` replaces the one held (carried at `heldTS`, expiry `heldExp`).
    public static func replaces(ts: UInt64, exp: UInt64, heldTS: UInt64?, heldExp: UInt64?) -> Bool {
        guard let hts = heldTS, let hexp = heldExp else { return true }
        if ts != hts { return ts > hts }
        return exp > hexp
    }
}
