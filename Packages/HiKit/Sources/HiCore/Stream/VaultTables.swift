import Foundation

/// 迁移 v2 新表的访问（WP2 提供；WP4 的 tasks/approvals 也走这里）。
extension Vault {
    // MARK: 全文索引（asks / tasks / annotations）

    private func indexStream(owner: String, ref: String, text: String) throws {
        try run("DELETE FROM stream_fts WHERE owner = ?", [.text(owner)])
        if !text.isEmpty { try run("INSERT INTO stream_fts(ref, owner, text) VALUES(?,?,?)", [.text(ref), .text(owner), .text(text)]) }
    }

    // MARK: annotations

    public func upsert(_ a: AnnotationRecord) throws {
        try transaction {
            try run("""
                INSERT OR REPLACE INTO annotations(id, memory_id, entry_ref, kind, text, original, state, created_at) VALUES(?,?,?,?,?,?,?,?)
                """, [.text(a.id), a.memoryID.map { .text($0) } ?? .null, .text(a.entryRef), .text(a.kind.rawValue), .text(a.text),
                      a.original.map { .text($0) } ?? .null, .text(a.state.rawValue), .real(a.createdAt.timeIntervalSince1970)])
            try indexStream(owner: a.id, ref: a.entryRef, text: a.state == .dismissed ? "" : a.text)
        }
    }

    private static let annotationMap: @Sendable (SQLRow) -> AnnotationRecord? = { r in
        AnnotationRecord(id: r.text(0), memoryID: r.optText(1), entryRef: r.text(2), kind: .init(rawValue: r.text(3)) ?? .info, text: r.text(4),
                         original: r.optText(5), state: .init(rawValue: r.text(6)) ?? .shown, createdAt: r.date(7))
    }
    private static let annotationCols = "id, memory_id, entry_ref, kind, text, original, state, created_at"

    public func annotation(id: String) throws -> AnnotationRecord? {
        try read("SELECT \(Self.annotationCols) FROM annotations WHERE id = ?", [.text(id)], Self.annotationMap).first
    }

    /// 一批条的批注，按条分组、按时间排序。
    public func annotations(forRefs refs: [String]) throws -> [String: [AnnotationRecord]] {
        var out: [String: [AnnotationRecord]] = [:]
        for chunk in stride(from: 0, to: refs.count, by: 400).map({ Array(refs[$0..<min($0 + 400, refs.count)]) }) {
            let ph = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let rows = try read("SELECT \(Self.annotationCols) FROM annotations WHERE entry_ref IN (\(ph)) ORDER BY created_at",
                                chunk.map { .text($0) }, Self.annotationMap)
            for r in rows { out[r.entryRef, default: []].append(r) }
        }
        return out
    }

    // MARK: asks

    public func upsert(_ a: AskRecord) throws {
        try transaction {
            try run("""
                INSERT OR REPLACE INTO asks(id, question, range_from, range_to, answer, citation_ids, redacted_count, used_count, blocked_count,
                    model, state, superseded_by, failure, deleted_at, created_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                """, [.text(a.id), .text(a.question), a.rangeFrom.map { .real($0.timeIntervalSince1970) } ?? .null,
                      a.rangeTo.map { .real($0.timeIntervalSince1970) } ?? .null, .text(a.answer), .text(Self.json(a.citationIDs)),
                      .int(Int64(a.redactedCount)), .int(Int64(a.usedCount)), .int(Int64(a.blockedCount)), .text(a.model), .text(a.state.rawValue),
                      a.supersededBy.map { .text($0) } ?? .null, a.failure.map { .text($0) } ?? .null,
                      a.deletedAt.map { .real($0.timeIntervalSince1970) } ?? .null, .real(a.createdAt.timeIntervalSince1970)])
            try indexStream(owner: a.id, ref: a.id, text: a.deletedAt == nil ? a.question + "\n" + a.answer : "")
        }
    }

    private static let askCols = "id, question, range_from, range_to, answer, citation_ids, redacted_count, used_count, blocked_count, model, state, superseded_by, failure, deleted_at, created_at"
    private static let askMap: @Sendable (SQLRow) -> AskRecord? = { r in
        AskRecord(id: r.text(0), question: r.text(1), rangeFrom: r.optDate(2), rangeTo: r.optDate(3), answer: r.text(4),
                  citationIDs: Vault.unjson(r.text(5)) ?? [], redactedCount: Int(r.int(6)), usedCount: Int(r.int(7)), blockedCount: Int(r.int(8)),
                  model: r.text(9), state: .init(rawValue: r.text(10)) ?? .failed, supersededBy: r.optText(11), failure: r.optText(12),
                  deletedAt: r.optDate(13), createdAt: r.date(14))
    }

    public func ask(id: String) throws -> AskRecord? {
        try read("SELECT \(Self.askCols) FROM asks WHERE id = ?", [.text(id)], Self.askMap).first
    }

    public func asks(from: Date = .distantPast, to: Date = .distantFuture, includeDeleted: Bool = false) throws -> [AskRecord] {
        try read("SELECT \(Self.askCols) FROM asks WHERE created_at >= ? AND created_at < ?\(includeDeleted ? "" : " AND deleted_at IS NULL") ORDER BY created_at",
                 [.real(from.timeIntervalSince1970), .real(to.timeIntervalSince1970)], Self.askMap)
    }

    /// 重启后仍处于 searching/streaming 的 ask 统一落为 failed（§5.12）。返回受影响条数。
    @discardableResult
    public func failInterruptedAsks() throws -> Int {
        let ids = try read("SELECT id FROM asks WHERE state IN ('searching','streaming')") { $0.text(0) }
        for id in ids { if var a = try ask(id: id) { a.state = .failed; a.failure = a.failure ?? "interrupted"; try upsert(a) } }
        return ids.count
    }

    // MARK: tasks（WP4 依赖）

    public func upsert(_ t: TaskRecord) throws {
        try transaction {
            try run("""
                INSERT OR REPLACE INTO tasks(id, source_memory_id, title, agent, trust, due_at, state, steps, result_memory_id, deleted_at, created_at, updated_at)
                VALUES(?,?,?,?,?,?,?,?,?,?,?,?)
                """, [.text(t.id), t.sourceMemoryID.map { .text($0) } ?? .null, .text(t.title), t.agent.map { .text($0) } ?? .null,
                      .int(Int64(t.trust)), t.dueAt.map { .real($0.timeIntervalSince1970) } ?? .null, .text(t.state.rawValue),
                      .text(Self.json(t.steps)), t.resultMemoryID.map { .text($0) } ?? .null,
                      t.deletedAt.map { .real($0.timeIntervalSince1970) } ?? .null, .real(t.createdAt.timeIntervalSince1970),
                      .real(t.updatedAt.timeIntervalSince1970)])
            try indexStream(owner: t.id, ref: t.id, text: t.deletedAt == nil ? ([t.title] + t.steps.map(\.title)).joined(separator: "\n") : "")
        }
    }

    private static let taskCols = "id, source_memory_id, title, agent, trust, due_at, state, steps, result_memory_id, deleted_at, created_at, updated_at"
    private static let taskMap: @Sendable (SQLRow) -> TaskRecord? = { r in
        TaskRecord(id: r.text(0), sourceMemoryID: r.optText(1), title: r.text(2), agent: r.optText(3), trust: Int(r.int(4)), dueAt: r.optDate(5),
                   state: .init(rawValue: r.text(6)) ?? .failed, steps: Vault.unjson(r.text(7)) ?? [], resultMemoryID: r.optText(8),
                   deletedAt: r.optDate(9), createdAt: r.date(10), updatedAt: r.date(11))
    }

    public func task(id: String) throws -> TaskRecord? {
        try read("SELECT \(Self.taskCols) FROM tasks WHERE id = ?", [.text(id)], Self.taskMap).first
    }

    public func tasks(states: [TaskRecord.State]? = nil, from: Date = .distantPast, to: Date = .distantFuture, includeDeleted: Bool = false) throws -> [TaskRecord] {
        var sql = "SELECT \(Self.taskCols) FROM tasks WHERE created_at >= ? AND created_at < ?"
        var args: [SQLValue] = [.real(from.timeIntervalSince1970), .real(to.timeIntervalSince1970)]
        if !includeDeleted { sql += " AND deleted_at IS NULL" }
        if let states, !states.isEmpty {
            sql += " AND state IN (" + states.map { _ in "?" }.joined(separator: ",") + ")"
            args += states.map { .text($0.rawValue) }
        }
        return try read(sql + " ORDER BY created_at", args, Self.taskMap)
    }

    // MARK: approvals（WP4 依赖）

    public func upsert(_ a: ApprovalRecord) throws {
        try write("""
            INSERT OR REPLACE INTO approvals(id, task_id, summary, risk, kind, payload, memory_refs, state, scope, decided_at, expires_at, created_at)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?)
            """, [.text(a.id), .text(a.taskID), .text(a.summary), .int(Int64(a.risk)), .text(a.kind.rawValue), .text(a.payload),
                  .text(Self.json(a.memoryRefs)), .text(a.state.rawValue), .text(a.scope.rawValue),
                  a.decidedAt.map { .real($0.timeIntervalSince1970) } ?? .null, .real(a.expiresAt.timeIntervalSince1970),
                  .real(a.createdAt.timeIntervalSince1970)])
    }

    private static let apprCols = "id, task_id, summary, risk, kind, payload, memory_refs, state, scope, decided_at, expires_at, created_at"
    private static let apprMap: @Sendable (SQLRow) -> ApprovalRecord? = { r in
        ApprovalRecord(id: r.text(0), taskID: r.text(1), summary: r.text(2), risk: Int(r.int(3)), kind: .init(rawValue: r.text(4)) ?? .normal,
                       payload: r.text(5), memoryRefs: Vault.unjson(r.text(6)) ?? [], state: .init(rawValue: r.text(7)) ?? .denied,
                       scope: .init(rawValue: r.text(8)) ?? .once, decidedAt: r.optDate(9), expiresAt: r.date(10), createdAt: r.date(11))
    }

    public func approval(id: String) throws -> ApprovalRecord? {
        try read("SELECT \(Self.apprCols) FROM approvals WHERE id = ?", [.text(id)], Self.apprMap).first
    }

    public func approvals(states: [ApprovalRecord.State]? = nil, from: Date = .distantPast, to: Date = .distantFuture) throws -> [ApprovalRecord] {
        var sql = "SELECT \(Self.apprCols) FROM approvals WHERE created_at >= ? AND created_at < ?"
        var args: [SQLValue] = [.real(from.timeIntervalSince1970), .real(to.timeIntervalSince1970)]
        if let states, !states.isEmpty {
            sql += " AND state IN (" + states.map { _ in "?" }.joined(separator: ",") + ")"
            args += states.map { .text($0.rawValue) }
        }
        return try read(sql + " ORDER BY created_at", args, Self.apprMap)
    }

    /// 超时未处理的待批审批一律落为 expired（视同拒绝，永不自动批准）。返回过期条数。
    @discardableResult
    public func expireApprovals(now: Date = Date()) throws -> Int {
        let due = try approvals(states: [.waiting]).filter { $0.expiresAt <= now }
        for var a in due { a.state = .expired; a.decidedAt = now; try upsert(a) }
        return due.count
    }

    // MARK: setting_events

    public func upsert(_ e: SettingEvent) throws {
        try write("INSERT OR REPLACE INTO setting_events(id, key, from_value, to_value, created_at, undone) VALUES(?,?,?,?,?,?)",
                  [.text(e.id), .text(e.key), .text(e.from), .text(e.to), .real(e.createdAt.timeIntervalSince1970), .int(e.undone ? 1 : 0)])
    }

    private static let setMap: @Sendable (SQLRow) -> SettingEvent? = { r in
        SettingEvent(id: r.text(0), key: r.text(1), from: r.text(2), to: r.text(3), createdAt: r.date(4), undone: r.int(5) != 0)
    }

    public func settingEvent(id: String) throws -> SettingEvent? {
        try read("SELECT id, key, from_value, to_value, created_at, undone FROM setting_events WHERE id = ?", [.text(id)], Self.setMap).first
    }

    public func settingEvents(from: Date = .distantPast, to: Date = .distantFuture) throws -> [SettingEvent] {
        try read("SELECT id, key, from_value, to_value, created_at, undone FROM setting_events WHERE created_at >= ? AND created_at < ? ORDER BY created_at",
                 [.real(from.timeIntervalSince1970), .real(to.timeIntervalSince1970)], Self.setMap)
    }

    // MARK: stream_marks

    /// 按 (kind,key) 唯一：已存在则更新 state/payload，保留 id 与 createdAt。
    public func upsert(_ m: StreamMark) throws {
        try write("""
            INSERT INTO stream_marks(id, kind, key, state, payload, created_at) VALUES(?,?,?,?,?,?)
            ON CONFLICT(kind, key) DO UPDATE SET state = excluded.state, payload = excluded.payload
            """, [.text(m.id), .text(m.kind.rawValue), .text(m.key), .text(m.state), .text(m.payload), .real(m.createdAt.timeIntervalSince1970)])
    }

    private static let markMap: @Sendable (SQLRow) -> StreamMark? = { r in
        StreamMark(id: r.text(0), kind: .init(rawValue: r.text(1)) ?? .setup, key: r.text(2), state: r.text(3), payload: r.text(4), createdAt: r.date(5))
    }

    public func mark(_ kind: StreamMark.Kind, key: String) throws -> StreamMark? {
        try read("SELECT id, kind, key, state, payload, created_at FROM stream_marks WHERE kind = ? AND key = ?",
                 [.text(kind.rawValue), .text(key)], Self.markMap).first
    }

    public func marks(_ kind: StreamMark.Kind? = nil, from: Date = .distantPast, to: Date = .distantFuture) throws -> [StreamMark] {
        try read("SELECT id, kind, key, state, payload, created_at FROM stream_marks WHERE created_at >= ? AND created_at < ?\(kind == nil ? "" : " AND kind = ?") ORDER BY created_at",
                 [.real(from.timeIntervalSince1970), .real(to.timeIntervalSince1970)] + (kind.map { [.text($0.rawValue)] } ?? []), Self.markMap)
    }

    public func deleteMark(_ kind: StreamMark.Kind, key: String) throws {
        try write("DELETE FROM stream_marks WHERE kind = ? AND key = ?", [.text(kind.rawValue), .text(key)])
    }

    // MARK: pins

    public func setPinned(_ ref: String, _ on: Bool, at: Date = Date()) throws {
        if on { try write("INSERT OR REPLACE INTO pins(entry_ref, pinned_at) VALUES(?,?)", [.text(ref), .real(at.timeIntervalSince1970)]) }
        else { try write("DELETE FROM pins WHERE entry_ref = ?", [.text(ref)]) }
    }

    public func pins() throws -> [String: Date] {
        Dictionary(try read("SELECT entry_ref, pinned_at FROM pins") { ($0.text(0), $0.date(1)) }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: 软删除

    /// 软删除一条记忆（文件保留，7 天后 `purgeDeleted` 才物理删除）。
    public func softDelete(id: String, at: Date = Date()) throws {
        guard var m = try get(id: id) else { return }
        m.deletedAt = at
        try upsert(m)
    }

    public func restore(id: String) throws {
        guard var m = try get(id: id, includeDeleted: true) else { return }
        m.deletedAt = nil
        try upsert(m)
    }

    public func get(id: String, includeDeleted: Bool) throws -> MemoryItem? {
        try withLock { try query("SELECT json FROM memories WHERE id = ?\(includeDeleted ? "" : " AND deleted_at IS NULL")", [.text(id)]).first }
    }

    /// 最近删除（E4）：软删除的记忆，最近的在前。
    public func trashed(limit: Int = 200) throws -> [MemoryItem] {
        try withLock { try query("SELECT json FROM memories WHERE deleted_at IS NOT NULL ORDER BY deleted_at DESC LIMIT ?", [.int(Int64(limit))]) }
    }

    /// 物理删除超过保留期（默认 7 天）的软删除记忆（含文件）。返回条数。
    @discardableResult
    public func purgeDeleted(olderThan interval: TimeInterval = 7 * 86_400, now: Date = Date()) throws -> Int {
        let cutoff = now.addingTimeInterval(-interval).timeIntervalSince1970
        let items = try withLock { try query("SELECT json FROM memories WHERE deleted_at IS NOT NULL AND deleted_at < ?", [.real(cutoff)]) }
        for i in items { try delete(id: i.id) }
        return items.count
    }

    // MARK: 流投影需要的读取

    /// 某时间段内的记忆（升序）。
    public func memories(from: Date, to: Date, limit: Int = 10_000) throws -> [MemoryItem] {
        try withLock {
            try query("SELECT json FROM memories WHERE captured_at >= ? AND captured_at < ? AND deleted_at IS NULL ORDER BY captured_at LIMIT ?",
                      [.real(from.timeIntervalSince1970), .real(to.timeIntervalSince1970), .int(Int64(limit))])
        }
    }

    public func memories(ids: [String]) throws -> [MemoryItem] {
        var out: [MemoryItem] = []
        for chunk in stride(from: 0, to: ids.count, by: 400).map({ Array(ids[$0..<min($0 + 400, ids.count)]) }) {
            let ph = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            out += try withLock { try query("SELECT json FROM memories WHERE id IN (\(ph))", chunk.map { .text($0) }) }
        }
        return out
    }

    /// 轻量索引（不解 JSON）：折叠日计数与日历用。
    public struct MemoryStub: Sendable, Hashable { public var id: String; public var at: Date; public var kind: MemoryItem.Kind }
    public func memoryStubs() throws -> [MemoryStub] {
        try read("SELECT id, captured_at, kind FROM memories WHERE deleted_at IS NULL ORDER BY captured_at") {
            MemoryStub(id: $0.text(0), at: $0.date(1), kind: .init(rawValue: $0.text(2)) ?? .text)
        }
    }

    /// 全库按引用 id 的搜索：记忆（正文/转写/OCR/链接）+ Ask 问答 + 任务 + 批注。返回条 id，记忆在前。
    public func searchRefs(_ text: String, limit: Int = 60, range: ClosedRange<Date>? = nil) throws -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for m in try search(text, limit: limit, range: range) where seen.insert(m.id).inserted { out.append(m.id) }
        let terms = text.split(whereSeparator: { $0.isWhitespace }).map(String.init).filter { !$0.isEmpty }
        guard !terms.isEmpty else { return out }
        let refs: [String] = try withLock {
            if terms.allSatisfy({ $0.count >= 3 }) {
                let match = terms.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: " OR ")
                return try select("SELECT DISTINCT ref FROM stream_fts WHERE stream_fts MATCH ? LIMIT ?", [.text(match), .int(Int64(limit))]) { $0.text(0) }
            }
            let cond = terms.map { _ in "text LIKE ?" }.joined(separator: " OR ")
            return try select("SELECT DISTINCT ref FROM stream_fts WHERE \(cond) LIMIT ?", terms.map { .text("%\($0)%") } + [.int(Int64(limit))]) { $0.text(0) }
        }
        for r in refs where seen.insert(r).inserted { out.append(r) }
        return out
    }

    // MARK: Home history (round 6): newest first, by time window

    /// Memories captured strictly before `before` (nil = no upper bound) and at or after `since` (nil = no lower bound), newest first.
    public func memoriesNewestFirst(before: Date?, since: Date? = nil, limit: Int) throws -> [MemoryItem] {
        let (cond, args) = Self.window("captured_at", before: before, since: since)
        return try withLock {
            try query("SELECT json FROM memories WHERE deleted_at IS NULL\(cond) ORDER BY captured_at DESC LIMIT ?", args + [.int(Int64(limit))])
        }
    }

    /// Asks in the same window, newest first.
    public func asksNewestFirst(before: Date?, since: Date? = nil, limit: Int) throws -> [AskRecord] {
        let (cond, args) = Self.window("created_at", before: before, since: since)
        return try read("SELECT \(Self.askCols) FROM asks WHERE deleted_at IS NULL\(cond) ORDER BY created_at DESC LIMIT ?", args + [.int(Int64(limit))], Self.askMap)
    }

    /// Tasks in the same window, newest first.
    public func tasksNewestFirst(before: Date?, since: Date? = nil, limit: Int) throws -> [TaskRecord] {
        let (cond, args) = Self.window("created_at", before: before, since: since)
        return try read("SELECT \(Self.taskCols) FROM tasks WHERE deleted_at IS NULL\(cond) ORDER BY created_at DESC LIMIT ?", args + [.int(Int64(limit))], Self.taskMap)
    }

    private static func window(_ column: String, before: Date?, since: Date?) -> (String, [SQLValue]) {
        var cond = ""
        var args: [SQLValue] = []
        if let before { cond += " AND \(column) < ?"; args.append(.real(before.timeIntervalSince1970)) }
        if let since { cond += " AND \(column) >= ?"; args.append(.real(since.timeIntervalSince1970)) }
        return (cond, args)
    }

    // MARK: 时长（语音/录屏；MemoryItem 不带时长字段，存 kv）

    public func setDuration(_ seconds: TimeInterval, for memoryID: String) throws { try setValue(String(seconds), for: "dur." + memoryID) }

    public func durations(for ids: [String]) throws -> [String: TimeInterval] {
        guard !ids.isEmpty else { return [:] }
        var out: [String: TimeInterval] = [:]
        for chunk in stride(from: 0, to: ids.count, by: 400).map({ Array(ids[$0..<min($0 + 400, ids.count)]) }) {
            let ph = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let rows = try read("SELECT k, v FROM kv WHERE k IN (\(ph))", chunk.map { .text("dur." + $0) }) { ($0.text(0), Double($0.text(1))) }
            for (k, v) in rows { if let v { out[String(k.dropFirst(4))] = v } }
        }
        return out
    }
}
