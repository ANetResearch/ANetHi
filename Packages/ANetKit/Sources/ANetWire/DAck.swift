// Port of ANetCore seal/dack.go (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation
import CryptoKit

public enum DAckOutcome: UInt8, Sendable { case processed = 1, refused = 2 }

public struct DAckNote: Equatable, Sendable {
    public var reason: String
    public var retryAfterS: UInt32
    public init(reason: String = "", retryAfterS: UInt32 = 0) { self.reason = reason; self.retryAfterS = retryAfterS }
}

/// Registered refusal note codes (Doc10 8.4, CORE seal/dack.go).
public enum NoteReason {
    public static let notAccepting = "not_accepting", denied = "denied", pendingFull = "pending_full", badRequest = "bad_request"
    public static let keyState = "key_state", capabilityNotPublic = "capability_not_public", busy = "busy"
}

/// The 32 bytes both ends of one envelope derive from the HPKE exporter (label "anet-dack/v1"): the recipient makes the delivery
/// token with it, the sender verifies it.
public struct AckKey: Equatable, Sendable {
    public static let length = 32
    public static let exporterContext = Array("anet-dack/v1".utf8)
    public let bytes: [UInt8]
    public init?(_ b: [UInt8]) { guard b.count == 32 else { return nil }; bytes = b }

    public static let handleLen = 16, tokenLen = 16, noteLen = 64, dackLen = 80, maxNoteReasonLen = 30, maxRetryAfterS: UInt32 = 86_400
    static let notePTLen = 1 + 4 + 1 + 30

    var isZero: Bool { !bytes.contains { $0 != 0 } }
    func mac(_ label: String, _ extra: [UInt8] = []) -> [UInt8] { HKDF256.hmac(key: bytes, Array(label.utf8) + extra) }

    public var handle: [UInt8] { Array(mac("anet-dack-handle/v1").prefix(16)) }
    public func token(_ o: DAckOutcome) -> [UInt8] { Array(mac("anet-dack-tok/v1", [o.rawValue]).prefix(16)) }
    var noteKey: [UInt8] { mac("anet-dack-note/v1") }

    static func encodeNotePT(_ n: DAckNote) -> [UInt8] {
        var pt = [UInt8](repeating: 0, count: notePTLen)
        pt[0] = 1
        let r = min(n.retryAfterS, maxRetryAfterS)
        pt[1] = UInt8(r >> 24); pt[2] = UInt8((r >> 16) & 0xff); pt[3] = UInt8((r >> 8) & 0xff); pt[4] = UInt8(r & 0xff)
        let rb = Array(n.reason.utf8)
        pt[5] = UInt8(rb.count)
        for (i, b) in rb.enumerated() { pt[6 + i] = b }
        return pt
    }

    static func decodeNotePT(_ pt: [UInt8]) -> DAckNote? {
        guard pt.count == notePTLen, pt[0] == 1 else { return nil }
        let l = Int(pt[5])
        guard l <= maxNoteReasonLen else { return nil }
        let reason = Array(pt[6..<(6 + l)])
        if l > 0 && !validNoteReason(reason) { return nil }
        for b in pt[(6 + l)...] where b != 0 { return nil }
        let r = UInt32(pt[1]) << 24 | UInt32(pt[2]) << 16 | UInt32(pt[3]) << 8 | UInt32(pt[4])
        return DAckNote(reason: String(decoding: reason, as: UTF8.self), retryAfterS: min(r, maxRetryAfterS))
    }

    public static func validNoteReason(_ s: [UInt8]) -> Bool {
        guard !s.isEmpty, s.count <= maxNoteReasonLen, s[0] >= 97, s[0] <= 122 else { return false }
        for c in s.dropFirst() where !((c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 95) { return false }
        return true
    }
    public static func validNoteReason(_ s: String) -> Bool { validNoteReason(Array(s.utf8)) }

    /// The 80-byte delivery token: tok(o) || nonce(12) || ChaCha20-Poly1305(note_key, nonce, note_pt, aad = tok(o)). `nonce` is injected.
    public func makeDAck(_ o: DAckOutcome, note: DAckNote = DAckNote(), nonce: [UInt8]) throws -> [UInt8] {
        guard nonce.count == 12 else { throw WireError.invalid("dack nonce must be 12 bytes") }
        if !note.reason.isEmpty && !AckKey.validNoteReason(note.reason) { throw WireError.invalid("note reason \"\(note.reason)\" is not a reason code") }
        if o == .processed && note != DAckNote() { throw WireError.invalid("a processed token carries the empty note") }
        if isZero { throw WireError.invalid("the zero ack_key is not an envelope's") }
        let tok = token(o)
        let box = try ChaChaPoly.seal(AckKey.encodeNotePT(note), using: SymmetricKey(data: noteKey), nonce: ChaChaPoly.Nonce(data: nonce), authenticating: tok)
        return tok + nonce + Array(box.ciphertext) + Array(box.tag)
    }

    public func makeDAck(_ o: DAckOutcome, note: DAckNote = DAckNote(), random: RandomSource) throws -> [UInt8] {
        try makeDAck(o, note: note, nonce: random.bytes(12))
    }

    func openNote(_ o: DAckOutcome, _ note: [UInt8]) -> DAckNote? {
        guard note.count == AckKey.noteLen else { return nil }
        guard let box = try? ChaChaPoly.SealedBox(nonce: ChaChaPoly.Nonce(data: note.prefix(12)), ciphertext: note[12..<(note.count - 16)], tag: note.suffix(16)),
              let pt = try? ChaChaPoly.open(box, using: SymmetricKey(data: noteKey), authenticating: token(o)) else { return nil }
        return AckKey.decodeNotePT(Array(pt))
    }
}

public struct DAckVerdict: Equatable, Sendable {
    public var index: Int
    public var outcome: DAckOutcome
    public var note: DAckNote
    public var noteOK: Bool
}

public enum DAck {
    /// Which of `keys` made this delivery token. nil when none did or the length is not 80. Constant-time over the token compare.
    public static func verify(keys: [AckKey], dack: [UInt8]) -> DAckVerdict? {
        guard dack.count == AckKey.dackLen else { return nil }
        let tok = Array(dack.prefix(16))
        var found: (Int, DAckOutcome)?
        for (i, k) in keys.enumerated() where !k.isZero {
            for o in [DAckOutcome.processed, .refused] {
                let t = k.token(o)
                var diff: UInt8 = 0
                for j in 0..<16 { diff |= t[j] ^ tok[j] }
                if diff == 0 && found == nil { found = (i, o) }
            }
        }
        guard let (idx, o) = found else { return nil }
        if let n = keys[idx].openNote(o, Array(dack.dropFirst(16))) { return DAckVerdict(index: idx, outcome: o, note: n, noteOK: true) }
        return DAckVerdict(index: idx, outcome: o, note: DAckNote(), noteOK: false)
    }

    static let retryTiers: [UInt32] = [1, 5, 15, 60, 300, 900, 3600]
    /// The Retry-After tier a refusal may carry (spec: coarse buckets so the note leaks little).
    public static func retryBucket(seconds: UInt32, dayWindow: Bool, nowMS: UInt64) -> UInt32 {
        if dayWindow {
            let left = Limits.dayMS - nowMS % Limits.dayMS
            var s = (left + 999) / 1000
            s = (s + 899) / 900 * 900
            return UInt32(min(s, UInt64(AckKey.maxRetryAfterS)))
        }
        if seconds == 0 { return 0 }
        for t in retryTiers where seconds <= t { return t }
        return retryTiers[retryTiers.count - 1]
    }
}
