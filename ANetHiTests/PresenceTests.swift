import CryptoKit
import Foundation
import Testing
import UIKit
@testable import ANetHi

// Agent presence (Live Activity / Dynamic Island): data contract, 4 KB budget, brand asset, copy, intents.

private let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

@MainActor @Suite struct PresenceTests {
    typealias CS = AgentPresenceAttributes.ContentState

    private func worstCase() -> (AgentPresenceAttributes, CS) {
        let cjk = String(repeating: "谁", count: 200)
        let emoji = String(repeating: "👩‍👩‍👧‍👦", count: 200)      // grapheme clusters with many scalars
        let a = AgentPresenceAttributes(startedAt: Date(), agent: cjk)
        let s = CS(state: .needsAttention, taskTitle: cjk, stepLine: emoji, progress: .init(done: 999_999, total: 999_999),
                   place: .remote(cjk), runID: String(repeating: "r", count: 300), controls: .all, approvalID: String(repeating: "a", count: 300), risk: 2)
        return (a, s)
    }

    @Test func worstCaseStaysUnderBudget() throws {
        let (a, s) = worstCase()
        let total = try JSONEncoder().encode(a).count + JSONEncoder().encode(s).count
        #expect(total < 2048, "attributes + state = \(total) bytes; ActivityKit refuses >= 4096")
    }

    @Test func textIsClippedToTheLimits() {
        let (a, s) = worstCase()
        #expect(s.taskTitle.count <= PresenceLimits.taskTitle)
        #expect(s.stepLine.count <= PresenceLimits.stepLine)
        #expect(s.place.name?.count ?? 0 <= PresenceLimits.placeName)
        #expect(s.runID.count <= PresenceLimits.runID)
        #expect(a.agent?.count ?? 0 <= PresenceLimits.placeName)
        #expect(s.taskTitle.hasSuffix("…"))
        #expect(PresenceLimits.clip("short", 10) == "short")
    }

    @Test func codableRoundTrip() throws {
        let (_, s) = worstCase()
        let back = try JSONDecoder().decode(CS.self, from: JSONEncoder().encode(s))
        #expect(back == s)
    }

    @Test func stateTableIsClosedAndRedIsOnlyForNeedsAttention() {
        #expect(PresenceState.allCases.map(\.rawValue) == ["thinking", "working", "delegating", "waiting", "needsAttention", "paused", "completed", "failed"])
        #expect(PresenceState.allCases.filter(\.usesAccent) == [.needsAttention])
        #expect(Set(PresenceState.allCases.map { $0.glyph.name }).count == 8)           // one distinct glyph per state
        #expect(PresenceState.allCases.filter(\.isTerminal) == [.completed, .failed])
    }

    @Test func needsAttentionOutranksEveryOtherStateInTheIsland() {
        #expect(PresenceState.allCases.filter { $0 != .needsAttention }.allSatisfy { $0.relevance < PresenceState.needsAttention.relevance })
    }

    @Test func controlsFollowStateAndRunSupport() {
        func c(_ s: PresenceState, _ mask: PresenceControls = .all) -> PresenceControls { CS(state: s, taskTitle: "t", runID: "r", controls: mask).visibleControls }
        #expect(c(.working) == [.pause, .stop])
        #expect(c(.paused) == [.resume, .stop])
        #expect(c(.needsAttention) == [.stop])
        #expect(c(.completed).isEmpty && c(.failed).isEmpty)
        #expect(c(.delegating, [.stop]) == [.stop])                     // a delegated run that cannot pause
    }

    @Test func progressFraction() {
        #expect(CS.Progress(done: 3, total: 7).fraction == 3.0 / 7.0)
        #expect(CS.Progress(done: 9, total: 7).fraction == 1)
        #expect(CS.Progress(done: 0, total: 0).fraction == nil)
    }

    @Test func deepLink() {
        #expect(CS(state: .working, taskTitle: "t", runID: "run_42").deepLink.absoluteString == "hi://run/run_42")
        #expect(CS(state: .working, taskTitle: "t", runID: "a b/c").deepLink.scheme == "hi")
    }

    // MARK: brand asset

    @Test func smileyAssetIsPresentAndByteIdenticalToTheOfficialFile() throws {
        #expect(UIImage(named: AnetSmiley.assetName) != nil)
        let svg = repoRoot.appendingPathComponent("Assets/Brand.xcassets/AnetSmiley.imageset/anet-smiley-dark.svg")
        let digest = SHA256.hash(data: try Data(contentsOf: svg)).map { String(format: "%02x", $0) }.joined()
        #expect(digest == "d1fb180de8749a4066141ec39a53889f33e5234534cd7b2b9b0402f427be53ee")    // anet-ref/brand/anet-smiley-dark.svg
        let contents = try String(contentsOf: svg.deletingLastPathComponent().appendingPathComponent("Contents.json"), encoding: .utf8)
        #expect(contents.contains("preserves-vector-representation"))
    }

    @Test func smileyGeometryRules() {
        #expect(AnetSmiley.minimumSize == 24)
        #expect(abs(Double(AnetSmiley.aspect) - 1194.0 / 1210.0) < 1e-6)
        let m = AnetSmiley(size: 24)
        #expect(m.margin == 6)                                   // clear space = 1/4 of the width
        #expect(AnetSmiley(size: 24, clearSpace: false).margin == 0)
        #expect(abs(m.markHeight - 24 * 1210 / 1194) < 0.0001)
    }

    // MARK: copy

    @Test func everyPresenceStringHasEnglishAndChinese() throws {
        var keys = PresenceState.allCases.map(\.labelKey)
        keys += ["On this iPhone", "In the background", "On %@", "another computer", "Saved, resumes later", "Last update", "Step %lld of %lld", "ANet Hi", "Pause", "Resume", "Stop"]
        for path in ["App/Resources/Localizable.xcstrings", "Extensions/Widgets/Localizable.xcstrings"] {
            let data = try Data(contentsOf: repoRoot.appendingPathComponent(path))
            let strings = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["strings"] as? [String: [String: Any]] ?? [:]
            for k in keys {
                let loc = strings[k]?["localizations"] as? [String: [String: [String: String]]]
                #expect(loc?["en"]?["stringUnit"]?["value"] != nil, "\(path): \(k) en")
                #expect(loc?["zh-Hans"]?["stringUnit"]?["value"] != nil, "\(path): \(k) zh-Hans")
            }
        }
    }

    // MARK: intents -> controller

    private final class Spy: AgentPresenceControlling {
        var calls: [String] = []
        func pause(runID: String) async -> Bool { calls.append("pause:\(runID)"); return true }
        func resume(runID: String) async -> Bool { calls.append("resume:\(runID)"); return true }
        func stop(runID: String) async -> Bool { calls.append("stop:\(runID)"); return true }
    }

    @Test func intentsCallTheRegisteredController() async throws {
        let spy = Spy()
        HiRuntime.shared.presence = spy
        defer { HiRuntime.shared.presence = nil }
        _ = try await PausePresenceIntent(runID: "r1").perform()
        _ = try await ResumePresenceIntent(runID: "r1").perform()
        _ = try await StopPresenceIntent(runID: "r2").perform()                 // first tap: only arms (the spy has no armStop: nothing happens)
        _ = try await StopPresenceIntent(runID: "r2", confirm: true).perform()  // second tap
        #expect(spy.calls == ["pause:r1", "resume:r1", "stop:r2"])
    }

    @Test func intentsDoNothingWithoutAController() async throws {
        HiRuntime.shared.presence = nil
        _ = try await PausePresenceIntent(runID: "r1").perform()       // must not crash
    }
}
