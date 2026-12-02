import SwiftUI
import Testing
@testable import HiDesign

/// transitions.dev 令牌（规格 9）：值就是网页的值；v3 的别名没有被改动。
@Suite struct MotionTokensTests {
    @Test func durationsMatchWeb() {
        #expect(Motion.td.micro == 0.08 && Motion.td.quick == 0.15 && Motion.td.fast == 0.25)
        #expect(Motion.td.medium == 0.35 && Motion.td.slow == 0.4 && Motion.td.verySlow == 0.5)
        #expect(Motion.td.stagger == 0.04)
    }
    @Test func distancesScalesBlurs() {
        #expect([Motion.td.d4, Motion.td.d6, Motion.td.d8, Motion.td.d12, Motion.td.d30] == [4, 6, 8, 12, 30])
        #expect([Motion.td.scale96, Motion.td.scale97, Motion.td.scale98, Motion.td.scale99] == [0.96, 0.97, 0.98, 0.99])
        #expect([Motion.td.blur2, Motion.td.blur3, Motion.td.blur8] == [2, 3, 8])
    }
    @Test func v3AliasesKeepTheirMeaning() {
        // v3：Motion.fast = 网页 quick 150，Motion.base = 网页 fast 250。
        #expect(Motion.fast == Motion.td.quick && Motion.base == Motion.td.fast)
        #expect(Motion.medium == Motion.td.medium && Motion.slow == Motion.td.slow && Motion.slower == Motion.td.verySlow)
        #expect(Motion.stagger == Motion.td.stagger)
    }
    @Test func itemSpecificValues() {
        #expect(Motion.td.numberChange == 0.455)
        #expect(Motion.td.streamGap == 0.06 && Motion.td.streamFade == 0.35 && Motion.td.streamBlur == 1)
        #expect(Motion.td.thinkingHold == 2 && Motion.td.thinkingSwap == 0.15 && Motion.td.thinkingGap == 0.05)
        #expect(Motion.td.shimmer == 2 && Motion.td.pulse == 1 && Motion.td.pulseMin == 0.5)
    }
    @Test func curvesAreTheDocumentedBeziers() {
        // smooth-out 在 0.5 处明显 > 0.5；easeInOut 在 0.5 处 = 0.5；bounce 会越过 1。
        #expect(HiBezierEase.smoothOut.value(0.5) > 0.8)
        #expect(abs(HiBezierEase(0.42, 0, 0.58, 1).value(0.5) - 0.5) < 0.01)
        let b = HiBezierEase(0.34, 1.36, 0.64, 1)
        #expect((1...19).map { b.value(Double($0) / 20) }.max()! > 1.0)
    }
    @Test func shakeKeyframes() {
        // Error shake 12：+6 / −6 / +4 / 0；段长 80/60/80/60。
        func dx(_ f: CGFloat) -> CGFloat { ShakeEffect.dx(f) }
        #expect(abs(dx(80.0 / 280) - 6) < 0.01)
        #expect(abs(dx(140.0 / 280) + 6) < 0.01)
        #expect(abs(dx(220.0 / 280) - 4) < 0.01)
        #expect(abs(dx(0.0)) < 0.01)
    }
}
