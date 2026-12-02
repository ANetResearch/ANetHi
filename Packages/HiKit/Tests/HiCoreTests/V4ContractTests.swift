import Foundation
import Testing
@testable import HiCore

/// UX v4 WP0 契约冒烟测试。WP2 / WP3 在各自的 `Stage/**`、`Menu/**` 测试目录里写完整测试。
@Suite struct V4ContractTests {
    @Test func menuDestinationOrder() {
        #expect(MenuDestination.allCases.map(\.rawValue) == ["home", "tasks", "approvals", "memory", "insights", "agents", "settings"])
        #expect(MenuDestination.home.index == 0 && MenuDestination.settings.index == 6)
        #expect(!MenuDestination.home.isPage && MenuDestination.memory.isPage)
    }

    @Test func v4FlagParsing() {
        #if DEBUG
        #expect(V4Flag.isOn(arguments: []))
        #expect(V4Flag.isOn(arguments: ["-HiV4", "1"]))
        #expect(!V4Flag.isOn(arguments: ["-HiV4", "0"]))
        #else
        #expect(!V4Flag.isOn(arguments: ["-HiV4", "1"]))
        #endif
    }

    @Test func stageScaleThresholds() {
        #expect(StageScale.size(forLength: 120) == .stage)
        #expect(StageScale.size(forLength: 121) == .m)
        #expect(StageScale.size(forLength: 261) == .l)
        #expect(StageScale.size(forLength: 521) == .xl)
        #expect(StageScale.weightedLength("你好") == 3.2)
        #expect(StageScale.next(current: .l, text: "short") == .l)   // 只降不升
    }

    @Test func occupantPriority() {
        let r = StageOccupant.recording(StageRecording())
        let a = StageOccupant.approval(StageApproval(id: "a", sentence: "x", createdAt: Date()))
        #expect(r.rank > a.rank && a.rank > StageOccupant.none.rank)
        let d = StageArbiter.resolve(current: r, event: .approvalArrived(StageApproval(id: "a", sentence: "x", createdAt: Date())))
        #expect(d.occupant == r && d.waiting.count == 1)
    }

    @Test func traceTruncateAndCoalesce() {
        #expect(TraceFormatter.truncate(String(repeating: "a", count: 60)).count == 49)
        let t0 = Date(timeIntervalSince1970: 0)
        let a = TraceItem(id: "1", glyph: .screenshot, text: .home("trace.kept.screenshot"), at: t0)
        let b = TraceItem(id: "2", glyph: .screenshot, text: .home("trace.kept.screenshot"), at: t0.addingTimeInterval(5))
        let c = TraceItem(id: "3", glyph: .screenshot, text: .home("trace.kept.screenshot"), at: t0.addingTimeInterval(20))
        #expect(TraceFormatter.coalesce(previous: a, new: b)?.count == 2)
        #expect(TraceFormatter.coalesce(previous: a, new: c) == nil)
    }

    @Test func menuPanTargets() {
        #expect(MenuPanTargets.shouldBegin(startX: 5, translation: CGSize(width: 20, height: 4), isOpen: false, inStageZone: false))
        #expect(!MenuPanTargets.shouldBegin(startX: 200, translation: CGSize(width: 20, height: 4), isOpen: false, inStageZone: false))
        #expect(!MenuPanTargets.shouldBegin(startX: 5, translation: CGSize(width: 20, height: 30), isOpen: false, inStageZone: false))
        #expect(MenuPanTargets.settlesOpen(progress: 0.4, velocityX: 0))
        #expect(!MenuPanTargets.settlesOpen(progress: 0.2, velocityX: 0))
    }
}
