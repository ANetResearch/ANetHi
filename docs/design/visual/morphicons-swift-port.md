# MorphIcon：morphicons → SwiftUI 移植设计与 Lucide 图标管线

状态：设计 v1（含已落地的生成器） · 日期：2026-12-01
来源：`refs/morphicons`（MIT，Guillermo，核心约 1500 行 TS，零依赖）、Lucide 1.85.0（ISC，`lucide-static`）。
范围：只移植 **描边（stroke）管线**。Lucide 全部是 24x24 描边图标，不需要 morphicons 的 `region`（填充图标）懒加载块，因此不移植它。
许可：思路与算法移植，Swift 自行实现；保留 MIT/ISC 声明，见 `THIRD-PARTY-NOTICES.md`（已补全文）。

## 1. morphicons 的变形原理

总流程（`docs/how-it-works.md`，以 `src/core/*` 核对）：

```
icon A ─┐
        ├→ normalize → resample → pair → align → plan → interpolate(t) → d
icon B ─┘                                        (按 A/B 对缓存)
```

核心是纯函数：图标数据进，`d` 字符串出；DOM 驱动层只负责 rAF 与写属性。

### 1.1 Normalize：所有 SVG 图元变成三次贝塞尔

`normalize.ts`。输入是 `IconNode = [tag, attrs][]`（Lucide 格式）或一个 `d` 字符串。每个图元变成若干 `CubicPath { pts: Float64Array, closed }`，点序为 `[p0, c1, c2, p1, c1', c2', p2, …]`，相邻段共享端点。

| 图元 | 处理 |
| --- | --- |
| `path` | `parse.ts` 解析 M/L/H/V/C/S/Q/T/A/Z（含相对命令、简写命令的控制点反射），按 M 与 Z 切成子路径 |
| `line` | 一段直线 |
| `polyline` / `polygon` | 逐点直线；polygon `closed = true` |
| `circle` / `ellipse` | 4 段三次曲线，控制点偏移 `KAPPA = 4/3·tan(π/8) ≈ 0.5523`，起点在东（cx+rx, cy），顺时针（SVG y 向下） |
| `rect` | 无圆角：4 点 polygon。有圆角：直线 + 四个 KAPPA 四分之一椭圆；`rx/ry` 只给一个时互相复制，并夹到半边长 |
| 直线 | 控制点在 1/3、2/3 处（共线三次） |
| 二次曲线 | 精确升阶：`c1 = p0 + 2/3(q−p0)`，`c2 = p + 2/3(q−p)` |
| 圆弧 `A` | SVG 规范 F.6：端点参数 → 圆心参数；半径不足时放大（F.6.6）；半径为 0 退化成直线；起终点相同则丢弃；按 ≤90° 切片，每片 `α = 4/3·tan(Δθ/4)`，终点用精确值避免累积漂移 |

规则细节：长度小于 1e-12 的退化线段丢弃；闭合子路径若没回到起点，补一段显式闭合线；少于 1 段真实线段的子路径丢弃。Lucide 的小圆点（`M12 17h.01`）长 0.01，保留，靠圆头线帽画成点。

### 1.2 Resample：每条子路径取 N=64 个等弧长点

`resample.ts`。

1. 每段三次曲线的长度用 **8 点 Gauss-Legendre** 积分 `|B′(t)|`。
2. **角点锚定**：相邻两段的切线夹角超过 `CORNER_THRESHOLD = π/8`（22.5°）算角点，该点必为精确采样点，所以静止时尖角仍然是尖的。切线退化时回退到下一个控制点。
3. 开放路径的锚点 = 起点、终点、所有角点；**闭合路径的锚点只有角点**（无角点的圆则只有路径起点）。这样采样与 `M` 点无关，同一方形换个起点得到同一采样集（相差一个循环位移，由 align 阶段解决）。
4. 锚点之间的每一段 run，按长度比例分配采样间隔数：**最大余数法**取整，每段至少 1，总数精确等于 `N−1`（闭合为 `N`）。小数部分量化到 1e-9 后再比较，避免积分浮点噪声决定平局，否则两个对旋转全等的图标分配不一致，Procrustes 失去精确全等。
5. run 内部的点用弧长反解 `t`：带二分区间保护的牛顿法，`|B′|` 就是目标函数的精确导数，最多 12 次迭代。
6. 闭合路径不重复首点（N 个点首尾相接），开放路径取 N 个点含两端。

产出 `Sampled { pts: Float64Array(2N), closed }`。

### 1.3 Pair：子路径数不同时如何配对

`plan.ts` 的 `pairUp`。代价矩阵 `C[i][j] = 质心距离 + 0.35·|折线长度差|`。

- **p == q**：最小代价排列。≤ 8 条用带剪枝的穷举（8! = 40320），超过用按代价排序的贪心。
- **p != q**：从多的一侧到少的一侧做**满射**（surjection）。S^B ≤ 1e5 时带剪枝穷举，否则贪心加覆盖修复（只从多重度 ≥ 2 的项里抽走代价增量最小者补空洞）。
- 满射的含义：**不会有任何子路径凭空出现或坍缩成一点**。多出来的子路径复制并留在最近那条的位置（文档称 "cell division"，细胞分裂），在飞行中分开。

### 1.4 Align：起点与方向对齐，Procrustes 相似变换

每一对子路径：

- 两个遍历方向都试（`reversePts`）。
- 若有闭合环，对**闭合的那一侧**试全部 N 个循环起点位移（`rotatePts`）。两边都闭合时只动 B，因为同时动两边是冗余的；A 闭合 B 开放时动 A。
- 对每个候选做 2D 闭式 Procrustes（中心化后）：

```
θ* = atan2(Σ(aₓbᵧ − aᵧbₓ), Σ(aₓbₓ + aᵧbᵧ))
σ* = [cosθ*·Σ(aₓbₓ+aᵧbᵧ) + sinθ*·Σ(aₓbᵧ−aᵧbₓ)] / Σ|a|²      （下限 1e-6）
res = sqrt(max(0, σ²·na − 2σ·num + nb) / nb)                   （0 表示同形，只差旋转缩放）
```

- 评分 `score = res + 0.05·|θ|/π`（`LAMBDA = 0.05`）。λ 让对反演对称的图形（直线）在残差打平时选**最小旋转**：menu→x 折 ±45° 而不是 135°。不变量测试固定了：arrow-right→arrow-down θ=90°，plus→x |θ|=45°，σ≈1.212。
- 得分最低者胜出，得到 `PlanItem`：`a`、居中的 `aC`、变换到 A 坐标系的 `bT = R(−θ)·(b−c_B)/σ`、原始 `bO`、两质心 `ca/cb`、`theta`、`lnSigma`、`res`、`closed = aClosed && bClosed`。
- **全局混合（global hybrid）**：把所有子路径拼成一朵点云再做一次 Procrustes。若全局残差 < `GLOBAL_EPS = 5e-3`（整个图标整体全等），所有子路径共用同一个 `(θ, σ)`，保证整体刚性旋转（例如箭头的两条线一起转，不会一条顺时针一条逆时针）。同时启用 **block transport**：飞行中质心不走弦（会让箭头头部向杆内塌陷），而是绕全局质心做相似变换：`c(t) = ca + t·drift + (σᵗR(tθ) − I)·off`，`drift` 吸收残差保证 t=1 精确。

闭合到开放：飞行中以开放形态飞（环在最优切点处打开）；闭合到闭合：带 `Z` 飞。

### 1.5 Interpolate：极坐标插值

`interpolate.ts`。把旋转、缩放、形状分开插值，旋转不会在中途坍缩：

```
P_i(t) = c(t) + σᵗ · R(t·θ) · [(1−t)·aC_i + t·bT_i]
c(t)   = ca + (cb − ca)·t                       （无 block 时）
```

角度线性，缩放对数线性（`exp(lnSigma·t)`），质心线性或 block 传输。t=0 与 t=1 精确还原 A 与 B（误差 < 1e-9）。弹簧过冲时 t>1，公式自然外推。输出缓冲区在 plan 创建时预分配，每帧零分配。

### 1.6 Serialize：飞行中折线，静止时规范曲线

- 飞行中每条子路径写成 `M x y L x y …`（64 点折线，保留 2 位小数，用 `Math.round` 比 `toFixed` 快；闭合追加 `Z`）。24px 下不可见。
- **静止时（settle）驱动层写回目标图标的规范 `d`**（`cubicsToPathD`，4 位小数，字节稳定），所以静止像素与原图标完全一致。
- 这一点对 Swift 的含义：飞行用 `Path.addLine`，静止用 `Path.addCurve`。

### 1.7 弹簧物理

`spring.ts`。对进度 x 从 0 到 1 的阻尼谐振子（单位质量）：

```
ẍ = k·(1 − x) − c·ẋ
```

- 积分：**半隐式欧拉**（先更新 v 再用新 v 更新 x），子步长 `h = 1/240 s`；每帧子步数 `clamp(ceil(dt/h), 1, 16)`，实际 `s = dt / steps`。稳定性条件 `ω·h ≲ 2`（k=420 时 ω≈20.5，裕量充足）。
- 预设（ζ = c / (2√k)）：

| 名称 | k | c | ζ | 特性 |
| --- | --- | --- | --- | --- |
| smooth | 170 | 26 | 1.00 | 临界阻尼，无过冲 |
| **snappy（默认）** | 420 | 30 | 0.73 | 快，轻微过冲 |
| bouncy | 300 | 14 | 0.40 | 活泼 |

- 稳定判定：`|1−x| < 0.001 且 |v| < 0.02`，之后 `x=1, v=0` 并 snap 到规范 `d`。
- **可打断**：新的 `morphTo` 在飞行中到来时，`start()` 把 x 复位为 0 并**保留速度**（夹到 ±14）；新 plan 的源是**屏幕上当前形状的快照**（输出缓冲区复制成 `Sampled`），而不是旧图标。因此中途反向不跳变、不出 NaN。若同一帧内被改目标两次（缓冲区从未画出），回退到 `interp(plan, 0)`，即 plan 源，仍然精确。
- 驱动层：全局唯一 rAF 调度器，N 个飞行实例共享一个 rAF，全部静止则停；首帧 dt=0（画当前状态，不跳）；dt 夹到 0.1 s（后台恢复不会炸）。

### 1.8 描边与填充

- 描边图标：中心线 plan，如上。描边属性（`stroke="currentColor"`、宽度、圆头线帽）**不参与变形**，由外层 `<svg>` 继承，所以线宽恒定。`strokeWidth` 选项（默认 2）只在「描边 ↔ 填充」混合时用来把中心线外扩成面。
- 填充图标（任一端有 painted fill）：走 `region` 懒加载块，把两端都化成可见面（距离场追踪成闭合轮廓，洞反向缠绕，非零规则），轮廓点 64，螺旋/齿轮类用 128。方向锁定不反转（反转会翻转绕向，洞会在中途被涂实）。
- **我们不需要它**：Lucide 全是描边，不含 fill。

### 1.9 颜色跟随形状

没有任何颜色插值代码。颜色是 `currentColor`，由宿主的 CSS `color` 决定，路径每帧只改 `d`。颜色变化（例如 muted → destructive）靠宿主自己的过渡，所以「图标形状在变、颜色同时在变」是两个独立动画恰好同步。
Swift 映射：路径用 `.foregroundStyle` 画，颜色走 SwiftUI 的普通动画（见 3.4）。

### 1.10 减弱动效

`reducedMotion: "never" | "user" | "always"`，默认 `"never"`（1.4.2 之后）。`"user"` 时 `morphTo ≡ set`（跳变，零帧）；Web 通过 `matchMedia`，RN 通过进程级一次 `AccessibilityInfo.isReduceMotionEnabled()` 加订阅。策略可热切换。

### 1.11 性能手段汇总

- plan 缓存：`WeakMap<IconNode, WeakMap<IconNode, MorphPlan>>`；采样与规范 `d` 也按 IconNode 引用缓存。**中间态（打断）产生的 plan 永不缓存。**
- plan 一对约 0.01–0.42 ms（描边对）；帧内只分配 `d` 字符串。
- 输出缓冲区预分配（`allocOutputs`），`Float64Array` 全程。
- 单例 rAF，全静止即停。
- 取整用 `Math.round` 而非 `toFixed`；规范输出 4 位小数避免 V8/JSC 末位差异造成 SSR hydration 不一致（Swift 无此问题，但生成器同样固定 4 位小数，保证产物可复现）。

## 2. Swift 版 `MorphIcon` 设计

目标：与 TS 同算法、同数值，渲染 Lucide 风格 24x24 描边图标（线宽 2，圆头圆角），任意两图标之间弹簧变形。

### 2.1 数据与分层

| 层 | 内容 | 位置 |
| --- | --- | --- |
| 数据 | `LucideIcon { name, subpaths: [LucideSubpath(closed, pts)] }`，已是绝对三次贝塞尔（生成器完成 normalize） | `App/Sources/Design/LucideIcon.swift`（已落地）、`Generated/LucideIcons.swift`（已生成） |
| 核心 | resample、pair、align、plan、interpolate、spring，纯值类型，无 UI 依赖 | `MorphCore.swift`（待写，约 450 行） |
| 驱动 | `MorphDriver`：持有弹簧、plan、当前快照，`@MainActor` | `MorphDriver.swift` |
| 视图 | `MorphIcon` / `MorphShape` | `MorphIcon.swift` |

**normalize 放在生成器里（Python）而不是运行时**：运行时少一个 SVG 路径解析器，少一类 bug，启动更快。代价是运行时不能吃任意 `d` 字符串；需要时（用户图标）再把 `scripts/gen_icons.py` 的 `parse_path` 移植到 Swift，约 120 行。生成器逐行对应 `normalize.ts`（含 F.6 圆弧、KAPPA、rect 圆角规则、退化线段丢弃）。

### 2.2 核心类型与算法（Swift 骨架）

```swift
struct Sampled { var pts: [Double]; var closed: Bool }          // 2N doubles
struct PlanItem {
    var a, aC, bT, bO: [Double]
    var ca, cb: SIMD2<Double>
    var theta, lnSigma: Double
    var closed: Bool
    var block: (off: SIMD2<Double>, drift: SIMD2<Double>)?
}
struct MorphPlan { var items: [PlanItem]; let n: Int }          // n = 64

enum MorphCore {
    static let N = 64
    static let cornerThreshold = Double.pi / 8
    static func resample(_ icon: LucideIcon) -> [Sampled]       // GL8 + 角点锚定 + 最大余数
    static func plan(_ a: [Sampled], _ b: [Sampled]) -> MorphPlan   // pair + align + hybrid
    static func interpolate(_ plan: MorphPlan, t: Double, into out: inout [[Double]])
}
```

逐模块对应：

1. `resample`：照搬 `resample.ts`。`segLen`（GL8，4 个半节点对称）、`speed`、`invert`（牛顿 + 二分，12 次）、`detectCorners`（阈值 π/8，闭合含闭合处接缝）、最大余数分配（量化 1e-9，排序稳定性用 `(量化余数 desc, 下标 asc)`）。
2. `pairUp`：`costMatrix`（质心距 + 0.35·|ΔL|）、`bestPermutation`（≤8 穷举）、`bestSurjection`（S^B ≤ 1e5 穷举，否则贪心 + 修复）。
3. `alignPair`：两方向 × 循环位移，`procrustes` 闭式，`score = res + 0.05·|θ|/π`。**常量与 TS 一致，不要调**；调了会破坏 menu→x 取最小旋转这类行为。
4. `applyGlobal`：`GLOBAL_EPS = 5e-3`，block transport 公式照搬。
5. `interpolate`：极坐标公式，写入预分配缓冲区。

单元测试（Swift Testing，放 HiKit 或 App tests）直接移植 `test/invariants.test.ts` 的 7 条与 `closed.test.ts` 的 4 条：

- arrow-right → arrow-down：θ = 90°，σ = 1，res = 0。
- plus → x：|θ| = 45°，σ ≈ 1.212。
- menu → x：折 ±45°，永不 135°。
- 端点精确（误差 < 1e-9）；角点是精确采样点。
- 子路径数不同时满射（audio-lines → mic 等）；中途打断无 NaN。
- 闭合方形换起点：res≈0 且 θ≈0；square → diamond |θ|=45°，σ=√½。
- 整体全等时所有子路径共用 (θ, σ)，且 t=0.25/0.5/0.75 时刚性保持。

TS 的数值是金标准：可以在 Linux 上用 node 跑 morphicons 生成若干 `(A, B, t)` 的点集，写成 JSON fixture，让 Swift 测试逐点比对（容差 1e-6）。这比只测不变量强，**建议做**。

### 2.3 弹簧

```swift
struct MorphSpring {
    var x = 1.0, v = 0.0, k = 420.0, c = 30.0
    mutating func start() { x = 0; v = min(14, max(-14, v)) }
    mutating func step(_ dt: Double) -> Bool {            // true = settled
        let h = 1.0 / 240
        let steps = max(1, min(16, Int((dt / h).rounded(.up))))
        let s = dt / Double(steps)
        for _ in 0..<steps { v += (k * (1 - x) - c * v) * s; x += v * s }   // 半隐式欧拉
        return abs(1 - x) < 0.001 && abs(v) < 0.02
    }
    static let smooth = (k: 170.0, c: 26.0), snappy = (k: 420.0, c: 30.0), bouncy = (k: 300.0, c: 14.0)
}
```

不用 SwiftUI 的 `.spring()` 驱动 progress 的原因：打断时必须拿到「屏幕上当前形状」做新 plan 的源，SwiftUI 不会把 presentation value 回读给我们；自己积分才有确定性、可测试、与 TS 同值。

### 2.4 渲染：`TimelineView` + `Shape`（推荐），不用 `Canvas`

```swift
public struct MorphIcon: View {
    let icon: LucideIcon
    var size: CGFloat = 24
    var strokeWidth: CGFloat = 2          // 24 网格内的线宽，按 size/24 缩放
    var spring: MorphSpring.Preset = .snappy
    var reduceMotion: ReduceMotionPolicy = .user
    @Environment(\.accessibilityReduceMotion) private var systemReduce
    @State private var driver = MorphDriver()

    public var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: driver.isAtRest)) { ctx in
            MorphShape(frame: driver.frame(at: ctx.date))     // 推进弹簧并返回 Path 提供者
                .stroke(style: .init(lineWidth: strokeWidth * size / 24, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .onChange(of: icon) { _, new in driver.morph(to: new, jump: shouldJump) }
        .accessibilityHidden(label == nil)
    }
}
```

要点：

- `MorphShape.path(in:)` 把 24x24 网格点乘 `rect.width/24`。静止：`addCurve` 画规范三次曲线（与原 SVG 逐像素一致）；飞行：每条子路径 `move + addLine × 63`，闭合则 `closeSubpath`。
- 选 `Shape` 而不是 `Canvas` 的理由：颜色走 `.foregroundStyle`，是 SwiftUI 一等公民，外层 `withAnimation`/`.animation` 能直接插值（见 3.4）；`Canvas` 内部的 `.foreground` 不会随事务动画。
- `TimelineView(.animation(paused: atRest))`：静止时暂停，**零帧零功耗**，对应 TS 的「全静止则停 rAF」。`ctx.date` 差值作为 dt，首帧 dt=0，dt 夹到 0.1。
- `driver.frame(at:)` 在视图更新里改状态：用普通 class（非 `@Observable`）持有可变缓冲区，避免每帧触发 SwiftUI 失效，由 TimelineView 驱动刷新。
- 缓冲区预分配：`[[Double]]` 在 plan 创建时分配，每帧只写入，不新建数组。
- 实测目标：2 条子路径 × 64 点 × 每帧，iPhone 上远小于 1 ms；若 Instruments 显示 `Path` 构造占主要，再退到 `CGMutablePath` + 预留容量。

### 2.5 缓存与打断

- `ResampleCache`：`[String: [Sampled]]`，key 为图标名。
- `PlanCache`：`[PairKey: MorphPlan]`，`PairKey(a.name, b.name)`；中间态 plan **不缓存**（与 TS 一致）。
- 打断：`driver.morph(to:)` 在飞行中时，用当前输出缓冲区复制成 `[Sampled]`（保留 `closed`）作为源，`buildPlan(snapshot, resample(new))`，`spring.start()` 保留速度。同一帧内二次改目标且尚未绘制：先 `interpolate(plan, 0)` 还原源。
- 导出同样的状态机测试：打断后 `dt = 0` 的一帧必须画出与打断前**同一形状**（不变量 13）。

### 2.6 命令式与受控模式（与 TS 三模式对齐）

1. **声明式**：`MorphIcon(icon: open ? .x : .menu)`，变了就变形。
2. **受控**：`MorphIcon(from: .menu, to: .x, progress: 0.4)`，用于手势 scrub（下拉、侧滑）；进度由调用方给，不走弹簧。进入/退出受控时按 TS 生命周期契约处理（受控优先于 `icon`；退出后重新进入同一对从 `from` 重新开始）。
3. **命令式**：`MorphHandle.morphTo(_:)` / `set(_:)`，给 `ViewModel` 在非视图上下文使用。第一版可只做 1，2、3 待有用例再加。

### 2.7 减弱动效

- 策略 `ReduceMotionPolicy: never | user | always`，**我们默认 `.user`**（iOS 约定；上游默认 never 是为 Web）。
- `.user` 且 `accessibilityReduceMotion == true`：`morphTo ≡ set`，直接换图，零帧。若要软化，可叠加 150 ms 淡入淡出（`Motion.quick`），但不做空间运动。
- 同样适用于 transitions.dev 移植的其余动效，统一从 `Motion` 命名空间读取该开关（见 `motion-spec.md`）。

### 2.8 与 transitions.dev 的关系（许可）

- transitions.dev 中的 `spinner-to-check-morph` 是 **Pro**，**我们不移植它**。我们的 loader-circle → check 变形走 morphicons 算法（MIT）与 Lucide 数据（ISC），是独立实现，不是其 Pro 内容的拷贝。图标变形参数取自 morphicons 弹簧预设，不取自 transitions.dev。
- 其余 free 过渡的时长/缓动只作参数参考，见 `motion-spec.md` 第 1 节。

### 2.9 辅助功能与其他

- `label != nil` → `accessibilityLabel`；否则 `accessibilityHidden(true)`（对应上游 `role="img"`+`<title>` / `aria-hidden`）。
- 描边宽度：默认「随尺寸缩放」（`2·size/24`，同 Lucide 默认）；提供 `absoluteStrokeWidth: true`（不随 size 缩放，同 lucide-react 的同名选项），便于 16px 小图标保持 2pt 线。
- RTL：箭头类（chevron/arrow）不自动镜像；需要时调用方 `.flipsForRightToLeftLayoutDirection(true)`。
- 变形对选型约定（在 App 内固定，避免丑变形）：play↔pause、mic↔stop(square)、send/arrow-up↔loader-circle↔check、plus↔x、chevron-down↔chevron-up、eye↔eye-off、lock↔lock-open、sun↔moon、copy→check、wifi↔wifi-off、audio-lines↔mic。上线前在模拟器里按 t=0.25/0.5/0.75 目测一遍（上游「靠眼睛验证」的工作方式），问题记成指标或平局规则再加测试。

## 3. Lucide 图标数据管线（已实现）

### 3.1 获取

```bash
export PATH=$HOME/.local/node/bin:$PATH
cd refs/lucide-static-pack && npm pack lucide-static@1.85.0 && tar xzf lucide-static-1.85.0.tgz
```

`npm view lucide-static version` 与 `lucide` 同为 **1.85.0**（2026-12-01）。选 `lucide-static`：`icons/*.svg` 一图标一文件，**包含别名**（`history`、`home`、`filter` 等只存在于 svg 文件，不在 `icon-nodes.json`）。生成器因此直接解析 svg，不用 `icon-nodes.json`（它缺 321 个别名，`history` 就不在里面）。

### 3.2 生成器 `scripts/gen_icons.py`

用法：`python3 -I scripts/gen_icons.py`（选项 `--lucide DIR --out-swift FILE --out-svg DIR --out-xcassets DIR`；有任何图标缺失则退出码 1）。

做的事：

1. 读 `ICONS` 清单（Swift 名 ↔ Lucide 名，在脚本顶部，加图标只改这里）。
2. 把 `path / circle / ellipse / rect / line / polyline / polygon` 全部降为绝对三次贝塞尔子路径（Python 版 `normalize.ts`：F.6 圆弧、KAPPA、rect 圆角、S/T 反射、粘连的圆弧标志位如 `a1 1 0 011.5 2`），保留 4 位小数。
3. 写 `App/Sources/Design/Generated/LucideIcons.swift`：每图标一个 `static let`（`LucideIcon.mic` 等），外加 `LucideIcon.all: [String: LucideIcon]` 查表。已通过 `scripts/mac.sh build-sim`（BUILD SUCCEEDED）。
4. 写 `Assets/icons/lucide/<name>.svg`（原始 SVG，供 SVG 资源或设计稿使用）。
5. 写 `Assets/Icons.xcassets/lucide-<name>.imageset/`：SVG 把 `currentColor` 换成 `#000000`、去掉 class 与注释；`Contents.json` 含 `preserves-vector-representation: true` 与 `template-rendering-intent: template`。

校验：73 个图标全部落在 24x24 网格内（越界检查），无缺失。生成物纳入 git（可复现、构建不依赖 npm）。

### 3.3 已选图标清单（73 个）

| 分组 | Swift 名（Lucide 名） |
| --- | --- |
| 导航 / Tab | hi（message-circle）、home（house）、memory（history）、activity、settings、cog、brain |
| 采集 | mic、micOff（mic-off）、stop（square）、audioLines（audio-lines）、screenShare（screen-share）、monitorDot（monitor-dot）、camera、scanText（scan-text）、clipboardPaste（clipboard-paste）、send、arrowUp（arrow-up） |
| 状态 | check、x、circleCheck（circle-check）、circleAlert（circle-alert）、triangleAlert（triangle-alert）、loaderCircle（loader-circle）、refreshCw（refresh-cw） |
| 内容 | link、fileText（file-text）、image、video、zap、bot、network、sparkles、copy、share、trash（trash-2）、search、plus |
| 隐私 | shieldCheck（shield-check）、lock、lockOpen（lock-open）、eye、eyeOff（eye-off） |
| 方向 | chevronRight / Left / Down / Up、arrowLeft、arrowRight、ellipsis、info |
| 传输 / 设备 | play、pause、wifi、wifiOff（wifi-off）、server、laptop、smartphone、qrCode（qr-code）、user |
| 其他 | sun、moon、bell、sliders（sliders-horizontal）、keyRound（key-round）、download、upload、clock、calendar、tag、filter（list-filter）、pin、star |

相对任务清单的补充理由：`hi`（message-circle，对话入口）、`brain`（Memory 空状态/记忆）、`micOff`（权限被拒）、`eyeOff`/`ellipsis`/`info`/箭头（通用）、`keyRound`（密钥/配对）、`bell`（通知权限）、`sliders`（设置分组）、`download/upload`（导出/导入）、`clock/calendar`（Activity 时间线）、`tag/filter/pin/star`（Memory 过滤与标记）。`screen-share` 与 `monitor-dot` 都收，前者做「开始共享屏幕」，后者做「正在录屏」状态。

### 3.4 颜色与形状同步

图标颜色统一走 `.foregroundStyle(token)`（shadcn 令牌：`foreground`、`muted-foreground`、`destructive`、`primary` 等）。状态切换时用同一个 `withAnimation` 事务同时改 `icon` 与颜色：形状由 `MorphDriver` 的弹簧驱动，颜色由 SwiftUI 的事务动画插值，两者同时开始，复现上游「颜色跟随形状」的观感。

## 4. 无法自绘的位置：Control Center、Live Activity、小组件

这些位置跑的是系统渲染的扩展进程，没有自定义 `Canvas`/`TimelineView` 动画可用：

| 场景 | 方案 |
| --- | --- |
| **Control Center 控件**（`ControlWidgetButton/Toggle` 的 label） | 用 `Label("…", image: "lucide-mic")` 加载资源目录里的模板图像（`Assets/Icons.xcassets`，已含 `template-rendering-intent: template` 与 `preserves-vector-representation`）。控件状态切换（开/关）用两个图标名切换，**无变形动画**（系统不给）。需要在真机确认 Control 的 label 对自定义 image 的渲染；若有问题回退到自定义 SF Symbol。 |
| **Live Activity**（锁屏 / 灵动岛） | 用 `Image("lucide-…")` + `.renderingMode(.template)` + `.foregroundStyle`。可用 `contentTransition(.symbolEffect)` 之类仅限 SF Symbols，自定义图像换图用 `.transition(.opacity)`；内容更新由系统 Attribute 动画限制，不做形变。 |
| **WidgetKit 小组件** | 同上。小组件时间线是静态快照，不动画。 |
| **App 图标/通知/分享扩展** | 分享扩展内的 UIKit 宿主可以放 SwiftUI `MorphIcon`（它是普通进程，能动画）；通知内容扩展同理。其余用 asset。 |

扩展 target 共享资源：把 `Assets/Icons.xcassets` 加到 App 与各扩展 target 的 resources（`project.yml` 的 `sources`/`resources`，由主 agent 改；本任务不改 `project.yml`）。**Swift 数据文件**（`LucideIcons.swift`）只进 App target，扩展不需要。

**自定义 SF Symbol 备选**：SF Symbols 需要「填充轮廓」而不是描边，要用 Symbols app 模板（9 个字重 × 3 个尺寸）。路径是：描边转轮廓（`stroke → outline`，如 Inkscape `Path > Stroke to Path`，或 Node 的 `oslllo-svg-fixer`）→ 填入 SF Symbol 模板 SVG（Ultralight/Regular/Black × S）→ 导入资源目录为 `.symbolset`。成本高，只有在 asset 方案在 Control Center 不可用时才做；每个图标需要人工核对三个字重。

## 5. 落地步骤（给主 agent）

1. 把 `Assets/Icons.xcassets` 加进 `project.yml` 的 App + 三个扩展（Widgets、Share、Control）的 resources；`gen_icons.py` 的输出已纳入仓库。
2. 写 `MorphCore.swift`（resample/plan/interpolate/spring，约 450 行）、`MorphDriver.swift`、`MorphIcon.swift`，按 2.2 的测试清单补单元测试；先用 node 导出 morphicons 的 fixture 做逐点比对。
3. 在 `Design/` 的 shadcn 组件里（Button、Toggle、Badge、Alert、Sonner toast 等）统一用 `MorphIcon`，禁止任何 emoji 与 SF Symbol 混用（SF Symbol 只允许出现在系统强制处，如 Share 扩展的系统图标）。
4. 模拟器里按 t=0.25/0.5/0.75 目测 2.9 里的变形对。
5. 新增图标：改 `ICONS` 列表，重新运行 `python3 -I scripts/gen_icons.py`，提交生成物。

## 6. 已知风险

- Lucide 1.x 偶尔重绘图标；固定 `lucide-static@1.85.0`，升级时重新生成并目测变形对。
- 变形对子路径数差别大时（如 settings 的 2 个子路径 → audio-lines 的 6 个）采用「细胞分裂」，视觉可能偏花；对这类对做白名单（只在 2.9 列出的对上变形，其余用交叉淡入）。
- `Control Center` 对自定义 asset 的支持以真机为准，本文未验证。
- 运行时 `Path` 构造的帧成本未实测；若超预算先预留容量，再考虑把点预转 `CGPoint`。
