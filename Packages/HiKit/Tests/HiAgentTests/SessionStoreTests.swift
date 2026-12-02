import Foundation
import Testing
import HiAgentCore
@testable import HiAgent

func tempDB(_ name: String = UUID().uuidString) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("hi-\(name)", isDirectory: true).appendingPathComponent("harness.sqlite")
}
func user(_ t: String) -> SessionEntry.Kind { .message(.user(t)) }
func assistant(_ t: String, calls: [ToolCall] = [], usage: Usage = .zero) -> SessionEntry.Kind {
    .message(.llm(.assistant(AssistantMessage(content: [.text(TextContent(t))] + calls.map { .toolCall($0) }, provider: "faux", model: "m", usage: usage, stopReason: calls.isEmpty ? .stop : .toolUse))))
}
func toolResult(_ id: String, _ t: String) -> SessionEntry.Kind {
    .message(.llm(.toolResult(ToolResultMessage(toolCallId: id, toolName: "echo", content: [.text(t)]))))
}

@Suite struct SessionStoreTests {
    @Test func appendAdvancesLeafAndBuildsTree() throws {
        let store = SessionStore(database: try HarnessDatabase(url: nil))
        let s = try store.createSession(id: "s1")
        let a = try store.append(user("hello"), to: s)
        let b = try store.append(assistant("hi"), to: s)
        #expect(a.parentId == nil); #expect(b.parentId == a.id)
        #expect(try store.leaf(of: s) == b.id)
        let ctx = try store.buildContext(s)
        #expect(ctx.messages.count == 2)
        // branch from the first entry: the next append is its second child
        try store.branch(s, from: a.id)
        let c = try store.append(assistant("alt"), to: s)
        #expect(c.parentId == a.id)
        #expect(try store.children(of: a.id, in: s).map(\.id) == [b.id, c.id])
        #expect(try store.buildContext(s).messages.compactMap { $0.assistant?.text } == ["alt"])
        // the abandoned branch is still there for audit
        #expect(try store.entries(of: s).count == 3)
        try store.branch(s, from: nil)
        let root2 = try store.append(user("fresh"), to: s)
        #expect(root2.parentId == nil)
    }

    @Test func alsoClosureIsInTheSameTransaction() throws {
        let store = SessionStore(database: try HarnessDatabase(url: nil))
        let s = try store.createSession(id: "s1")
        struct Boom: Error {}
        #expect(throws: Boom.self) { try store.append(user("x"), to: s, also: { _, _ in throw Boom() }) }
        #expect(try store.entries(of: s).isEmpty)
        #expect(try store.leaf(of: s) == nil)
        // and a successful `also` commits both
        let e = try store.append(user("y"), to: s, also: { db, _ in try db.run("INSERT INTO h_meta(k, v) VALUES('probe', 'ok')") })
        #expect(try store.database.db.scalar("SELECT v FROM h_meta WHERE k='probe'")?.text == "ok")
        #expect(try store.leaf(of: s) == e.id)
    }

    @Test func survivesReopeningTheFile() throws {
        let url = tempDB()
        var id = ""
        do {
            let store = SessionStore(database: try HarnessDatabase(url: url))
            let s = try store.createSession(id: "s1")
            _ = try store.append(user("one"), to: s)
            id = try store.append(assistant("two"), to: s).id
        }
        let store = SessionStore(database: try HarnessDatabase(url: url))
        let s = try #require(try store.open("s1"))
        #expect(try store.leaf(of: s) == id)
        #expect(try store.buildContext(s).messages.count == 2)
    }

    @Test func jsonlRoundTripKeepsContext() throws {
        let store = SessionStore(database: try HarnessDatabase(url: nil))
        let s = try store.createSession(id: "s1")
        _ = try store.append(user("hello"), to: s)
        let a = try store.append(assistant("calling", calls: [ToolCall(id: "c1", name: "echo", arguments: ["text": "x"])]), to: s)
        _ = try store.append(toolResult("c1", "echo:x"), to: s)
        _ = try store.append(.custom(customType: "hi.notice", data: ["k": 1]), to: s)
        _ = try store.append(.customMessage(CustomMessage(customType: "hi.wake", content: [.text("wake")])), to: s)
        _ = a
        let data = try JSONLCodec.export(store, s)
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
        #expect(lines.count == 6)
        #expect(JSONValue.parse(String(lines[0]))?["type"]?.stringValue == "session")
        #expect(JSONValue.parse(String(lines[0]))?["version"]?.intValue == 3)
        let other = SessionStore(database: try HarnessDatabase(url: nil))
        let s2 = try JSONLCodec.importSession(data, into: other, as: "copy")
        let c1 = try store.buildContext(s), c2 = try other.buildContext(s2)
        #expect(c1.messages.count == c2.messages.count)
        for (x, y) in zip(c1.messages, c2.messages) { #expect(nmsgS(x).semanticallyEqual(nmsgS(y))) }
    }

    @Test func importMigratesV1() throws {
        let v1 = """
        {"type":"session","id":"old","timestamp":"2026-01-01T00:00:00.000Z","cwd":"/x"}
        {"type":"message","timestamp":"2026-01-01T00:00:01.000Z","message":{"role":"user","content":"hi","timestamp":1}}
        not json at all
        {"type":"message","timestamp":"2026-01-01T00:00:02.000Z","message":{"role":"hookMessage","customType":"x","content":"hook","display":true,"timestamp":2}}
        {"type":"compaction","timestamp":"2026-01-01T00:00:03.000Z","summary":"S","firstKeptEntryIndex":1,"tokensBefore":10}
        """
        let store = SessionStore(database: try HarnessDatabase(url: nil))
        let s = try JSONLCodec.importSession(Data(v1.utf8), into: store)
        let entries = try store.entries(of: s)
        #expect(entries.count == 3)
        #expect(entries[1].parentId == entries[0].id)
        if case .message(.custom(let c)) = entries[1].kind { #expect(c.customType == "x") } else { Issue.record("hookMessage not migrated to custom") }
        if case .compaction(let c) = entries[2].kind { #expect(c.firstKeptEntryId == entries[0].id) } else { Issue.record("compaction missing") }
    }

    @Test func branchWithSummaryAddsSummaryEntry() throws {
        let store = SessionStore(database: try HarnessDatabase(url: nil))
        let s = try store.createSession(id: "s1")
        let a = try store.append(user("q"), to: s)
        _ = try store.append(assistant("long detour"), to: s)
        let e = try store.branchWithSummary(s, from: a.id, summary: "went down a path")
        #expect(e.parentId == a.id)
        let texts = try store.buildContext(s).messages.map { nmsgS($0)["text"]?.stringValue ?? "" }
        #expect(texts.last?.contains("went down a path") == true)
    }

    @Test func wireMemoRoundTrips() throws {
        let store = SessionStore(database: try HarnessDatabase(url: nil))
        let s = try store.createSession(id: "s1")
        let e = try store.append(user("x"), to: s)
        #expect(try store.wire(entryID: e.id, in: s) == nil)
        try store.setWire(entryID: e.id, in: s, text: "redacted", version: 3)
        let w = try #require(try store.wire(entryID: e.id, in: s))
        #expect(w.text == "redacted"); #expect(w.version == 3)
    }
}

@Suite struct CompactorTests {
    @Test func cjkCountsOneTokenPerCharacter() {
        #expect(Compactor.tokens(forText: "你好世界") == 4)
        #expect(Compactor.tokens(forText: "abcdefgh") == 2)
        #expect(Compactor.tokens(forText: "你好abcd") == 3)
        #expect(Compactor.estimateTokens(.user(String(repeating: "字", count: 1000))) == 1000)
    }

    @Test func phoneBudgetTriggersAt56k() {
        let s = CompactionSettings()
        #expect(s.contextBudget == 64_000 && s.reserveTokens == 8_000 && s.keepRecentTokens == 12_000)
        #expect(!Compactor.shouldCompact(contextTokens: 56_000, settings: s))
        #expect(Compactor.shouldCompact(contextTokens: 56_001, settings: s))
        #expect(!Compactor.shouldCompact(contextTokens: 1_000_000, settings: CompactionSettings(enabled: false)))
    }

    private func longSession(_ store: SessionStore) throws -> SessionHandle {
        let s = try store.createSession(id: "long")
        try store.append(.message(.llm(.system(SystemMessage(content: "prompt", toolsAdded: [ToolDecl(name: "echo", description: "d", parameters: .object([:]))])))), to: s)
        for i in 0..<6 {
            try store.append(user("question \(i) " + String(repeating: "q", count: 800)), to: s)
            try store.append(assistant("answer \(i) " + String(repeating: "a", count: 800)), to: s)
        }
        return s
    }

    @Test func compactionAppendsAnEntryAndShrinksTheContext() async throws {
        let store = SessionStore(database: try HarnessDatabase(url: nil))
        let s = try longSession(store)
        let settings = CompactionSettings(contextBudget: 3_000, reserveTokens: 500, keepRecentTokens: 800)
        let path = SessionProjection.path(try store.entries(of: s))
        let prep = try #require(Compactor.prepare(pathEntries: path, settings: settings))
        #expect(!prep.messagesToSummarize.isEmpty)
        #expect(prep.systemMessage?.toolsAdded.map(\.name) == ["echo"])
        let calls = CallLog()
        let result = try await Compactor.compact(prep) { conv, prompt in
            calls.add(conv, prompt)
            return ("SUMMARY TEXT", Usage(input: 10, output: 5))
        }
        #expect(calls.count == 1)
        #expect(calls.prompts[0].contains("<conversation>") && calls.prompts[0].contains("Create a structured context checkpoint"))
        let before = try store.buildContext(s).messages.reduce(0) { $0 + Compactor.estimateTokens($1) }
        let entry = try store.append(.compaction(CompactionEntry(summary: result.summary, firstKeptEntryId: result.firstKeptEntryId, tokensBefore: result.tokensBefore,
                                                                  usage: result.usage, systemMessage: prep.systemMessage)), to: s)
        let ctx = try store.buildContext(s)
        let after = ctx.messages.reduce(0) { $0 + Compactor.estimateTokens($1) }
        #expect(after < before)
        // system message first (carried by the compaction entry), then the summary, then the kept tail
        #expect(nmsgS(ctx.messages[0])["role"]?.stringValue == "system")
        #expect(nmsgS(ctx.messages[0])["toolsAdded"]?.arrayValue?.count == 1)
        #expect(nmsgS(ctx.messages[1])["text"]?.stringValue?.contains("SUMMARY TEXT") == true)
        #expect(ctx.messages.last?.assistant?.text.hasPrefix("answer 5") == true)
        // nothing to compact right after a compaction
        #expect(Compactor.prepare(pathEntries: SessionProjection.path(try store.entries(of: s)), settings: settings) == nil)
        _ = entry
    }

    @Test func secondCompactionUsesThePreviousSummary() async throws {
        let store = SessionStore(database: try HarnessDatabase(url: nil))
        let s = try longSession(store)
        let settings = CompactionSettings(contextBudget: 3_000, reserveTokens: 500, keepRecentTokens: 800)
        var path = SessionProjection.path(try store.entries(of: s))
        var prep = try #require(Compactor.prepare(pathEntries: path, settings: settings))
        var r = try await Compactor.compact(prep) { _, _ in ("FIRST", nil) }
        try store.append(.compaction(CompactionEntry(summary: r.summary, firstKeptEntryId: r.firstKeptEntryId, tokensBefore: r.tokensBefore, systemMessage: prep.systemMessage)), to: s)
        for i in 0..<5 {
            try store.append(user("more \(i) " + String(repeating: "m", count: 800)), to: s)
            try store.append(assistant("reply \(i) " + String(repeating: "r", count: 800)), to: s)
        }
        path = SessionProjection.path(try store.entries(of: s))
        prep = try #require(Compactor.prepare(pathEntries: path, settings: settings))
        #expect(prep.previousSummary == "FIRST")
        let log = CallLog()
        r = try await Compactor.compact(prep) { conv, prompt in log.add(conv, prompt); return ("SECOND", nil) }
        #expect(log.prompts[0].contains("<previous-summary>\nFIRST\n</previous-summary>"))
        #expect(log.prompts[0].contains("Update the existing structured summary"))
        #expect(r.summary == "SECOND")
    }

    @Test func serializeMatchesPiLayout() {
        let ms: [AgentMessage] = [.user("hi"), .llm(.assistant(AssistantMessage(content: [.text(TextContent("calling")), .toolCall(ToolCall(id: "1", name: "echo", arguments: ["text": "x", "n": 2]))], stopReason: .toolUse))),
                                  .llm(.toolResult(ToolResultMessage(toolCallId: "1", toolName: "echo", content: [.text(String(repeating: "z", count: 2100))])))]
        let t = Compactor.serialize(ms)
        #expect(t.hasPrefix("[User]: hi\n\n[Assistant]: calling\n\n[Assistant tool calls]: echo(n=2, text=\"x\")\n\n[Tool result]: zzz"))
        #expect(t.hasSuffix("\n\n[... 100 more characters truncated]"))
    }
}

final class CallLog: @unchecked Sendable {
    private let lock = NSLock(); private var c: [String] = [], p: [String] = []
    func add(_ conv: String, _ prompt: String) { lock.withLock { c.append(conv); p.append(prompt) } }
    var count: Int { lock.withLock { c.count } }
    var prompts: [String] { lock.withLock { p } }
}
