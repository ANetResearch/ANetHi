// MorphIcon：morphicons（Guillermo, MIT）图标变形算法的 Swift 移植（描边管线）。
// 贝塞尔 → 64 点弧长采样 → 子路径满射配对 → 方向/起点对齐 → 弹簧驱动逐点插值。详见 THIRD-PARTY-NOTICES.md。
import SwiftUI

public enum MorphSpring: Sendable {
    case smooth, snappy, bouncy
    var k: Double { switch self { case .smooth: 170; case .snappy: 420; case .bouncy: 300 } }
    var c: Double { switch self { case .smooth: 26; case .snappy: 30; case .bouncy: 14 } }
}

/// 一对图标的变形计划（对齐后的采样点），按图标名对缓存。
/// 旋转感知（规格 2.7 阶梯 1）：若把 `to` 绕图标中心（12, 12）转 −θ 后与 `from` 明显更近（chevron-down ↔ chevron-up 180°、
/// chevron-right ↔ chevron-down 90°、plus ↔ x 45°），则 `to` 存成转回去的点，播放时整体再转 θ·t —— 图标「转过去」，而不是塌缩再展开。
/// θ 取 45° 的倍数里最短的转向（同代价取绝对值小、正向优先）。
struct MorphPlan: Sendable {
    struct Sub: Sendable { var from: [CGPoint]; var to: [CGPoint]; var closed: Bool }
    var subs: [Sub]
    /// 弧度；`to` 已经按 −angle 转过。播放：`rotate(lerp(from, to, t), angle * t)`。
    var angle: Double = 0
    /// 对齐后的总平方距离（0 角度时的代价，测试用）。
    var cost: Double = 0
    static let n = 64
    static let centre = CGPoint(x: 12, y: 12)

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

    /// 候选角度（度），按「更偏好」的顺序：0、+45、−45、+90、−90、+135、−135、180。
    static let candidateDegrees: [Double] = [0, 45, -45, 90, -90, 135, -135, 180]

    private static func build(_ a: LucideIcon, _ b: LucideIcon) -> MorphPlan {
        let sa = a.subpaths.map { (sample($0), $0.closed) }
        let sb = b.subpaths.map { (sample($0), $0.closed) }
        let base = aligned(sa, sb, degrees: 0)
        var best = base
        // 只有明显更好（代价 < 60 %）才旋转；候选里第一个满足且最低者胜出。
        var bestScore = base.cost
        for deg in candidateDegrees.dropFirst() {
            let p = aligned(sa, sb, degrees: deg)
            if p.cost < 0.6 * base.cost, p.cost < bestScore * 0.98 { best = p; bestScore = p.cost }
        }
        return best
    }

    static func rotate(_ pts: [CGPoint], by rad: Double) -> [CGPoint] {
        guard rad != 0 else { return pts }
        let c = cos(rad), s = sin(rad)
        return pts.map { p in
            let x = p.x - centre.x, y = p.y - centre.y
            return CGPoint(x: centre.x + x * c - y * s, y: centre.y + x * s + y * c)
        }
    }

    /// 把 `to` 转 −θ 之后做满射配对 + 方向 / 起点对齐。
    private static func aligned(_ sa: [([CGPoint], Bool)], _ sb: [([CGPoint], Bool)], degrees: Double) -> MorphPlan {
        let rad = degrees * .pi / 180
        var subs: [Sub] = []
        var total = 0.0
        // 配对（阶梯 3，基于代价）：每个子路径与质心最近的对方子路径配对；多出来的子路径与「自身质心处的一个点」配对——
        // 即从无到有长出来 / 缩成一点消失，而不是把整个形状复制叠在一起（“细胞分裂”会糊成一团）。
        func centroid(_ pts: [CGPoint]) -> CGPoint {
            CGPoint(x: pts.reduce(0) { $0 + $1.x } / CGFloat(pts.count), y: pts.reduce(0) { $0 + $1.y } / CGFloat(pts.count))
        }
        func size(_ pts: [CGPoint]) -> Double {
            let xs = pts.map(\.x), ys = pts.map(\.y)
            return Double((xs.max()! - xs.min()!) + (ys.max()! - ys.min()!))
        }
        let ca = sa.map { centroid($0.0) }
        let cb = sb.map { centroid($0.0) }
        // 以较少的一侧为基准，按大小从大到小挑选最近的伙伴。
        let aSmall = sa.count <= sb.count
        let small = aSmall ? sa : sb, large = aSmall ? sb : sa
        let cs = aSmall ? ca : cb, cl = aSmall ? cb : ca
        var usedLarge = Set<Int>()
        var pairs: [(Int?, Int?)] = []          // (a 的下标, b 的下标)
        for i in small.indices.sorted(by: { size(small[$0].0) > size(small[$1].0) }) {
            var bestJ = -1; var bestD = Double.infinity
            for j in large.indices where !usedLarge.contains(j) {
                let d = Double(hypot(cs[i].x - cl[j].x, cs[i].y - cl[j].y)) + 0.3 * abs(size(small[i].0) - size(large[j].0))
                if d < bestD { bestD = d; bestJ = j }
            }
            usedLarge.insert(bestJ)
            pairs.append(aSmall ? (i, bestJ) : (bestJ, i))
        }
        for j in large.indices where !usedLarge.contains(j) { pairs.append(aSmall ? (nil, j) : (j, nil)) }
        pairs.sort { ($0.0 ?? 99, $0.1 ?? 99) < ($1.0 ?? 99, $1.1 ?? 99) }
        for (ai, bi) in pairs {
            let x: ([CGPoint], Bool) = ai.map { sa[$0] } ?? (Array(repeating: cb[bi!], count: n), sb[bi!].1)
            let y: ([CGPoint], Bool) = bi.map { sb[$0] } ?? (Array(repeating: ca[ai!], count: n), sa[ai!].1)
            let closed = x.1 && y.1
            let from = x.0
            let to = rotate(y.0, by: -rad)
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
                    // 极小的起点位移惩罚，偏向不转。
                    let score = d * (1 + 0.05 * Double(min(off, n - off)) / Double(n))
                    if score < best { best = score; bestTo = off == 0 ? t : (0..<n).map { t[($0 + off) % n] } }
                }
            }
            total += best
            subs.append(Sub(from: from, to: bestTo, closed: closed))
        }
        return MorphPlan(subs: subs, angle: rad, cost: total)
    }

    /// 在进度 `t`（可越界）处的点：`rotate(lerp(from, to, t), angle · t)`。
    func points(at t: Double) -> [[CGPoint]] {
        subs.map { s in
            let l = (0..<MorphPlan.n).map { j in
                CGPoint(x: s.from[j].x + (s.to[j].x - s.from[j].x) * t, y: s.from[j].y + (s.to[j].y - s.from[j].y) * t)
            }
            return MorphPlan.rotate(l, by: angle * t)
        }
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
            // 无配对的子路径从「一个点」长出来 / 缩成一个点：圆端点会在静止帧留下一个游离的点，太小就不画。
            let xs = pts.map(\.x), ys = pts.map(\.y)
            if ((xs.max() ?? 0) - (xs.min() ?? 0)) + ((ys.max() ?? 0) - (ys.min() ?? 0)) < 0.8 { continue }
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
    @Environment(\.displayScale) private var displayScale
    @ScaledMetric(relativeTo: .body) private var factor: CGFloat = 1
    let icon: LucideIcon
    var size: CGFloat
    var weight: CGFloat?
    var spring: MorphSpring
    /// 录音停止键用实心 `square`（规格 10.2 P1）：静止在 `square` 时多铺一层填充。
    var fillsStop: Bool

    @State private var shown: LucideIcon
    @State private var flight: [[CGPoint]]?        // 飞行中的当前点
    @State private var flightClosed: [Bool] = []

    public init(_ icon: LucideIcon, size: CGFloat = 16, weight: CGFloat? = nil, spring: MorphSpring = .snappy, fillsStop: Bool = false) {
        IconStroke.check(size)
        self.icon = icon; self.size = size; self.weight = weight; self.spring = spring; self.fillsStop = fillsStop
        _shown = State(initialValue: icon)
    }

    public var body: some View {
        let style = StrokeStyle(lineWidth: weight ?? IconStroke.forSize(size, displayScale: displayScale), lineCap: .round, lineJoin: .round)
        let d = IconStroke.scaledSize(size, factor: factor)
        ZStack {
            if let f = flight {
                MorphShape(subs: f, closed: flightClosed).stroke(style: style)
            } else {
                LucideShape(shown).stroke(style: style)
                    .overlay { if fillsStop && shown.name == "square" { LucideShape(shown).fill() } }
                    .id(shown.name)
                    .transition(.opacity)
            }
        }
        .frame(width: d, height: d)
        .accessibilityHidden(true)
        .task(id: icon.name) { await run(to: icon) }
    }

    @MainActor private func run(to target: LucideIcon) async {
        guard flight != nil || target.name != shown.name else { return }
        // 允许的变形是封闭列表（MorphPairs）；其余一律 `Icon swap` 交叉淡入（150 ms）；减弱动效：列表内瞬时切换，其余同样淡入，无弹簧无旋转。
        switch IconChange.resolve(from: shown, to: target, reduceMotion: reduce) {
        case .instant: shown = target; flight = nil; return
        case .swap:
            withAnimation(Motion.td.smoothOut(Motion.td.quick)) { shown = target; flight = nil }
            return
        case .morph: break
        }
        // 起点：飞行中取当前点，否则取静止图标的采样点。
        let start: (pts: [[CGPoint]], closed: [Bool]) = flight.map { ($0, flightClosed) }
            ?? (shown.subpaths.map { MorphPlan.sample($0) }, shown.subpaths.map(\.closed))
        // 以起点采样点构造对齐：复用 MorphPlan 的配对/对齐，但起点用当前点。
        let plan = MorphPlan.make(shown, target)
        var from = [[CGPoint]](), to = [[CGPoint]](), closed = [Bool]()
        var angle = 0.0
        if flight == nil {
            from = plan.subs.map(\.from); to = plan.subs.map(\.to); closed = plan.subs.map(\.closed); angle = plan.angle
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
                let l = (0..<MorphPlan.n).map { j in
                    CGPoint(x: from[i][j].x + (to[i][j].x - from[i][j].x) * x, y: from[i][j].y + (to[i][j].y - from[i][j].y) * x)
                }
                return MorphPlan.rotate(l, by: angle * x)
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
    var weight: CGFloat?
    @Environment(\.displayScale) private var displayScale
    public init(from: LucideIcon, to: LucideIcon, progress: Double, size: CGFloat = 32, weight: CGFloat? = nil) {
        IconStroke.check(size)
        self.from = from; self.to = to; self.progress = progress; self.size = size; self.weight = weight
    }
    public var body: some View {
        let style = StrokeStyle(lineWidth: weight ?? IconStroke.forSize(size, displayScale: displayScale), lineCap: .round, lineJoin: .round)
        // 静止帧（0 / 1）画精确的 Lucide 曲线，与静态 `Icon` 逐像素一致；只有中间帧才用采样点插值。
        Group {
            if progress == 0 {
                LucideShape(from).stroke(style: style)
            } else if progress == 1 {
                LucideShape(to).stroke(style: style)
            } else {
                let plan = MorphPlan.make(from, to)
                MorphShape(subs: plan.points(at: progress), closed: plan.subs.map(\.closed)).stroke(style: style)
            }
        }
        .frame(width: size, height: size)
    }
}
