import ANetWire
import Foundation

/// What the extension delivered, in the App Group directory `ring-ledger/`, one file per entry so that the extension and the app never
/// race over a read-modify-write:
/// - `m-<hash>` per message (the first 32 hex characters of SHA-256(inbox key || message id)): `{ref, kind, at, sent, sound}`;
/// - `c-<hash>` per request seen closed (the hash of inbox key || request id): `{reason, by, at}`;
/// - `last-sound`: the latest ring whose sound was kept, `{urgency, at, msg}` (the burst rule);
/// - `failures`: count and time of rings that could not be read.
/// Written before the extension hands its content over; "complete until first user authentication"; the app prunes entries older than
/// 48 h.
public struct RingLedger: Sendable {
    public let dir: URL
    public init(dir: URL) { self.dir = dir }

    public static let directory = "ring-ledger"
    /// The ledger in the App Group container (nil without one: unsigned builds).
    public static func shared(container: URL? = NotifyShared.container()) -> RingLedger? {
        container.map { RingLedger(dir: $0.appendingPathComponent(directory, isDirectory: true)) }
    }

    /// How long entries are kept.
    public static let keep: TimeInterval = 48 * 3600
    /// The burst rule: a ring of the same or lower urgency than one that sounded this long ago sounds no more.
    public static let burst: TimeInterval = 15

    public struct Entry: Codable, Sendable, Equatable {
        public var ref: String
        public var kind: String
        public var at: Int64
        public var sent: Int64
        public var sound: Bool
        public init(ref: String, kind: String, at: Int64, sent: Int64, sound: Bool) { self.ref = ref; self.kind = kind; self.at = at; self.sent = sent; self.sound = sound }
    }
    public struct Closed: Codable, Sendable, Equatable {
        public var reason: String
        public var by: String
        public var at: Int64
        public init(reason: String, by: String, at: Int64) { self.reason = reason; self.by = by; self.at = at }
    }
    public struct LastSound: Codable, Sendable, Equatable {
        public var urgency: Int
        public var at: Double
        /// The name of the message's entry (`m-…`).
        public var msg: String
    }
    public struct Failures: Codable, Sendable, Equatable {
        public var count: Int
        public var at: Double
        public init(count: Int = 0, at: Double = 0) { self.count = count; self.at = at }
    }

    static func hashName(_ prefix: String, _ inbox: String, _ id: String) -> String {
        prefix + String(Hex.encode(sha256(Array((inbox + id).utf8))).prefix(32))
    }
    public static func messageName(inbox: String, id: String) -> String { hashName("m-", inbox, id) }
    public static func closedName(inbox: String, ref: String) -> String { hashName("c-", inbox, ref) }

    private func url(_ name: String) -> URL { dir.appendingPathComponent(name) }

    private func read<T: Decodable>(_ name: String, as: T.Type) -> T? {
        guard let d = try? Data(contentsOf: url(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    private func write(_ v: some Encodable, _ name: String) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        try enc.encode(v).write(to: url(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    // MARK: Messages

    public func entry(inbox: String, id: String) -> Entry? { read(Self.messageName(inbox: inbox, id: id), as: Entry.self) }
    public func record(_ e: Entry, inbox: String, id: String) throws { try write(e, Self.messageName(inbox: inbox, id: id)) }

    /// Whether the extension delivered a ring for this message (the app then posts no notice of its own).
    public func rang(inbox: String, id: String) -> Bool { entry(inbox: inbox, id: id) != nil }

    // MARK: Closed requests

    public func closed(inbox: String, ref: String) -> Closed? { read(Self.closedName(inbox: inbox, ref: ref), as: Closed.self) }
    public func recordClosed(_ c: Closed, inbox: String, ref: String) throws { try write(c, Self.closedName(inbox: inbox, ref: ref)) }

    // MARK: Sound

    public func lastSound() -> LastSound? { read("last-sound", as: LastSound.self) }

    /// Whether a ring of `urgency` sounds now: not when one of the same or higher urgency sounded less than 15 s ago.
    public func sounds(urgency: Int, now: Date) -> Bool {
        guard let l = lastSound() else { return true }
        let ago = now.timeIntervalSince1970 - l.at
        return !(l.urgency >= urgency && ago >= 0 && ago < Self.burst)
    }

    public func noteSound(urgency: Int, inbox: String, id: String, now: Date) throws {
        try write(LastSound(urgency: urgency, at: now.timeIntervalSince1970, msg: Self.messageName(inbox: inbox, id: id)), "last-sound")
    }

    /// A ring delivered while the app was in front made no sound (`willPresent` shows nothing): its entry says so, and the burst rule
    /// forgets it.
    public func markNotSounded(inbox: String, id: String) {
        let name = Self.messageName(inbox: inbox, id: id)
        if var e = read(name, as: Entry.self), e.sound { e.sound = false; try? write(e, name) }
        if lastSound()?.msg == name { try? FileManager.default.removeItem(at: url("last-sound")) }
    }

    // MARK: Failures

    public func failures() -> Failures { read("failures", as: Failures.self) ?? Failures() }
    public func noteFailure(now: Date) {
        var f = failures(); f.count += 1; f.at = now.timeIntervalSince1970
        try? write(f, "failures")
    }
    public func resetFailures() { try? FileManager.default.removeItem(at: url("failures")) }

    // MARK: Retention

    /// Entries older than `keep` go (by file time). Returns how many.
    @discardableResult
    public func prune(now: Date, keep: TimeInterval = RingLedger.keep) -> Int {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return 0 }
        var n = 0
        for u in names where u.lastPathComponent.hasPrefix("m-") || u.lastPathComponent.hasPrefix("c-") {
            let t = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
            if now.timeIntervalSince(t) > keep { try? fm.removeItem(at: u); n += 1 }
        }
        return n
    }
}
