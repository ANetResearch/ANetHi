import Foundation
import Testing
@testable import HiAgentCore

/// Spec 7.3 item 1: events, provider requests and session entries equal what pi's real agent loop produced (tools/pi-golden).
@Suite struct AgentLoopGoldenTests {
    static let names = goldenNames()

    @Test func goldensArePresent() {
        let required = ["text_only", "one_tool_call", "two_sequential_calls", "length_truncation", "abort_during_tool", "steering_mid_run",
                        "follow_up", "terminate_all", "terminate_mixed_continues", "prepare_next_turn_compaction"]
        for r in required { #expect(Self.names.contains(r), "missing golden \(r)") }
    }

    @Test(arguments: AgentLoopGoldenTests.names)
    func matchesPi(_ name: String) async throws {
        let data = try Data(contentsOf: goldenURL(name))
        let golden = try #require(JSONValue.parse(data))
        let run = await runGolden(try #require(golden["input"]))
        let expEvents = try #require(golden["events"]?.arrayValue)
        for i in 0..<max(expEvents.count, run.events.count) {
            let exp: JSONValue? = i < expEvents.count ? expEvents[i] : nil, got: JSONValue? = i < run.events.count ? run.events[i] : nil
            let same = (exp != nil && got != nil) && exp!.semanticallyEqual(got!)
            #expect(same, "\(name): event \(i) differs\n pi:    \(exp?.canonicalString ?? "<none>")\n swift: \(got?.canonicalString ?? "<none>")")
            if !same { break }
        }
        let expReq = try #require(golden["requests"]?.arrayValue)
        #expect(expReq.count == run.requests.count, "\(name): request count")
        for (i, (e, g)) in zip(expReq, run.requests).enumerated() { #expect(e.semanticallyEqual(g), "\(name): request \(i) differs\n pi:    \(e.canonicalString)\n swift: \(g.canonicalString)") }
        let expEntries = try #require(golden["entries"]?.arrayValue)
        #expect(JSONValue.array(expEntries).semanticallyEqual(.array(run.entries)), "\(name): session entries differ")
    }
}
