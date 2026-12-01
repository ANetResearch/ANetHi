// MorphIcon：morphicons（Guillermo, MIT）图标变形算法的 Swift 移植（描边管线）。
// 贝塞尔 → 64 点弧长采样 → 子路径满射配对 → 方向/起点对齐 → 弹簧驱动逐点插值。详见 THIRD-PARTY-NOTICES.md。
import SwiftUI

public enum MorphSpring: Sendable {
    case smooth, snappy, bouncy
    var k: Double { switch self { case .smooth: 170; case .snappy: 420; case .bouncy: 300 } }
    var c: Double { switch self { case .smooth: 26; case .snappy: 30; case .bouncy: 14 } }
}

/// 一对图标的变形计划（对齐后的采样点），按图标名对缓存。
struct MorphPlan: Sendable {
    struct Sub: Sendable { var from: [CGPoint]; var to: [CGPoint]; var closed: Bool }
    var subs: [Sub]
    static let n = 64

    nonisolated(unsafe) private static var cache: [String: MorphPlan] = [:]
    private static let lock = NSLock()

    static func make(_ a: LucideIcon, _ b: LucideIcon) -> MorphPlan {
        let key = a.name + ">" + b.name
        lock.lock(); defer { lock.unlock() }
        if let p = cache[key] { return p }
        let p = build(a, b)
        cache[key] = p
        return p
    }

    private static func build(_ a: LucideIcon, _ b: LucideIcon) -> MorphPlan {
        let sa = a.subpaths.map { (sample($0), $0.closed) }
        let sb = b.subpaths.map { (sample($0), $0.closed) }
        let m = max(sa.count, sb.count)
        var subs: [Sub] = []
        for i in 0..<m {
            // 满射配对：数量少的一方按比例重复（“细胞分裂”）。
            let x = sa[min(sa.count - 1, i * sa.count / m)]
            let y = sb[min(sb.count - 1, i * sb.count / m)]
            let closed = x.1 && y.1
            var from = x.0, to = y.0
            // 对齐：试反向 + 闭合环所有起点，取平方距离最小者。
            var best = Double.infinity
            var bestTo = to
            for rev in [false, true] {
                let t = rev ? Array(to.reversed()) : to
                let offsets = closed ? Array(0..<n) : [0]
                for off in offsets {
                    var d = 0.0
                    for k in 0..<n {
                        let q = t[(k + off) % n]; let p = from[k]
                        d += Double((p.x - q.x) * (p.x - q.x) + (p.y - q.y) * (p.y - q.y))
                        if d >= best { break }
                    }
                    // 极小的旋转惩罚，偏向不转。
                    let score = d * (1 + 0.05 * Double(min(off, n - off)) / Double(n))
                    if score < best { best = score; bestTo = off == 0 ? t : (0..<n).map { t[($0 + off) % n] } }
                }
            }
            to = bestTo
            if !x.1 && y.1 || x.1 && !y.1 { from = x.0 }
            subs.append(Sub(from: from, to: to, closed: closed))
        }
        return MorphPlan(subs: subs)
    }

    /// 弧长等距采样 n 点（闭合：首尾不重复；开放：含两端）。
    static func sample(_ s: LucideSubpath) -> [CGPoint] {
        // 先把贝塞尔细分成折线。
        var poly: [CGPoint] = []
        let a = s.pts
        guard a.count >= 2 else { return Array(repeating: .zero, count: n) }
        poly.append(CGPoint(x: a[0], y: a[1]))
        var i = 2
        while i + 5 < a.count {
            let p0 = poly.last!
            let c1 = CGPoint(x: a[i], y: a[i + 1]), c2 = CGPoint(x: a[i + 2], y: a[i + 3]), p1 = CGPoint(x: a[i + 4], y: a[i + 5])
            for k in 1...16 {
                let t = Double(k) / 16, u = 1 - t
                let x = u*u*u*p0.x + 3*u*u*t*c1.x + 3*u*t*t*c2.x + t*t*t*p1.x
                let y = u*u*u*p0.y + 3*u*u*t*c1.y + 3*u*t*t*c2.y + t*t*t*p1.y
                poly.append(CGPoint(x: x, y: y))
            }
            i += 6
        }
        if s.closed, let f = poly.first, let l = poly.last, hypot(f.x - l.x, f.y - l.y) > 1e-6 { poly.append(f) }
        var cum = [0.0]
        for k in 1..<poly.count { cum.append(cum[k - 1] + hypot(poly[k].x - poly[k - 1].x, poly[k].y - poly[k - 1].y)) }
        let total = cum.last ?? 0
        guard total > 1e-9 else { return Array(repeating: poly[0], count: n) }
        var out: [CGPoint] = []
        var seg = 0
        for k in 0..<n {
            let target = total * Double(k) / Double(s.closed ? n : n - 1)
            while seg < poly.count - 2 && cum[seg + 1] < target { seg += 1 }
            let span = max(cum[seg + 1] - cum[seg], 1e-9)
            let t = min(max((target - cum[seg]) / span, 0), 1)
            out.append(CGPoint(x: poly[seg].x + (poly[seg + 1].x - poly[seg].x) * t, y: poly[seg].y + (poly[seg + 1].y - poly[seg].y) * t))
        }
        return out
    }
}

public struct MorphShape: Shape {
    var subs: [[CGPoint]]
    var closed: [Bool]
    public func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        let ox = rect.minX + (rect.width - 24 * s) / 2, oy = rect.minY + (rect.height - 24 * s) / 2
        var p = Path()
        for (i, pts) in subs.enumerated() {
            guard let f = pts.first else { continue }
            p.move(to: CGPoint(x: ox + f.x * s, y: oy + f.y * s))
            for q in pts.dropFirst() { p.addLine(to: CGPoint(x: ox + q.x * s, y: oy + q.y * s)) }
            if closed[i] { p.closeSubpath() }
        }
        return p
    }
}

/// 图标变形视图：`icon` 变化时以弹簧把旧图标变成新图标；静止时画精确的 Lucide 曲线（零帧）。
public struct MorphIcon: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let icon: LucideIcon
    var size: CGFloat
    var weight: CGFloat
    var spring: MorphSpring

    @State private var shown: LucideIcon
    @State private var flight: [[CGPoint]]?        // 飞行中的当前点
    @State private var flightClosed: [Bool] = []

    public init(_ icon: LucideIcon, size: CGFloat = 16, weight: CGFloat = 2, spring: MorphSpring = .snappy) {
        self.icon = icon; self.size = size; self.weight = weight; self.spring = spring
        _shown = State(initialValue: icon)
    }

    public var body: some View {
        let style = StrokeStyle(lineWidth: weight * size / 24, lineCap: .round, lineJoin: .round)
        ZStack {
            if let f = flight {
                MorphShape(subs: f, closed: flightClosed).stroke(style: style)
            } else {
                LucideShape(shown).stroke(style: style)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: icon.name) { await run(to: icon) }
    }

    @MainActor private func run(to target: LucideIcon) async {
        guard flight != nil || target.name != shown.name else { return }
        if reduce { shown = target; flight = nil; return }
        // 起点：飞行中取当前点，否则取静止图标的采样点。
        let start: (pts: [[CGPoint]], closed: [Bool]) = flight.map { ($0, flightClosed) }
            ?? (shown.subpaths.map { MorphPlan.sample($0) }, shown.subpaths.map(\.closed))
        // 以起点采样点构造对齐：复用 MorphPlan 的配对/对齐，但起点用当前点。
        let plan = MorphPlan.make(shown, target)
        var from = [[CGPoint]](), to = [[CGPoint]](), closed = [Bool]()
        if flight == nil {
            from = plan.subs.map(\.from); to = plan.subs.map(\.to); closed = plan.subs.map(\.closed)
        } else {
            // 打断：把当前点按子路径数补齐，再对每条做对齐到新目标。
            let tgt = target.subpaths.map { MorphPlan.sample($0) }
            let m = max(start.pts.count, tgt.count)
            for i in 0..<m {
                let a = start.pts[min(start.pts.count - 1, i * start.pts.count / m)]
                let b = tgt[min(tgt.count - 1, i * tgt.count / m)]
                from.append(a); to.append(Self.align(a, b))
                closed.append(target.subpaths[min(target.subpaths.count - 1, i * target.subpaths.count / m)].closed)
            }
        }
        flightClosed = closed
        let k = spring.k, c = spring.c
        var x = 0.0, v = 0.0
        let clock = ContinuousClock()
        var last = clock.now
        var cur = from
        flight = cur
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(8))
            let now = clock.now
            var dt = Double((now - last).components.attoseconds) / 1e18 + Double((now - last).components.seconds)
            last = now
            dt = min(dt, 0.05)
            let steps = max(1, Int(dt * 240))
            let h = dt / Double(steps)
            for _ in 0..<steps {
                let a = -k * (x - 1) - c * v
                v = max(-14, min(14, v + a * h))
                x += v * h
            }
            cur = (0..<from.count).map { i in
                (0..<MorphPlan.n).map { j in
                    CGPoint(x: from[i][j].x + (to[i][j].x - from[i][j].x) * x, y: from[i][j].y + (to[i][j].y - from[i][j].y) * x)
                }
            }
            flight = cur
            if abs(x - 1) < 0.0005 && abs(v) < 0.01 { break }
        }
        guard !Task.isCancelled else { return }   // 被新目标打断：flight 保留，作为新起点
        shown = target
        flight = nil
    }

    static func align(_ a: [CGPoint], _ b: [CGPoint]) -> [CGPoint] {
        func cost(_ t: [CGPoint]) -> Double {
            var d = 0.0
            for k in 0..<min(a.count, t.count) { d += Double((a[k].x - t[k].x) * (a[k].x - t[k].x) + (a[k].y - t[k].y) * (a[k].y - t[k].y)) }
            return d
        }
        let r = Array(b.reversed())
        return cost(r) < cost(b) ? r : b
    }
}

/// 静态定格帧：把 `from` 到 `to` 的变形停在 `progress`（0...1，可越界以观察过冲）。调试与图标库用。
public struct MorphIconFrame: View {
    let from: LucideIcon, to: LucideIcon
    var progress: Double
    var size: CGFloat
    public init(from: LucideIcon, to: LucideIcon, progress: Double, size: CGFloat = 32) {
        self.from = from; self.to = to; self.progress = progress; self.size = size
    }
    public var body: some View {
        let plan = MorphPlan.make(from, to)
        let pts: [[CGPoint]] = plan.subs.map { s in
            (0..<MorphPlan.n).map { j in
                CGPoint(x: s.from[j].x + (s.to[j].x - s.from[j].x) * progress, y: s.from[j].y + (s.to[j].y - s.from[j].y) * progress)
            }
        }
        MorphShape(subs: pts, closed: plan.subs.map(\.closed))
            .stroke(style: StrokeStyle(lineWidth: 2 * size / 24, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
    }
}
