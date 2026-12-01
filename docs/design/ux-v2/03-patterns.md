# 03 交互模式研究(Interaction Patterns)

> 范围:为 ANet Hi 的 Capture / Recall / Command 三条主线挑选可借鉴的移动端交互模式。
> 方法说明:本文基于对各产品公开行为、官方文档与发布说明的已有知识整理,未做实机逐一复测;"来源"一节列出可核对的官方出处,具体版本行为落地前应在对应 App 上复核。本文不含代码改动。

## 0. 总纲:七条判断

1. **一个主动作,常驻、拇指可达**。Capture 是 Hi 的第一性动作,应是底部中央的单一主控件(按住说话 / 点按开始),而不是菜单里的一项。
2. **捕获即完成,整理后置**。Apple Journal、Drafts、Things Quick Entry 的共同点:先落地,再分类。Hi 不要求捕获时选择标签、类型、目标。
3. **回忆是"对话 + 时间线"双入口**,而非搜索框。Ask 是时间线的一个视图,不是另一个 App。
4. **Agent 任务 = 收件箱(Inbox)+ 状态,不是聊天**。需要人处理的(审批、澄清、完成待看)进收件箱;运行中的进 Live Activity;其余静默。
5. **审批是一等公民**:一屏一决策,风险一眼可见,主按钮永远是"安全"那一侧。
6. **系统表面承担低侵入**:Control Center 控件、Lock Screen 控件、Back Tap、Share、App Intents 比 App 内按钮更重要。
7. **Liquid Glass 只给系统层,shadcn 管内容层**(见第 9 节)。

---

## 1. 语音优先捕获

| 产品 / 模式 | 具体模式 | 借鉴 | 避免 |
|---|---|---|---|
| **ChatGPT iOS 语音** | 全屏语音态,中央动态光球(状态:聆听/思考/说话),底部仅"静音 / 结束"两键;可打断 | 状态用**单一形体的形变**表达,而非多组件切换;打断(barge-in)直接生效 | 全屏接管且不可后台化;Hi 的捕获不需要对话式回合 |
| **Otter / Granola mobile** | 录音页:大计时器 + 实时波形 + 实时转写滚动;Granola 强调"你只记要点,我补全" | 实时转写作为**可信度反馈**(用户看见它在听);停止后立即进入"摘要中"而不是空白等待 | Otter 的广告/升级条打断录音;转写与波形同时占满屏导致拥挤 |
| **Limitless / Rewind(含 Pendant 配套)** | 被动持续捕获,App 只做回看与问答;时间线按"对话/天"分组 | "我们替用户做捕获"的哲学与 Hi 完全一致;每天自动成段 | 常开式录音的**隐私焦虑**:必须有明确的"正在录"指示与一键暂停;Hi 不做常开 |
| **Plaud** | 硬件一键录 + App 内"转写→模板摘要";按录音类型选模板 | 摘要模板按场景自动选,用户可改但不必选 | 要求用户先选模板再录;Hi 应事后推断 |
| **Apple Journal** | "+"进入建议卡片(照片、地点、活动);写作页简洁 | **建议式捕获**:系统已有的上下文(刚拍的截图)主动作为候选呈现 | 建议过多变成信息流;一次最多 1–3 条 |
| **Apple Voice Memos / 语音备忘录** | 红色录音键,录制中波形 + 计时;Lock Screen/Action Button 可直接启动 | 红点 = 正在录的行业共识,与 Hi "品牌红只用于直播录制"一致 | 录制后需手动命名;Hi 自动命名 |
| **Drafts** | 打开即是**光标在文本框里**的空白页;所有动作在之后 | "打开即捕获":冷启动 → 直接可输入/可录,不经过首页导航 | 动作列表过于强大,新手压力大 |
| **Things 3 Quick Entry** | 全局快捷入口,一行输入,默认进 Inbox | **Inbox 默认落点**;一行即可 | 引导用户在录入时选 When/Project |
| **Bear** | 极简编辑器 + 底部格式条;键盘上方工具条随上下文变化 | 键盘上方的**窄工具条**承载次要动作(附件/粘贴),不占主视区 | 大量隐形手势(需教学) |

**对 Hi 的映射(shadcn 克制版)**
- 主控件:底部中央一枚 `Button`(size lg, 圆形, default 变体=近黑/近白),**按住=录音、轻点=展开 Composer**;录音态仅此控件变为 destructive 红(唯一允许的品牌红场景),并用 transitions.dev 的 morph(麦克风图标 → 停止方块,Lucide `mic` → `square`)。
- 录音中:单行实时转写 + 细线波形 + 计时,使用 `text-muted-foreground`,不用卡片、不用渐变。
- **上滑锁定 / 左滑取消**(WeChat、WhatsApp 语音消息的成熟模式):按住过程中显示"松开发送 · 上滑锁定 · 左滑取消",图标 Lucide `lock` / `trash-2`;触感见第 8 节。
- 冷启动默认**聚焦 Composer 或直接待录**(Drafts 模式),可在设置中二选一;不要启动页。

## 2. Show & Tell(屏幕录制 + 旁白)与截图/照片

| 参考 | 模式 | 借鉴 | 避免 |
|---|---|---|---|
| iOS 系统 **屏幕录制** | Control Center 按钮 → 3 秒倒计时 → 状态栏红色胶囊;长按可选 App 与麦克风 | 倒计时给用户**准备时间**;红色状态指示系统已提供,Hi 不重复造 | 需要用户去控制中心找;Hi 提供自己的 Control(见第 7 节) |
| **ScreenCaptureKit picker**(系统选择器) | 系统级授权界面,按次授权 | 直接使用,不自制选择 UI | 缓存授权假设 |
| iOS **截图后缩略图** | 截图后左下角缩略图,可标注 | Hi 的"照片库截图摄取":截图后以 **Toast/Sonner 式** 小条"已存入记忆 · 撤销"(5 秒),而非弹窗询问 | 询问"要保存吗?"——违背低侵入 |
| **Loom mobile** | 录制 → 即时生成分享链接 | 停止即得结果的"零后处理"感 | 要求登录/分享流程 |

映射:Show & Tell 流程 = Control Center 控件/Back Tap → 系统 picker → 倒计时 → Live Activity(锁屏)显示"录制中 00:42 · 停止" → 停止后一个 Toast"已保存 · 正在整理",后台完成 OCR + 转写 + 脱敏,不阻塞用户。

## 3. 记忆 / 回忆 UI

| 产品 | 模式 | 借鉴 | 避免 |
|---|---|---|---|
| **Rewind(Mac)/ Limitless** | 时间轴拖拽回看 + "Ask Rewind" | 时间线 + 问答并存;**来源可点**(回答下方显示引用的记忆) | 全量回放的信息过载 |
| **Mem / Reflect** | 自动反向链接、"相关笔记"、对话式检索;Reflect 有日记式每日笔记页 | **每日页(Today)**作为时间线锚点;相关项以 `Badge`/次要行显示 | 要求用户建立链接/文件夹 |
| **Apple Photos 回忆 / Journal 回顾** | 自动策展、全屏卡片、"此日" | 一天/一周的**自动摘要卡**(每日一张,可忽略) | 视频式炫目自动播放(与 shadcn 克制冲突) |
| **Raycast / 命令面板(移动端:Spotlight、Arc Search、Things 搜索)** | 一个输入框,结果即时分组;↵ 执行 | Recall 与 Command 共用**一个输入入口**:输入后同时给出 "在记忆中找 / 问 Ask / 派给 Agent" 三个意图建议(类似 Raycast 的 "Search / Ask AI / Run")| 一上来让用户选模式;意图推断要有默认且可一键改 |
| **Notion/Linear 移动搜索** | 最近访问 + 过滤 chip | 空输入时展示"最近 + 建议",不显示空白 | 过滤器堆叠 |

映射:
- 时间线用 shadcn 风格 **列表行**(`border-b`、`text-sm`、元信息 `text-xs muted`),按日分组,sticky 日期头;左侧小图标(Lucide:`mic`、`image`、`video`、`clipboard`、`share-2`)区分来源,**不做彩色**。
- Ask 回答:流式文字 + 底部"引用 N 条记忆"折叠行(`Collapsible`),点开为引用列表;**脱敏占位符**以 `Badge`(outline)呈现 `[人名-1]`,点按本地还原(长按显示"仅本机")。
- 记忆详情:原始内容在上,"我们为你整理的"(摘要/OCR/转写)在下,编辑能力隐藏在 `...` 菜单。

## 4. Agent 任务追踪与审批

| 产品 | 模式 | 借鉴 | 避免 |
|---|---|---|---|
| **ChatGPT Agent / Operator** | 任务运行中显示"在做什么"的步骤流;遇到登录/支付**暂停并请用户接管/确认**;可随时打断 | **暂停点 = 审批点**;步骤流为"一行一动作+状态点",而非日志墙 | 把整个浏览器画面塞手机小屏 |
| **Devin / Cursor mobile / Claude app(Code/Agents)** | 会话列表带状态(运行/待你/完成);进入后看计划、改动摘要、"批准/要求修改" | 列表第一眼回答"谁在等我";**计划先于执行**的批准 | 手机上审阅大 diff;应给"摘要 + 风险点",原文可展开 |
| **GitHub Mobile 审查** | 通知 → PR → "Approve / Request changes / Comment" 三态 + 文件逐个翻阅;Inbox 有 Done/Save | **三选一的决策栏**;Inbox 的"完成即消失"+ 撤销 | 逐行评论在手机上很重 |
| **Linear mobile** | Inbox:左滑完成、右滑稍后;状态图标语言统一(圆环填充度) | **状态图标的统一语义**(圆环=进度);滑动手势做 triage | 过多自定义视图 |
| **Perplexity Tasks / ChatGPT Tasks** | 计划任务+结果通知;结果落入列表 | 结果作为一条记忆/收件项回流,可"再次运行" | 通知轰炸 |

**审批界面规范(核心)**
- 一次**一个决策**:全屏 `Sheet`(底部,可 detent .medium/.large)。结构:Agent 名 + 要做什么(一句话,动词开头)→ 影响范围(涉及的文件/账号/金额,`Badge` outline)→ 风险等级(T0–T3 对应的小标记,仅文字+图标,不使用红绿大色块)→ 底部两按钮。
- 按钮:**左"拒绝"(outline)/ 右"批准"(default)**,批准需要**在高风险时二次确认**(长按 0.6s 填充进度,而非弹第二个对话框)。"批准一次 / 本任务内都批准(升 T2)"用 `DropdownMenu` 从批准键的 chevron 展开。
- 避免"滑动批准"——误触风险高于价值。
- 状态语言(全应用统一,Lucide):`circle-dashed` 排队、`loader` 运行(旋转)、`hand`/`circle-help` 等你、`check` 完成、`x` 失败。颜色只用 foreground/muted,**未读点用品牌红**。

## 5. 收件箱 / 分流(Inbox & Triage)

- **Things Inbox / Linear Inbox / GitHub Inbox / Superhuman**:共同模式 = 一个线性队列 + 一个"处理完"的终点状态。
- 借鉴:**Inbox Zero 空状态**(见第 10 节)、**左滑=完成、右滑=稍后**(仅限收件项,时间线不加手势)、撤销 Toast。
- 避免:Superhuman 式的键盘速度导向(手机无意义);红色数字角标轰炸(Hi 只用小红点)。
- Hi 的收件项类型仅四种:**待审批**、**需澄清**、**已完成待看**、**新捕获待确认(仅当置信度低)**。其余不进入。

## 6. 输入器(Composer)模式

| 产品 | 模式 | 借鉴 | 避免 |
|---|---|---|---|
| **ChatGPT iOS** | 输入条:`+`(附件菜单)、文本、右侧麦克风/发送(随内容形变);按住麦克风=听写;输入有内容时右侧变发送键 | **右侧单键形变**(mic → arrow-up),morphicons 的典型用例;`+` 菜单承载 相机/照片/文件/粘贴 | 多个并排小图标挤满一行 |
| **Perplexity** | 输入框下方"焦点/模式"chip;结果带来源脚注 | 来源脚注 → Hi 的"引用记忆" | 模式 chip 太多 |
| **Arc Search** | 一个地址栏同时是搜索与问答;"Browse for me" 作为明确动词按钮 | **动词按钮**表达意图:Hi 的"问 Ask / 派 Task"两个次级按钮(Segmented/Toggle),默认由内容推断 | 魔法过度,用户不知道会发生什么——结果前必须展示"将会:xxx" |
| **iMessage / WhatsApp** | 按住麦克风录语音,上滑锁定,左滑取消;粘贴时出现预览 | 同第 1 节;**粘贴检测**:剪贴板有新内容时在输入条上方出现 `粘贴 "…"` 小条(iOS 16+ 需用户允许,使用 PasteButton,无弹窗) | 自动读取剪贴板(会触发系统粘贴提示) |
| **Bear 键盘上方工具条** | 次要动作贴键盘 | 附件/Agent 选择放在键盘工具条 | — |

映射:Composer = `Textarea`(自适应 1–6 行)+ 左 `+`(ghost icon button)+ 右单键(mic/send 形变)+ 上方可选的**附件缩略条**(横向,每个可 `x` 删除)和**路由提示行**(例如"将交给 研究助手 · T1 每次询问",点按可改)。路由提示是 Hi 的 Command 入口,默认隐藏,仅在检测到命令意图或用户选择了 Agent 时出现。

## 7. 系统表面:Lock Screen / Control Center / Live Activity

**Live Activity(iPhone 13 Pro Max 无灵动岛,只有锁屏与 StandBy/通知中心)**
- 官方 HIG 要点:用于**有明确起止、时间敏感**的事件;避免展示敏感信息;不做广告;内容更新要少而有意义;不要在 Live Activity 里放需要复杂交互的 UI。
- Hi 的三种 Live Activity:(a) **录制中**(计时 + 停止按钮 `Button(intent:)`);(b) **Agent 任务运行中**(Agent 名 + 当前一步 + 进度环);(c) **等待审批**(摘要 + "查看" 深链;iOS 17+ 可用 App Intent 按钮,但**高风险审批不允许直接在锁屏批准**,必须解锁进入 App)。
- 因为无灵动岛,**锁屏形态是唯一形态**:一行标题、一行副文、右侧单一状态/按钮;背景用系统默认材质,不自绘大色块。录制态左侧小红点(唯一品牌红)。
- 避免:频繁刷新(受预算限制)、动画循环耗电、把日志流放进去。

**Control Center / Lock Screen 控件(iOS 18+ ControlWidget)**
- 提供 3 个控件:**录一段**(切换:开始/停止,`ControlWidgetToggle`)、**Show & Tell**(按钮,打开 App 到 picker)、**快速文字**(按钮,打开 App 到 Composer)。无 Action Button,所以这三个就是"硬件级入口"。
- 控件图标只能用 SF Symbols 或 App 内自定义 symbol:**需要提供自定义 symbol(从 Lucide SVG 转成 SF Symbol 模板)**,不使用系统 SF Symbol——这是"UI 内不用 SF Symbols"在系统表面上唯一需要的折中点,应记录为设计决策,如果自定义 symbol 导入失败才回退。
- **Back Tap**(辅助功能 → 触控 → 轻点背面):通过 App Intent 暴露"开始录一段",在引导中**给出一键跳转教程卡**(无法代为设置)。
- **Siri / Shortcuts**:App Intents 暴露"记住这个"、"问 Hi"、"派任务";短语中英各一套。
- **Widgets**:一个小号(最近一条 + 录音键)与一个中号(今日 + 待审批数)。不做大号。

## 8. 触感(Haptics)

原则:触感 = 状态确认,不是装饰。每个触感必须对应一个**不可见的状态变化**。

| 事件 | 触感 |
|---|---|
| 按下开始录音 | `.impact(.medium)` 一次 |
| 上滑锁定成立 | `.impact(.light)`(`UIImpactFeedbackGenerator`/`.sensoryFeedback(.impact)`) |
| 松手发送/保存成功 | `.success` notification |
| 取消/删除 | `.warning` 轻 |
| 审批长按进度完成 | 进度中 `.selection` 渐密 → 完成 `.success`(Apple Wallet/Pay 的确认感) |
| 失败/权限拒绝 | `.error`,每次操作最多一次 |
| 列表左滑越过阈值 | `.selection` |
| 切换 Segmented/Tab | **不加**(系统已有) |

SwiftUI 使用 `.sensoryFeedback(...)`(iOS 17+)。尊重"系统触感"开关;不要连续触发。避免:滚动时触感、每个按钮都震。

## 9. iOS 26/27 Liquid Glass 与 shadcn 共存

- Liquid Glass(iOS 26)是系统导航层材质:标签栏、工具栏、Sheet 背景、控件。iOS 26 标准组件**自动**获得,自定义内容不应整页铺玻璃(Apple HIG:glass 用于"浮在内容之上的功能层",不用于内容层)。
- 共存策略 **"内容 shadcn,浮层 glass"**:
  - 内容层(时间线、详情、设置、卡片、按钮、输入框、Badge):严格 shadcn 中性色、1px 边框、`radius`、无阴影或极轻阴影——**不用 glass**。
  - 浮层(底部主控件条、Tab、Sheet、Toolbar):允许系统 glass 材质**作为背景**,但其中图标/文字使用 shadcn 配色(foreground)与 Lucide 图标。
  - **不要**自己模拟 glass(模糊 + 高光描边),易与系统层重复且在 iOS 27 变化时破裂;要么用系统 `glassEffect` 要么用纯 shadcn 表面。
  - 底部主控件:推荐 **纯 shadcn 实心按钮悬浮 + 系统 Tab/Toolbar 的 glass**,避免"玻璃 + 实心"争夺注意力。
- 回退:`#available(iOS 26)` 之外无需(最低 iOS 26),但**提供"降低透明度"辅助功能**时 glass 自动退化,需验证 shadcn 表面对比度不依赖背景。
- 与 shadcn 冲突点处理:Liquid Glass 的大圆角与"流体形变"和 shadcn 的 `radius-md` 不一致——**控件圆角遵循 shadcn,系统栏圆角遵循系统**,不强行统一。
- 动效:transitions.dev 处理 App 内转场;系统导航转场与 glass 形变不覆盖。尊重"减弱动态效果"(Reduce Motion → 交叉淡入)。

## 10. 空状态与引导

**空状态**(参考:Things "Inbox 清空"、Linear "All caught up"、Apple Journal 首页、shadcn `Empty`):
- 结构:Lucide 图标(32pt, muted)+ 一句标题 + 一句说明 + 至多一个主按钮。无插画、无 emoji。
- 文案(zh / en):
  - 时间线为空:"还没有记忆" / "No memories yet" — "按住下方按钮说一句话,或从任意 App 分享过来。" / "Hold the button below and say something, or share from any app."
  - 收件箱清空:"都处理完了" / "All caught up" — "Agent 有事会在这里叫你。" / "Your agents will tell you here when they need you."
  - Ask 空:不显示空白,给 3 条**基于已有记忆**的建议问题;无记忆时建议"先记一点东西"。
  - Agent 未配对:"尚未连接 ANet" / "Not connected to ANet" — "配对后,可以把任务交给你自己的 Agent。" / "Pair to hand tasks to your own agents." — 按钮"了解如何配对 / How pairing works"(功能未实现时置灰并标注"即将推出 / Coming soon")。
- 空状态**教学一个动作**,而不是介绍功能。

**权限预热(Permission priming)**
- 参考:Apple HIG "Requesting permission"、Halide/Cal AI/Duolingo 的情境化请求。原则:**在用户第一次需要时请求**,请求前一屏说明"为什么 + 数据留在哪里";拒绝后给"去设置"路径而不是反复弹。
- 顺序(中英文案同时给出):
  1. **麦克风 + 语音识别**:首次按住录音时。预热:"Hi 在手机上转写你的话,录音不会上传。" / "Hi transcribes on your phone. Audio is never uploaded."
  2. **照片(仅截图)**:用户在设置打开"自动收录截图"时,使用**有限访问**(Limited Library)优先;预热强调"只读取截图,可随时关闭"。
  3. **通知**:首次发起 Agent 任务**之后**才请求(此时价值明确),文案"任务需要你批准时通知你 / Notify you when a task needs your approval"。
  4. **屏幕录制**:系统 picker 自带授权,不做预热屏。
  5. **相机**:首次点相机时。
- 引导总长 ≤ 3 屏:(1)Hi 是什么 + 数据只在手机上;(2)演示一次"按住说话"并**真的录一条**(有成就感的第一条记忆);(3)添加控制中心控件/Back Tap 提示(可跳过)。不在引导里一次性要所有权限。
- 避免:启动即弹 4 个系统权限框(转化率差且违背"低侵入")。

## 11. 汇总:直接可落地的设计规则

1. 底部中央单一主控件;按住录/点按输入;录制中变红并形变图标。
2. 冷启动即可输入;无首页导航层级。
3. 时间线为主视图,Ask 与搜索统一为"一个输入框 + 意图建议"。
4. 收件箱只收四类需要人的事;左滑完成/右滑稍后;撤销 Toast。
5. 审批 = 底部 Sheet 一次一决策;高风险长按确认;锁屏不得直接批准高风险。
6. 状态图标全局统一(Lucide 圆环语义),品牌红仅:logo、录制、未读点。
7. Live Activity 三种(录制 / 运行 / 待审批),锁屏单形态。
8. Control Center 三控件 + Back Tap + App Intents;自定义 symbol 导出自 Lucide。
9. 触感表见第 8 节;每个触感对应一个状态变化。
10. glass 仅系统浮层,内容层纯 shadcn;不自制玻璃。
11. 空状态教一个动作;权限在首次需要时预热。

## 12. 来源(可核对的官方 / 一手出处)

- Apple Human Interface Guidelines:Live Activities、Widgets、Controls、Haptics(Playing haptics)、Requesting permission、Liquid Glass / Materials、Launching、Onboarding — https://developer.apple.com/design/human-interface-guidelines/
- Apple Developer:ActivityKit、WidgetKit Controls(`ControlWidget`)、App Intents、`sensoryFeedback`、PasteButton、SpeechAnalyzer、ScreenCaptureKit picker、PHPicker Limited Library — https://developer.apple.com/documentation/
- WWDC 记录:WWDC24 "Extend your app's controls across the system";WWDC23 "Meet ActivityKit"/"Design dynamic Live Activities";WWDC25 "Meet Liquid Glass"、"Get to know the new design system"、"Bring on-device speech to your app with SpeechAnalyzer"。
- ChatGPT / OpenAI:ChatGPT iOS 语音模式与 Agent/Operator 发布说明、Tasks 帮助文档 — https://help.openai.com/ 、https://openai.com/index/introducing-operator/ 、https://openai.com/index/introducing-chatgpt-agent/
- Anthropic:Claude iOS App 及 Claude Code/Agents 移动端发布说明 — https://www.anthropic.com/news 、https://support.anthropic.com/
- Perplexity Tasks 帮助中心 — https://www.perplexity.ai/hub
- Granola — https://www.granola.ai ;Otter — https://otter.ai ;Plaud — https://www.plaud.ai ;Limitless — https://www.limitless.ai ;Rewind — https://www.rewind.ai
- Drafts 文档 — https://docs.getdrafts.com ;Things 3 Quick Entry — https://culturedcode.com/things/support/ ;Bear — https://bear.app/faq/
- Mem — https://mem.ai ;Reflect — https://reflect.app ;Raycast — https://www.raycast.com/manual
- Linear Mobile / Inbox — https://linear.app/docs/inbox ;GitHub Mobile — https://docs.github.com/en/get-started/using-github/github-mobile
- Apple Journal(iOS 17.2)— https://support.apple.com/guide/iphone/ (Journal)
- shadcn/ui(new-york-v4、Sonner、Empty、Sheet、Collapsible)— https://ui.shadcn.com ;Lucide — https://lucide.dev ;transitions.dev;morphicons

内部相关:`docs/design/visual/shadcn-swiftui-spec.md`、`motion-spec.md`、`morphicons-swift-port.md`、`docs/design/ANetHi-privacy.md`。
