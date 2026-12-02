import Foundation
import Testing
import HiAgentCore
@testable import HiAgent

private func loadGolden(_ name: String) throws -> JSONValue {
    let url = try #require(Bundle.module.resourceURL?.appendingPathComponent("Goldens/\(name).json"))
    return try #require(JSONValue.parse(try Data(contentsOf: url)))
}

private func decodeEntries(_ v: JSONValue?) throws -> [SessionEntry] {
    try (v?.arrayValue ?? []).map { try JSONDecoder().decode(SessionEntry.self, from: Data($0.canonicalString.utf8)) }
}

func nmsgS(_ m: AgentMessage) -> JSONValue {
    switch m {
    case .custom(let c): return ["role": "custom", "customType": .string(c.customType), "text": .string(c.content.joinedText)]
    case .llm(let l):
        switch l {
        case .system(let s):
            var o: JSONObject = ["role": "system", "content": .string(s.content)]
            if !s.toolsAdded.isEmpty { o["toolsAdded"] = .array(s.toolsAdded.map { .string($0.name) }) }
            if !s.toolsRemoved.isEmpty { o["toolsRemoved"] = .array(s.toolsRemoved.map { .string($0) }) }
            return .object(o)
        case .user(let u): return ["role": "user", "text": .string(u.content.joinedText)]
        case .assistant(let a):
            return ["role": "assistant", "stopReason": .string(a.stopReason.rawValue), "content": .array(a.content.map { b in
                switch b {
                case .text(let t): ["type": "text", "text": .string(t.text)]
                case .thinking(let t): ["type": "thinking", "thinking": .string(t.thinking)]
                case .toolCall(let c): ["type": "toolCall", "id": .string(c.id), "name": .string(c.name), "arguments": .object(c.arguments)]
                }
            })]
        case .toolResult(let t): return ["role": "toolResult", "toolCallId": .string(t.toolCallId), "toolName": .string(t.toolName), "isError": .bool(t.isError), "text": .string(t.content.joinedText)]
        }
    }
}

/// Spec 7.3 / Doc12 s13: the pure session and compaction functions equal pi's own (goldens sliced from pi's sources by tools/pi-golden/gen-session.mjs).
@Suite struct SessionGoldenTests {
    @Test func contextMatchesPi() throws {
        let g = try loadGolden("session_pure")
        for c in try #require(g["ctx"]?.arrayValue) {
            let name = c["name"]?.stringValue ?? "?"
            let entries = try decodeEntries(c["entries"])
            let leaf: SessionProjection.Leaf = c["leafId"]?.stringValue.map { .id($0) } ?? .last
            let ids = SessionProjection.contextEntries(entries, leaf: leaf).map(\.id)
            let exp = try #require(c["expect"])
            #expect(JSONValue.array(ids.map { .string($0) }).semanticallyEqual(exp["entryIds"]!), "\(name): entry ids \(ids) vs \(exp["entryIds"]!.canonicalString)")
            let ctx = SessionProjection.context(entries, leaf: leaf)
            let got = JSONValue.array(ctx.messages.map(nmsgS))
            #expect(got.semanticallyEqual(exp["messages"]!), "\(name): messages differ\n pi:    \(exp["messages"]!.canonicalString)\n swift: \(got.canonicalString)")
            #expect(ctx.thinkingLevel.rawValue == exp["thinkingLevel"]?.stringValue, "\(name): thinking")
            #expect(ctx.model?.modelId == exp["model"]?["modelId"]?.stringValue, "\(name): model")
        }
    }

    @Test func cutPointsMatchPi() throws {
        let g = try loadGolden("session_pure")
        for c in try #require(g["cuts"]?.arrayValue) {
            let name = c["name"]?.stringValue ?? "?"
            let entries = try decodeEntries(c["entries"])
            let r = Compactor.findCutPoint(Compactor.project(entries), startIndex: 0, endIndex: entries.count, keepRecentTokens: c["keep"]?.intValue ?? 0)
            let e = try #require(c["expect"])
            #expect(r.firstKeptEntryIndex == e["firstKeptEntryIndex"]?.intValue, "\(name): first kept \(r.firstKeptEntryIndex)")
            #expect(r.turnStartIndex == e["turnStartIndex"]?.intValue, "\(name): turn start \(r.turnStartIndex)")
            #expect(r.isSplitTurn == e["isSplitTurn"]?.boolValue, "\(name): split")
        }
    }

    @Test func tokenEstimatesMatchPiForAscii() throws {
        let g = try loadGolden("session_pure")
        for c in try #require(g["estimates"]?.arrayValue) {
            let m = try JSONDecoder().decode(AgentMessage.self, from: Data(c["message"]!.canonicalString.utf8))
            #expect(Compactor.estimateTokens(m) == c["tokens"]?.intValue, "estimate for \(c["message"]!.canonicalString.prefix(60))")
        }
    }

    @Test func shouldCompactMatchesPi() throws {
        let g = try loadGolden("session_pure")
        for c in try #require(g["should"]?.arrayValue) {
            let s = CompactionSettings(enabled: true, contextBudget: 0, reserveTokens: c["reserve"]?.intValue ?? 0, keepRecentTokens: 1)
            #expect(Compactor.shouldCompact(contextTokens: c["contextTokens"]?.intValue ?? 0, contextWindow: c["window"]?.intValue ?? 0, settings: s) == c["expect"]?.boolValue)
        }
    }

    @Test func contextEstimateUsesLastUsage() throws {
        let g = try loadGolden("session_pure")
        let u = try #require(g["usageCtx"])
        let msgs = try (u["messages"]?.arrayValue ?? []).map { try JSONDecoder().decode(AgentMessage.self, from: Data($0.canonicalString.utf8)) }
        let e = Compactor.estimateContextTokens(msgs)
        #expect(e.tokens == u["expect"]?["tokens"]?.intValue)
        #expect(e.lastUsageIndex == u["expect"]?["lastUsageIndex"]?.intValue)
    }
}
