# ANet Hi 动效规范（transitions.dev → SwiftUI）

状态：草案 v1 · 日期：2026-12-01
来源：`refs/transitions.dev`（Jakub Antalik）的 free 过渡，加 `refs/morphicons`（图标变形）。
本文只定义动效的参数、SwiftUI 映射与使用位置。组件外观见 shadcn 移植文档，图标选型见 morphicons / Lucide。

## 1. 授权分析

| 材料 | 许可 | 对我们的含义 |
| --- | --- | --- |
| transitions.dev 的 `transitions/`、`skills/`、站点上发布的 CSS/React/TS 片段 | 自定义许可（见 `refs/transitions.dev/LICENSE` 第 1 节） | 允许：个人与商业项目无限使用，可复制、修改、随产品交付给终端用户。禁止：把过渡库本身（或其主要部分）重新打包、转售、作为竞品动效库发布。Free 过渡对任何人包括公司免费。Pro 过渡需要付费计划，公司使用必须 Business 席位。 |
| transitions.dev 的 `agent/ cli/ refine/ build/ scripts/` 工具链 | MIT | 我们不使用，无需处理。 |
| transitions.dev 网站设计、品牌、logo | 保留所有权利 | 不使用。 |
| Lucide 图标数据 | ISC | 可用，保留版权声明。 |
| morphicons（图标变形引擎） | MIT | 可移植其弹簧参数与路径插值思路，保留版权声明。 |

结论与约束：

1. 只移植 free 过渡的「时长 / 延迟 / 缓动 / 关键帧数值 / 行为」，用我们自己的 Swift 代码重新实现。不拷贝 CSS 原文，不把 47 个过渡整体搬成一个 SwiftUI 动效库，不对外发布。
2. 不移植 Pro 过渡（见第 2 节清单）。即使以后买了 Business 席位，也先走一次评审再用。
3. 我们的 `Motion` 命名空间只包含 ANet Hi 实际用到的过渡（许可对「模板」的要求「只含实际使用的」，这里主动遵守）。Swift 文件头保留一行：`// Timing parameters after transitions.dev (Free, https://transitions.dev/terms.html). Own implementation.`
4. 在 `THIRD-PARTY-NOTICES.md` 记录 transitions.dev（参数参考，非代码拷贝）、Lucide（ISC）、morphicons（MIT）。
5. 禁止 emoji：所有图标走 Lucide 数据 + morphicons 弹簧变形；文案、toast、空状态里不出现 emoji。

## 2. Free / Pro 分类

来源：`scripts/transitions-data.json` 的 `pro` 字段。

Pro（不移植）：confetti-burst, gooey-plus-menu, card-stack-hover, organic-shimmer, drag-drop-with-physics, image-open-tilt, spinner-to-check-morph, pro-gradient-text, delete-with-smoky-dissolve, image-generation-placeholder, get-pro-button。

Free（可移植参数）：其余全部，共 35 个。其中本 App 会用到的见第 5 节表；其余（3d-tilt, like-button, learn-more-hover, spinning-counter, matrix-dot-loader, banner-stacking, magnetic-slider, texts-reveal, input-clear-dissolve, reasoning-stream）暂不使用，需要时再按同样方式补。

## 3. 全局动效令牌（`Motion` enum）

transitions.dev 的 `_root.css` 令牌，对应我们的 Swift 常量：

| 令牌 | web 值 | Swift |
| --- | --- | --- |
| duration-quick | 150ms | `Motion.quick = 0.15` |
| duration-fast | 250ms | `Motion.fast = 0.25` |
| duration-medium | 350ms | `Motion.medium = 0.35` |
| duration-slow | 400ms | `Motion.slow = 0.40` |
| duration-very-slow | 500ms | `Motion.verySlow = 0.50` |
| stagger | 40ms | `Motion.stagger = 0.04` |
| ease-smooth-out | cubic-bezier(0.22, 1, 0.36, 1) | `Animation.timingCurve(0.22, 1, 0.36, 1, duration:)`，封装为 `Motion.smoothOut(_ d:)` |
| ease-in-out | ease-in-out | `.easeInOut(duration:)` |
| ease-out | ease-out | `.easeOut(duration:)` |
| ease-bounce | cubic-bezier(0.34, 1.36, 0.64, 1) | `.timingCurve(0.34, 1.36, 0.64, 1, duration:)`（y1>1，SwiftUI 允许过冲） |
| blur-small / medium / large | 2 / 3 / 8px | `Motion.blurS = 2`, `blurM = 3`, `blurL = 8`（pt） |
| scale | 0.96 / 0.97 / 0.98 / 0.99 | `Motion.scaleModal`, `scaleDropdown`, `scaleTooltip`, `scaleClosing` |

morphicons 弹簧（质量 1，k=刚度，c=阻尼）换算成 SwiftUI：response = 2π/√k，dampingFraction = c/(2√k)。

| morphicons 预设 | k, c | SwiftUI |
| --- | --- | --- |
| snappy（默认） | 420, 30 | `.spring(response: 0.307, dampingFraction: 0.73)` |
| smooth | 170, 26 | `.spring(response: 0.482, dampingFraction: 1.0)` |
| bouncy | 300, 14 | `.spring(response: 0.363, dampingFraction: 0.40)` |

标准实现约定：

- Reduce Motion：所有过渡经 `Motion.animation(_:reduce:)`，读取 `@Environment(\.accessibilityReduceMotion)`。开启时返回 `nil`（瞬时切换）或仅保留纯透明度淡入淡出（150ms），位移、缩放、模糊、弹簧一律去掉。这与 web 片段的 `prefers-reduced-motion: reduce { transition: none }` 一致；成功勾选在 reduce 下直接显示终态。
- 模糊：web 的 `filter: blur(2px)` 用 SwiftUI `.blur(radius:)`。注意 Gaussian radius 与 CSS blur 的 σ 近似同值，直接取同值即可。大面积模糊在老设备昂贵，仅用于小元素与文本，整页切换用透明度加位移。
- `.blurReplace`（iOS 17+）可作 icon swap / text swap 的快速近似，但参数不可调；需要精确参数时用自定义 `ViewModifier` transition。

## 4. 自定义 Transition 基件

```swift
// 所有基件放 App/Sources/Design/Motion.swift
struct BlurFade: ViewModifier { var blur: CGFloat; var dy: CGFloat; var scale: CGFloat; var opacity: Double
  func body(content: Content) -> some View {
    content.opacity(opacity).blur(radius: blur).offset(y: dy).scaleEffect(scale)
  }
}
extension AnyTransition {
  static func blurFade(blur: CGFloat = 2, dy: CGFloat = 0, scale: CGFloat = 1) -> AnyTransition {
    .modifier(active: BlurFade(blur: blur, dy: dy, scale: scale, opacity: 0),
              identity: BlurFade(blur: 0, dy: 0, scale: 1, opacity: 1))
  }
}
```

此基件覆盖 text swap、icon swap、panel、toast、skeleton reveal、page slide 的大部分。

## 5. 过渡映射表

列：名称 | web 参数 | SwiftUI 实现 | 在 ANet Hi 的使用。

| 名称 | web 参数（free） | SwiftUI 实现 | 使用位置 |
| --- | --- | --- | --- |
| Card resize | width/height 300ms，cubic-bezier(0.22,1,0.36,1)；reduce：无过渡 | 状态变化包 `withAnimation(Motion.smoothOut(0.30))`；容器用 `matchedGeometryEffect` 或让高度由内容驱动，配 `.animation(_:value:)`；需要裁剪时 `.clipShape` 随尺寸变化 | Hi 页输出结果卡（输入后卡片从单行展开为结果）；记忆卡展开收起 |
| Number pop-in | 每个变化数位一个 3D 滚筒：旧数位 155ms 上移 0.52em 缩到 0.7 并淡出；新数位延迟 50ms，从下方 0.52em、缩放 0.7、blur(0.171em-2.1px) 升入，过冲 peak 1.03，总 600ms；多位按 40ms 交错；公共前缀数位不动；reduce：无动画 | `Text(n).contentTransition(.numericText(value: n))` 配 `.animation(.spring(response: 0.35, dampingFraction: 0.7), value: n)`；需要逐位交错时用 `KeyframeAnimator`（缩放 0.7→1.03→1，offset 0.52em→0，blur→0），第 i 位 `.delay(0.04*i + 0.05)` | 记忆条数、活动页统计数字、审批待处理数 |
| Number subtle change | 455ms，cubic-bezier(0.22,1,0.36,1)，位移 0.14em，blur 0.042em，仅变化数位交叉淡入，方向随涨跌 | `.contentTransition(.numericText(countsDown: isDecrease))` + `Motion.smoothOut(0.455)` | 活动页实时指标刷新（低强调） |
| Notification badge | 位置：从 (-8.2px, 12.4px) 滑到 (0,0) 260ms，cubic-bezier(0.22,1,0.36,1)；圆点：scale 0→1 + opacity + blur 2px，开 500ms 弹性 cubic-bezier(0.34,1.36,0.64,1)（opacity 400ms），关 180ms cubic-bezier(0.4,0,0.2,1)；触发器本身不动 | 徽标作为 `overlay(alignment: .topTrailing)`，`if count > 0 { Badge }` 搭配 `.transition(.asymmetric(insertion: .modifier(...offset(-8.2,12.4)+scale(0)+blur(2)...), removal: .scale(0).combined(with: .opacity)))`；插入 `.timingCurve(0.34,1.36,0.64,1, duration: 0.5)`，移除 `.timingCurve(0.4,0,0.2,1, duration: 0.18)`；数字变化走 Number subtle change | 导航项 Memory / Activity 的未读与待审批计数；shadcn Badge destructive |
| Text states swap | 150ms ease-in-out；退出：translateY -4px + blur 2px + opacity 0；新文本从 +4px 进入；三段式（退出 → 换文 → 进入）；reduce：无过渡 | `.transition(.asymmetric(insertion: .blurFade(blur:2, dy:4), removal: .blurFade(blur:2, dy:-4)))` 配 `.id(text)` 与 `.easeInOut(duration: 0.15)`；简单场景用 `.contentTransition(.interpolate)` 或 `.blurReplace` | Hi 状态行（Listening → Thinking → Done）、按钮文案（Send → Sending）、录音计时文案 |
| Menu dropdown | 开 250ms / 关 150ms，cubic-bezier(0.22,1,0.36,1)；开：scale 0.97 → 1 + 淡入；关：scale 0.99 + 淡出；transform-origin 随触发点（六种）；reduce：无过渡 | 自定义 `ScaleOrigin` transition：`.scale(0.97, anchor: anchor).combined(with: .opacity)`；开 `Motion.smoothOut(0.25)`，关 `Motion.smoothOut(0.15)`；anchor 取触发器方位；系统 `Menu` 不可调，shadcn DropdownMenu 用自绘 popover（`.overlay` + 此 transition） | 模式切换菜单、记忆条目更多操作、Settings 下拉选择（shadcn Select / DropdownMenu） |
| Modal open / close | 开 250ms / 关 150ms，cubic-bezier(0.22,1,0.36,1)；scale 0.96 → 1 + 淡入；关回 0.96 + 淡出；遮罩同步淡入淡出；reduce：无过渡 | shadcn Dialog / AlertDialog：自绘 overlay，`.transition(.scale(0.96).combined(with: .opacity))`，开 `Motion.smoothOut(0.25)`，关 `Motion.smoothOut(0.15)`；底部 Sheet 使用系统 `.sheet`，保留系统弹簧与 detents（系统一致性优先） | 删除确认（AlertDialog）、权限说明 Dialog；Settings 二级设置用 Sheet |
| Panel reveal | 开 400ms / 关 350ms，cubic-bezier(0.22,1,0.36,1)；translateY 100px → 0 + opacity + blur 2px 同时；容器裁剪；reduce：无过渡 | `.transition(.blurFade(blur:2, dy:100))` + `Motion.smoothOut(0.40)`（插入）/ `0.35`（移除）；容器 `.clipped()`；也可 `.move(edge: .bottom)` 组合 `.opacity` | Hi 页底部「详细上下文」面板、Memory 详情中的来源面板 |
| Page side-by-side | 250ms 位移 + 250ms 淡入，均 cubic-bezier(0.22,1,0.36,1)；每页偏移 ±8px（页 1 向左，页 2 向右）；blur 3px；stagger 0；退出可关；reduce：无过渡 | 同层 `ZStack` 加 `.transition(.blurFade(blur:3, dx))`，`dx = ±8`；页内 push 用 `NavigationStack` 但自定义 `.navigationTransition(.zoom)` 仅用于从卡片到详情（iOS 18+，最低 26 可用）；步骤型流程（引导）用此自定义；整页 push 保留系统交互返回手势 | Memory 列表 ↔ 详情（用系统 zoom 导航过渡）；引导流程步骤 1 ↔ 2；Settings 子页 |
| Icon swap | 250ms ease-in-out；进入/离开：opacity、blur 2px、scale 0.25 ↔ 1；两图标同格叠放；reduce：无过渡 | 简单切换：`MorphIcon` 弹簧变形（见第 6 节，替代该交叉淡入的首选）；两个不同语义图标无法路径变形时回退 `.transition(.blurFade(blur:2, scale:0.25))` + `.easeInOut(duration: 0.25)`，或 `.contentTransition(.symbolEffect(.replace))` 不使用（我们不用 SF Symbols） | 发送按钮 mic ↔ arrow-up，播放 ↔ 暂停，主题切换 sun ↔ moon |
| Success check | 500ms 并行：opacity 0→1，rotate 80°→0，blur 10px→0，Y 上浮 40px→0（bob，cubic-bezier(0.34,1.35,0.64,1)），路径描边在 80ms 延迟后 500ms 绘制；其余曲线 cubic-bezier(0.22,1,0.36,1)；reduce：终态直接显示 | `PhaseAnimator([false,true])` 或 `KeyframeAnimator`：rotation 80→0、offsetY 40→0（`.spring(duration:0.5, bounce:0.2)` 近似 bob）、blur 10→0、opacity；描边用 `Path.trim(from:0, to:p)`，p 在 0.08s 延迟后 `Motion.smoothOut(0.5)`；Lucide `check` 路径数据 | 审批通过、记忆已保存、任务完成回执；Hi 输出卡完成态 |
| Avatar group hover | 抬升 -4px，缩放 1.05，距离衰减 0.45^d；进入 320ms cubic-bezier(0.22,1,0.36,1)；离开回弹 cubic-bezier(0.34,3.85,0.64,1)；reduce：无 | iOS 无 hover，触控改为按下/拖过：`DragGesture(minimumDistance:0)` 求当前索引，各项 `offsetY = -4 * pow(0.45, abs(i-active))`，进入 `Motion.smoothOut(0.32)`，松手 `.spring(response:0.32, dampingFraction:0.45)`；iPad 指针用 `.onContinuousHover` | 活动页参与 agent 头像堆叠；记忆中相关人物头像组 |
| Error state shake | 四段位移 +6, -6, +4, 0px；段长 80, 60, 80, 60ms（总 280ms），每段 cubic-bezier(0.22,1,0.36,1)；边框与错误消息 280ms ease-out 变红，3000ms 后自动恢复；reduce：不位移，仅变色 | `KeyframeAnimator(initialValue: 0, trigger: shakeCount)`：`CubicKeyframe`/`SplineKeyframe` 到 6(0.08)、-6(0.06)、4(0.08)、0(0.06)；边框色用 `.animation(.easeOut(duration:0.28), value: hasError)`；`Task.sleep(3s)` 后复位；触觉 `.sensoryFeedback(.error, trigger:)` | 登录/配对码错误、Hi 输入为空或网络失败、权限被拒绝的输入框 |
| Toast open/close | 开 350ms / 关 250ms，cubic-bezier(0.22,1,0.36,1)；translateY 16px + scale 0.97 + blur 2px + 淡入淡出（开慢关快）；reduce：无过渡 | shadcn Sonner 风格 toast，顶层 overlay，`.transition(.asymmetric(insertion: .blurFade(blur:2, dy:16, scale:0.97), removal: ...))`；开 `Motion.smoothOut(0.35)`，关 `Motion.smoothOut(0.25)`；定时 `Task.sleep` 自动消失 | 已保存 / 已复制 / 同步完成 / 错误提示 |
| Accordion | grid-rows 0fr↔1fr，开关各 250ms cubic-bezier(0.22,1,0.36,1)；内容淡入 + blur 2px；chevron scaleY(-1) 翻转 250ms；reduce：无过渡 | 内容 `if expanded { ... }` + `.transition(.blurFade(blur:2))`；容器高度由 `withAnimation(Motion.smoothOut(0.25))` 驱动；chevron 用 MorphIcon 的 `chevron-down` ↔ `chevron-up` 弹簧变形，代替 scaleY 翻转 | Memory 详情分节、Settings 分组（shadcn Accordion / Collapsible） |
| Tabs sliding | 药丸 transform + width 250ms cubic-bezier(0.22,1,0.36,1)；文字颜色同步 250ms；bar 内边距 3px、gap 3px、圆角 48px、按钮高 30px；reduce：无过渡 | shadcn Tabs / ToggleGroup：`matchedGeometryEffect(id: "pill", in: ns)` 加 `Motion.smoothOut(0.25)`；首次布局不动画（`withTransaction(Transaction(animation: nil))`） | Hi 的模式切换（如 说 / 写）；Memory 过滤分段（全部 / 人 / 事） |
| Tooltip | 延迟 80ms，开 150ms ease-out（scale 0.98 + 淡入），关 50ms，触发器间移动 160ms cubic-bezier(0.22,1,0.36,1) | iOS 触控少用，仅 iPad 指针；`.popover`/自绘 overlay，`.scale(0.98).combined(with: .opacity)`，开 `.easeOut(duration:0.15)`；移动用同一 overlay 的位置动画 | 仅 iPad 指针与长按提示；手机端不做 |
| Toggle | 350ms，cubic-bezier(0.34,1.35,0.64,1)；thumb 位移 14.66px，开：0 → +15.66 (55%) → 14.66 (80%) → 14.66；关：对称，超出 -1px；轨道色同步；reduce：无动画 | shadcn Switch 自绘：`KeyframeAnimator` 或 `.spring(response:0.30, dampingFraction:0.55)`（视觉近似双弹跳）；轨道 `.animation(.easeOut(duration:0.2))`；`.sensoryFeedback(.selection, ...)` | Settings 开关（后台同步、通知） |
| Checkbox check | 盒填充 150ms，路径描边 350ms，取消 150ms，cubic-bezier(0.22,1,0.36,1)；路径长度可中途反转；reduce：无 | shadcn Checkbox：背景 `.animation(Motion.smoothOut(0.15), value:)`；`Path.trim` 描边 `Motion.smoothOut(0.35)` | 审批列表多选、Settings 勾选项 |
| Skeleton + reveal | 骨架脉冲 1000ms（最低 0.5，次数 1）；揭示 400ms ease-in-out；骨架淡出 + blur 2px，内容淡入 + 去模糊；同槽位叠放不改变布局；reduce：直接显示 | shadcn Skeleton：`opacity` 在 0.5↔1 之间 `.easeInOut(duration:1).repeatForever` 仅限加载期；`ZStack` 叠放，数据到达后 `.transition(.blurFade(blur:2))` + `.easeInOut(duration:0.4)` | 记忆列表首次加载、活动页首屏、Hi 结果等待 |
| Shimmer text | 2000ms 线性循环，基色 #7c7c7c，高光 #0d0d0d，band 400%；reduce：静态 | `TimelineView` 或 `KeyframeAnimator` 驱动 `LinearGradient` 的 `startPoint` 位移 + `.mask(Text)`；`.linear(duration:2).repeatForever(autoreverses:false)`；reduce：静态灰色 | Hi「正在思考」状态行 |
| Thinking states | 每状态停留 2000ms；换文 150ms，间隔 50ms，位移 8px，blur 2px，ease-in-out；叠加 Shimmer text | Text states swap（dy=8） + Shimmer text；`Task` 定时推进状态 | Hi 处理中的多步状态（理解 → 检索 → 生成） |
| Streaming text | 词间隔 60ms，淡入 350ms，blur 1px，cubic-bezier(0.22,1,0.36,1) | 逐词追加 `AttributedString`，新词 `.transition(.blurFade(blur:1))` + `Motion.smoothOut(0.35)`；批量到达时按 60ms 节奏合并 | Hi 输出结果文本流 |
| To-do reorder | 让位 220ms，抬起 180ms（scale 1.02，tilt 0.6deg），落下 260ms，间隙 6px，均 cubic-bezier(0.22,1,0.36,1) | `List` 原生 `.onMove`/ `.draggable`；自绘抬起 `scaleEffect(1.02)` + `rotationEffect(.degrees(0.6))`，`Motion.smoothOut(0.18)`；让位 `Motion.smoothOut(0.22)` | 记忆置顶排序、待办列表（如启用） |

补充：`Card hover tilt`、`Like button`、`Magnetic slider` 等 free 过渡暂不使用，需要时另行补充。

## 6. 图标变形（morphicons）

- 数据：Lucide 的 `IconNode`（ISC）。在 Swift 侧构建期用脚本把需要的 Lucide 图标转换成 `[PathCommand]`，生成 `LucideIcons.swift`。仅包含实际使用的图标，不整体打包。
- 变形引擎：参考 `refs/morphicons/src/core` 的路径插值（统一分段数、按弹簧位移 `progress` 线性插值控制点）。SwiftUI 侧实现 `MorphIcon: View`，内部用 `Shape` 加 `animatableData`（`AnimatablePair` 或 `VectorArithmetic` 的路径向量）即可让 `.animation(.spring(...))` 直接驱动变形。
- 默认弹簧：snappy，即 `.spring(response: 0.307, dampingFraction: 0.73)`。需要更柔时 smooth，需要强调时 bouncy（换算见第 3 节）。
- 描边：Lucide 默认 24 视口、strokeWidth 2、round cap/join；填充类（如 heart 填充态）按 morphicons 的 stroke/fill 混合规则处理。
- Reduce Motion：直接 `set(icon)`，无变形。对应 morphicons 的 `reducedMotion: "user"`。
- 无障碍：带 `label` 时暴露为 `accessibilityLabel`，否则 `accessibilityHidden(true)`。
- 禁止 SF Symbols 与 emoji。必要的系统控件（如系统返回手势）保持系统实现，但视觉图标统一用 MorphIcon。

典型变形对：mic ↔ square（录音开始/停止）、send(arrow-up) ↔ loader ↔ check（发送 → 处理中 → 完成）、plus ↔ x、chevron-down ↔ chevron-up、menu ↔ x、sun ↔ moon、play ↔ pause、copy ↔ check。

## 7. ANet Hi 交互到过渡的映射

| 交互 | 使用的过渡 | 备注 |
| --- | --- | --- |
| Hi 输入后输出结果卡出现 / 展开 | Card resize + Texts reveal（可选）+ Streaming text | 卡片从输入条原位生长，避免跳变 |
| 模式切换（如 说 / 写 / 看） | Tabs sliding（药丸）+ Icon swap（MorphIcon） | 触觉 `.selection` |
| 录音开始 / 停止 | MorphIcon mic ↔ square；状态行 Text states swap；计时数字 Number subtle change | 录音中脉冲用 `phaseAnimator`，reduce 下取消脉冲，仅文字状态变化 |
| 发送 → 处理 → 完成 | MorphIcon arrow-up → loader → check；Thinking states；完成 Success check | 触觉 `.success` |
| Sheet / Dialog | 系统 Sheet；shadcn Dialog 用 Modal open/close | 破坏性操作用 AlertDialog |
| 下拉菜单、选择器 | Menu dropdown | anchor 取触发点 |
| Toast | Toast open/close | 同时最多一条，后续排队 |
| 列表插入 / 删除（记忆、活动） | 插入 `.blurFade(blur:2, dy:8)` + `Motion.smoothOut(0.25)`，错开 40ms；删除 `.opacity` + 高度收缩 `Motion.smoothOut(0.25)` | Pro 的 smoky dissolve 不用 |
| 徽标计数 | Notification badge + Number subtle change | 0 时隐藏 |
| 审批成功 | Success check + 行淡出，下一项上移（Card resize） | |
| 错误（输入、网络） | Error state shake + 边框变红 + `.error` 触觉 + 3 秒复位 | reduce 下仅变色 |
| 首次加载 | Skeleton + reveal | 内容到达前不显示空状态文字 |
| 页面切换（Hi / Memory / Activity） | 底部导航无滑动，使用交叉淡入 + 微模糊（Page side-by-side 的 fade 部分） | Tab 内容保留状态 |
| Memory 列表 → 详情 | 系统 `navigationTransition(.zoom)` + 卡片 matched geometry | 保留系统返回手势 |
| 设置开关 / 勾选 | Toggle、Checkbox check | |

## 8. 实现清单（给开发者）

1. `App/Sources/Design/Motion.swift`：令牌、`Motion.smoothOut(_:)`、`Motion.animation(_:reduce:)`、`blurFade` transition、`ScaleOrigin`。
2. `App/Sources/Design/MorphIcon.swift` 与构建脚本 `scripts/gen-icons.mjs`（Lucide → Swift 数据，仅选用图标）。
3. 把 Reduce Motion 作为环境值贯穿：所有自定义 transition 在 reduce 下降级为纯淡入淡出（150ms）或无动画。
4. 手测项：A/B 对比 web 与模拟器录屏，时长偏差在 1 帧内；开启「减少动态效果」后无位移、无模糊、无弹簧。
5. 性能：模糊半径 ≤ 8，仅在小元素使用；长列表不在每行动画 blur，改用透明度加位移。
