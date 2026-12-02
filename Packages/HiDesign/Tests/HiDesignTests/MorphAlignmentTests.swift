import CoreGraphics
import Foundation
import SwiftUI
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

/// 规格 10.2 / 10.3.4：每一对允许的变形（`MorphPairs`，两个方向），在进度 0 / 1 的静止帧与静态图标逐像素一致，且不留游离的点。
@Suite @MainActor struct MorphRestFrameTests {
    private func render<V: View>(_ v: V, size: CGFloat) -> [UInt8] {
        let r = ImageRenderer(content: v.frame(width: size, height: size).foregroundStyle(.black))
        r.scale = 3
        guard let cg = r.cgImage else { return [] }
        let w = cg.width, h = cg.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buf
    }

    @Test func restFramesEqualStaticIcons() {
        for (a, b) in MorphPairs.directed {
            for size in [16.0, 20.0] {
                let name = "\(a.name)>\(b.name)"
                let s0 = render(Icon(a, size: size), size: size), m0 = render(MorphIconFrame(from: a, to: b, progress: 0, size: size), size: size)
                #expect(s0.contains { $0 != 0 } && s0 == m0, "\(name) progress 0 at \(size)")
                let s1 = render(Icon(b, size: size), size: size), m1 = render(MorphIconFrame(from: a, to: b, progress: 1, size: size), size: size)
                #expect(s1.contains { $0 != 0 } && s1 == m1, "\(name) progress 1 at \(size)")
            }
        }
    }

    @Test func intermediateFramesLeaveNoStrayDot() {
        // 每个中间帧至少有一条有长度的线（不是只剩圆端点的小点）。
        for (a, b) in MorphPairs.directed {
            let plan = MorphPlan.make(a, b)
            for t in [0.25, 0.5, 0.75] {
                let pts = plan.points(at: t).flatMap { $0 }
                let xs = pts.map(\.x), ys = pts.map(\.y)
                let ext = (xs.max() ?? 0) - (xs.min() ?? 0) + (ys.max() ?? 0) - (ys.min() ?? 0)
                #expect(ext > 4, "\(a.name)>\(b.name) at \(t)")
            }
        }
    }
}

/// 规格 10.3.4 / 10.3.10：封闭列表；其余走 `Icon swap`；减弱动效时没有弹簧和旋转。
@Suite struct MorphPairListTests {
    @Test func listIsClosedAndHasTwentyEntries() {
        #expect(MorphPairs.all.count == 20)
        #expect(Set(MorphPairs.all.map(\.id)).count == 20)
    }

    @Test func listedPairsMorphBothWaysUnlessOneWay() {
        for p in MorphPairs.all {
            #expect(MorphPairs.allows(p.from, p.to))
            #expect(MorphPairs.allows(p.to, p.from) == p.reversible, "\(p.id)")
        }
        #expect(!MorphPairs.allows(.check, .copy))
        #expect(!MorphPairs.allows(.circleCheck, .loaderCircle))
    }

    @Test func unlistedPairsUseIconSwap() {
        #expect(!MorphPairs.allows(.mic, .send))
        #expect(!MorphPairs.allows(.micOff, .arrowUp))
        #expect(!MorphPairs.allows(.penLine, .circleHelp))
        #expect(IconChange.resolve(from: .mic, to: .send, reduceMotion: false) == .swap)
        #expect(IconChange.resolve(from: .plus, to: .x, reduceMotion: false) == .morph)
        #expect(IconChange.resolve(from: .plus, to: .plus, reduceMotion: false) == .morph)
    }

    @Test func reduceMotionNeverSpringsOrRotates() {
        for (a, b) in MorphPairs.directed { #expect(IconChange.resolve(from: a, to: b, reduceMotion: true) == .instant) }
        #expect(IconChange.resolve(from: .mic, to: .send, reduceMotion: true) == .swap)     // 150 ms cross-fade, no spring
        for (a, b) in MorphPairs.directed { #expect(IconChange.resolve(from: a, to: b, reduceMotion: true) != .morph) }
    }

    @Test func everyPairIconExistsInTheCatalogue() {
        let names = Set(LucideIcon.all.values.map(\.name))
        for p in MorphPairs.all { #expect(names.contains(p.from.name) && names.contains(p.to.name), "\(p.id)") }
    }
}
