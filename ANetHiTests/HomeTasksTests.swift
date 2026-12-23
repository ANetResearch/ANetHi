import Foundation
import Testing
import HiCore
@testable import ANetHi

// Lane ia-h2 (ia-spec 3.2 to 3.5): the badge count of Home, the order of Needs you, the composer's target, and the task marks.
// No SwiftUI: the models are read directly.

@MainActor @Suite struct HomeTasksTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    /// The `phoneCount` case of the shared fixture (`hik:Tests/HiCoreTests/Fixtures/task-states.json`): approvals v1 and inbt_q1,
    /// Inbox questions inbt_q1 and q2, the question of Hi h1, two queued tasks; 4 requests.
    @Test func badgeCountMatchesTheFixture() {
        let pending = [
            PendingItem(id: "v1", kind: .approval, title: "a", since: t0),
            PendingItem(id: "inbt_q1", kind: .approval, title: "b", since: t0.addingTimeInterval(1)),
            PendingItem(id: "inbt_q1", kind: .clarify, title: "b", since: t0.addingTimeInterval(1)),
            PendingItem(id: "q2", kind: .clarify, title: "c", since: t0.addingTimeInterval(2)),
            PendingItem(id: "task_1", kind: .queued, title: "d", since: t0.addingTimeInterval(3)),
            PendingItem(id: "task_2", kind: .queued, title: "e", since: t0.addingTimeInterval(4)),
        ]
        #expect(RequestListModel.count(pending: pending, decided: [], askingRuns: ["h1"]) == 4)
        // An approval decided on this phone (a fixture decision) is not open any more.
        #expect(RequestListModel.count(pending: pending, decided: ["v1"], askingRuns: ["h1"]) == 3)
        // Queued tasks alone are never requests.
        #expect(RequestListModel.count(pending: Array(pending.suffix(2)), decided: [], askingRuns: []) == 0)
    }

    @Test func sendTargetIsKeptByItsStorageID() {
        #expect(SendTarget.note.storageID != SendTarget.hi.storageID)
        let c = SendTarget.computer(id: "aid1", name: "MacBook Pro", inbox: true)
        #expect(c.computerName == "MacBook Pro")
        #expect(SendTarget.hi.computerName == nil)
        #expect(HomeCompose.label(c) == "MacBook Pro")
    }

    @Test func pillsReserveNothingUntilOneHasContent() {
        var p = TaskPills()
        #expect(p.isEmpty)
        p.changedFiles = 2
        #expect(!p.isEmpty)
        var q = TaskPills()
        q.steps = (current: 2, total: 4)
        #expect(!q.isEmpty)
        #expect(q != p)
    }

    @Test func taskRoutesBelongToThisLane() {
        #expect(TaskRouteScreen.handles(Route.task("t1")))
        #expect(TaskRouteScreen.handles(Route.fullConversation("inbs_k_s")))
        #expect(TaskRouteScreen.handles(Route.requests))
        #expect(TaskRouteScreen.handles(Route.allTasks))
        #expect(TaskRouteScreen.handles(Route.newTask(computer: nil)))
        #expect(!TaskRouteScreen.handles(Route.settings))
        #expect(!TaskRouteScreen.handles(Route.thisPhone))
    }
}
