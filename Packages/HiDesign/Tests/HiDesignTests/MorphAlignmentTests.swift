import CoreGraphics
import Foundation
import Testing
@testable import HiDesign

/// 规格 2.7 阶梯 1：成对的 chevron / plus-x 要「转过去」，而不是塌缩再展开。
@Suite struct MorphAlignmentTests {
    private func extent(_ plan: MorphPlan, _ t: Double) -> (w: Double, h: Double) {
        let pts = plan.points(at: t).flatMap { $0 }
        let xs = pts.map(\.x), ys = pts.map(\.y)
        return (Double((xs.max() ?? 0) - (xs.min() ?? 0)), Double((ys.max() ?? 0) - (ys.min() ?? 0)))
    }

    @Test func chevronDownToUpRotatesHalfTurn() {
        let p = MorphPlan.make(.chevronDown, .chevronUp)
        #expect(abs(abs(p.angle) - .pi) < 1e-9)
        // 中点不是一条扁线：两个方向的尺寸都 ≥ 起点短边的一半。
        let a = extent(p, 0), m = extent(p, 0.5)
        #expect(min(m.w, m.h) >= 0.5 * min(a.w, a.h))
    }

    @Test func chevronRightToDownRotatesQuarterTurn() {
        let p = MorphPlan.make(.chevronRight, .chevronDown)
        #expect(abs(abs(p.angle) - .pi / 2) < 1e-9)
        let a = extent(p, 0), m = extent(p, 0.5)
        #expect(min(m.w, m.h) >= 0.5 * min(a.w, a.h))
    }

    @Test func plusToXRotatesEighthTurn() {
        let p = MorphPlan.make(.plus, .x)
        #expect(abs(abs(p.angle) - .pi / 4) < 1e-9)
        let a = extent(p, 0), m = extent(p, 0.5)
        #expect(min(m.w, m.h) >= 0.6 * min(a.w, a.h))
    }

    @Test func rotationIsShortestTurn() {
        for (a, b) in [(LucideIcon.chevronDown, LucideIcon.chevronUp), (.chevronRight, .chevronDown), (.plus, .x)] {
            #expect(abs(MorphPlan.make(a, b).angle) <= .pi + 1e-9)
        }
    }

    @Test func endpointReproducesTheTargetIcon() {
        // t = 1 的点集落在目标图标的路径上。
        let p = MorphPlan.make(.plus, .x)
        let end = p.points(at: 1)
        let target = LucideIcon.x.subpaths.map { MorphPlan.sample($0) }.flatMap { $0 }
        for q in end.flatMap({ $0 }).prefix(20) {
            let d = target.map { hypot(Double($0.x - q.x), Double($0.y - q.y)) }.min() ?? 99
            #expect(d < 0.6)
        }
    }

    @Test func similarShapesDoNotSpin() {
        // 形状本来就近的一对不应被无故旋转。
        #expect(MorphPlan.make(.copy, .check).angle == 0)
        #expect(MorphPlan.make(.shieldCheck, .shieldAlert).angle == 0)
        #expect(MorphPlan.make(.panelLeft, .panelLeftClose).angle == 0)
        #expect(MorphPlan.make(.play, .pause).angle == 0)
    }

    @Test func panelLeftPairMorphsInPlace() {
        let p = MorphPlan.make(.panelLeft, .panelLeftClose)
        let a = extent(p, 0), m = extent(p, 0.5), z = extent(p, 1)
        #expect(m.w > 0.8 * a.w && z.w > 0.8 * a.w)          // 外框始终在
        #expect(p.subs.count >= 2)
    }

    @Test func plansAreCachedAndDeterministic() {
        let a = MorphPlan.make(.mic, .arrowUp), b = MorphPlan.make(.mic, .arrowUp)
        #expect(a.angle == b.angle && a.cost == b.cost && a.subs.count == b.subs.count)
    }

    @Test func rotationAboutCentre() {
        let r = MorphPlan.rotate([CGPoint(x: 18, y: 12)], by: .pi / 2)
        #expect(abs(r[0].x - 12) < 1e-9 && abs(r[0].y - 18) < 1e-9)
    }
}
