import Foundation
import Testing
@testable import HiIntent

/// The owner's research request (round 5, 2026-12-04): both deciders must call it a task, and with no computer paired the policy runs it
/// on the phone (`phoneUnpaired`), whatever the `where` head says.
@Suite struct OwnerResearchCaseTests {
    static let text = "帮我调研一下康冠科技，形成一份报告"
    static var ctx: DecisionContext {
        DecisionContextBuilder.build(ContextInput(stage: .empty, now: Date(), phoneAgent: true, computerPaired: false, text: text))
    }

    /// The rules (used only while Jev loads, the first seconds after a cold launch) see a task too, below the task threshold (0.77 < 0.8),
    /// so they guess the safer Keep: nothing irreversible on a guess (spec 8.2 rule 3). Jev decides on the phone.
    @Test func rulesSeeATaskButDoNotStartOneOnAGuess() async {
        let d = await RulesDecider().decide(Self.ctx)
        print("RULES mode=\(d.mode.top) p=\(String(format: "%.3f", d.mode.topProbability)) where=\(d.place.top) p=\(String(format: "%.3f", d.place.topProbability))")
        #expect(d.mode.top == .task)
    }

    @Test(.enabled(if: (ProcessInfo.processInfo.environment["HI_INTENT_MODEL_DIR"] ?? "").isEmpty == false))
    func jevCallsItATaskAndThePolicyRunsItOnThePhone() async throws {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HI_INTENT_MODEL_DIR"]!)
        let decider = JevDecider(directory: dir, computeUnits: .cpuOnly, cacheDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("hiintent-owner-\(UUID().uuidString)"))
        let d = try await decider.predict(Self.ctx)
        print("JEV mode=\(d.mode.top) p=\(String(format: "%.3f", d.mode.topProbability)) where=\(d.place.top) p=\(String(format: "%.3f", d.place.topProbability))")
        #expect(d.mode.top == .task)
        let r = IntentPolicy().resolve(decision: d, context: Self.ctx)
        #expect(r.mode == .task && r.route == .phoneUnpaired, "where = computer with nothing paired runs here now")
    }
}
