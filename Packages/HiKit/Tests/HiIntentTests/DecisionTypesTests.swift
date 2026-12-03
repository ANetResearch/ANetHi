import Foundation
import Testing
@testable import HiIntent

@Suite struct DecisionTypesTests {
    @Test func bucketBoundaries() {
        #expect(AgeBucket.from(seconds: -5) == .now)
        #expect(AgeBucket.from(seconds: 0) == .now)
        #expect(AgeBucket.from(seconds: 59.9) == .now)
        #expect(AgeBucket.from(seconds: 60) == .min)
        #expect(AgeBucket.from(seconds: 599) == .min)
        #expect(AgeBucket.from(seconds: 600) == .hour)
        #expect(AgeBucket.from(seconds: 7199) == .hour)
        #expect(AgeBucket.from(seconds: 7200) == .old)
        #expect(AgeBucket.from(seconds: 1e9) == .old)
        let t = Date(timeIntervalSince1970: 1_000_000)
        #expect(AgeBucket.from(since: t, now: t.addingTimeInterval(61)) == .min)
    }

    @Test func jsonKeysAreExactlyTheSpec() throws {
        let ctx = DecisionContext(via: .voice, stage: .agentAsk, stageAge: .min, last: .task, lastAge: .hour, agents: .both,
                                  att: ["image*2"], ocr: "o", scene: ["code"], link: "a · b", text: "t")
        let data = try JSONEncoder().encode(ctx)
        let obj = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(obj.keys) == ["via", "stage", "stage_age", "last", "last_age", "agents", "att", "ocr", "scene", "link", "text"])
        #expect(obj["stage"] as? String == "agent_ask")
        #expect(obj["last"] as? String == "task")
        #expect(try JSONDecoder().decode(DecisionContext.self, from: data) == ctx)
    }

    @Test func lastNoneRoundTrips() throws {
        let ctx = DecisionContext(last: nil)
        let obj = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(ctx)) as? [String: Any])
        #expect(obj["last"] as? String == "none")
        #expect(try JSONDecoder().decode(DecisionContext.self, from: JSONEncoder().encode(ctx)).last == nil)
    }

    @Test func missingKeysDecodeToDefaults() throws {
        let ctx = try JSONDecoder().decode(DecisionContext.self, from: Data(#"{"text":"hi"}"#.utf8))
        #expect(ctx == DecisionContext(text: "hi"))
    }

    @Test func unknownModeThrows() {
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(DecisionContext.self, from: Data(#"{"last":"bogus"}"#.utf8))
        }
    }

    @Test func modeOrderMatchesJevLabels() {
        #expect(IntentMode.allCases.map(\.rawValue) == ["note", "remind", "recall", "chat", "task", "reply", "app"])
        #expect(TaskPlace.allCases.map(\.rawValue) == ["phone", "computer"])
        #expect(AffirmLabel.allCases.map(\.rawValue) == ["yes", "no", "other"])
        #expect(IntentMode.safetyOrder.map(\.rawValue) == ["recall", "chat", "note", "remind", "reply", "app", "task"])
    }

    @Test func headResultFromLogits() {
        let h = HeadResult<IntentMode>(logits: [0, 0, 0, 5, 0, 0, 0], labels: IntentMode.allCases, temperature: 1)
        #expect(h.top == .chat)
        #expect(abs(h.ranked.map(\.probability).reduce(0, +) - 1) < 1e-9)
        #expect(h.margin > 0.9)
        let cold = HeadResult<IntentMode>(logits: [0, 0, 0, 5, 0, 0, 0], labels: IntentMode.allCases, temperature: 10)
        #expect(cold.topProbability < h.topProbability)
    }

    @Test func headResultTieBreaksByLabelOrder() {
        let h = HeadResult<IntentMode>(probabilities: [.chat: 1, .note: 1])
        #expect(h.top == .note)
        #expect(h.second?.label == .chat)
        let u = HeadResult<AffirmLabel>(probabilities: [:])
        #expect(abs(u.topProbability - 1.0 / 3) < 1e-9)
    }
}
