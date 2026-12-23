import Foundation
import Testing
import HiCore
@testable import ANetHi

// Lane ia-h2 (ia-spec 3.2 to 3.5): the badge count of Home, the order of Needs you, the composer's target, and the task marks.
// No SwiftUI: the models are read directly.

@MainActor @Suite struct HomeTasksTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private var root: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent() }

    private struct PhoneCase: Decodable {
        var name: String
        var approvals: [String]
        var inboxQuestions: [String]
        var hiQuestions: [String]
        var queuedTasks: Int
        var expect: Int
    }
    private struct Fixture: Decodable { var phoneCount: [PhoneCase] }

    /// The shared fixture itself (the one HiCore reads): each `phoneCount` case, built as the tray of the phone (approvals and
    /// questions as pending items, the queued tasks as queued items), gives the expected count.
    @Test func badgeCountReadsTheSharedFixture() throws {
        let url = root.appendingPathComponent("Packages/HiKit/Tests/HiCoreTests/Fixtures/task-states.json")
        let f = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        #expect(!f.phoneCount.isEmpty)
        for c in f.phoneCount {
            var pending = c.approvals.map { PendingItem(id: $0, kind: .approval, title: $0, since: t0) }
            pending += c.inboxQuestions.map { PendingItem(id: $0, kind: .clarify, title: $0, since: t0) }
            pending += (0..<c.queuedTasks).map { PendingItem(id: "task_q\($0)", kind: .queued, title: "q", since: t0) }
            #expect(RequestListModel.count(pending: pending, decided: [], askingRuns: c.hiQuestions) == c.expect, "\(c.name)")
        }
    }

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

    @Test func theHoldIsSixTenthsOfASecond() {
        #expect(HoldToApproveButton.duration == 0.6)
    }

    @Test func archiveCanBeUndoneForEightSeconds() {
        #expect(TaskMenuButton.undoTime == .seconds(8))
    }

    @Test func needsYouShowsThreeCardsAndTheSectionsKeepTheirOrder() {
        #expect(HomeList.needsYouCards == 3)
        #expect(HomeSection.allCases == [.answer, .proposal, .needsYou, .working, .recent])
    }

    /// "Not sent: {reason}" (3.2): locked first; paired, the task waits for *Send all*; unpaired, there is no computer.
    @Test func notSentSaysWhy() {
        #expect(TaskRowsBuilder.notSentReason(locked: true, paired: true) == V4.tasks("home.detail.locked"))
        #expect(TaskRowsBuilder.notSentReason(locked: false, paired: true) == V4.tasks("home.detail.ready"))
        #expect(TaskRowsBuilder.notSentReason(locked: false, paired: false) == V4.tasks("home.detail.noComputer"))
        #expect(V4.tasks("home.detail.ready") != V4.tasks("home.detail.noComputer"))
    }

    /// The Send to chip keeps its choice by storage id and reads it back against the computers paired now.
    @Test func sendTargetIsStoredAndReadBack() throws {
        let d = try #require(UserDefaults(suiteName: "hi.tests.sendTo"))
        defer { d.removePersistentDomain(forName: "hi.tests.sendTo") }
        let mac = SendTarget.computer(id: "aid1", name: "MacBook Pro", inbox: true)
        SendTargets.store(mac, defaults: d)
        #expect(SendTargets.decode(SendTargets.raw(d), computers: [mac]) == mac)
        #expect(SendTargets.decode(SendTargets.raw(d), computers: []) == .hi, "a computer that is gone falls back to Hi")
        SendTargets.store(.note, defaults: d)
        #expect(SendTargets.decode(SendTargets.raw(d), computers: [mac]) == .note)
        #expect(SendTargets.decode(nil, computers: [mac]) == .hi)
    }

    /// A start is listed under the center's title (first line, 120 characters), stands for the center's row while sending, and
    /// becomes an alias of the task the computer took.
    @Test func pendingStartsShadowAndResolve() {
        #expect(PendingStarts.listedTitle("  Fix the build\nwith details  ") == "Fix the build")
        #expect(PendingStarts.listedTitle(String(repeating: "a", count: 200)).count == 120)
        let p = PendingStarts()
        p.add(.init(id: "start_1", computerID: "aid1", computer: "Mac", text: "Fix the build\nmore", project: nil, projectID: nil, state: .sending, at: t0))
        #expect(p.shadows(title: "Fix the build", inbox: "aid1"))
        #expect(!p.shadows(title: "Fix the build", inbox: "aid2"))
        p.set("start_1", .refused("not_supported"))
        #expect(p.item("start_1")?.failed == true)
        #expect(!p.shadows(title: "Fix the build", inbox: "aid1"), "a failed start does not hide the center's row")
        p.resolve("start_1", to: "task_9")
        #expect(p.item("start_1") == nil)
        #expect(p.resolved("start_1") == "task_9")
        #expect(p.resolved("task_3") == "task_3")
    }

    @Test func foldWordsReadAsOneSentence() {
        let line = FoldWords.join(["Read 12 files", "Ran 3 commands"], more: false)
        #expect(line.hasPrefix("Read 12 files"))
        #expect(line.contains("ran 3 commands"))
        #expect(!line.contains("Ran 3"))
    }

    /// VoiceOver reads a row as title, marks, state, line, time.
    @Test func rowLabelSaysUnreadAndPinned() {
        let row = HiTaskRow(id: "task_1", source: .vault, title: "Weekly report", place: "Mac", placeID: "Mac", project: nil,
                            derived: DerivedTaskState(state: .done), openRequests: 0, step: nil, notSent: nil, date: t0, unread: true, pinned: true)
        let label = HiTaskRowView.a11yLabel(row, line: "Mac", time: "2m")
        let parts = label.components(separatedBy: ", ")
        #expect(parts.first == "Weekly report")
        #expect(parts.contains(V4.tasks("task.a11y.unread")))
        #expect(parts.contains(V4.tasks("task.a11y.pinned")))
        #expect(parts.contains(V4.tasks("state.done")))
        #expect(parts.last == "2m")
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
