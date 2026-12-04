import Foundation
import HiAgentCore
import HiCore

/// Every outbound prompt passes here (Doc12 s8; the multi-turn generalisation of `HiBrain`'s redact -> verify -> stream -> rehydrate).
///
/// - The stored transcript is raw (on device, same sensitivity as the vault); the wire form is derived here and never stored in `h_entry.body`.
/// - One `RedactionSession` per harness session, restored from `h_redaction`, persisted at each NEW finding before the request leaves.
/// - Images are never sent; they become a one-line stub.
/// - Model output is rehydrated before it is stored or shown: text per delta, tool-call arguments at `toolcall_end`.
public final class RedactingRequestGuard: @unchecked Sendable {
    public let session: RedactionSession
    /// nil for an ephemeral guard (doc 31 2.2): memory only, nothing persisted.
    private let database: HarnessDatabase?
    private let sessionID: String
    private let lock = NSLock()
    private var memo: [Message: (wire: Message, version: Int)] = [:]

    public init(database: HarnessDatabase, sessionID: String, policy: SensitivePolicy = .init(), detectors: [any PrivacyDetector] = [RegexDetector()]) throws {
        self.database = database; self.sessionID = sessionID
        let rows = try database.db.query("SELECT placeholder, kind, original FROM h_redaction WHERE session_id=? ORDER BY rowid", [.text(sessionID)])
        let restored: [PrivacyFinding] = rows.compactMap { r in
            guard let ph = r[0].text, let k = r[1].text.flatMap(PrivacyKind.init(rawValue:)), let o = r[2].text else { return nil }
            return PrivacyFinding(kind: k, original: o, placeholder: ph)
        }
        session = RedactionSession(policy: policy, detectors: detectors, restoring: restored)
        let db = database.db, sid = sessionID
        session.onNewFinding = { f in
            _ = try? db.run("INSERT OR IGNORE INTO h_redaction(session_id, placeholder, kind, original) VALUES(?,?,?,?)", [.text(sid), .text(f.placeholder), .text(f.kind.rawValue), .text(f.original)])
        }
    }

    /// Ephemeral guard for the light "consider a card" run (doc 31 section 2.2): no `HarnessDatabase`, no session id, no `onNewFinding`.
    /// The redaction table lives in memory and is released with the run; nothing is written to `h_redaction` or anywhere else.
    public init(ephemeral policy: SensitivePolicy, detectors: [any PrivacyDetector]) {
        database = nil
        sessionID = ""
        session = RedactionSession(policy: policy, detectors: detectors, restoring: [])
    }

    // MARK: request side

    public func prepare(_ context: TranscriptContext) async throws -> RedactedTranscript {
        var out: [Message] = []
        for m in context.messages { out.append(try await redact(m)) }
        let tools = context.tools
        let s = session
        return RedactedTranscript(messages: out, tools: tools, findingCount: session.snapshot.count) { body in
            // The raw body has quotes, backslashes and newlines JSON-escaped (twice inside a tool call's `arguments`), so a known original with any of
            // them would slip past a plain `contains`: the decoded strings are checked as well.
            do { try s.verifyOutbound([body] + Self.decodedStrings(body)) } catch let v as OutboundViolation { throw OutboundBlocked.blocked(kind: v.kind.rawValue) }
        }
    }

    /// Every string in a JSON body, and, for strings that are themselves JSON objects or arrays (tool-call arguments), the strings inside those.
    static func decodedStrings(_ body: String, depth: Int = 0) -> [String] {
        guard depth < 4, let data = body.data(using: .utf8), let root = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return [] }
        var out: [String] = []
        func walk(_ x: Any) {
            switch x {
            case let s as String:
                out.append(s)
                if let f = s.first, f == "{" || f == "[" { out.append(contentsOf: decodedStrings(s, depth: depth + 1)) }
            case let a as [Any]: a.forEach(walk)
            case let d as [String: Any]: d.values.forEach(walk)
            default: break
            }
        }
        walk(root)
        return out
    }

    private func redact(_ m: Message) async throws -> Message {
        // Wire memo (Doc12 s8.3): reuse an entry's redacted form unless an original added since contains in its raw text.
        let version = session.snapshot.count
        if let hit = lock.withLock({ memo[m] }) {
            let added = session.snapshot.dropFirst(hit.version)
            if !added.contains(where: { rawContains(m, $0.original) }) {
                lock.withLock { memo[m] = (hit.wire, version) }
                return hit.wire
            }
        }
        let wire = try await redactFresh(m)
        lock.withLock { memo[m] = (wire, session.snapshot.count) }
        return wire
    }

    private func rawContains(_ m: Message, _ original: String) -> Bool {
        guard original.count >= 1 else { return false }
        switch m {
        case .system(let s): return s.content.contains(original)
        case .user(let u): return u.content.joinedText.contains(original)
        case .toolResult(let t): return t.content.joinedText.contains(original)
        case .assistant(let a):
            if a.text.contains(original) || a.thinkingText.contains(original) { return true }
            return a.toolCalls.contains { JSONValue.object($0.arguments).canonicalString.contains(original) }
        }
    }

    private func text(_ s: String) async throws -> (text: String, sensitive: Bool) {
        let r = try await session.redact(s)
        return (r.text, r.hasSensitive)
    }

    private func content(_ c: [UserContent]) async throws -> [UserContent] {
        var out: [UserContent] = []
        for b in c {
            switch b {
            case .text(let t):
                let r = try await text(t.text)
                // sendRedactedSensitive == false: a whole block with a sensitive-category finding is replaced (HiBrain.swift:107-111).
                out.append(.text(!session.policy.sendRedactedSensitive && r.sensitive ? "[withheld: contains sensitive data]" : r.text))
            case .image: out.append(.text("[image omitted: images are never sent]"))
            }
        }
        return out
    }

    private func value(_ v: JSONValue) async throws -> JSONValue {
        switch v {
        case .string(let s): return .string(try await text(s).text)
        case .array(let a): var o: [JSONValue] = []; for x in a { o.append(try await value(x)) }; return .array(o)
        case .object(let d): var o: JSONObject = [:]; for (k, x) in d { o[k] = try await value(x) }; return .object(o)
        default: return v
        }
    }

    private func redactFresh(_ m: Message) async throws -> Message {
        switch m {
        case .system(var s):
            s.content = try await text(s.content).text
            if let sec = s.sections { var o: [String: String?] = [:]; for (k, v) in sec { if let v { o[k] = .some(try await text(v).text) } else { o[k] = .some(nil) } }; s.sections = o }
            return .system(s)
        case .user(var u): u.content = try await content(u.content); return .user(u)
        case .toolResult(var t): t.content = try await content(t.content); t.details = nil; return .toolResult(t)
        case .assistant(var a):
            var blocks: [AssistantBlock] = []
            for b in a.content {
                switch b {
                case .text(let t): blocks.append(.text(TextContent(try await text(t.text).text)))
                case .thinking(var t): t.thinking = try await text(t.thinking).text; blocks.append(.thinking(t))
                case .toolCall(var c):
                    if case .object(let o) = try await value(.object(c.arguments)) { c.arguments = o }
                    blocks.append(.toolCall(c))
                }
            }
            a.content = blocks
            return .assistant(a)
        }
    }

    // MARK: response side

    /// Rehydrates one assistant message (text, thinking, tool-call arguments).
    public func rehydrate(_ m: AssistantMessage) -> AssistantMessage {
        var a = m
        a.content = m.content.map { b in
            switch b {
            case .text(let t): .text(TextContent(session.rehydrate(t.text)))
            case .thinking(var t): { t.thinking = session.rehydrate(t.thinking); return .thinking(t) }()
            case .toolCall(var c): { c.arguments = Self.rehydrate(c.arguments, session); return .toolCall(c) }()
            }
        }
        return a
    }

    static func rehydrate(_ o: JSONObject, _ s: RedactionSession) -> JSONObject {
        func v(_ x: JSONValue) -> JSONValue {
            switch x {
            case .string(let t): .string(s.rehydrate(t))
            case .array(let a): .array(a.map(v))
            case .object(let d): .object(d.mapValues(v))
            default: x
            }
        }
        return o.mapValues(v)
    }

    /// Wraps a provider that takes `RedactedTranscript` into the `StreamFn` the loop uses. Un-redacted context goes in, a redacted request
    /// goes out, and the events coming back are rehydrated. A block by the outbound check ends the turn with `outbound_blocked` and nothing is sent.
    public func streamFn(_ send: @escaping @Sendable (ModelInfo, RedactedTranscript, StreamOptions) async -> AssistantMessageEventStream) -> StreamFn {
        { [self] model, context, options in
            let redacted: RedactedTranscript
            do { redacted = try await prepare(context) } catch {
                return AsyncStream { cont in
                    let m = AssistantMessage(provider: model.provider, model: model.id, stopReason: .error, errorMessage: "outbound_blocked")
                    cont.yield(.error(.error, m)); cont.finish()
                }
            }
            let upstream = await send(model, redacted, options)
            return AsyncStream { cont in
                let t = Task {
                    var rehyd: [Int: StreamRehydrator] = [:]
                    for await e in upstream {
                        switch e {
                        case .start(let p): cont.yield(.start(partial: rehydrate(p)))
                        case .textStart(let i, let p): rehyd[i] = session.makeStreamRehydrator(); cont.yield(.textStart(i, rehydrate(p)))
                        case .textDelta(let i, let d, let p):
                            var r = rehyd[i] ?? session.makeStreamRehydrator(); let out = r.feed(d); rehyd[i] = r
                            cont.yield(.textDelta(i, out, rehydrate(p)))
                        case .textEnd(let i, let c, let p): rehyd[i] = nil; cont.yield(.textEnd(i, session.rehydrate(c), rehydrate(p)))
                        case .thinkingStart(let i, let p): cont.yield(.thinkingStart(i, rehydrate(p)))
                        case .thinkingDelta(let i, let d, let p): cont.yield(.thinkingDelta(i, session.rehydrate(d), rehydrate(p)))
                        case .thinkingEnd(let i, let c, let p): cont.yield(.thinkingEnd(i, session.rehydrate(c), rehydrate(p)))
                        case .toolcallStart(let i, let p): cont.yield(.toolcallStart(i, rehydrate(p)))
                        case .toolcallDelta(let i, let d, let p): cont.yield(.toolcallDelta(i, d, rehydrate(p)))
                        case .toolcallEnd(let i, var c, let p): c.arguments = Self.rehydrate(c.arguments, session); cont.yield(.toolcallEnd(i, c, rehydrate(p)))
                        case .done(let r, let m): cont.yield(.done(r, rehydrate(m)))
                        case .error(let r, let m): cont.yield(.error(r, rehydrate(m)))
                        }
                    }
                    cont.finish()
                }
                cont.onTermination = { _ in t.cancel() }
            }
        }
    }
}
