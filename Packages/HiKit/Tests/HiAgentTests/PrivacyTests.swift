import Foundation
import Testing
import HiAgentCore
import HiCore
@testable import HiAgent

private struct NameAfterMr: PrivacyDetector {
    let id = DetectorID.lexicon
    func detect(_ text: String) async throws -> [PrivacySpan] {
        let ns = text as NSString
        guard let re = try? NSRegularExpression(pattern: #"Mr\. ([A-Z][a-z]+ [A-Z][a-z]+)"#) else { return [] }
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { let r = $0.range(at: 1); return PrivacySpan(range: r.location..<(r.location + r.length), kind: .name, source: .lexicon) }
    }
}

private func wireJSON(_ t: RedactedTranscript) -> String {
    let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return String(decoding: (try? e.encode(t.messages)) ?? Data(), as: UTF8.self) + String(decoding: (try? e.encode(t.tools)) ?? Data(), as: UTF8.self)
}

/// Spec 7.3 item 5.
@Suite struct PrivacyGuardTests {
    static let secrets = ["13812345678", "4111111111111111", "11010519491231002X", "sk-abcdefghijklmnopqrstuvwxyz123456", "alice@example.org", "E12345678"]

    func makeGuard(_ db: HarnessDatabase, session: String = "s1", detectors: [any PrivacyDetector] = [RegexDetector()]) throws -> RedactingRequestGuard {
        try RedactingRequestGuard(database: db, sessionID: session, detectors: detectors)
    }

    @Test func randomTranscriptsWithInjectedSecretsNeverLeave() async throws {
        var rng = SystemRandomNumberGenerator()
        let db = try HarnessDatabase(url: nil)
        let g = try makeGuard(db)
        for round in 0..<60 {
            var msgs: [Message] = [.system(SystemMessage(content: KernelPrompt.system))]
            var used: [String] = []
            for i in 0..<Int.random(in: 1...5, using: &rng) {
                let s = Self.secrets.randomElement(using: &rng)!; used.append(s)
                let s2 = Self.secrets.randomElement(using: &rng)!; used.append(s2)
                msgs.append(.user(UserMessage(text: "round \(round) item \(i): my value is \(s), note \(s2) ok")))
                msgs.append(.assistant(AssistantMessage(content: [.text(TextContent("I saw \(s)")), .thinking(ThinkingContent("thinking about \(s2)")),
                                                                  .toolCall(ToolCall(id: "c\(round)_\(i)", name: "memory_search", arguments: ["query": .string(s), "nested": ["k": .string(s2)], "list": [.string(s)]]))], stopReason: .toolUse)))
                msgs.append(.toolResult(ToolResultMessage(toolCallId: "c\(round)_\(i)", toolName: "memory_search", content: [.text("found \(s2) and \(s)"), .image(ImageContent(data: Data([1, 2, 3]), mimeType: "image/png"))],
                                                          details: ["secretDetail": .string(s)])))
            }
            let t = try await g.prepare(TranscriptContext(messages: msgs, tools: []))
            let body = wireJSON(t)
            for s in used { #expect(!body.contains(s), "secret leaked in round \(round): \(s)") }
            // the DeepSeek wire body carries no epoch timestamps; drop them so the card-number heuristic sees only content
            try t.verifyBody(body.replacingOccurrences(of: #""timestamp":\d+"#, with: "", options: .regularExpression))
            #expect(!body.contains("AQID"), "image bytes are never sent")
        }
        // and a raw secret in a body is caught by the check the provider runs
        let t = try await g.prepare(TranscriptContext(messages: [.user(UserMessage(text: "x"))], tools: []))
        #expect(throws: OutboundBlocked.self) { try t.verifyBody("{\"content\":\"4111111111111111\"}") }
    }

    @Test func placeholdersAreIdenticalAfterRestore() async throws {
        let url = tempDB()
        let db1 = try HarnessDatabase(url: url)
        let g1 = try makeGuard(db1)
        let ctx = TranscriptContext(messages: [.user(UserMessage(text: "call 13812345678 mail alice@example.org")), .assistant(AssistantMessage(content: [.text(TextContent("noted 13812345678"))]))], tools: [])
        let w1 = wireJSON(try await g1.prepare(ctx))
        #expect(w1.contains("⟦PHONE_1⟧") && w1.contains("⟦EMAIL_1⟧"))
        let rows = try db1.db.query("SELECT placeholder, original FROM h_redaction WHERE session_id='s1' ORDER BY rowid")
        #expect(rows.count == 2, "table persisted before the request left")
        db1.db.kill()
        let db2 = try HarnessDatabase(url: url)
        let g2 = try makeGuard(db2)
        let w2 = wireJSON(try await g2.prepare(ctx))
        #expect(w1 == w2)
        let more = wireJSON(try await g2.prepare(TranscriptContext(messages: [.user(UserMessage(text: "new 13900001111"))], tools: [])))
        #expect(more.contains("⟦PHONE_2⟧"), "counters continue")
        #expect(try makeGuard(db2, session: "other").session.snapshot.isEmpty, "one table per harness session")
    }

    @Test func knownOriginalsCatchWhatADetectorMissedEarlier() async throws {
        let db = try HarnessDatabase(url: nil)
        let g = try makeGuard(db, detectors: [NameAfterMr()])
        let first = wireJSON(try await g.prepare(TranscriptContext(messages: [.user(UserMessage(text: "Mr. Zhang Wei called"))], tools: [])))
        #expect(first.contains("⟦NAME_1⟧") && !first.contains("Zhang"))
        let later = wireJSON(try await g.prepare(TranscriptContext(messages: [.user(UserMessage(text: "Mr. Zhang Wei called")), .assistant(AssistantMessage(content: [.text(TextContent("Zhang Wei said hi"))])), .user(UserMessage(text: "tell Zhang Wei thanks"))], tools: [])))
        #expect(!later.contains("Zhang"), "the bare name is caught in later messages")
    }

    @Test func wireMemoIsStableAndInvalidatedWhenANewOriginalAppears() async throws {
        let db = try HarnessDatabase(url: nil)
        let g = try makeGuard(db, detectors: [NameAfterMr()])
        let m1 = Message.user(UserMessage(text: "talk to Zhang Wei"))                   // not recognised yet
        let a = try await g.prepare(TranscriptContext(messages: [m1], tools: []))
        #expect(wireJSON(a).contains("Zhang Wei"))
        _ = try await g.prepare(TranscriptContext(messages: [.user(UserMessage(text: "Mr. Zhang Wei is new"))], tools: []))     // now known
        let b = try await g.prepare(TranscriptContext(messages: [m1], tools: []))
        #expect(!wireJSON(b).contains("Zhang"), "memo entry whose raw text contains a newly added original is recomputed")
        let c = try await g.prepare(TranscriptContext(messages: [m1], tools: []))
        #expect(wireJSON(b) == wireJSON(c))
    }

    @Test func sensitiveBlocksAreWithheldWhenThePolicySaysSo() async throws {
        let db = try HarnessDatabase(url: nil)
        let g = try RedactingRequestGuard(database: db, sessionID: "s", policy: SensitivePolicy(sendRedactedSensitive: false))
        let t = try await g.prepare(TranscriptContext(messages: [.toolResult(ToolResultMessage(toolCallId: "1", toolName: "memory_read", content: [.text("card 4111111111111111 ok")])),
                                                                 .toolResult(ToolResultMessage(toolCallId: "2", toolName: "memory_read", content: [.text("call 13812345678")]))], tools: []))
        let texts = t.messages.compactMap { m -> String? in if case .toolResult(let r) = m { r.content.joinedText } else { nil } }
        #expect(texts[0] == "[withheld: contains sensitive data]")
        #expect(texts[1] == "call ⟦PHONE_1⟧", "contact kinds are not sensitive categories")
    }

    @Test func theOutboundCheckSeesKnownOriginalsThatJSONEscapingHides() async throws {
        struct Pem: PrivacyDetector {
            var id: DetectorID { .financeModel }
            func detect(_ text: String) async throws -> [PrivacySpan] {
                let ns = text as NSString; let r = ns.range(of: "BEGIN\nabc \"q\" xyz")
                return r.location == NSNotFound ? [] : [PrivacySpan(range: r.location..<(r.location + r.length), kind: .secret, source: .financeModel)]
            }
        }
        let db = try HarnessDatabase(url: nil)
        let g = try makeGuard(db, detectors: [RegexDetector(), Pem()])
        let t = try await g.prepare(TranscriptContext(messages: [.user(UserMessage(text: "key BEGIN\nabc \"q\" xyz end"))], tools: []))
        // a body that still carries the original: plain, and inside a tool call's arguments string (escaped twice)
        let args = String(decoding: try JSONSerialization.data(withJSONObject: ["k": "BEGIN\nabc \"q\" xyz"]), as: UTF8.self)
        let body = String(decoding: try JSONSerialization.data(withJSONObject: ["messages": [["tool_calls": [["function": ["arguments": args]]]]]]), as: UTF8.self)
        #expect(!body.contains("BEGIN\nabc"), "the raw body hides the original behind escapes")
        #expect(throws: (any Error).self) { try t.verifyBody(body) }
    }

    @Test func responseSideRehydratesTextAndToolArguments() async throws {
        let db = try HarnessDatabase(url: nil)
        let g = try makeGuard(db)
        let ctx = TranscriptContext(messages: [.user(UserMessage(text: "my number is 13812345678"))], tools: [])
        let sent = Box<RedactedTranscript?>(nil)
        let fn = g.streamFn { model, redacted, _ in
            sent.value = redacted
            return AsyncStream { c in
                var m = AssistantMessage(provider: "p", model: model.id, stopReason: .pending)
                c.yield(.start(partial: m))
                m.content = [.text(TextContent(""))]; c.yield(.textStart(0, m))
                c.yield(.textDelta(0, "Call ⟦PHO", m)); c.yield(.textDelta(0, "NE_1⟧ now", m))     // placeholder split across deltas
                m.content = [.text(TextContent("Call ⟦PHONE_1⟧ now")), .toolCall(ToolCall(id: "c", name: "memory_search", arguments: ["query": "⟦PHONE_1⟧"]))]
                c.yield(.textEnd(0, "Call ⟦PHONE_1⟧ now", m))
                c.yield(.toolcallEnd(1, ToolCall(id: "c", name: "memory_search", arguments: ["query": "⟦PHONE_1⟧"]), m))
                m.stopReason = .toolUse; c.yield(.done(.toolUse, m)); c.finish()
            }
        }
        let s = await fn(ModelInfo(id: "m", provider: "p"), ctx, StreamOptions())
        var deltas = "", final: AssistantMessage?, endArgs: JSONObject?
        for await e in s {
            switch e {
            case .textDelta(_, let d, _): deltas += d
            case .toolcallEnd(_, let c, _): endArgs = c.arguments
            case .done(_, let m): final = m
            default: break
            }
        }
        #expect(!(sent.value.map(wireJSON) ?? "").contains("13812345678"))
        #expect(deltas == "Call 13812345678 now")
        #expect(endArgs?["query"]?.stringValue == "13812345678", "arguments are rehydrated before local tools see them")
        #expect(final?.text == "Call 13812345678 now")
        #expect(final?.toolCalls.first?.arguments["query"]?.stringValue == "13812345678")
    }

    @Test func staticPromptAndToolDeclarationsCarryNoUserData() {
        #expect(RegexDetector().detectSync(KernelPrompt.system).isEmpty)
        #expect(KernelPrompt.system.contains("⟦PHONE_1⟧"), "the only placeholder in the prompt is the documented example")
        #expect(KernelPrompt.system == KernelPrompt.system)
    }
}
