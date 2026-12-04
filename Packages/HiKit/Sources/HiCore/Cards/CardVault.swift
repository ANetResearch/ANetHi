import Foundation

/// Card metadata in the Vault's `cards` table, the picture files and the cards' kv counters (doc 31 section 3.3).
/// Synchronous: `LiveCardStore.paint` runs its gate and insert in one section with no `await` (2.3). Opened by the app's store and,
/// separately, by `CardPainterSession` (a background relaunch has no UI).
public final class CardVault: @unchecked Sendable {
    /// Posted (on any thread) after a write that changes what the UI shows. `object` is nil.
    public static let didChange = Notification.Name("chat.anet.hi.cards.didChange")

    public let vault: Vault
    public let calendar: Calendar

    public init(vault: Vault, calendar: Calendar = .autoupdatingCurrent) {
        self.vault = vault
        self.calendar = calendar
    }

    /// `Vault/files/cards`.
    public var cardsDirectory: URL { vault.filesDirectory.appendingPathComponent("cards", isDirectory: true) }

    public func postChange() { NotificationCenter.default.post(name: Self.didChange, object: nil) }

    // MARK: rows

    public struct Row: Sendable, Equatable {
        public var id: String
        public var itemID: String
        public var title: String
        public var kind: CardKind
        public var palette: CardPalette
        public var scene: String
        public var lang: String
        public var state: CardState
        public var failure: CardFailure?
        /// Relative to `Vault.filesDirectory`.
        public var imagePath: String?
        public var version: Int
        public var retries: Int
        public var bytes: Int
        public var turnIDs: [String]
        public var sourceRun: String?
        public var createdAt: Date
        public var updatedAt: Date
        public var removedAt: Date?

        public init(id: String, itemID: String, title: String, kind: CardKind, palette: CardPalette, scene: String, lang: String,
                    state: CardState = .painting, failure: CardFailure? = nil, imagePath: String? = nil, version: Int = 0, retries: Int = 0,
                    bytes: Int = 0, turnIDs: [String] = [], sourceRun: String? = nil, createdAt: Date, updatedAt: Date? = nil, removedAt: Date? = nil) {
            self.id = id; self.itemID = itemID; self.title = title; self.kind = kind; self.palette = palette; self.scene = scene; self.lang = lang
            self.state = state; self.failure = failure; self.imagePath = imagePath; self.version = version; self.retries = retries; self.bytes = bytes
            self.turnIDs = turnIDs; self.sourceRun = sourceRun; self.createdAt = createdAt; self.updatedAt = updatedAt ?? createdAt; self.removedAt = removedAt
        }
    }

    static let columns = "c.id, c.item_id, c.title, c.kind, c.palette, c.scene, c.lang, c.state, c.failure, c.image_path, c.version, c.retries, c.bytes, c.turn_ids, c.source_run, c.created_at, c.updated_at, c.removed_at"

    static func row(_ r: SQLRow) -> Row? {
        guard let kind = CardKind(rawValue: r.text(3)), let palette = CardPalette(rawValue: r.text(4)), let state = CardState(rawValue: r.text(7)) else { return nil }
        return Row(id: r.text(0), itemID: r.text(1), title: r.text(2), kind: kind, palette: palette, scene: r.text(5), lang: r.text(6), state: state,
                   failure: r.optText(8).flatMap(CardFailure.init(rawValue:)), imagePath: r.optText(9), version: Int(r.int(10)), retries: Int(r.int(11)),
                   bytes: Int(r.int(12)), turnIDs: r.optText(13).flatMap { Vault.unjson($0, as: [String].self) } ?? [], sourceRun: r.optText(14),
                   createdAt: r.date(15), updatedAt: r.date(16), removedAt: r.optDate(17))
    }

    public func insert(_ row: Row) throws {
        try vault.write("""
            INSERT INTO cards(id, item_id, title, kind, palette, scene, lang, state, failure, image_path, version, retries, bytes, turn_ids, source_run, created_at, updated_at, removed_at)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            """, [.text(row.id), .text(row.itemID), .text(row.title), .text(row.kind.rawValue), .text(row.palette.rawValue), .text(row.scene), .text(row.lang),
                  .text(row.state.rawValue), row.failure.map { .text($0.rawValue) } ?? .null, row.imagePath.map { .text($0) } ?? .null,
                  .int(Int64(row.version)), .int(Int64(row.retries)), .int(Int64(row.bytes)), row.turnIDs.isEmpty ? .null : .text(Vault.json(row.turnIDs)),
                  row.sourceRun.map { .text($0) } ?? .null, .real(row.createdAt.timeIntervalSince1970), .real(row.updatedAt.timeIntervalSince1970),
                  row.removedAt.map { .real($0.timeIntervalSince1970) } ?? .null])
    }

    public func row(_ id: String) -> Row? {
        (try? vault.read("SELECT \(Self.columns) FROM cards c WHERE c.id = ?", [.text(id)], Self.row))?.first
    }

    /// Every row, oldest first (removed ones included).
    public func allRows() -> [Row] {
        (try? vault.read("SELECT \(Self.columns) FROM cards c ORDER BY c.created_at", [], Self.row)) ?? []
    }

    public func rows(itemID: String) -> [Row] {
        (try? vault.read("SELECT \(Self.columns) FROM cards c WHERE c.item_id = ? ORDER BY c.created_at", [.text(itemID)], Self.row)) ?? []
    }

    public func rows(sourceRun: String) -> [Row] {
        (try? vault.read("SELECT \(Self.columns) FROM cards c WHERE c.source_run = ? ORDER BY c.created_at", [.text(sourceRun)], Self.row)) ?? []
    }

    /// One live card per item (2.5): the item's card that is not removed.
    public func liveCard(forItem itemID: String) -> Row? { rows(itemID: itemID).last { $0.removedAt == nil } }

    public func paintingRows() -> [Row] {
        (try? vault.read("SELECT \(Self.columns) FROM cards c WHERE c.state = 'painting' AND c.removed_at IS NULL ORDER BY c.created_at", [], Self.row)) ?? []
    }

    public func paintingCount() -> Int { paintingRows().count }

    // MARK: state

    public func setState(_ id: String, _ state: CardState, failure: CardFailure? = nil, now: Date = Date()) throws {
        try vault.write("UPDATE cards SET state = ?, failure = ?, updated_at = ? WHERE id = ?",
                        [.text(state.rawValue), failure.map { .text($0.rawValue) } ?? .null, .real(now.timeIntervalSince1970), .text(id)])
    }

    /// A paint that ended without a new picture (retries spent, refused, key, decode, cancelled): a card that already has a picture
    /// (Paint again keeps it until the new one is written) goes back to `ready` with it; a first paint becomes `failed`.
    /// `failure` is kept either way (the log, and Moments for a failed card).
    public func endPainting(_ id: String, failure: CardFailure, now: Date = Date()) throws {
        try vault.write("UPDATE cards SET state = CASE WHEN image_path IS NULL THEN 'failed' ELSE 'ready' END, failure = ?, updated_at = ? WHERE id = ?",
                        [.text(failure.rawValue), .real(now.timeIntervalSince1970), .text(id)])
    }

    /// Counts one more retry (a new task, 3.2). Returns the new count.
    @discardableResult
    public func noteRetry(_ id: String, now: Date = Date()) throws -> Int {
        try vault.write("UPDATE cards SET retries = retries + 1, updated_at = ? WHERE id = ?", [.real(now.timeIntervalSince1970), .text(id)])
        return row(id)?.retries ?? 0
    }

    /// Paint again: back to painting with the old picture kept until the new one is written.
    public func beginRepaint(_ id: String, now: Date = Date()) throws {
        try vault.write("UPDATE cards SET state = 'painting', failure = NULL, retries = 0, updated_at = ? WHERE id = ?", [.real(now.timeIntervalSince1970), .text(id)])
    }

    /// Writes a new picture as `cards/<yyyy-MM>/<id>-<version>.<ext>`, marks the row ready, then deletes the previous file.
    /// Every new picture has a new file name, so `imageURL` changes (D7).
    @discardableResult
    public func storeImage(_ id: String, data: Data, fileExtension ext: String, now: Date = Date()) throws -> URL {
        guard let r = row(id) else { throw Vault.VaultError.sqlite("no card \(id)") }
        let version = r.version + 1
        let c = calendar.dateComponents([.year, .month], from: r.createdAt)
        let month = String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
        let rel = "cards/\(month)/\(id)-\(version).\(ext)"
        let url = vault.filesDirectory.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
        try vault.write("UPDATE cards SET state = 'ready', failure = NULL, image_path = ?, version = ?, bytes = ?, updated_at = ? WHERE id = ?",
                        [.text(rel), .int(Int64(version)), .int(Int64(data.count)), .real(now.timeIntervalSince1970), .text(id)])
        if let old = r.imagePath, old != rel { try? FileManager.default.removeItem(at: vault.filesDirectory.appendingPathComponent(old)) }
        return url
    }

    public func imageURL(_ r: Row) -> URL? { r.imagePath.map { vault.filesDirectory.appendingPathComponent($0) } }

    // MARK: remove / restore / relink / sweep

    /// Remove card: hidden, restorable, still counts toward the cap. Cancelling its request is the painter's job.
    public func remove(_ id: String, at: Date = Date()) throws {
        try vault.write("UPDATE cards SET removed_at = ?, updated_at = ? WHERE id = ?", [.real(at.timeIntervalSince1970), .real(at.timeIntervalSince1970), .text(id)])
    }

    /// Undo of remove. A card that was painting when removed (its task was cancelled) comes back as `failed`, or as `ready` with its
    /// earlier picture when it was being painted again; no attempt is spent.
    @discardableResult
    public func restore(_ id: String, now: Date = Date()) throws -> Row? {
        guard let r = row(id) else { return nil }
        if r.state == .painting {
            try vault.write("UPDATE cards SET removed_at = NULL, updated_at = ? WHERE id = ?", [.real(now.timeIntervalSince1970), .text(id)])
            try endPainting(id, failure: .cancelled, now: now)
        } else {
            try vault.write("UPDATE cards SET removed_at = NULL, updated_at = ? WHERE id = ?", [.real(now.timeIntervalSince1970), .text(id)])
        }
        return row(id)
    }

    /// `keepChat(turnID)`: cards whose `turn_ids` contain the turn (or whose item is the turn) now belong to the kept memory.
    @discardableResult
    public func relink(turnID: String, to memoryID: String) throws -> Int {
        var n = 0
        for r in allRows() where r.itemID == turnID || r.turnIDs.contains(turnID) {
            try vault.write("UPDATE cards SET item_id = ? WHERE id = ?", [.text(memoryID), .text(r.id)]); n += 1
        }
        return n
    }

    /// A kept local run: `loc_x` -> the run's kept memory id.
    @discardableResult
    public func relink(itemID: String, to memoryID: String) throws -> Int {
        let n = rows(itemID: itemID).count
        if n > 0 { try vault.write("UPDATE cards SET item_id = ? WHERE item_id = ?", [.text(memoryID), .text(itemID)]) }
        return n
    }

    /// Looks only at `mem_` item ids: a purged `mem_` item -> its cards and files are deleted. `chat_` and `loc_` cards are never swept
    /// (those items live in memory only). A soft-deleted item keeps its card (hidden until the item is restored). Returns the deleted ids.
    @discardableResult
    public func sweep() -> [String] {
        let orphans = (try? vault.read("""
            SELECT \(Self.columns) FROM cards c LEFT JOIN memories m ON m.id = c.item_id
            WHERE c.item_id LIKE 'mem\\_%' ESCAPE '\\' AND m.id IS NULL
            """, [], Self.row)) ?? []
        for r in orphans { delete(r) }
        return orphans.map(\.id)
    }

    /// Deletes one row and its file.
    public func delete(_ r: Row) {
        try? vault.write("DELETE FROM cards WHERE id = ?", [.text(r.id)])
        if let url = imageURL(r) { try? FileManager.default.removeItem(at: url) }
    }

    /// "Remove all cards": every row and every file. Cancelling the session's tasks is the painter's job.
    public func removeAll() throws {
        try vault.write("DELETE FROM cards")
        try? FileManager.default.removeItem(at: cardsDirectory)
    }

    public func totalBytes() -> Int64 {
        (try? vault.read("SELECT COALESCE(SUM(bytes), 0) FROM cards") { $0.int(0) })?.first ?? 0
    }

    // MARK: what the UI shows

    public func card(_ r: Row) -> HiCard {
        HiCard(id: r.id, itemID: r.itemID, title: r.title, kind: r.kind, palette: r.palette, state: r.state, imageURL: imageURL(r), createdAt: r.createdAt)
    }

    /// Visible rows: not removed, and not belonging to a soft-deleted memory.
    func visibleRows(from: Date = .distantPast, to: Date = .distantFuture) -> [Row] {
        (try? vault.read("""
            SELECT \(Self.columns) FROM cards c LEFT JOIN memories m ON m.id = c.item_id
            WHERE c.removed_at IS NULL AND m.deleted_at IS NULL AND c.created_at >= ? AND c.created_at < ?
            ORDER BY c.created_at
            """, [.real(from.timeIntervalSince1970), .real(min(to.timeIntervalSince1970, 1e15))], Self.row)) ?? []
    }

    /// Today's cards (local day of `now`), oldest first; painting and failed included.
    public func today(now: Date = Date()) -> [HiCard] {
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return visibleRows(from: start, to: end).map(card)
    }

    /// Every day with cards, newest day first; cards oldest first.
    public func days() -> [CardDay] {
        var byDay: [String: [HiCard]] = [:]
        var dates: [String: Date] = [:]
        for r in visibleRows() {
            let key = CardPolicy.dayKey(r.createdAt, calendar: calendar)
            byDay[key, default: []].append(card(r))
            dates[key] = calendar.startOfDay(for: r.createdAt)
        }
        return byDay.keys.sorted(by: >).map { CardDay(id: $0, date: dates[$0] ?? .distantPast, cards: byDay[$0] ?? []) }
    }

    /// Palettes and scenes painted today (the consider message lists them).
    public func usedToday(now: Date = Date()) -> (palettes: [CardPalette], scenes: [String]) {
        let start = calendar.startOfDay(for: now)
        let rows = (try? vault.read("SELECT \(Self.columns) FROM cards c WHERE c.created_at >= ? ORDER BY c.created_at", [.real(start.timeIntervalSince1970)], Self.row)) ?? []
        var ps: [CardPalette] = []
        for r in rows where !ps.contains(r.palette) { ps.append(r.palette) }
        return (ps, rows.map(\.scene))
    }

    /// Any card ever painted (the one-time privacy line needs one).
    public var isEmpty: Bool { ((try? vault.read("SELECT 1 FROM cards LIMIT 1") { $0.int(0) }) ?? []).isEmpty }

    // MARK: kv counters (never text)

    public func attempts(on day: String) -> Int { Int((try? vault.value(for: "cards.attempts." + day)) ?? nil ?? "") ?? 0 }
    public func incrementAttempts(on day: String) throws { try vault.setValue(String(attempts(on: day) + 1), for: "cards.attempts." + day) }
    public func setAttempts(_ n: Int, on day: String) throws { try vault.setValue(String(n), for: "cards.attempts." + day) }

    public func sent(on day: String) -> Int { Int((try? vault.value(for: "cards.sent." + day)) ?? nil ?? "") ?? 0 }
    public func incrementSent(on day: String) throws { try vault.setValue(String(sent(on: day) + 1), for: "cards.sent." + day) }

    public var lastEnqueuedAt: Date? {
        ((try? vault.value(for: "cards.lastEnqueued")) ?? nil).flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
    }
    public func setLastEnqueued(_ d: Date) throws { try vault.setValue(String(d.timeIntervalSince1970), for: "cards.lastEnqueued") }

    public var privacyNoteShown: Bool { ((try? vault.value(for: "cards.privacyNoteShown")) ?? nil) == "1" }
    public func markPrivacyNoteShown() throws { try vault.setValue("1", for: "cards.privacyNoteShown") }

    // MARK: pending moments (ids and kinds only, never text; 2.1)

    public struct Pending: Codable, Sendable, Equatable {
        public var trigger: CardPolicy.Trigger
        public var itemID: String
        public var offered: [CardKind]
        public var dueAt: Date
        public var recordedAt: Date
        public init(trigger: CardPolicy.Trigger, itemID: String, offered: [CardKind], dueAt: Date, recordedAt: Date) {
            self.trigger = trigger; self.itemID = itemID; self.offered = offered; self.dueAt = dueAt; self.recordedAt = recordedAt
        }
    }

    public func savePending(_ p: Pending) throws { try vault.setValue(Vault.json(p), for: "cards.pending." + p.itemID) }
    public func removePending(itemID: String) { try? vault.write("DELETE FROM kv WHERE k = ?", [.text("cards.pending." + itemID)]) }
    public func pending() -> [Pending] {
        ((try? vault.read("SELECT v FROM kv WHERE k LIKE 'cards.pending.%'") { Vault.unjson($0.text(0), as: Pending.self) }) ?? [])
            .sorted { $0.recordedAt < $1.recordedAt }
    }
}
