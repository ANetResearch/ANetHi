# shadcn/ui → SwiftUI 规格（ANet Hi）

> 日期 2026-12-01。数据来源：`https://ui.shadcn.com/r/colors/{neutral,zinc}.json`、`/r/styles/new-york-v4/*.json`（组件源码）、
> `shadcn-ui/ui` 仓库 `apps/v4/app/globals.css` 与 `packages/shadcn/src/tailwind.css`、`sonner@2.0.8` 的 CSS。
> oklch → sRGB 由 `scripts/oklch2hex.py` 计算（Oklab → 线性 sRGB → gamma，四舍五入到 8 bit；与 Tailwind 调色板十六进制逐项吻合，如 neutral-950 = #0A0A0A）。
> 原始 JSON 存档：`docs/design/visual/data/col-neutral.json`、`col-zinc.json`。
> 注意：shadcn 文档站自己的 globals.css 把 `--foreground` 改成了纯黑 `oklch(0% 0 0)`，那是站点定制，**不是**默认主题；本文用 registry 的规范值（0.145）。

## 1. 决策摘要

| 项 | 决定 |
|---|---|
| 基础色 | **neutral**（纯灰，无色相）。zinc 带 ~286° 微蓝紫，作为备选表保留，不启用。理由：品牌红 + 黑白 logo，最干净的底色是纯中性灰 |
| 风格 | new-york-v4（Vega 同源）：`--radius: 0.625rem`（10pt），阴影轻，边框 1px |
| 字体 | Geist Sans + Geist Mono（SIL OFL 1.1，随 `geist` npm 包 1.9.2 分发，需捆绑 .ttf 并写入 THIRD-PARTY-NOTICES）。中文回退 PingFang SC（系统级联，不额外捆绑） |
| 图标 | Lucide（ISC）经 morphicons 变形；禁止 emoji、禁止 SF Symbols 作为可见 UI 图标（`systemName:` 仅限系统不可替代处，如 ShareLink 内置） |
| 主题 | 跟随系统 light/dark，两套 token 全量提供 |
| 强调色 | 见 §8：品牌红仅用于 **logo、录音/聆听中状态、未读圆点**；破坏性操作用 shadcn `destructive`，二者刻意不同 |

## 2. 色彩令牌（neutral，默认启用）

格式：token | light(oklch) | dark(oklch) | light hex | dark hex。dark 的 border/input 为白色带透明度，SwiftUI 中用 `Color.white.opacity(0.10/0.15)`。

| token | light | dark | hex light | hex dark |
|---|---|---|---|---|
| background | oklch(1 0 0) | oklch(0.145 0 0) | #FFFFFF | #0A0A0A |
| foreground | oklch(0.145 0 0) | oklch(0.985 0 0) | #0A0A0A | #FAFAFA |
| card | oklch(1 0 0) | oklch(0.205 0 0) | #FFFFFF | #171717 |
| card-foreground | oklch(0.145 0 0) | oklch(0.985 0 0) | #0A0A0A | #FAFAFA |
| popover | oklch(1 0 0) | oklch(0.205 0 0) | #FFFFFF | #171717 |
| popover-foreground | oklch(0.145 0 0) | oklch(0.985 0 0) | #0A0A0A | #FAFAFA |
| primary | oklch(0.205 0 0) | oklch(0.922 0 0) | #171717 | #E5E5E5 |
| primary-foreground | oklch(0.985 0 0) | oklch(0.205 0 0) | #FAFAFA | #171717 |
| secondary | oklch(0.97 0 0) | oklch(0.269 0 0) | #F5F5F5 | #262626 |
| secondary-foreground | oklch(0.205 0 0) | oklch(0.985 0 0) | #171717 | #FAFAFA |
| muted | oklch(0.97 0 0) | oklch(0.269 0 0) | #F5F5F5 | #262626 |
| muted-foreground | oklch(0.556 0 0) | oklch(0.708 0 0) | #737373 | #A1A1A1 |
| accent | oklch(0.97 0 0) | oklch(0.269 0 0) | #F5F5F5 | #262626 |
| accent-foreground | oklch(0.205 0 0) | oklch(0.985 0 0) | #171717 | #FAFAFA |
| destructive | oklch(0.577 0.245 27.325) | oklch(0.704 0.191 22.216) | #E7000B | #FF6467 |
| border | oklch(0.922 0 0) | oklch(1 0 0 / 10%) | #E5E5E5 | #FFFFFF @10% |
| input | oklch(0.922 0 0) | oklch(1 0 0 / 15%) | #E5E5E5 | #FFFFFF @15% |
| ring | oklch(0.708 0 0) | oklch(0.556 0 0) | #A1A1A1 | #737373 |
| chart-1 | oklch(0.87 0 0) | oklch(0.87 0 0) | #D4D4D4 | #D4D4D4 |
| chart-2 | oklch(0.556 0 0) | oklch(0.556 0 0) | #737373 | #737373 |
| chart-3 | oklch(0.439 0 0) | oklch(0.439 0 0) | #525252 | #525252 |
| chart-4 | oklch(0.371 0 0) | oklch(0.371 0 0) | #404040 | #404040 |
| chart-5 | oklch(0.269 0 0) | oklch(0.269 0 0) | #262626 | #262626 |
| sidebar | oklch(0.985 0 0) | oklch(0.205 0 0) | #FAFAFA | #171717 |
| sidebar-foreground | oklch(0.145 0 0) | oklch(0.985 0 0) | #0A0A0A | #FAFAFA |
| sidebar-primary | oklch(0.205 0 0) | oklch(0.488 0.243 264.376) | #171717 | #1447E6 |
| sidebar-primary-foreground | oklch(0.985 0 0) | oklch(0.985 0 0) | #FAFAFA | #FAFAFA |
| sidebar-accent | oklch(0.97 0 0) | oklch(0.269 0 0) | #F5F5F5 | #262626 |
| sidebar-accent-foreground | oklch(0.205 0 0) | oklch(0.985 0 0) | #171717 | #FAFAFA |
| sidebar-border | oklch(0.922 0 0) | oklch(1 0 0 / 10%) | #E5E5E5 | #FFFFFF @10% |
| sidebar-ring | oklch(0.708 0 0) | oklch(0.556 0 0) | #A1A1A1 | #737373 |

补充（docs 站点 / 部分组件用到）：`destructive-foreground` light `oklch(0.97 0.01 17)` = #FCF3F3，dark `oklch(0.58 0.22 27)` = #DF2225（新版 Button destructive 实际用 `text-white`，iOS 侧直接白字）。`sidebar-primary` dark 为蓝 #1447E6（shadcn 的 sidebar 示例色，本 app 无 sidebar，**不采用**，改用 `primary`）。

### 2.1 派生/透明度用法（组件里高频出现）

| 写法 | 含义 | SwiftUI |
|---|---|---|
| `primary/90` | hover 态主按钮 | iOS 无 hover → 用于 pressed：`opacity(0.9)` |
| `secondary/80` | secondary pressed | `opacity(0.8)` |
| `ring/50` | 焦点环 | `Color.ring.opacity(0.5)` |
| `destructive/20`、dark `/40` | 无效态环 | 同上 |
| `dark:bg-input/30` | 暗色下 Input/Outline 按钮底 | dark: `input` (#FFF 15%) × 0.30 ≈ 白 4.5% |
| `dark:bg-destructive/60` | 暗色 destructive 按钮 | `destructive.opacity(0.6)` |
| `bg-black/50` | Dialog/Sheet/Drawer 遮罩 | `Color.black.opacity(0.5)` |
| `bg-primary/20` | Progress 轨道 | `primary.opacity(0.2)` |
| `text-foreground/60` | Tabs 未选中 | `foreground.opacity(0.6)`（dark 用 muted-foreground） |

## 3. 备选：zinc（未启用，仅存档）

| token | light | dark | hex light | hex dark |
|---|---|---|---|---|
| background | oklch(1 0 0) | oklch(0.141 0.005 285.823) | #FFFFFF | #09090B |
| foreground | oklch(0.141 0.005 285.823) | oklch(0.985 0 0) | #09090B | #FAFAFA |
| card | oklch(1 0 0) | oklch(0.21 0.006 285.885) | #FFFFFF | #18181B |
| card-foreground | oklch(0.141 0.005 285.823) | oklch(0.985 0 0) | #09090B | #FAFAFA |
| popover | oklch(1 0 0) | oklch(0.21 0.006 285.885) | #FFFFFF | #18181B |
| popover-foreground | oklch(0.141 0.005 285.823) | oklch(0.985 0 0) | #09090B | #FAFAFA |
| primary | oklch(0.21 0.006 285.885) | oklch(0.92 0.004 286.32) | #18181B | #E4E4E7 |
| primary-foreground | oklch(0.985 0 0) | oklch(0.21 0.006 285.885) | #FAFAFA | #18181B |
| secondary | oklch(0.967 0.001 286.375) | oklch(0.274 0.006 286.033) | #F4F4F5 | #27272A |
| secondary-foreground | oklch(0.21 0.006 285.885) | oklch(0.985 0 0) | #18181B | #FAFAFA |
| muted | oklch(0.967 0.001 286.375) | oklch(0.274 0.006 286.033) | #F4F4F5 | #27272A |
| muted-foreground | oklch(0.552 0.016 285.938) | oklch(0.705 0.015 286.067) | #71717B | #9F9FA9 |
| accent | oklch(0.967 0.001 286.375) | oklch(0.274 0.006 286.033) | #F4F4F5 | #27272A |
| accent-foreground | oklch(0.21 0.006 285.885) | oklch(0.985 0 0) | #18181B | #FAFAFA |
| destructive | oklch(0.577 0.245 27.325) | oklch(0.704 0.191 22.216) | #E7000B | #FF6467 |
| border | oklch(0.92 0.004 286.32) | oklch(1 0 0 / 10%) | #E4E4E7 | #FFFFFF @10% |
| input | oklch(0.92 0.004 286.32) | oklch(1 0 0 / 15%) | #E4E4E7 | #FFFFFF @15% |
| ring | oklch(0.705 0.015 286.067) | oklch(0.552 0.016 285.938) | #9F9FA9 | #71717B |
| chart-1 | oklch(0.871 0.006 286.286) | oklch(0.871 0.006 286.286) | #D4D4D8 | #D4D4D8 |
| chart-2 | oklch(0.552 0.016 285.938) | oklch(0.552 0.016 285.938) | #71717B | #71717B |
| chart-3 | oklch(0.442 0.017 285.786) | oklch(0.442 0.017 285.786) | #52525C | #52525C |
| chart-4 | oklch(0.37 0.013 285.805) | oklch(0.37 0.013 285.805) | #3F3F46 | #3F3F46 |
| chart-5 | oklch(0.274 0.006 286.033) | oklch(0.274 0.006 286.033) | #27272A | #27272A |
| sidebar | oklch(0.985 0 0) | oklch(0.21 0.006 285.885) | #FAFAFA | #18181B |
| sidebar-foreground | oklch(0.141 0.005 285.823) | oklch(0.985 0 0) | #09090B | #FAFAFA |
| sidebar-primary | oklch(0.21 0.006 285.885) | oklch(0.488 0.243 264.376) | #18181B | #1447E6 |
| sidebar-primary-foreground | oklch(0.985 0 0) | oklch(0.985 0 0) | #FAFAFA | #FAFAFA |
| sidebar-accent | oklch(0.967 0.001 286.375) | oklch(0.274 0.006 286.033) | #F4F4F5 | #27272A |
| sidebar-accent-foreground | oklch(0.21 0.006 285.885) | oklch(0.985 0 0) | #18181B | #FAFAFA |
| sidebar-border | oklch(0.92 0.004 286.32) | oklch(1 0 0 / 10%) | #E4E4E7 | #FFFFFF @10% |
| sidebar-ring | oklch(0.705 0.015 286.067) | oklch(0.552 0.016 285.938) | #9F9FA9 | #71717B |

## 4. 圆角、边框、阴影、焦点环

`--radius = 0.625rem = 10pt`。Tailwind v4 主题映射（`@theme inline`，经典 new-york-v4 为 radius±offset，新版为乘数，**结果相同**）：

| token | 公式 | pt | 用于 |
|---|---|---|---|
| radius-xs | Tailwind `rounded-xs` | 2 | Dialog 关闭按钮 |
| radius-sm | radius − 4 (=×0.6) | 6 | Command/Select/Menu item |
| radius-md | radius − 2 (=×0.8) | 8 | Button、Input、Textarea、Tabs trigger、Tooltip、Select 面板 |
| radius-lg | radius | 10 | Dialog、Alert、Tabs list、Sonner toast（`--border-radius: var(--radius)`）、Drawer 顶角 |
| radius-xl | radius + 4 (=×1.4) | 14 | Card |
| radius-2xl | ×1.8 | 18 | 大面板（如底部输入坞） |
| full | 9999 | — | Badge、Switch、Avatar、Progress |
| checkbox | 固定 `rounded-[4px]` | 4 | Checkbox |

SwiftUI：一律 `RoundedRectangle(cornerRadius:, style: .continuous)`（iOS 连续曲率，视觉与 Web 的 border-radius 最接近）。

边框：1px（`border`）= `1/displayScale` 以内的发丝线；iOS 取 `0.5pt` 在 @2x/@3x 下过细，**统一用 1pt**（与 Web 在 @2x 屏的 1 CSS px 观感一致）。颜色 `border`。

阴影（Tailwind v4 默认，颜色 `rgb(0 0 0 / α)`；dark 模式 shadcn 不改阴影，但在深色底几乎不可见，靠 border 分层）：

| token | CSS | SwiftUI（可多层叠加 `.shadow`） |
|---|---|---|
| shadow-xs | `0 1px 2px 0 /0.05` | (y1, r1 [blur/2], α.05) |
| shadow-sm | `0 1px 3px 0 /0.1, 0 1px 2px -1px /0.1` | (y1, r1.5, α.10) + (y1, r1, α.10) |
| shadow-md | `0 4px 6px -1px /0.1, 0 2px 4px -2px /0.1` | (y4, r3, α.10) + (y2, r2, α.10) |
| shadow-lg | `0 10px 15px -3px /0.1, 0 4px 6px -4px /0.1` | (y10, r7.5, α.10) + (y4, r3, α.10) |
| sonner toast | `0 4px 12px rgba(0,0,0,.1)` | (y4, r6, α.10) |

注：SwiftUI `.shadow(radius:)` 的 radius ≈ CSS blur 的一半；负 spread 用略小的 radius 近似。

焦点环（`focus-visible`）：`border-color: ring` + `box-shadow: 0 0 0 3px ring/50`（无效态换 destructive/20，dark /40）。Dialog/Sheet 关闭按钮则是 `ring-2 ring-ring ring-offset-2`。
iOS 映射：触摸屏没有 focus-visible，**仅在以下场景绘制环**：外接键盘/VoiceOver/Switch Control 焦点（`@FocusState` / `accessibilityFocused`）、TextField 聚焦、表单校验失败。实现：`.overlay(RoundedRectangle.stroke(ring, 1))` + 外层 3pt `ring.opacity(0.5)` 描边（`strokeBorder` 外扩，用 `.padding(-3)` 的 stroke 层）。

## 5. 字体与排版刻度

Geist，`font-synthesis-weight: none`，抗锯齿。Tailwind v4 文本刻度（size/line-height，pt）：

| 类 | size | line | 组件用例 |
|---|---|---|---|
| text-xs | 12 | 16 | Badge、Tooltip、Command 分组头、Select label、Button xs |
| text-[13px] | 13 | — | Sonner toast 正文（title 13/500，description 13/400 muted） |
| text-sm | 14 | 20 | Button、Tabs、Alert、Card description、Dialog description、菜单项、Input（≥md） |
| text-base | 16 | 24 | **Input/Textarea 在移动端**（防 iOS 缩放；md 以上才降到 14） |
| text-lg | 18 | 28 | Dialog title（`leading-none font-semibold`）、Empty title（medium, tracking-tight） |
| text-xl | 20 | 28 | 页面副标题 |
| text-2xl | 24 | 32 | Card 大标题 / 页面标题（`font-semibold tracking-tight`） |
| text-3xl | 30 | 36 | 空状态/主界面大字 |

字重：400 normal / 500 medium（Button、Tabs、Badge、Alert title、Label）/ 600 semibold（Card title、Dialog title）。`tracking-tight` = −0.025em → SwiftUI `.tracking(-0.025 * size)`；`tracking-widest` = 0.1em（Command shortcut）。

iOS 实现：`Font.custom("Geist-Regular", size:, relativeTo: .body)` 等，使字号随 Dynamic Type 缩放（见 §9）。刻度 → `relativeTo`：xs→.caption2/.caption、sm→.subheadline、base→.body、lg→.title3、xl→.title2、2xl→.title。

## 6. 间距尺度

Tailwind 4pt 网格：`1=4, 1.5=6, 2=8, 3=12, 4=16, 6=24, 8=32`。SwiftUI 取 `enum Space { s1=4, s1_5=6, s2=8, s3=12, s4=16, s6=24, s8=32 }`。页面水平边距 16（iOS 与 shadcn Alert/Sheet 的 `px-4` 一致），Card 内 24。

## 7. 组件解剖与变体 → SwiftUI 映射

下列尺寸来自 registry 源码类名（pt = CSS px）。命名约定：SwiftUI 侧提供 `Sh` 前缀的视图/修饰器（`ShButton`、`ShInput`…），放在独立 `HiUI` 包。

### Button（`h-9 px-4 py-2 text-sm font-medium rounded-md gap-2`，图标 16）
| size | 高 | 水平 padding | 其它 |
|---|---|---|---|
| xs | 24 | 8 (图标 6) | text-xs，图标 12，gap 4 |
| sm | 32 | 12 (图标 10) | gap 6 |
| default | **36** | 16 (图标 12) | |
| lg | 40 | 24 (图标 16) | |
| icon / icon-xs / icon-sm / icon-lg | 36 / 24 / 32 / 40 方形 | — | |

变体：
| variant | 背景 | 前景 | 边框/阴影 | pressed |
|---|---|---|---|---|
| default | primary | primary-foreground | — | bg/90 |
| destructive | destructive (dark: /60) | white | — | /90 |
| outline | background (dark: input/30) | foreground | 1pt border（dark: input）+ shadow-xs | bg accent, fg accent-foreground (dark accent/50) |
| secondary | secondary | secondary-foreground | — | /80 |
| ghost | clear | foreground | — | accent (dark accent/50) |
| link | clear | primary | underline offset 4 | underline |

disabled：整体 opacity 0.5、禁交互。SwiftUI：自定义 `ButtonStyle`（`ShButtonStyle(variant:size:)`），`configuration.isPressed` 驱动 pressed 色；最小点击热区**保持 ≥44×44**（视觉 36 高，用 `.contentShape` + 垂直 padding 扩展，见 §9）。

### Input / Textarea
Input：高 36，`px-3 py-1`，圆角 8，边框 `input` 1pt，`shadow-xs`，字号 **16**（移动端），dark 底 `input/30`，placeholder `muted-foreground`，选区 `primary` 底 + `primary-foreground` 字。聚焦：边框 `ring` + 3pt `ring/50`。无效：`destructive` 边框 + `destructive/20` 环。Textarea：`min-h 64`，`px-3 py-2`，其余同 Input。SwiftUI：`TextField` + `.textFieldStyle(ShInputStyle())`，聚焦用 `@FocusState`。

### Label：14/500，`gap-2`，disabled 0.5。
### Badge
`rounded-full px-2 py-0.5 text-xs font-medium gap-1`，图标 12，1pt 透明边框。变体：default(primary)、secondary、destructive(white 字，dark /60)、outline(border + foreground)、ghost、link。高度约 22（12 行高 16 + 2×2 + 边框 2）。

### Card
`rounded-xl(14) border bg-card py-6 gap-6 shadow-sm`；Header `px-6 gap-2`（带 action 则两列）；Title `leading-none font-semibold`（16/600）；Description `text-sm muted-foreground`；Content `px-6`；Footer `px-6 flex items-center`。SwiftUI：`ShCard { ShCardHeader{…} ShCardContent{…} }`，容器 `VStack(spacing: 24).padding(.vertical, 24)` + `.background(card)` + 描边 + `shadow-sm`。

### Switch
轨道 **32×18.4**（`h-[1.15rem] w-8`），sm：24×14；圆形 thumb 16（sm 12），thumb 位移 `calc(100% − 2px)`，轨道 1px 透明边框；checked=primary，unchecked=input（dark: input/80）；thumb light=background，dark：checked→primary-foreground / unchecked→foreground；`shadow-xs`；过渡 `transition-all`（150ms）。SwiftUI：自绘 `ShSwitch`（不用系统 `Toggle` 外观），**但保留 `Toggle` 语义/无障碍**（`.toggleStyle(ShSwitchStyle())` 即可）。

### Tabs
List：`h-9 rounded-lg(10) p-[3px] bg-muted`，文字 muted-foreground；Trigger：`rounded-md(8) px-2 py-1 text-sm font-medium gap-1.5`，未选中 `foreground/60`，选中：`bg-background text-foreground shadow-sm`（dark：`bg-input/30` + `border input`）；`variant=line`：无底、选中项下 2pt `foreground` 下划线（距底 −5）。Content `flex-1`。SwiftUI：`ShTabs` 用 `matchedGeometryEffect` 做选中滑块（对应 transitions.dev 的 tab/segmented 过渡）。

### Dialog（居中模态）
遮罩 black/50；内容 `max-w calc(100%−2rem)`，sm 以上 max 512，`rounded-lg(10) border bg-background p-6 gap-4 shadow-lg`，动画 200ms fade + zoom-95→100。Header `flex-col gap-2 text-center sm:text-left`；Footer `flex-col-reverse gap-2 sm:flex-row sm:justify-end`；Title 18/600；Description 14 muted；关闭 X：右上 16/16，`opacity .7`，16pt 图标。AlertDialog 结构相同，无 X，Cancel=outline、Action=default/destructive。SwiftUI：`.sheet`/`.fullScreenCover` 不合适 → 自定义 overlay `ShDialog`（`ZStack` + 遮罩 + `transition(.opacity.combined(with: .scale(0.95)))`），确认类优先用 `ShAlertDialog`。

### Sheet / Drawer（底部）
Sheet：`bg-background shadow-lg border`，侧边 `w-3/4 max-w 384`，bottom 为 `inset-x-0 h-auto border-t`；open 500ms / close 300ms ease-in-out；`Header/Footer` `p-4 gap`。Drawer(vaul)：bottom `rounded-t-lg(10) border-t max-h-80vh`，**抓手 100×8、rounded-full、bg-muted、mt-4**；Header `p-4 gap-0.5 text-center`。SwiftUI：底部 Drawer 用原生 `.sheet` + `.presentationDetents([.medium,.large])` + `.presentationDragIndicator(.hidden)` + `.presentationCornerRadius(10)`，**内部自绘 100×8 抓手**与 shadcn token（保留系统手势/物理）。

### Sonner Toast
宽 356，`padding 16`，`1px border`、radius `var(--radius)=10`、bg `popover`、text `popover-foreground`、border `border`，字号 **13**，item gap 14（叠放堆栈），阴影 `0 4px 12px /0.1`；位置默认 bottom-right，**移动端居中、左右 offset 16**；图标 16（success/info/warning/error/loading，Lucide：circle-check / info / triangle-alert / octagon-x / loader-circle）。过渡 `transform .4s, opacity .4s`，滑动手势关闭。SwiftUI：`ShToaster`（顶层 overlay 队列），位置顶部安全区下（避开 Dynamic Island）或底部输入坞上方，由 UI 规范再定。

### Skeleton
`bg-accent rounded-md animate-pulse`（Tailwind pulse：2s cubic-bezier(.4,0,.6,1) infinite，opacity 1 → .5 → 1）。SwiftUI：`ShSkeleton` + 循环 `.easeInOut(duration:1)` autoreverse；`accessibilityReduceMotion` 时静态。

### Separator
1pt，`bg-border`；水平 `h-px w-full`，垂直 `w-px h-full`。

### Command
容器 `rounded-md bg-popover`；输入行 `h-9 border-b px-3 gap-2`，输入 `h-10 text-sm`，图标 16 `opacity-50`；List `max-h-300`；Group `p-1`，标题 `px-2 py-1.5 text-xs/500 muted-foreground`；Item `rounded-sm(6) px-2 py-1.5 text-sm gap-2`，选中 `bg-accent text-accent-foreground`，图标 16 muted；Shortcut `ml-auto text-xs tracking-widest muted`。SwiftUI：`ShCommand`（搜索 + 列表），用于 Memory 搜索。

### Avatar
`size-8 (32) rounded-full`，lg 40 / sm 24；Fallback `bg-muted text-sm muted-foreground`（sm 为 12）；Badge 角标 `bg-primary ring-2 ring-background`；Group 叠放 `-space-x-2` + `ring-2 ring-background`。

### Alert
`rounded-lg(10) border px-4 py-3 text-sm`，图标 16 列 + 12 间距、图标下移 2pt；Title `font-medium tracking-tight line-clamp-1`；Description `text-sm muted-foreground`；default：`bg-card`；destructive：`text-destructive`，描述 `destructive/90`。

### Tooltip
`rounded-md(8) bg-foreground text-background px-3 py-1.5 text-xs`，箭头 10×10 旋转 45° 圆角 2。**iOS 无 hover**：长按/辅助功能提示（`accessibilityHint`）为主；需要时在图标按钮长按弹出 `ShTooltip`。

### 其它速查
Checkbox：16×16，圆角 4，边框 input，checked=primary 底 + primary-foreground 勾；dark 底 input/30。Progress：高 8，`rounded-full`，轨道 primary/20，填充 primary。Spinner：16，`animate-spin`（1s linear）。Select：trigger 同 Input（h-9，sm 为 h-8）；content `rounded-md border bg-popover shadow-md`，item `rounded-sm py-1.5 pl-2 pr-8 text-sm`，选中勾右侧 14。Popover/DropdownMenu：同 Select 面板，宽 288（popover）。Empty：`border-dashed rounded-lg p-6 gap-6 text-center`，title 18/500 tracking-tight，desc `text-sm/relaxed muted`。Item（列表行）：`gap-4 p-4`（sm：`gap-2.5 px-4 py-3`），变体 default/outline/muted(`muted/50`)，Media icon：32 方、`rounded-sm border bg-muted`，image：40。

## 8. 品牌映射（中性基底 + 克制的红）

品牌红取自官方 SVG：`#EE342E`（主）/ `#ED2D28` / `#E93024`；PNG 笑脸 logo 的红估计 ≈ `#E0261F`（**未做像素取样，当前环境无 PIL；落地时取 logo 实际像素并校准**）。

| 令牌 | light | dark | 用途 |
|---|---|---|---|
| `brand` | #E0261F（暂定，或 SVG #EE342E） | #F0443E（提亮，保证在 #0A0A0A 上对比 ≥ 4.5:1） | **仅**：笑脸 logo、录音/聆听中指示（脉冲点/波形）、未读圆点 |
| `brand-foreground` | #FFFFFF | #FFFFFF | brand 底上的文字/图标 |

建议与理由：
1. **不替换 `primary`**。shadcn 的辨识度来自黑白主按钮；把主按钮染红会让整个 app 变成"红色按钮 app"，且与 destructive 混淆。
2. **红只表示"此刻正在发生"**（录音中、正在聆听）与品牌身份。这与 iOS 系统录音红点的心智一致，且全 app 红色面积极小，应对"克制"要求。
3. **destructive 与 brand 刻意分离**：destructive 沿用 shadcn `#E7000B`/`#FF6467`（偏纯红、更饱和），仅用于删除/清除。两者色相相近，所以**同屏不并存**：录音中的屏幕上不出现 destructive 按钮；删除确认走 AlertDialog。
4. 无障碍：#E0261F 在白底对比约 4.6:1，可作小字；dark 版提亮。红色状态必须配**形状/动效/文字**冗余（录音点 + "聆听中"），不单靠颜色。
5. Logo：笑脸 PNG 用于 App 内品牌位（启动/空状态/设置页），Agent Network 字标用于设置 → 关于；dark 下字标需反白变体（SVG 内 #000 → foreground）。
6. chart 色：shadcn neutral 的 chart-1..5 是灰阶（#D4D4D4…#262626），Activity 统计图直接用灰阶，仅"当前/最高"一项用 brand，保持克制。

## 9. 必须保留的 iOS 原生行为（不为像素还原牺牲）

| 项 | 做法 |
|---|---|
| Dynamic Type | 所有文字走 `Font.custom(_, size:, relativeTo:)` 或 `@ScaledMetric`；Button/Input 高度用 `@ScaledMetric(relativeTo: .body)` 缩放（36 → 随字号增长）；AX 档位（accessibility sizes）下横排改竖排（`ViewThatFits`） |
| 点击热区 | 视觉 24/32/36 的控件，热区一律扩到 **≥44×44**（`contentShape` + `frame(minHeight:44)` 内部 padding） |
| 安全区 | 背景 `ignoresSafeArea`，内容与 toast/抓手遵守 `safeAreaInset`；底部输入坞用 `.safeAreaInset(edge: .bottom)` |
| 触感 | Button 主操作 `.sensoryFeedback(.impact(weight:.light))`；Switch/Tab 切换 `.selection`；录音开始/结束 `.impact(.medium)`；toast success `.success`、error `.error`；纯装饰动画不加触感 |
| 系统手势 | 保留 sheet 下拉关闭、侧滑返回、`NavigationStack`；Drawer 用原生 presentation |
| 减弱动效 | `accessibilityReduceMotion`：Skeleton 脉冲、toast 位移、matchedGeometry 退化为淡入淡出/即时 |
| 深浅色 | 两套 token 通过 asset catalog 命名颜色（Any/Dark）或 `Color(light:dark:)` 提供，**禁止硬编码**；`UIUserInterfaceStyle` 不锁定 |
| 对比度/增强对比 | `colorSchemeContrast == .increased` 时 border 加深（light → neutral-400 #A1A1A1，dark 白 20%） |
| 无障碍语义 | 自绘控件补 `accessibilityLabel/Value/Traits`（Switch=.isToggle 语义用 `Toggle`，Tabs=`.isSelected`）；Dialog 用 `accessibilityAddTraits(.isModal)` |
| 键盘 | Input 16pt 避免 iOS 缩放；`submitLabel`、`scrollDismissesKeyboard(.interactively)` |
| 触摸替代 hover | hover 态 → pressed 态；focus-visible → 键盘/辅助焦点 |
| 中文排版 | Geist 无 CJK 字形，回退 PingFang SC；中文行高比 Latin 提升约 +2pt（正文 line 24 → 26） |

## 10. 落地建议（给实现者）

1. 新建 `HiUI`（Swift package 或 App 内 group）：`Tokens.swift`（颜色/半径/间距/阴影/字体）、`Components/Sh*.swift`；颜色以 asset catalog 命名颜色承载（Any/Dark）。
2. token 名一一对应 shadcn（`background/foreground/card/popover/primary/secondary/muted/accent/destructive/border/input/ring`）+ `brand`，不自造同义词。
3. 先做：Button、Input/Textarea、Card、Badge、Switch、Tabs、Separator、Skeleton、Toast、Drawer、Command、Avatar、Alert；Tooltip/Dialog 次之。
4. 动效参数取自 transitions.dev 的**免费**条目（参见同目录授权说明），Lucide 图标经 morphicons 变形；组件内部不使用 emoji、不使用 SF Symbols 作可见图标。
5. 字体：捆绑 Geist（Regular/Medium/SemiBold）+ Geist Mono，`UIAppFonts` 注册；OFL 声明加入 `THIRD-PARTY-NOTICES.md`。
