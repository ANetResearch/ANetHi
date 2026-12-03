import Foundation
import HiAgentCore
import HiCore

public enum RunState: String, Sendable { case running, parked, done, failed }
public enum RunPhase: String, Sendable { case request, tools, idle }
public enum ToolCallPhase: String, Sendable { case gate, intent, parked, settled }

public struct RunRecord: Sendable, Equatable {
    public var id: String, sessionID: String, requestID: String
    public var origin: HarnessOrigin
    public var state: RunState, phase: RunPhase
    public var attempt: Int, restarts: Int
    public var quiesced: Bool
    public var trustCap: Int, tainted: Bool
    public var goal: String
    public var outcome: HarnessOutcome?
    public var startedAt: Date, updatedAt: Date

    public init(id: String, sessionID: String, requestID: String, origin: HarnessOrigin, state: RunState, phase: RunPhase, attempt: Int, restarts: Int, quiesced: Bool,
                trustCap: Int, tainted: Bool, goal: String, outcome: HarnessOutcome?, startedAt: Date, updatedAt: Date) {
        self.id = id; self.sessionID = sessionID; self.requestID = requestID; self.origin = origin; self.state = state; self.phase = phase
        self.attempt = attempt; self.restarts = restarts; self.quiesced = quiesced; self.trustCap = trustCap; self.tainted = tainted
        self.goal = goal; self.outcome = outcome; self.startedAt = startedAt; self.updatedAt = updatedAt
    }
}

public struct ToolCallRecord: Sendable, Equatable {
    public var runID: String, toolCallID: String, name: String
    public var args: JSONObject
    public var replay: ReplayPolicy, idemKey: String
    public var phase: ToolCallPhase
    public var checkpoint: JSONValue?
    public var resultEntryID: String?
    public var restarts: Int
}

/// `h_run` and `h_tool_call` (Doc12 s6.1): what was in flight at the last commit, so that `Recovery` can decide per call.
public final class Journal: @unchecked Sendable {
    public let database: HarnessDatabase
    private var db: SQLiteDB { database.db }
    private let clock: @Sendable () -> Date
    public init(database: HarnessDatabase, clock: @escaping @Sendable () -> Date = { Date() }) { self.database = database; self.clock = clock }

    // MARK: runs

    static func originString(_ o: HarnessOrigin) -> String {
        switch o { case .user: "user"; case .wake: "wake"; case .share: "share"; case .intent: "intent"; case .peer(let aid, let role): "peer:\(role.rawValue):\(aid)" }
    }
    static func parseOrigin(_ s: String) -> HarnessOrigin {
        if s.hasPrefix("peer:") {
            let p = s.split(separator: ":", maxSplits: 2).map(String.init)
            if p.count == 3 { return .peer(aid: p[2], role: PeerRoleBox.parse(p[1])) }
        }
        switch s { case "wake": return .wake; case "share": return .share; case "intent": return .intent; default: return .user }
    }

    private static let runCols = "id, session_id, request_id, origin, state, phase, attempt, restarts, quiesced, trust_cap, tainted, goal, outcome, started_at, updated_at"

    static func run(_ r: [SQLValue]) -> RunRecord {
        RunRecord(id: r[0].text ?? "", sessionID: r[1].text ?? "", requestID: r[2].text ?? "", origin: parseOrigin(r[3].text ?? "user"),
                  state: RunState(rawValue: r[4].text ?? "") ?? .failed, phase: RunPhase(rawValue: r[5].text ?? "") ?? .idle,
                  attempt: Int(r[6].int ?? 0), restarts: Int(r[7].int ?? 0), quiesced: (r[8].int ?? 0) != 0, trustCap: Int(r[9].int ?? 1),
                  tainted: (r[10].int ?? 0) != 0, goal: r[11].text ?? "", outcome: r[12].text.flatMap(OutcomeCodec.decode),
                  startedAt: Date(timeIntervalSince1970: r[13].double ?? 0), updatedAt: Date(timeIntervalSince1970: r[14].double ?? 0))
    }

    public func run(id: String) throws -> RunRecord? { try db.query("SELECT \(Self.runCols) FROM h_run WHERE id=?", [.text(id)]).first.map(Self.run) }
    public func run(requestID: String) throws -> RunRecord? { try db.query("SELECT \(Self.runCols) FROM h_run WHERE request_id=?", [.text(requestID)]).first.map(Self.run) }
    public func runs(states: [RunState]) throws -> [RunRecord] {
        let q = states.map { _ in "?" }.joined(separator: ",")
        return try db.query("SELECT \(Self.runCols) FROM h_run WHERE state IN (\(q)) ORDER BY started_at, id", states.map { .text($0.rawValue) }).map(Self.run)
    }

    /// Creates the run if the request id is new. Returns the existing run otherwise (idempotent submit, Doc12 s5.1).
    public func createRun(id: String, sessionID: String, requestID: String, origin: HarnessOrigin, trustCap: Int, tainted: Bool, goal: String) throws -> (RunRecord, isNew: Bool) {
        if let r = try run(requestID: requestID) { return (r, false) }
        let now = clock().timeIntervalSince1970
        try db.run("INSERT INTO h_run(id, session_id, request_id, origin, state, phase, attempt, restarts, quiesced, trust_cap, started_at, updated_at, tainted, goal) VALUES(?,?,?,?, 'running','request',0,0,1,?,?,?,?,?)",
                   [.text(id), .text(sessionID), .text(requestID), .text(Self.originString(origin)), .int(Int64(trustCap)), .double(now), .double(now), .bool(tainted), .text(goal)])
        return (try run(id: id)!, true)
    }

    public func update(run id: String, state: RunState? = nil, phase: RunPhase? = nil, attempt: Int? = nil, restarts: Int? = nil, quiesced: Bool? = nil,
                       trustCap: Int? = nil, outcome: HarnessOutcome?? = nil) throws {
        var sets = ["updated_at=?"]; var binds: [SQLValue] = [.double(clock().timeIntervalSince1970)]
        if let state { sets.append("state=?"); binds.append(.text(state.rawValue)) }
        if let phase { sets.append("phase=?"); binds.append(.text(phase.rawValue)) }
        if let attempt { sets.append("attempt=?"); binds.append(.int(Int64(attempt))) }
        if let restarts { sets.append("restarts=?"); binds.append(.int(Int64(restarts))) }
        if let quiesced { sets.append("quiesced=?"); binds.append(.bool(quiesced)) }
        if let trustCap { sets.append("trust_cap=?"); binds.append(.int(Int64(trustCap))) }
        if let outcome { sets.append("outcome=?"); binds.append(.opt(outcome.map(OutcomeCodec.encode))) }
        binds.append(.text(id))
        try db.run("UPDATE h_run SET \(sets.joined(separator: ",")) WHERE id=?", binds)
    }

    // MARK: owner control (`h_control`)

    /// The owner paused this run. Durable: a relaunch finds it still paused.
    public func isPaused(run id: String) throws -> Bool { (try db.scalar("SELECT paused FROM h_control WHERE run_id=?", [.text(id)])?.int ?? 0) != 0 }
    public func pausedRuns() throws -> Set<String> { Set(try db.query("SELECT run_id FROM h_control WHERE paused=1").compactMap { $0[0].text }) }
    /// Returns false when the flag already had that value.
    @discardableResult
    public func setPaused(run id: String, _ paused: Bool) throws -> Bool {
        try db.transaction {
            if try isPaused(run: id) == paused { return false }
            let now = clock().timeIntervalSince1970
            try db.run("INSERT INTO h_control(run_id, paused, paused_at, resumed_at) VALUES(?,?,?,?) ON CONFLICT(run_id) DO UPDATE SET paused=excluded.paused, paused_at=COALESCE(excluded.paused_at, paused_at), resumed_at=COALESCE(excluded.resumed_at, resumed_at)",
                       [.text(id), .bool(paused), .opt(paused ? now : nil), .opt(paused ? nil : now)])
            return true
        }
    }
    /// Model turns committed by this run (a progress unit). Cosmetic: nothing recovers from it.
    public func turns(run id: String) throws -> Int { Int(try db.scalar("SELECT turns FROM h_control WHERE run_id=?", [.text(id)])?.int ?? 0) }
    public func bumpTurns(run id: String) throws {
        try db.run("INSERT INTO h_control(run_id, paused, turns) VALUES(?,0,1) ON CONFLICT(run_id) DO UPDATE SET turns=turns+1", [.text(id)])
    }
    /// Settled tool calls of a run (the real calls; the pseudo row `retry` is not one).
    public func settledCalls(run id: String) throws -> Int {
        Int(try db.scalar("SELECT COUNT(*) FROM h_tool_call WHERE run_id=? AND phase='settled' AND tool_call_id!='retry'", [.text(id)])?.int ?? 0)
    }

    // MARK: tool calls

    static func call(_ r: [SQLValue]) -> ToolCallRecord {
        ToolCallRecord(runID: r[0].text ?? "", toolCallID: r[1].text ?? "", name: r[2].text ?? "", args: r[3].text.flatMap(JSONValue.parse)?.objectValue ?? [:],
                       replay: ReplayPolicy(rawValue: r[4].text ?? "never") ?? .never, idemKey: r[5].text ?? "", phase: ToolCallPhase(rawValue: r[6].text ?? "gate") ?? .gate,
                       checkpoint: r[7].text.flatMap(JSONValue.parse), resultEntryID: r[8].text, restarts: Int(r[9].int ?? 0))
    }
    private static let callCols = "run_id, tool_call_id, name, args, replay, idem_key, phase, checkpoint, result_entry_id, restarts"

    public func toolCall(run: String, id: String) throws -> ToolCallRecord? {
        try db.query("SELECT \(Self.callCols) FROM h_tool_call WHERE run_id=? AND tool_call_id=?", [.text(run), .text(id)]).first.map(Self.call)
    }
    public func toolCalls(run: String) throws -> [ToolCallRecord] {
        try db.query("SELECT \(Self.callCols) FROM h_tool_call WHERE run_id=? ORDER BY rowid", [.text(run)]).map(Self.call)
    }

    /// Commits the intent to run a call (final args, replay policy, idempotency key) BEFORE `execute` (pi `commitIntent`, tool.ts:207).
    /// A row that already exists keeps its restart count; only the phase moves back to `intent`.
    public func recordIntent(run: String, call: ToolCall, args: JSONObject, replay: ReplayPolicy, idemKey: String) throws {
        try db.run("""
            INSERT INTO h_tool_call(run_id, tool_call_id, name, args, replay, idem_key, phase, restarts) VALUES(?,?,?,?,?,?, 'intent', 0)
            ON CONFLICT(run_id, tool_call_id) DO UPDATE SET phase='intent', args=excluded.args, replay=excluded.replay, idem_key=excluded.idem_key
            """, [.text(run), .text(call.id), .text(call.name), .text(JSONValue.object(args).canonicalString), .text(replay.rawValue), .text(idemKey)])
    }

    public func setToolPhase(run: String, id: String, name: String, _ phase: ToolCallPhase, checkpoint: JSONValue? = nil, restarts: Int? = nil) throws {
        try db.run("""
            INSERT INTO h_tool_call(run_id, tool_call_id, name, args, replay, idem_key, phase, checkpoint, restarts) VALUES(?,?,?, '{}', 'never', '', ?, ?, 0)
            ON CONFLICT(run_id, tool_call_id) DO UPDATE SET phase=excluded.phase, checkpoint=COALESCE(excluded.checkpoint, checkpoint)
            """, [.text(run), .text(id), .text(name), .text(phase.rawValue), .opt(checkpoint?.canonicalString)])
        if let restarts { try db.run("UPDATE h_tool_call SET restarts=? WHERE run_id=? AND tool_call_id=?", [.int(Int64(restarts)), .text(run), .text(id)]) }
    }

    /// Removes a pseudo row (the provider-retry park) once it has been served.
    public func deleteToolCall(run: String, id: String) throws {
        try db.run("DELETE FROM h_tool_call WHERE run_id=? AND tool_call_id=? AND result_entry_id IS NULL", [.text(run), .text(id)])
    }

    /// Runs inside the transaction that appends the toolResult entry (`SessionStore.append(also:)`).
    public static func settle(_ db: SQLiteDB, run: String, toolCallID: String, name: String, resultEntryID: String) throws {
        try db.run("""
            INSERT INTO h_tool_call(run_id, tool_call_id, name, args, replay, idem_key, phase, result_entry_id, restarts) VALUES(?,?,?, '{}', 'never', '', 'settled', ?, 0)
            ON CONFLICT(run_id, tool_call_id) DO UPDATE SET phase='settled', result_entry_id=excluded.result_entry_id
            """, [.text(run), .text(toolCallID), .text(name), .text(resultEntryID)])
    }

    /// `hi:` + sha256(sessionId + ":" + toolCallId): identical across replays, so a second run of an effect is an upsert (Doc12 s3.3).
    public static func idempotencyKey(session: String, toolCallID: String) -> String { "hi:" + Digest.sha256Hex(session + ":" + toolCallID) }
}

enum PeerRoleBox { static func parse(_ s: String) -> PeerRole { PeerRole(rawValue: s) ?? .allow } }

/// `HarnessOutcome` as stored in `h_run.outcome`.
enum OutcomeCodec {
    static func encode(_ o: HarnessOutcome) -> String {
        switch o {
        case .done(let t): JSONValue.object(["k": "done", "v": .string(t)]).canonicalString
        case .failed(let r): JSONValue.object(["k": "failed", "v": .string(r)]).canonicalString
        case .needsInput(let q): JSONValue.object(["k": "needsInput", "v": .string(q)]).canonicalString
        case .parked(let a): JSONValue.object(["k": "parked", "v": .string(a)]).canonicalString
        }
    }
    static func decode(_ s: String) -> HarnessOutcome? {
        guard let v = JSONValue.parse(s), let k = v["k"]?.stringValue, let x = v["v"]?.stringValue else { return nil }
        switch k { case "done": return .done(text: x); case "failed": return .failed(reason: x); case "needsInput": return .needsInput(question: x); case "parked": return .parked(approvalID: x); default: return nil }
    }
}
