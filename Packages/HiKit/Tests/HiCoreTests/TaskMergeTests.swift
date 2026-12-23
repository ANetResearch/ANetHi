import Foundation
import Testing
@testable import HiCore

// The merge rules of the phone (ia-spec 2.4.4, M5 and M6), the unread rules (4.3) and the groups of All tasks (3.4).

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func cand(_ id: String, place: String = "aid1", turnOf: String? = nil, parent: String? = nil, at offset: TimeInterval = 0) -> TaskRowCandidate {
    TaskRowCandidate(key: TaskRowKey(place: place, source: TaskRowSource.of(id: id), id: id), turnOf: turnOf, parent: parent, date: t0.addingTimeInterval(offset))
}

@Suite struct TaskMergeTests {
    @Test func sourcesFromPrefixes() {
        #expect(TaskRowSource.of(id: "inbs_k_s1") == .inboxSession)
        #expect(TaskRowSource.of(id: "inbt_k_t1") == .inboxTask)
        #expect(TaskRowSource.of(id: "loc_1") == .hiRun)
        #expect(TaskRowSource.of(id: "task_1") == .vault)
        #expect(TaskRowSource.allCases.map(\.rawValue) == ["vault", "inbox-task", "inbox-session", "hi-run"])
    }

    @Test func inboxTasksOfAKnownSessionAreTurns() {
        let rows = TaskMerge.rows([
            cand("inbs_k_s1", at: 10),
            cand("inbt_k_t1", turnOf: "inbs_k_s1", at: 20),
            cand("inbt_k_t2", turnOf: "inbs_k_s1", at: 5),
        ])
        #expect(rows.map(\.key.id) == ["inbs_k_s1"])
    }

    @Test func inboxTasksWithoutAKnownSessionStayRows() {
        let rows = TaskMerge.rows([
            cand("inbt_k_t1", at: 20),                              // an agent task of an Inbox: no session
            cand("inbt_k_t2", turnOf: "inbs_k_gone", at: 10),       // its session is not listed: shown as a task
        ])
        #expect(rows.map(\.key.id) == ["inbt_k_t1", "inbt_k_t2"])
    }

    @Test func childSessionsAreNotRows() {
        let rows = TaskMerge.rows([
            cand("inbs_k_parent", at: 10),
            cand("inbs_k_child", parent: "inbs_k_parent", at: 30),
            cand("inbt_k_t9", parent: "inbs_k_parent", at: 40),
        ])
        #expect(rows.map(\.key.id) == ["inbs_k_parent"])
    }

    @Test func anEmptyParentIsNoParent() {
        #expect(TaskMerge.rows([cand("inbs_k_s1", parent: "")]).count == 1)
    }

    @Test func sameKeyIsOneRowAndTheNewestWins() {
        let rows = TaskMerge.rows([cand("task_1", place: "Mac", at: 1), cand("task_1", place: "Mac", at: 9), cand("task_1", place: "MacBook", at: 3)])
        #expect(rows.count == 2)
        #expect(rows.first?.key.place == "Mac")
        #expect(rows.first?.date == t0.addingTimeInterval(9))
    }

    @Test func rowsAreNewestFirstThenById() {
        let rows = TaskMerge.rows([cand("task_b", at: 5), cand("loc_a", place: "phone", at: 5), cand("task_c", at: 9)])
        #expect(rows.map(\.key.id) == ["task_c", "loc_a", "task_b"])
    }

    // MARK: Unread (ia-spec 4.3)

    @Test func onlyDoneAndFailedAreUnread() {
        for s in [TaskDisplayState.needsYou, .working] {
            #expect(!TaskUnread.isUnread(state: s, changedAt: t0, openedAt: nil, baseline: t0.addingTimeInterval(-60), markedUnread: true))
        }
        #expect(TaskUnread.isUnread(state: .done, changedAt: t0, openedAt: nil, baseline: t0.addingTimeInterval(-60), markedUnread: false))
        #expect(TaskUnread.isUnread(state: .failed, changedAt: t0, openedAt: t0.addingTimeInterval(-1), baseline: t0.addingTimeInterval(-60), markedUnread: false))
    }

    @Test func openingClearsUnread() {
        #expect(!TaskUnread.isUnread(state: .done, changedAt: t0, openedAt: t0, baseline: t0.addingTimeInterval(-60), markedUnread: false))
        #expect(!TaskUnread.isUnread(state: .done, changedAt: t0, openedAt: t0.addingTimeInterval(5), baseline: t0.addingTimeInterval(-60), markedUnread: false))
    }

    @Test func tasksThatEndedBeforeTheBaselineAreRead() {
        #expect(!TaskUnread.isUnread(state: .done, changedAt: t0, openedAt: nil, baseline: t0.addingTimeInterval(60), markedUnread: false))
    }

    @Test func markAsUnreadHoldsUntilOpened() {
        #expect(TaskUnread.isUnread(state: .done, changedAt: t0, openedAt: t0.addingTimeInterval(60), baseline: t0, markedUnread: true))
    }

    // MARK: Groups of All tasks (ia-spec 3.4)

    @Test func groups() {
        let now = t0
        #expect(TaskListGroup.of(state: .needsYou, date: now.addingTimeInterval(-30 * 86_400), now: now) == .working)
        #expect(TaskListGroup.of(state: .working, date: now, now: now) == .working)
        #expect(TaskListGroup.of(state: .done, date: now.addingTimeInterval(-6 * 86_400), now: now) == .recent)
        #expect(TaskListGroup.of(state: .failed, date: now.addingTimeInterval(-7 * 86_400), now: now) == .recent)
        #expect(TaskListGroup.of(state: .done, date: now.addingTimeInterval(-8 * 86_400), now: now) == .earlier)
    }
}

// The fold sentence and the changed files (ia-spec 4.1).
@Suite struct TaskFoldTests {
    @Test func countsEachPart() {
        let f = TaskFold.count([("Read", "a.swift"), ("Read", "b.swift"), ("Bash", "npm test"), ("WebSearch", nil), ("Edit", "a.swift"),
                                ("Edit", "a.swift"), ("Write", "c.md"), ("Task", "review"), ("Grep", "TODO")])
        #expect(f.read == 2)
        #expect(f.ran == 1)
        #expect(f.searched == 1)
        #expect(f.changedFiles == ["a.swift", "c.md"])
        #expect(f.changed == 2)
        #expect(f.started == 1)
        #expect(f.used == 1)
    }

    @Test func aChangeWithoutAPathIsNotAFile() {
        #expect(TaskFold.count([("Edit", nil), ("Write", "  ")]).changed == 0)
    }

    @Test func sentenceKeepsTheOrderAndAtMostThree() {
        let f = TaskFold.count([("Grep", nil), ("Task", nil), ("Edit", "x"), ("Bash", nil), ("Read", "y")])
        let s = f.sentence
        #expect(s.parts.map { $0.0 } == [.read, .ran, .changed])
        #expect(s.more)
        #expect(TaskFold.count([("Read", "y")]).sentence.more == false)
        #expect(TaskFold().sentence.parts.isEmpty)
    }
}
