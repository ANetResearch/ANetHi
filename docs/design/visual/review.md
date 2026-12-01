# 视觉与动效严格评审（2026-12-01）

范围：Packages/HiDesign、App、Extensions、Shared。对照 `shadcn-swiftui-spec.md`、`motion-spec.md`、`morphicons-swift-port.md` 与负责人的四条硬规则。

## 1. 检查结果

### (a) emoji 与 SF Symbols
- 全仓 Swift 源码扫描 Unicode emoji/图形符号：0 处。
- `systemName` / `Image(systemName:)`：App、Extensions、Packages 中 0 处。
- `systemImage*` 仅剩 `Shared/HiShared.swift` 的 4 处 `AppShortcut(systemImageName:)`。理由：App Shortcuts 磁贴只接受 SF Symbol 名，系统强制，无法换成自定义图标。已记为例外。
- Control Center / Widget 的 Label 用 Lucide 资源图（`Label(image:)`）。真机渲染未验证，回退方案是自定义 SF Symbol。

### (b) 组件与 shadcn 规格的偏差（已修）
| 组件 | 原实现 | 规格 | 处理 |
|---|---|---|---|
| Badge | rounded-md | rounded-full | 改 Capsule |
| Switch | 38x22，thumb 18 | 32x18.4，thumb 16 | 改规格值，44pt 热区由外层行高承担 |
| Input | 最小高 40 | 36 | 改 36；Textarea 72 改 64 |
| Button outline | 边框 `border` | 边框 `input` | 修正；dark 下 ghost/outline pressed 改 accent/50 |
| Sheet | 顶角 14 | 10（rounded-t-lg） | 修正 |
| Toast | 字号 14，阴影 lg | 13，`0 4 12 /.1` | 新增 `sm13` 字阶，阴影改 sonner 规格 |
| Tabs | 阴影 xs | shadow-sm | 修正 |
| 阴影渲染（缺陷） | 阴影加在整个视图上，文字也被投影发虚（Settings/Activity 卡片可见） | 阴影只属于底板 | Card、Button、Input、Dialog、Toast 的阴影移到背景形状上 |

仍保留的差异：Card 内边距 16（规格 24），为手机宽度取舍；Dialog 最宽 400（规格 512）。

### (c) 动效参数
- Toast：位移 24 改 16，加 scale 0.97；开 350ms、关 250ms。
- Dialog：开 250ms、关 150ms。
- Switch：thumb 曲线改 cubic-bezier(0.34,1.35,0.64,1)，350ms（原为通用弹簧）。
- Tabs：药丸改 smoothOut 250ms（原为 snappy 弹簧）。
- 错误抖动：改为 +6/-6/+4/0，段长 80/60/80/60ms，总 280ms（原为 5pt 正弦、400ms）。
- 成功对勾：描边 500ms、延迟 80ms。仍缺规格里的旋转、模糊和上浮。
- Reduce Motion：新增 `Motion.animate`（读 `UIAccessibility.isReduceMotionEnabled`）。Tabs、HiView 结果卡以及原先裸 `.animation` 的 Switch、Input 聚焦、Button 按下、列表计数，全部改走 `.motion` / `Motion.animate`。此前这些在减弱动效下仍有动画。
- 令牌命名：代码 `fast=0.15 / base=0.25`，规格表写 `quick=0.15 / fast=0.25`。数值一致，命名不同，保持不动。

### (d) MorphIcon 图库
- DEBUG 路由 `-HiRoute icons`（`-HiGalleryAll` 仅看全部图标，`-HiGalleryFlip` 触发实时变形）。代码在 `App/Sources/IconGallery.swift`。HiDesign 新增公开的 `MorphIconFrame` 用于定格帧。
- 73 个静态图标逐个目视，没有断路、缺笔或错位。
- 8 组变形在 0/.25/.5/.75/1 取帧：端点帧与目标图标一致。
- 中间帧：子路径数相同的组（plus 到 x、chevron、arrow-up 到 check/loader）干净。子路径数不同的组（mic 到 square、screen-share 到 square、copy 到 check、message-circle 到 sparkles）中间帧是缠绕的涂鸦感。原因是「细胞分裂」式配对，多出的子路径重复贴到同一目标。morphicons 原版同样如此，且持续约 300ms，在弹簧下肉眼可接受，但不够精致。
- 打断重入没有自动化验证。

### (e) 截图检查
浅色和深色各 7 张（Hi、Memory、Detail、Activity、Settings、Ask、图标库），在 `artifacts/visual/`。
- 修复：Ask 回答里的 `**粗体**` 原样显示，现按 Markdown 内联渲染。
- 修复：卡片内文字的发虚投影（见上）。
- 修复：侧滑返回。隐藏系统返回按钮后手势会失效，在 `ShScreen` 里补回了 `interactivePopGestureRecognizer`。
- 对比度、对齐、安全区没看到问题。键盘弹起时，Hi 页底部的「Network not paired yet」徽标紧贴键盘，仍然偏紧。

### (f) 构建
`scripts/mac.sh test` 通过（16 个测试），`build-sim` 和 `check-device` 均 BUILD SUCCEEDED。ShowAndTell 有一条 ScreenCaptureKit 的 `@preconcurrency` 警告，是旧问题。

## 2. 剩余缺口
1. 文案语言混用：分区标题和 Tab 用英文（Needs your attention、Auto、Remember），内容和空状态用中文（暂无）。需要负责人定一套文案策略。
2. Memory 列表到详情还没加 `navigationTransition(.zoom)`。
3. 成功对勾缺少旋转、模糊、上浮，错误抖动配套的 3 秒红边复位也没做。以上都没有真机或录屏验证，只改了参数。
4. MorphIcon 没做 Procrustes 对齐，不同子路径数的图标对中间帧不够干净。可以改成按包围盒面积配对，多余子路径做淡出收拢。
5. Control Center 自定义资源图标未在真机验证。
6. Card 内边距、Dialog 宽度按手机做了折中，与规格表不同。
7. 动效无法在静态截图里验证，需要录屏对照 web 版。
