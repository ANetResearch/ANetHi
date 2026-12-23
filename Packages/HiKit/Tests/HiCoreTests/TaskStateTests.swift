import Foundation
import Testing
@testable import HiCore

// The shared fixture of ia-spec 4.4 (`Fixtures/task-states.json`, the same bytes in ANet One): the four states, *Can continue*, and
// the Needs you count of the phone. The desktop part (`desktopCount`) is read by ANet One only.

private struct StateFixture: Decodable {
    struct Case: Decodable {
        struct Expect: Decodable { var state: String; var canContinue: Bool }
        var name: String
        var input: TaskStateInput
        var expect: Expect
    }
    struct PhoneCase: Decodable {
        var name: String
        var approvals: [String]
        var inboxQuestions: [String]
        var hiQuestions: [String]
        var queuedTasks: Int
        var expect: Int
    }
    var version: Int
    var states: [Case]
    var phoneCount: [PhoneCase]
}

private func loadFixture() throws -> StateFixture {
    let url = try #require(Bundle.module.url(forResource: "task-states", withExtension: "json", subdirectory: "Fixtures"))
    return try JSONDecoder().decode(StateFixture.self, from: Data(contentsOf: url))
}

@Suite struct TaskStateTests {
    @Test func fixtureIsVersionOne() throws {
        let f = try loadFixture()
        #expect(f.version == 1)
        #expect(f.states.count == 9)
        #expect(f.phoneCount.count == 1)
    }

    @Test func statesMatchTheFixture() throws {
        for c in try loadFixture().states {
            let d = deriveTaskState(c.input)
            #expect(d.state.rawValue == c.expect.state, "\(c.name)")
            #expect(d.canContinue == c.expect.canContinue, "\(c.name)")
        }
    }

    @Test func phoneCountMatchesTheFixture() throws {
        for c in try loadFixture().phoneCount {
            #expect(c.queuedTasks > 0, "the fixture lists queued tasks, which are never counted")
            let n = NeedsYou.phoneCount(approvals: c.approvals, inboxQuestions: c.inboxQuestions, hiQuestions: c.hiQuestions)
            #expect(n == c.expect, "\(c.name)")
        }
    }

    @Test func stateNamesAndKeys() {
        #expect(TaskDisplayState.allCases.map(\.rawValue) == ["needs-you", "working", "failed", "done"])
        #expect(TaskDisplayState.allCases.map(\.labelKey) == ["state.needsYou", "state.working", "state.failed", "state.done"])
        #expect(TaskDisplayState.canContinueKey == "state.canContinue")
        #expect(TurnOutcome.allCases.map(\.rawValue) == ["ok", "error", "stopped", "interrupted"])
    }

    @Test func canContinueOnlyWithFailed() {
        #expect(DerivedTaskState(state: .done, canContinue: true).canContinue == false)
        #expect(DerivedTaskState(state: .working, canContinue: true).canContinue == false)
        #expect(DerivedTaskState(state: .needsYou, canContinue: true).canContinue == false)
        #expect(DerivedTaskState(state: .failed, canContinue: true).canContinue == true)
    }

    @Test func vaultTasks() {
        func state(_ s: TaskRecord.State, _ open: Int = 0) -> TaskDisplayState { deriveTaskState(.vaultTask(s, openRequests: open)).state }
        #expect(state(.draft) == .working)
        #expect(state(.queued) == .working)                 // queued on the phone: Working, with "Not sent: {reason}"
        #expect(state(.sent) == .working)
        #expect(state(.running) == .working)
        #expect(state(.done) == .done)
        #expect(state(.failed) == .failed)
        #expect(state(.cancelled) == .failed)               // stopped
        #expect(state(.running, 1) == .needsYou)
        #expect(state(.failed, 2) == .needsYou)
    }

    @Test func inboxSessions() {
        func derive(_ state: String, waiting: [String]? = nil, resumable: Bool? = nil, last: TaskRecord.State? = nil, open: Int = 0) -> DerivedTaskState {
            deriveTaskState(.inboxSession(InboxSessionInfo(id: "s1", state: state, waiting: waiting, resumable: resumable), lastTurn: last, openRequests: open))
        }
        #expect(derive(InboxSessionInfo.waiting).state == .needsYou)
        #expect(derive(InboxSessionInfo.working).state == .working)
        #expect(derive(InboxSessionInfo.working, waiting: ["q1"]).state == .needsYou)
        #expect(derive(InboxSessionInfo.idle).state == .done)
        #expect(derive(InboxSessionInfo.ended).state == .done)
        #expect(derive(InboxSessionInfo.ended, resumable: true).canContinue == false)   // Can continue is a detail of Failed only
        #expect(derive("unknown").state == .done)                                        // an unknown state reads as idle
        #expect(derive(InboxSessionInfo.idle, open: 1).state == .needsYou)
    }

    @Test func inboxSessionsReadTheLastTurn() {
        func derive(_ state: String, resumable: Bool? = nil, last: TaskRecord.State?) -> DerivedTaskState {
            deriveTaskState(.inboxSession(InboxSessionInfo(id: "s1", state: state, resumable: resumable), lastTurn: last))
        }
        // The owner stopped the turn; the session is idle and a new message resumes it.
        #expect(derive(InboxSessionInfo.idle, resumable: true, last: .cancelled) == DerivedTaskState(state: .failed, canContinue: true))
        #expect(derive(InboxSessionInfo.idle, last: .cancelled) == DerivedTaskState(state: .failed, canContinue: false))
        #expect(derive(InboxSessionInfo.ended, last: .failed).state == .failed)
        #expect(derive(InboxSessionInfo.ended, resumable: true, last: .failed).canContinue == true)
        #expect(derive(InboxSessionInfo.ended, resumable: true, last: .done) == DerivedTaskState(state: .done))
        #expect(derive(InboxSessionInfo.idle, last: .running).state == .done)             // the session state says no turn runs
        #expect(derive(InboxSessionInfo.working, last: .failed).state == .working)        // a new turn runs
        #expect(derive(InboxSessionInfo.waiting, last: .cancelled).state == .needsYou)
        #expect(TaskStateInput.endedOutcome(InboxMapping.taskState(turn: "cancelled", ended: 1)) == .stopped)
        #expect(TaskStateInput.endedOutcome(InboxMapping.taskState(turn: "error", ended: 1)) == .error)
        #expect(TaskStateInput.endedOutcome(InboxMapping.taskState(turn: "done", ended: 1)) == .ok)
    }
}

@Suite struct NeedsYouTests {
    @Test func countsEachRequestOnce() {
        #expect(NeedsYou.phoneCount(approvals: [], inboxQuestions: [], hiQuestions: []) == 0)
        #expect(NeedsYou.phoneCount(approvals: ["a", "a"], inboxQuestions: ["a"], hiQuestions: []) == 1)
        #expect(NeedsYou.phoneCount(approvals: ["a", ""], inboxQuestions: ["b"], hiQuestions: ["c"]) == 3)
    }

    @Test func keepsTheFirstOrder() {
        #expect(NeedsYou.requestIDs(approvals: ["v1", "inbt_q1"], inboxQuestions: ["inbt_q1", "q2"], hiQuestions: ["h1"]) == ["v1", "inbt_q1", "q2", "h1"])
    }
}
