import Foundation
import ANetWire

/// The epoch key ring (Doc10 6.2): one X25519 key per UTC day, the current day and the 14 after it are published, every private half is
/// kept until `not_after + 15 days`. Private keys live in the `Keystore` as `epoch.<yyyymmdd>`; the mailbox seed as `mbox`.
struct KeyRing {
    let keystore: Keystore
    let random: RandomSource
    static let retentionMS: UInt64 = 15 * Limits.dayMS

    // MARK: day names (UTC, no Calendar dependence on the locale)

    static func name(day: UInt64) -> String {
        // civil_from_days (H. Hinnant)
        let z = Int64(day) + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        let yy = m <= 2 ? y + 1 : y
        return String(format: "%04d%02d%02d", yy, m, d)
    }

    static func day(name: String) -> UInt64? {
        guard name.count == 8, let v = Int64(name) else { return nil }
        var y = v / 10_000; let m = (v / 100) % 100; let d = v % 100
        guard (1...12).contains(m), (1...31).contains(d) else { return nil }
        y -= m <= 2 ? 1 : 0
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146_097 + doe - 719_468
        return days >= 0 ? UInt64(days) : nil
    }

    // MARK: ring

    func pair(day: UInt64, sk: [UInt8]) throws -> EncKeyPair {
        let nb = day * Limits.dayMS
        let k = EncKey(suite: Suite.x25519, pub: try RFC9180Suite1.publicKey(sk: sk), notBefore: nb, notAfter: nb + Limits.dayMS)
        return EncKeyPair(pub: k, sk: sk)
    }

    /// Every private epoch key on hand (for `Envelope.open`), whatever its day.
    func all() throws -> [EncKeyPair] {
        var out: [EncKeyPair] = []
        for n in try keystore.names(prefix: KeyName.epochPrefix) {
            guard let d = Self.day(name: String(n.raw.dropFirst(KeyName.epochPrefix.count))), let sk = try keystore.get(n), sk.count == 32 else { continue }
            out.append(try pair(day: d, sk: Array(sk)))
        }
        return out.sorted { $0.pub.notBefore < $1.pub.notBefore }
    }

    /// Make sure the keys for today..today+14 exist (generate, write, read back), delete those past retention, return the published window.
    func ensure(now: UInt64) throws -> [EncKeyPair] {
        let today = now / Limits.dayMS
        var window: [EncKeyPair] = []
        for d in today...(today + 14) {
            let n = KeyName.epoch(Self.name(day: d))
            if let sk = try keystore.get(n), sk.count == 32 {
                window.append(try pair(day: d, sk: Array(sk)))
            } else {
                let sk = random.bytes(32)
                try keystore.put(n, Data(sk))
                guard let back = try keystore.get(n), Array(back) == sk else { throw KeystoreError.readBackMismatch }
                window.append(try pair(day: d, sk: sk))
            }
        }
        try prune(now: now)
        return window
    }

    func prune(now: UInt64) throws {
        for n in try keystore.names(prefix: KeyName.epochPrefix) {
            guard let d = Self.day(name: String(n.raw.dropFirst(KeyName.epochPrefix.count))) else { continue }
            if (d + 1) * Limits.dayMS + Self.retentionMS < now { try keystore.delete(n) }
        }
    }

    // MARK: mailbox key

    /// `{0:"anet.mbox/1",1:epoch,2:seed}` (Doc10 6.3). Created on first use.
    func mbox() throws -> Mbox {
        if let raw = try keystore.get(.mbox), let item = try? CoreDet.decodeStrict(Array(raw)), let o = try? CBORObject(item),
           let ep = try? o[1]?.uint(), let seed = try? o[2]?.bytes(), seed.count == 32, let pub = try? Ed25519.publicKey(seed: seed) {
            return Mbox(epoch: ep, pub: pub)
        }
        var seed = random.bytes(32)
        while (try? Ed25519.publicKey(seed: seed)).map({ SmallOrder.isSmallOrder($0) }) ?? true { seed = random.bytes(32) }
        let enc = try CoreDet.encodeBytes(.map([0: .text("anet.mbox/1"), 1: .uint(1), 2: .bstr(seed)]))
        try keystore.put(.mbox, Data(enc))
        guard let back = try keystore.get(.mbox), Array(back) == enc else { throw KeystoreError.readBackMismatch }
        return Mbox(epoch: 1, pub: try Ed25519.publicKey(seed: seed))
    }

    /// The signed key set for the window, `seq` supplied by the caller (persisted before publishing).
    func signedSet(aid: String, now: UInt64, seq: UInt64, signer: Signer) throws -> (signed: SignedEncKeySet, validThrough: UInt64) {
        let window = try ensure(now: now)
        let set = EncKeySet(aid: aid, seq: seq, keys: window.map(\.pub), issuedAt: now, mbox: try mbox())
        let signed = try KeySets.sign(set) { try signer.sign($0) }
        return (signed, window.last?.pub.notAfter ?? now)
    }
}
