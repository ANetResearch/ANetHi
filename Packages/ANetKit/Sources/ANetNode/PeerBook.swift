import Foundation
import ANetWire

/// One row of `peer` (spec 1.5): the mutual AID list of pairing (3.1). `kel` and `keyset` are the verified copies kept for sending.
struct PeerRow {
    var aid: String
    var name: String
    var role: NodePeerRole
    var pairing: NodePairing
    var kel: [SignedEvent]
    var keyset: [UInt8]?
    var keysetSeq: UInt64
    var addedAt: UInt64
    var lastSeenAt: UInt64?
    var keysCheckedAt: UInt64

    var info: NodePeer {
        NodePeer(aid: aid, name: name, role: role, pairing: pairing, addedAt: Date(timeIntervalSince1970: Double(addedAt) / 1000),
                 lastSeenAt: lastSeenAt.map { Date(timeIntervalSince1970: Double($0) / 1000) })
    }
}

extension NodeStore {
    static let peerCols = "aid, name, role, pairing, kel, keyset, keyset_seq, added_at, last_seen_at, keys_checked_at"

    func peerRow(_ r: Row) -> PeerRow {
        PeerRow(aid: r.text(0), name: r.text(1), role: NodePeerRole(rawValue: r.text(2)) ?? .allow, pairing: NodePairing(rawValue: r.text(3)) ?? .invited,
                kel: r.optBlob(4).flatMap { try? KELCodec.unmarshal($0) } ?? [], keyset: r.optBlob(5), keysetSeq: r.uint(6), addedAt: r.uint(7),
                lastSeenAt: r.optUInt(8), keysCheckedAt: r.uint(9))
    }

    func peer(_ aid: String) -> PeerRow? {
        (try? db.query("SELECT \(Self.peerCols) FROM peer WHERE aid=?", [.text(aid)]))?.first.map(peerRow)
    }

    func allPeers() -> [PeerRow] {
        ((try? db.query("SELECT \(Self.peerCols) FROM peer ORDER BY added_at, aid")) ?? []).map(peerRow)
    }

    func insertPeer(_ p: PeerRow) throws {
        try db.exec("INSERT OR REPLACE INTO peer(aid,name,role,pairing,kel,keyset,keyset_seq,added_at,last_seen_at,keys_checked_at) VALUES(?,?,?,?,?,?,?,?,?,?)",
                    [.text(p.aid), .text(p.name), .text(p.role.rawValue), .text(p.pairing.rawValue), .opt(p.kel.isEmpty ? nil : (try? KELCodec.marshal(p.kel))),
                     .opt(p.keyset), .u(p.keysetSeq), .u(p.addedAt), .opt(p.lastSeenAt), .u(p.keysCheckedAt)])
    }

    func hasOwner() -> Bool { ((try? db.scalar("SELECT COUNT(*) FROM peer WHERE role='owner'")) ?? 0) > 0 }
}

/// What the inbound policy decides about a delegation (Doc10 10.1, 10.3). `closed` is the default; there is no `open` on a phone.
enum InboundDecision: Equatable { case accept, hold, refuse(note: String) }

enum InboundPolicy {
    static func decide(role: NodePeerRole?, policy: NodePolicy) -> InboundDecision {
        switch role {
        case .deny?: return .refuse(note: NoteReason.denied)
        case .owner?, .trust?, .allow?: return .accept
        case nil: return policy == .approve ? .hold : .refuse(note: NoteReason.notAccepting)
        }
    }

    static let maxHeld = 20, maxHeldPerPeer = 3
    static let heldTTLMS: UInt64 = 72 * Limits.hourMS
}
