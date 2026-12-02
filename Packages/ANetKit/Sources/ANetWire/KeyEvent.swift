// Port of ANetCore identity/identity.go (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

public enum EventType {
    public static let inception = "icp"
    public static let rotation = "rot"
    public static let deactivation = "dip"
}

/// One KEL entry. coredet(KeyEvent) is the signature preimage; for the icp it is also the preimage of the AID.
public struct KeyEvent: Equatable, Sendable {
    public static let kelType = "anet.kel/2"
    public var kelType = KeyEvent.kelType
    public var aid = ""
    public var seq: UInt64 = 0
    public var prev = ""
    public var type = ""
    public var keys: [[UInt8]] = []
    public var nextDigest: [UInt8] = []
    public var threshold: UInt64 = 1
    public var ts: UInt64 = 0
    public var witnesses: [String] = []
    public var toad: UInt64?
    public var emergency = false

    public init() {}

    func cborValue() -> CBOR {
        var m: [CBORKey: CBOR] = [0: .text(kelType), 2: .uint(seq), 4: .text(type), 5: .array(keys.map { .bstr($0) }), 7: .uint(threshold), 8: .uint(ts)]
        if !aid.isEmpty { m[1] = .text(aid) }
        if !prev.isEmpty { m[3] = .text(prev) }
        if !nextDigest.isEmpty { m[6] = .bstr(nextDigest) }
        if !witnesses.isEmpty { m[9] = .array(witnesses.map { .text($0) }) }
        if let t = toad { m[11] = .uint(t) }
        if emergency { m[12] = .bool(true) }
        return .map(m)
    }

    /// coredet(KeyEvent): what the signature and the event id cover.
    public func preimage() throws -> [UInt8] { try CoreDet.encodeBytes(cborValue()) }

    public var eventID: String { get throws { CID.dagCBOR(try preimage()) } }

    // identity errors whose text the KEL-2N vectors fix
    static let errKELv1 = WireError.badKEL("identity: KEL v1 (v0.2) is not accepted")
    static let errNonCanonical = WireError.badKEL("identity: non-canonical event")
    static let errUnregistered = WireError.badKEL("identity: event carries an unregistered key")
    static let errUnregisteredSigned = WireError.badKEL("identity: signed event carries an unregistered key")

    /// Decode one event the way Go's `KeyEvent.UnmarshalCBOR` does: a closed key space, key 0 must be the type tag, and the
    /// bytes must be exactly the canonical encoding of what they decode to.
    static func decode(_ item: CBORItem) throws -> KeyEvent {
        let obj: CBORObject
        do { obj = try CBORObject(item) } catch { throw WireError.badKEL("identity: event does not decode: not a map") }
        try obj.requireClosed([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12]) { _ in errUnregistered }
        func fail(_ what: String) -> WireError { WireError.badKEL("identity: event does not decode: \(what)") }
        var e = KeyEvent()
        do {
            e.kelType = try obj[0]?.text() ?? ""
            e.aid = try obj[1]?.text() ?? ""
            e.seq = try obj[2]?.uint() ?? 0
            e.prev = try obj[3]?.text() ?? ""
            e.type = try obj[4]?.text() ?? ""
            e.keys = try obj[5]?.array().map { try $0.bytes() } ?? []
            e.nextDigest = try obj[6]?.bytes() ?? []
            let kt = try obj[7]?.uint() ?? 0
            guard kt <= UInt64(UInt32.max) else { throw fail("kt") }
            e.threshold = kt
            e.ts = try obj[8]?.uint() ?? 0
            e.witnesses = try obj[9]?.array().map { try $0.text() } ?? []
            if let t = obj[11] { e.toad = try t.uint() }
            e.emergency = try obj[12]?.bool() ?? false
        } catch let w as WireError where w.detail.hasPrefix("identity:") { throw w }
        catch { throw fail("\(error)") }
        guard e.kelType == kelType else { throw errKELv1 }
        guard (try? CoreDet.encodeBytes(e.cborValue())) == item.raw else { throw errNonCanonical }
        return e
    }
}

public struct SignedEvent: Equatable, Sendable {
    public var event: KeyEvent
    public var sig: [UInt8]
    public var eventID: String
    public init(event: KeyEvent, sig: [UInt8], eventID: String) { self.event = event; self.sig = sig; self.eventID = eventID }
    func cborValue() -> CBOR { .map([1: event.cborValue(), 2: .bstr(sig), 3: .text(eventID)]) }
}

public enum KELCodec {
    public static func marshal(_ kel: [SignedEvent]) throws -> [UInt8] { try CoreDet.encodeBytes(.array(kel.map { $0.cborValue() })) }

    /// Strict decode of a KEL (Go `UnmarshalKEL`). Does not replay.
    public static func unmarshal(_ b: [UInt8]) throws -> [SignedEvent] {
        let top: CBORItem
        do { top = try CoreDet.decodeStrict(b) }
        catch let w as WireError {
            // A key order or integer spelling the profile refuses is, to Go, a decoded event whose re-encoding differs.
            if w.reason == "non-canonical" { throw KeyEvent.errNonCanonical }
            throw WireError.badKEL("identity: KEL does not decode: \(w.detail)")
        }
        let els: [CBORItem]
        do { els = try top.array() } catch { throw WireError.badKEL("identity: KEL does not decode: not an array") }
        var out = [SignedEvent](); out.reserveCapacity(els.count)
        for (i, el) in els.enumerated() {
            let obj: CBORObject
            do { obj = try CBORObject(el) } catch { throw WireError.badKEL("identity: KEL does not decode: entry \(i) is not a map") }
            guard let ev = obj[1] else {
                try obj.requireClosed([1, 2, 3]) { _ in KeyEvent.errUnregisteredSigned }
                throw WireError.badKEL("identity: KEL does not decode: entry \(i) carries no event")
            }
            let event = try KeyEvent.decode(ev)
            try obj.requireClosed([1, 2, 3]) { _ in KeyEvent.errUnregisteredSigned }
            let sig: [UInt8], id: String
            do { sig = try obj[2]?.bytes() ?? []; id = try obj[3]?.text() ?? "" }
            catch { throw WireError.badKEL("identity: KEL does not decode: entry \(i)") }
            out.append(SignedEvent(event: event, sig: sig, eventID: id))
        }
        return out
    }
}
