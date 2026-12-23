import CoreGraphics
import Foundation
import Testing
@testable import HiCore

/// 规格 7.2 / 7.3 的数字。镜像 v3 `StripTargetsTests`（方向取反：菜单在左，右滑打开）。
@Suite struct MenuPanTargetsTests {
    private func begin(startX: CGFloat = 12, dx: CGFloat, dy: CGFloat = 0, open: Bool = false, home: Bool = true, stage: Bool = false,
                       excluded: Bool = false, _ c: MenuPanTargets.Conditions = .none) -> Bool {
        MenuPanTargets.shouldBegin(startX: startX, translation: CGSize(width: dx, height: dy), isOpen: open, onHome: home, inStageZone: stage, inExclusion: excluded, conditions: c)
    }

    // MARK: 起手规则（UIKit 已过滞后；这里只读方向：x >= 1、1.5 倍、方向）

    @Test func beginRule() {
        #expect(begin(dx: 12, dy: 5))
        #expect(!begin(dx: 0.5, dy: 0))                  // no direction yet
        #expect(begin(dx: 2, dy: 0))                     // measured: UIKit asked at 2 pt on the Trace row
        #expect(!begin(dx: 20, dy: 14))                  // 20 < 1.5 × 14
        #expect(begin(dx: 22, dy: 14))
        #expect(!begin(dx: -40, dy: 0))                  // 关着时向左拖不开始
        #expect(!begin(dx: 0, dy: 30))                   // vertical drag never opens
        #expect(!begin(startX: 200, dx: 6, dy: 20, stage: true))
    }

    /// Round 5: UIKit asks once, when its own hysteresis has passed; a slow swipe reports under 10 pt in x then. It used to fail.
    @Test func slowOrSlightlyDiagonalSwipeBegins() {
        #expect(begin(dx: 9, dy: 0))
        #expect(begin(dx: 8, dy: 4))
        #expect(begin(startX: 200, dx: 7, dy: 3, stage: true))
    }

    /// Round 5 review: the begin check reads a ~2 pt sample, so a begun drag commits only after `slop` of travel, by the whole travel.
    @Test func commitmentWaitsForSlopThenDecidesByTheWholeTravel() {
        func c(_ dx: CGFloat, _ dy: CGFloat, open: Bool = false) -> MenuPanTargets.Commitment {
            MenuPanTargets.commitment(translation: CGSize(width: dx, height: dy), isOpen: open)
        }
        #expect(begin(startX: 200, dx: 2, dy: 1, stage: true))   // the drift sample that begins the recognizer...
        #expect(c(2, 1) == .undecided)                            // ...does nothing yet
        #expect(c(6, 7) == .undecided)
        #expect(c(4, 12) == .reject)                              // a vertical scroll that started with a 3-4 pt rightward drift
        #expect(c(3, -40) == .reject)
        #expect(c(10, 0) == .commit)
        #expect(c(9, 5) == .commit)                               // slow, slightly diagonal swipe still opens
        #expect(c(8, 6) == .reject)                               // 8 < 1.5 × 6
        #expect(c(-12, 0) == .reject)                             // closed: a left drag never opens
        #expect(c(-12, 2, open: true) == .commit)
        #expect(c(12, 0, open: true) == .reject)                  // open: rightward is not a close
        #expect(c(-3, 30, open: true) == .reject)                 // vertical scroll of the open menu's list does not start the close
    }

    @Test func openedPanelClosesWithLeftDragAnywhere() {
        #expect(begin(startX: 200, dx: -12, dy: 2, open: true, home: false))
        #expect(!begin(startX: 200, dx: 40, dy: 0, open: true))        // 打开时右拖只是橡皮筋
        #expect(!begin(startX: 200, dx: -0.5, open: true))
        #expect(!begin(startX: 200, dx: -30, dy: 25, open: true))      // 竖向占优
    }

    // MARK: 起手区域

    @Test func zones() {
        #expect(MenuPanTargets.zone(startX: 0, onHome: false, inStageZone: false) == .edge)
        #expect(MenuPanTargets.zone(startX: 28, onHome: true, inStageZone: false) == .edge)
        #expect(MenuPanTargets.zone(startX: 29, onHome: true, inStageZone: true) == .stage)
        #expect(MenuPanTargets.zone(startX: 29, onHome: false, inStageZone: true) == .other)     // 其他页只有边缘
        #expect(MenuPanTargets.zone(startX: 200, onHome: true, inStageZone: false) == .other)    // 输入区
    }

    @Test func edgeWorksOnEveryPage() {
        #expect(begin(startX: 10, dx: 30, home: false))
        #expect(!begin(startX: 120, dx: 30, home: false, stage: true))          // 页面内容不是 Stage
    }

    @Test func stageWideDragOnlyOnHome() {
        #expect(begin(startX: 200, dx: 30, stage: true))
        #expect(!begin(startX: 200, dx: 30, stage: false))
    }

    @Test func exclusionRegionBlocksStageButNotEdge() {
        #expect(!begin(startX: 200, dx: 30, stage: true, excluded: true))
        #expect(begin(startX: 20, dx: 30, stage: true, excluded: true))        // x <= 28 不受排除
    }

    // MARK: 禁用条件（7.3）

    @Test func everyDisableConditionBlocksOpening() {
        let all: [MenuPanTargets.Conditions] = [
            .init(textSelecting: true), .init(composing: true),
            .init(recording: true), .init(holdingApprove: true), .init(overlayPresented: true),
        ]
        for c in all {
            #expect(!begin(startX: 10, dx: 40, c), "edge must be blocked: \(c)")
            #expect(!begin(startX: 200, dx: 40, stage: true, c), "stage must be blocked: \(c)")
        }
        #expect(begin(startX: 10, dx: 40, .none))
    }

    /// Round 5 (owner): swipe right anywhere on Home also while writing; the menu takes it and the keyboard goes down.
    @Test func keyboardUpNoLongerBlocksOpening() {
        let writing = MenuPanTargets.Conditions(composerFocused: true, keyboardVisible: true)
        #expect(!writing.blocksOpening)
        #expect(begin(startX: 200, dx: 40, stage: true, writing))
        #expect(begin(startX: 10, dx: 40, writing))
        #expect(!begin(startX: 200, dx: 40, stage: true, excluded: true, writing))   // still not from the composer itself
        #expect(!begin(startX: 200, dx: 40, stage: true, .init(composerFocused: true, keyboardVisible: true, composing: true)))
        #expect(!begin(startX: 200, dx: 40, stage: true, .init(composerFocused: true, keyboardVisible: true, textSelecting: true)))
    }

    @Test func overlayAlsoBlocksClosing() {
        #expect(!begin(startX: 200, dx: -40, open: true, .init(overlayPresented: true)))
        #expect(begin(startX: 200, dx: -40, open: true, .init(composerFocused: true)))     // 关闭不受输入状态影响
    }

    @Test func legacySignatureStillWorks() {
        #expect(MenuPanTargets.shouldBegin(startX: 10, translation: CGSize(width: 30, height: 0), isOpen: false, inStageZone: false))
        #expect(!MenuPanTargets.shouldBegin(startX: 100, translation: CGSize(width: 30, height: 0), isOpen: false, inStageZone: false))
    }

    // MARK: 跟手 / 橡皮筋

    @Test func followsOneToOne() {
        #expect(MenuPanTargets.visibleWidth(translation: 100, isOpen: false) == 100)
        #expect(MenuPanTargets.panelOffset(translation: 100, isOpen: false) == -188)
        #expect(MenuPanTargets.visibleWidth(translation: -88, isOpen: true) == 200)
        #expect(abs(MenuPanTargets.progress(translation: 144, isOpen: false) - 0.5) < 1e-9)
        #expect(abs(MenuPanTargets.progress(translation: -144, isOpen: true) - 0.5) < 1e-9)
    }

    @Test func rubberBandPastOpen() {
        // 288 + 20 过头 → 0.3 × 20 = 6
        #expect(abs(MenuPanTargets.visibleWidth(translation: 308, isOpen: false) - 294) < 1e-9)
        #expect(MenuPanTargets.visibleWidth(translation: 1000, isOpen: false) == 300)           // 上限 12
        #expect(MenuPanTargets.visibleWidth(translation: 200, isOpen: true) == 300)
        #expect(MenuPanTargets.progress(translation: 1000, isOpen: false) == 1)
    }

    @Test func rubberBandPastClosed() {
        #expect(MenuPanTargets.visibleWidth(translation: -1000, isOpen: true) == -12)           // 关闭过 0：上限 12
        #expect(abs(MenuPanTargets.visibleWidth(translation: -300, isOpen: true) - (-3.6)) < 1e-9)
        #expect(MenuPanTargets.visibleWidth(translation: -1000, isOpen: false) == -6)           // 关着向左：只有 6 pt
        #expect(abs(MenuPanTargets.visibleWidth(translation: -10, isOpen: false) - (-3)) < 1e-9)
        #expect(MenuPanTargets.progress(translation: -1000, isOpen: false) == 0)
    }

    @Test func parallax() {
        #expect(MenuPanTargets.parallaxOffset(progress: 0) == 0)
        #expect(MenuPanTargets.parallaxOffset(progress: 0.5) == 8)
        #expect(MenuPanTargets.parallaxOffset(progress: 1.4) == 16)
    }

    // MARK: 松手

    @Test func commitByProgress() {
        #expect(MenuPanTargets.settlesOpen(progress: 0.36, velocityX: 0))
        #expect(!MenuPanTargets.settlesOpen(progress: 0.35, velocityX: 0))
        #expect(!MenuPanTargets.settlesOpen(progress: 0.34, velocityX: 0))
    }

    @Test func commitByVelocity() {
        #expect(MenuPanTargets.settlesOpen(progress: 0.1, velocityX: 401))
        #expect(!MenuPanTargets.settlesOpen(progress: 0.1, velocityX: 400))
        #expect(!MenuPanTargets.settlesOpen(progress: 0.9, velocityX: -401))            // 快速向左 = 关
        #expect(MenuPanTargets.settlesOpen(progress: 0.9, velocityX: -399))
    }

    @Test func hapticThreshold() {
        #expect(MenuPanTargets.crossedThreshold(from: 0.30, to: 0.40))
        #expect(MenuPanTargets.crossedThreshold(from: 0.50, to: 0.20))
        #expect(!MenuPanTargets.crossedThreshold(from: 0.10, to: 0.30))
        #expect(!MenuPanTargets.crossedThreshold(from: 0.60, to: 0.90))
    }

    @Test func pageDirectionFollowsMenuIndex() {
        #expect(MenuPanTargets.pageDirection(from: .memory, to: .agents) == 1)        // 新页从右进
        #expect(MenuPanTargets.pageDirection(from: .settings, to: .home) == -1)
        #expect(MenuPanTargets.pageDirection(from: .tasks, to: .tasks) == 0)
        #expect(MenuPanTargets.pageDirection(from: .memory, to: .moments) == 1)      // Moments sits right after Memory
        #expect(MenuPanTargets.pageDirection(from: .moments, to: .home) == -1)
    }
}

@Suite struct MenuDestinationTests {
    @Test func orderAndIndex() {
        #expect(MenuDestination.allCases == [.home, .tasks, .approvals, .memory, .moments, .insights, .agents, .settings, .anet])
        for (i, d) in MenuDestination.allCases.enumerated() { #expect(d.index == i) }
    }

    @Test func onlyHomeIsNotAPage() {
        #expect(!MenuDestination.home.isPage)
        #expect(MenuDestination.allCases.dropFirst().allSatisfy { $0.isPage })
    }

    @Test func titleKeysMatchMenuTable() {
        #expect(MenuDestination.allCases.map(\.titleKey) == ["home", "tasks", "approvals", "memory", "moments", "insights", "agents", "settings", "anet"])
    }
}
