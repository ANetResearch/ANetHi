# UX v4 / 03 - v3 现状审计（对照 2026-12-02 晚负责人反馈）

范围：只读审计，不改代码。依据：`docs/design/ux-v3/00-spec.md`、`20-contract.md`；截图 `artifacts/ux-v3/{me,polish,final,wp1,wp2,wp3}/*.png` 与 `device-home.png`；代码 `App/Sources/{Thread,Composer,Strip,Shell,Session}`、`Packages/HiDesign/.../Conversation/**`、`Packages/HiKit/**`。
截图引用写成 `目录/文件 (y≈像素)`，y 为 924x2000 显示图上的坐标（乘 1.39 得 1284x2778 原图）。

负责人反馈要点：(a) UX 丑；(b) 用户习惯右滑，菜单在左；(c) 历史不必全显，要分主次；(d) 参考日本交互大师、禅意极简，聚焦当前任务；(e) Ask 引用太丑；(f) 图表/表格 lieflat-charts，动效 transitions.dev，图标 morphicons 且禁 emoji，UI 全量 shadcn。

---

## 0. 一句话结论

v3 把"没有容器"当成了美学：全页只有字号 + 灰度 + 下划线。结果是 (1) 机器的确认语（`Kept.` 24pt）比用户自己的话（22pt、更浅）还大还黑，主次倒置；(2) 所有可点的东西都是 20pt 下划线文字，没有任何一个是真按钮；(3) 引用是 13pt 的 `[1] [2]`，没有任何信息；(4) 抽屉在右侧、只响应左滑，和用户习惯相反；(5) shadcn 组件库虽然已移植进 HiDesign，但便笺页、输入区、抽屉、标签页里 **一个都没用**，而且 `lint-containers.sh` 还在主动禁止它们。要做 v4，必须先拆掉这条 lint 和 v3 的"白名单容器"教条。

---

## 1. 为什么看起来"丑"（带截图证据）

### 1.1 主次倒置：机器说的比用户说的更重
- 字阶（`ConversationTypography.swift:59-74`）：`display 44`、`hero 34`、`heroM 28`、`hi 24 @ink .72`、`you 22 @ink .62`、`action 20 Medium`、`caption 13`。`hi`(24) 与 `you`(22) 只差 2pt，墨色差 .10。用户的原话（数据、重要的东西）反而是更小更浅的一方。
- `final/typical.en.light.png (y≈270)`：`Remind me to send Mia the quote` 22pt 灰；紧接着 `Kept.`(y≈403) 24pt 更黑，下面 `Kept the screenshot.`(y≈940) 同样 24pt。一页里 3 个"Kept"，信息量为零，却占了最大的字。
- 没有字重层级：全页只有 Regular，`action`/`cite` 用 Medium（`ConversationTypography.swift:69,71`）；没有 Semibold。层级只靠字号 + 8 档灰度（.72/.62/.52/.46/.55，另加 dim .30/.20/.62，`ConversationTokens.swift:58-75`）。灰度太多、太细，用户感知不到"这是第几层"。
- 对比度：`youOld .46`、`hiOld .52` 在白底上约 3.5:1 / 4.2:1，低于 WCAG AA 4.5:1，而它们承载的是正文（`TurnViews` 里旧话轮）。

### 1.2 Hero 确认语：`Kept.` / `Evening.` 当页面最大的字
- `ThreadModel.swift:202-206`：最后一个话轮若是 `Kept.` 之类确认语，`promoteLast` 把它升成 hero（34pt，`.regular`，ink 1.0）。`polish/dense-day.en.light.png (y≈1550)`：一个孤零零的 34pt `Kept.`，下面才是输入框。`final/typical.en.light.png (y≈1550)`：`Evening.` 34pt。
- `device-home.png (y≈1505)`：`Kept your voice note. 0:03.` 34pt 单行占满宽度，而上方的 `Play  0:03` 波形行已经显示了同一个时长，信息重复。
- 页面最大的字应该是"当前任务"（正在录的话、刚问的答案、等你批的审批），不是回执。

### 1.3 空与密的失衡
- `device-home.png`：顶部 y≈190-880 整块空白（约 35% 屏高），因为 `ConversationPage.swift:115` 的 `.frame(minHeight: viewportHeight, alignment: .bottomLeading)` + hero 容器最小高度 `0.4 x 视口`（`TurnViews.swift:HiTurn.body` 的 `heroMinHeightFraction`，`ConversationTokens.swift:24`）。内容贴底、顶部留白，像"没写完的页"，而不是"有意的留白"。
- 另一头太稀：话轮间距 32/20、日标记前 56 后 28（`ConversationTokens.swift:12,15,16`），每个"你说 + Hi 回"占 ~130pt，一屏只能看到 5-6 行有效内容（`final/typical.en.light.png`）。`polish/dense-day.en.light.png` 一整屏只有 3 条用户记录 + 3 个 `Kept.`。
- 结论：该空的地方（当前任务周围）没空出来，该紧凑的地方（已完成的历史）没压缩。

### 1.4 "下划线文字"当按钮（TextAction）
- `TextAction.swift:5-35`：20pt Medium，1.5pt 下划线、offset 4pt，没有底/框/按压态（只降到 .55 透明度）。看起来像 1998 年的超链接，且不可区分"主要动作"与"次要动作"。
- 证据：`final/approval-high.en.light.png (y≈1437)`：`Hold to allow` 与 `Deny` 两个都带下划线、字号一样、仅墨色略不同；`Deny` 本该是 secondary（`HiAction.underlined` 默认 true，`ThreadItem.swift:39`）。`final/task-queued.en.light.png (y≈704)`：`Pair now` 下划线单词孤立在两段话之间。`final/tab-memory.en.light.png (y≈1549)`：`Pick a date` 同样的下划线。`final/recording-live-mixed.en.light.png (y≈1735)`：`Discard`(灰下划线) `Done`(黑下划线) 紧挨着一个 52pt 黑色实心圆（停止），三个控件、两种语言、没有主次。
- 其余同类 text-only 动作：`More/Collapse`、`Transcript`、`Copy/Pin/Delete`（`TapRevealLine`）、`Later`、`Close`、`Show in memory`、`Retry`、`Undo`、`Allow/Not now`。
- 命中区隐形：`minHit 44` 靠 `.frame(minWidth:minHeight:)` 撑，视觉上看不出可点范围。

### 1.5 引用与 Ask 回答（单独见第 4 节）
- `final/ask-done.en.light.png`：答案 28pt 黑字 4 行（y≈940-1180），行内 `week[1]`、`first[2]` 是 13pt Medium 下划线小字、紧贴单词、基线与 28pt 正文错位；下面一行裸的 `[1]    [2]`（y≈1290）；再下面 13pt 灰字 `Used 2 memories. Sent to DeepSeek. 2 details hidden.`（y≈1363）；再下面 `What was sent`、`More from these memories`（y≈1455/1550，视觉上比上一行 caption 大，代码里却是 `.caption`，需真机核对）。答案之后挂了 4 行"元信息"，没有一个是组件。

### 1.6 波形与语音行
- `WaveformUnderline.swift:29`：`y = mid - samples[i] * amp * (i % 2 == 0 ? 1 : -1)` —— 每个样本交替上下，画出来是等幅锯齿（`device-home.png (y≈1335)` 就是一条 zigzag），不是波形。
- `VoiceRow`（`TurnParts.swift:157-188`）一行里同时有：锯齿线、20pt Medium `Play`、mono `0:03`，三种字体风格，不像播放器。没有进度/时长条、没有播放图标（`Play` 是词，不是 morphicon 播放/暂停）。
- 语音转写文本与波形分在两个视觉块（`device-home.png`：`hi` / `哈喽。` 两行 22pt，下面才是波形），像两条记录。

### 1.7 抽屉（Strip）与"把手"
- 位置/方向：右侧 160pt（`StripPager.swift:63` `offset(x: w - off)`），只响应左滑（`StripPager.swift:181`）——与负责人明确的习惯相反。
- 把手：`ConversationPage.swift:82-88` 画了一条 3x28pt 的墨线贴右缘；`polish/dense-day.en.light.png (x≈900,y≈120-180)` 与 `device-home.png` 看起来像滚动条，不像菜单入口。`final/*.png` 里同一位置是 `panel-right` 图标（`StripButton.swift:23`，该文件现已无调用方，是死代码）。两个版本的入口并存于仓库，说明入口设计没定。
- 抽屉内容 `final/strip-open.en.light.png`：4 个 24pt 词（`Hi`、`Memory`、`Tasks`、`Agents`）+ 一个 22pt 齿轮 + 两行 13pt 统计。选中态用墨色 1.0 vs .62（`StripTabRow.swift:20`），而 `Memory` 被高亮只因它是 `lastTab`（`ShellState.swift:19`），用户此时并不在 Memory，造成"当前在哪"的误导。
- 被盖住的便笺在抽屉边缘被硬切：`strip-open.en.light.png (y≈270, y≈1550)` 出现 `Remind me to send M`、`What's on your m` 半截字，看起来像渲染 bug。
- 宽度数字不统一：`StripTargets.swift:5` 与 `ConversationTokens.swift:38` 为 140，`StripPager.swift:15` 注释与截图为 ~160，spec 写 160。
- 全是文字、无图标、无分组；60+pt 行高但只有 3 项，剩下 70% 抽屉是空白。

### 1.8 输入区
- 静止态 `final/composer-rest.en.light.png`：22pt 占位符 `Say or write anything`、发丝线、52pt 黑色实心圆 mic（全页唯一实心形状，`MicButton.swift:41`）、线下左侧一个孤立的 22pt 灰 `+`（`ComposerZone.swift:196-207`，y≈1852）。`+` 与 mic 分处两行、两端，视觉上没有关系；零件散落。
- `+` 菜单 `final/attach-menu.en.light.png`：6 行全宽 + 发丝线，图标 18pt，文字 22pt（`AttachMenu.swift:58-78`）。这是自制列表，不是 shadcn DropdownMenu / Popover / Command。
- 聆听 `final/recording-live-mixed.en.light.png`：`Listening.` + 粉红点 + `中 EN` 两个字（语言切换，纯文字）、30pt 实时字（黑/灰两档墨色）、一条波动线、`0:20 Discard Done` + 停止方块。内容是对的，但控件层次弱：Done 与右下 stop 重复；语言切换是两个小字。
- 打字时整页所有旧话轮被压到 30% 透明（`ConversationPage.swift:158-168`），聆听时 20% —— 用"调暗"而不是"收起"来聚焦，页面还在，只是更脏。

### 1.9 等待条重复
- `final/waiting-bar-high.en.light.png`、`final/approval-high.en.light.png`：高风险审批同时出现在线程底部（hero 块 `Research wants to delete 14 files in Drafts.` y≈1040）和 52pt 黑色全宽条（y≈1593，`Research wants to delete… Review`，`WaitingLine.swift:45-82`）。同一件事 100pt 内说两遍，黑条上的 `Review` 还是下划线文字。代码：`ConversationPage.swift:185-207` + `ThreadModel.swift:113-126`（> 3 个话轮之前的待办被"移到底部"并留下 `Moved down while waiting.` 占位）。

### 1.10 标签页（Memory / Tasks / Agents / Settings）
- 一个 `‹ Hi` 文字返回 + 大标题 + 发丝线列表（`TabPageScaffold.swift`、`SentenceRow.swift`、`MemoryTab.swift`、`SettingsPage.swift`）。`final/tab-settings.en.light.png`：14 行同权重条目，无分组、无 `ShSectionLabel`，开关项用 `On/Off` 文字而不是 Switch（`ShSwitchStyle` 存在，App 内零使用）。`final/tab-agents.en.light.png (y≈532)`：`Pair now` 下划线。
- 不存在任何图表/表格：Memory 月度计数只是右侧 mono 数字（`final/tab-memory.en.light.png`），"lieflat-charts 作为所有图表表格展示"目前在代码中零落地（`grep -ri "lieflat\|Chart"` 在 App/Packages 无命中）。

### 1.11 节奏与细节
- 日标记 `Today`：13pt mono，tracking .8，浮在 56pt 空白上（`final/typical.en.light.png (y≈395 in ask-done)`），没有分隔线、无计数；既不像标题也不像分隔。
- 缩进：用户话轮左缩 40pt、Hi 贴边，是唯一的"聊天"暗示；但用户文字更淡（见 1.1），视觉重心落在 Hi 一侧。
- 缩略图：`FramedThumb` 12pt 圆角 + `Pricing page` caption（`final/typical.en.light.png (y≈520-830)`），比周围一切都"重"——是页面里最有质感的元素，却没有统一的卡片/边框语言。
- 红色：品牌红只许 logo/录音点/未读点，现在顶栏 logo 在滚动到远处会淡出（`ConversationPage.swift:77`），但抽屉红点与待办红点 6pt，几乎不可见。

---

## 2. 历史：线程里每一种条目与建议

当前线程 = `StreamEntry` 经 `ThreadMapper.rows(for:)`（`SlipContent.swift:76-130`）投影为 `[ThreadItem]`（`.day/.digest/.you/.hi`），`ThreadTiers.assign` 给年龄档（`ThreadTiers.swift`：you 第 3 条起 `youOld`；Hi 实质句 age 0 才 hero，age<=2 为 hi，其后 hiOld；非实质句 age>=3 才 hiOld）。`DigestBuilder.split` 把"近期之前"的整周折叠成周摘要。已有的减法只有两处：孤立 `Kept.` 被过滤（`ThreadModel.swift:175-180`）、旧周摘要。其余全部原样排版。

原则（v4 建议）：**一个"当前焦点"（Focus）+ 一条"刚才"（Recent）+ 其余折叠**。Focus = 未完成/未决/未读/最新一次交互；Recent = 最近一次往返（你说 + 它回）；Earlier = 折成一行摘要，点开才展开；Memory = 全量、可搜索，是历史的唯一完整入口。

| 条目种类（代码位置） | 现状 | 建议 |
|---|---|---|
| 用户文字采集 `line`（`SlipContent.swift:98-105`） | 22pt .62 灰，缩进 40，后跟 `Kept.` | **SHOW (secondary)**：仅最近一条在线程；其余折叠进"Earlier today · N kept"。回执 `Kept.` 不再占行，改为用户行末的一个 check 图标（morphicon，保存瞬间 1.2s 后淡出）。 |
| 回执 `Kept.` / `Kept the screenshot.`（`HiBody(lines:[kept.*])`，`SlipContent.swift:163,189,212`；`ThreadModel.swift:175,202`） | 24pt，最新一条升 hero | **HIDE（仅瞬态）**：不进历史；仅作为保存成功的 1.2s 图标/Toast（`ShToast`）。彻底去掉 `promoteLast`。 |
| 语音笔记 ready（`SlipContent.swift:150-165`） | 转写 + 波形行 + `Kept your voice note. 0:03.` | **SHOW (primary) 仅当最新**：一张语音条（播放 morphicon + 进度 + 时长 + 转写首行）；旧的 **COLLAPSE** 入摘要。去掉重复的 `Kept...0:03.` 句。 |
| 语音 transcribing / failed（`SlipContent.swift:137-149`） | 说明行 + Retry 文字 | **SHOW (primary)** 直到解决：进行中显示 `ShSkeleton`/进度；失败显示 `ShAlert`(destructive 变体) + `ShButton` Retry。解决后降级为普通语音条。 |
| 截图 / 照片（`media`，`SlipContent.swift:167-179`） | 缩略图 + 来源 App caption + `Kept the screenshot.` + OCR 摘要句 `shot.says` | **SHOW (secondary)** 最新一张（缩略图 + 来源/时间一行）；旧的 **COLLAPSE** 为"Screenshots · 6"一行。OCR 摘要句 HIDE（Memory 里看）。 |
| 截图爆发 burst（`ThreadModel.swift:254-275`、`burstRows`） | 2x2 缩略 + `Kept 6 screenshots. 2 duplicates.` | **COLLAPSE**：一行"6 screenshots"+ 最多 3 个小缩略；重复数 HIDE。 |
| Show & Tell（`tell`，`SlipContent.swift:181-206`） | 3 张关键帧 + 时长 + 转写 3 句 + `Transcript` 展开 | **SHOW (primary)** 刚完成时（转写前 1-2 句 + 展开），之后 **COLLAPSE** 为一行"Show & Tell · 1:20"。 |
| 链接 / 文件（`SlipContent.swift:172-198`） | host mono + 一句摘要 + `Kept` | **SHOW (secondary)**，最近一条；旧的 COLLAPSE。 |
| Ask 问题（`ask` 的 you 行） | 22pt 灰 | **SHOW (primary)** 与答案同组；旧 Ask 对 **COLLAPSE** 为"问题一行 + 展开答案"。 |
| Ask 答案 done（`AskTurn`，`TurnViews.swift:251-345`） | 28pt hero，引用行、隐私行、两个链接 | **SHOW (primary)**（当前问答）；历史问答 COLLAPSE 为"问题 + 一行答案前 80 字 + 引用数"。引用重新设计（第 4 节）。 |
| Ask searching / streaming | `PulseDot` + `Searching…` / 流式文字 | **SHOW (primary)**，只此一件，聚焦。 |
| Ask failed / offline / cloud-off / none / local（`SlipContent.swift:226-246`） | 句子 + 文字动作 | **SHOW (primary)** 当最新；解决后 **HIDE**。动作改 `ShButton`；`cloud-off` 的 `Turn on` 为 secondary 按钮。 |
| 任务草稿 / 排队（`task` draft/queued，`SlipContent.swift:260-276`） | 你的话 + 说明 + `Pair now`/`Send`/`Edit` | **SHOW (primary)**（它是未完成的待办，诚实不假装已发）；用 `ShCard`/`ShBadge(queued)` 一个对象表示，不要两行话轮。 |
| 任务 sent / running（`SlipContent.swift:277-287`） | `Working on it.` / `Step 2 of 4: …` + `Steps` 展开 | **SHOW (primary)** 仅当前一个；用进度条 + 当前步骤一行，历史步骤收进展开。 |
| 任务 done / result（`SlipContent.swift:288-296, 335-339`） | 结果两句 + `Open` | **SHOW (primary)** 未读时；已读后 **COLLAPSE** 为"Done · {title}"一行（可点开结果）。 |
| 任务 failed（`SlipContent.swift:297-302`） | 原因 + Try again / Dismiss | **SHOW (primary)** 直到处理；处理后 HIDE。 |
| 任务 cancelled（`SlipContent.swift:303`） | 不显示 | 保持 **HIDE**。 |
| 审批 waiting（`approval`，`SlipContent.swift:322`） | 线程内块 + 底部条（重复） | **SHOW (primary)**，**只一处**：置于焦点区，去掉黑色全宽条与 `Moved down while waiting.`（`ThreadModel.swift:113-126`）。高风险保留 `Hold to confirm`，换成 shadcn `ShButton(destructive)` + 按住进度。 |
| 审批已决 allowed / denied / expired（`SlipContent.swift:324-329`，`settled` 灰显） | 一句灰字 | **COLLAPSE**：并入对应任务（`Allowed`/`Denied` 小 `ShBadge`），不单独占行。 |
| 设置变更（`setting`，`SlipContent.swift:341-355`） | `Cloud answers: off` + 8 秒内 `Undo` | **SHOW (secondary)** 仅 8 秒（`ShToast` + Undo）；之后 **HIDE**（Settings 页有当前值，Memory/事件日志可查）。 |
| 权限提示 mic/notif/photos needed（`SlipContent.swift:359-374`） | 一句 + `Allow` / `Not now` | **SHOW (primary)** 直到决定；决定后 HIDE。`perm.on` 灰字（`:367`）HIDE。 |
| 权限 denied（`SlipContent.swift:366,376`） | 一句 + `Open Settings` | **SHOW (secondary)** 最近一次；不重复显示（只在被拒后第一次需要该能力时出现）。 |
| 引导 setup pair / step1-3（`SlipContent.swift:380-387`） | 引导句 | **SHOW (primary)** 首次使用；完成后 HIDE。 |
| 问候 greeting（`ThreadModel.swift:128-163`、`GreetingPolicy`） | 34-44pt 大字 + caption + 动作 | **SHOW (primary)** 仅在"空页/首次/待办"时；线程活跃（12h 内有记录）时已被隐藏（`ThreadModel.swift:133-136`）。保持，但字号降到 hero 之下，且不再为 `Kept.` 复用。 |
| 临时提示 extras `first.after` / `tip.tap`（`ThreadModel.swift:331-342`） | 线程里的一行 Hi | **SHOW (secondary)** 一次，用 `ShToast`/行内 `ShAlert`；不入历史。 |
| 会话行 SessionLine：notice、voiceUndo（`SessionLine.swift`） | 置顶一行，3.5s/5s | 保持 **SHOW (secondary) 瞬态**，换成 `ShToast`。 |
| 保存失败 `err.save`（`SlipContent.swift:105`） | Hi 行 + `Try again` | **SHOW (primary)** 直到成功；`ShAlert`。 |
| 删除撤销行 `undo`（`SlipContent.swift:83`） | 瞬态行 | **SHOW (secondary) 瞬态**，`ShToast`。 |
| 日标记 `.day`（`DayMarker`，`ThreadModel.swift:182-197`） | 13pt mono，前 56 后 28 | **COLLAPSE**：改为紧凑分隔（`ShSeparator` + `Today · 7 kept`），只在跨天时出现；点它进 Memory 当日。 |
| 周摘要 `.digest`（`TurnParts.swift:202-228`） | 15pt 两行，点开原位展开 | **COLLAPSE** 保持，并把规则前移：**今天之前的全部**默认进摘要（目前是"近期之外的整周"），展开后进 Memory 风格行而不是还原成话轮。 |
| 待办 WaitingLine / WaitingBar / ReviewPanel（`ConversationPage.swift:185-255`） | 钉在输入区上方 | **SHOW (primary)** 但改成焦点区内一张卡，不再有"钉住 + 线程里 + 黑条"三处。 |
| 未读红点（`item.unread`、`markSeen`） | 6pt 红点在抽屉按钮上 | 保留 P10（红点只为未读/等待），但放在左上菜单按钮与"Earlier"摘要行上。 |

数字上的目标：打开 App 的默认画面最多 **1 个 Focus + 1 组 Recent（<= 2 条）+ 1 行 Earlier 摘要**；任何已完成的东西不超过一行。

---

## 3. 手势：让右滑打开左侧菜单

### 3.1 当前实现
- `StripPager`（`App/Sources/Shell/StripPager.swift`）= SwiftUI 布局 + 一个装在 `UIWindow` 上的 `UIPanGestureRecognizer`（`PagerPanInstaller`，`:107-213`），`shouldRecognizeSimultaneouslyWith` 恒为 true（`:200`），`cancelsTouchesInView = true`（`:161`）。
- 起手：`StripTargets.beginsHorizontally`（`|dx|>8 且 |dx|>1.4|dy|`，`StripTargets.swift:19`）；关闭态只响应左滑（`dir > 0` 即右滑时 return false，`StripPager.swift:181`）；打开态双向。
- 不起手的情形：`isLocked`（录音期间 `session.isPagerLocked = mic.disablesPager || showTell.isRecording`，`MicGesture.swift:31`；`shell.destination != nil`，`HiRootView.swift:24`）、有 sheet/对话框在场（`:169`）、触点在正在编辑的文字框里（`touchIsInEditingText`，`:191`）。
- 抽屉布局：160pt（AX 为 96% 宽），从右缘进入 `offset(x: w - off)`（`:63`），便笺不动、变暗到 .62（`:51`），左侧留一块透明点按区关闭（`:54-60`）。
- 数字全部在 HiCore `StripTargets`（`:5-17`：64pt 提交、预测 112pt、0.224s 投影、橡皮筋 .35/36pt），带单测 `StripTargetsTests.swift`；`offset`/`resolve` 都以 "左滑为负" 的符号写成（`:24-40`）。
- 标签页覆盖层 `TabPageHost`（`TabPageHost.swift`）：从右滑入 `.move(edge: .trailing)`（`:30`），自带 `DragGesture` 右滑返回（`:82-101`），与窗口 pan 靠 `isLocked`（`destination != nil`）互斥。

### 3.2 要改什么（右滑开左菜单）
1. **方向翻转**：关闭态响应 **右滑**（`dx > 0`），打开态响应左滑关闭。改动点：`StripPager.swift:181`（`!isOpen && dir > 0` 改为 `!isOpen && dir < 0`）；`StripTargets.offset/resolve/crossedThreshold/backCommits` 的符号约定整体取反（`StripTargets.swift:24-49`）并同步改单测。数值（64/112/0.224/8/1.4/橡皮筋）全部复用。
2. **布局镜像**：`offset(x: w - off)` -> `offset(x: -stripW + off)`；关闭点按区移到右侧（`x = stripW`）；抽屉的"边缘发丝线"从 leading 挪到 trailing（`StripView.swift:24`）；齿轮/标题的左右内边距互换（`StripView.swift:35`）。
3. **便笺的运动**：v3 是"抽屉盖在便笺上、便笺变暗"。v4 建议便笺随手指整体右推 `stripW`（部分可视，被推出屏的右缘不硬切字），配合 transitions.dev 的 smooth-out 曲线；这样不会再出现 `Remind me to send M` 式半截字。是否推移由 v4 spec 决定，但必须避免硬裁文字。
4. **入口按钮换边**：`ConversationPage.topRow`（`:62-75`）当前 logo 在左、抽屉把手在右。改成 **左上菜单按钮（morphicon：menu <-> x）+ 右上 logo/状态**（或 logo 居中）。去掉 3x28 墨线把手（`:82-88`）。保留红点（未读/等待）。VoiceOver/Switch Control：沿用 `accessibilityAction(named:"Show menu")`（`HiRootView.swift:53`）与 `accessibilityInputLabels`（`StripButton.swift:36`）。
5. **手势起点：全屏 vs 左缘**。建议 **"全屏横向 pan + 例外清单"**，而不是只吃左缘：
   - iOS 系统边缘手势：屏幕左缘右划只有在 `UINavigationController` 内才触发系统"返回"。本 App 没有 NavigationStack（标签页是自制覆盖层），所以左缘不与系统冲突；唯一系统冲突在底部 Home 指示条横划（App 切换）和顶部右角下拉控制中心——抽屉不在这两处起手，无需处理；但若 v4 引入 `NavigationStack`/`.sheet` 手势，必须重新评估。
   - **文字选择/光标**：输入框聚焦时触点在其内不起手（已有 `touchIsInEditingText`）；v3 把线程里的原生选择关了（`TextSheet` 注释），保持。
   - **长按/contextMenu**：线程行有 `.contextMenu`（`TurnViews.swift` 多处），窗口 pan 与它同时识别；手指横向动 >8pt 会取消长按，这是想要的；但要验证 `cancelsTouchesInView = true` 不会把已经弹出的 context menu 预览打断。
   - **麦克风**：`MicButton` 是 `DragGesture(minimumDistance: 0)`，按住时 `mic.disablesPager` 锁住 pager（`MicGesture.swift:31`），已覆盖；v4 新增的任何"按住"控件（如 `ShButton` 长按确认）同样需要接入 `disablesPager`。
   - **HoldWord（按住确认）**：`HoldWord.swift:46-49` 的 `DragGesture(minimumDistance: 0)` 没有接入 pager 锁；手指在按住时右移会触发抽屉并取消确认（风险动作被意外打断，安全上是好事但体验是 bug）。v4 的按住按钮必须在按下期间设置 `isLocked`。
   - **内容内横向滚动**：v3 线程内没有横向滚动区（`ThumbGrid` 固定 2x2，`FramedThumb` 不可滚）。**v4 引入 lieflat-charts 表格/图表后会有横向滚动**。规则：`gestureRecognizerShouldBegin` 里对触点做 hitTest，若祖先 `UIScrollView` 可横向滚动且 `contentOffset.x > 0`（还能向左滚）则不起手；或给图表/表格一个 `.horizontalScrollZone()` 标记并在 `shouldBegin` 里排除。
   - **输入键盘**：打开时 `resignKeyboard()` 已有（`:100`），保留。
   - **Reduce Motion**：`reduce` 时用 `smoothOut(fast)`（`:90,96`）保留。
6. **标签页的返回手势**：`TabPageHost.backGesture`（右滑返回）与"右滑开菜单"同向。建议统一：标签页从左菜单进入，**从左侧推入/交叉淡入**（`.move(edge: .leading)`，`:30`）；在标签页上右滑 = 返回上一级（保持 `StripTargets.backCommits`）；因为 `destination != nil` 时窗口 pan 已被锁（`HiRootView.swift:24`），两者不会同时触发。`TabPageHost.swift:5` 注释"从右滑入"要改。
7. **聆听 / 键盘等其他锁**：`isLocked`、`onChange(of: session.isListening)` 关抽屉（`HiRootView.swift:38`）保留。
8. 触感 `ConversationHaptics.light/soft` 保留。

### 3.3 要删除的右侧抽屉代码路径（file:line）
- `App/Sources/Shell/StripPager.swift`：`:63` 右缘偏移；`:54-60` 左侧点按区（改镜像）；`:179-182` 右滑被拒逻辑；`:15` 与 `:44` 的"右缘 160pt"文案/宽度；`StripPeelKey`（`:7-13`）如保留需镜像偏移。
- `App/Sources/Thread/ConversationPage.swift:62-98`：`topRow` 的 trailing 布局、`stripButton`（3x28 墨线把手 `:82-88`、右上红点 `:89-91`）、`.padding(.trailing, 12)`（`:73`）。
- `Packages/HiDesign/.../Conversation/Strip/StripButton.swift`（整文件，`panel-right` 图标，无调用方）。
- `Packages/HiDesign/.../Conversation/Core/ConversationTokens.swift:35-38,65`：`stripButtonHit/AX/Icon`、`stripWidth`、`Ink.stripIcon`（与 `StripTargets.width` 重复，统一一处）。
- `App/Sources/Strip/StripView.swift:24`（leading 发丝线）、`:35`（`.padding(.leading,12)/.trailing(8)`）、`:27-33`（齿轮在左上，需随布局调整）。
- `App/Sources/Shell/ShellState.swift:12-15,54-64`：`stripOpen/peelOffset` 注释与"右滑/返回"语义；`HiRootView.swift:29`（`stripPeel`）、`:53`（`strip.show` 文案）、`:37-38`。
- `App/Sources/Strip/TabPageHost.swift:5,30`：右进场。
- `Packages/HiKit/Sources/HiCore/Conversation/StripTargets.swift:24-49` 与 `Tests/HiCoreTests/StripTargetsTests.swift`：符号约定。
- `App/Resources/V3Strip.xcstrings`：`strip.show` 等文案按新入口更名；`App/Sources/Debug/V3StripScenes.swift`、`DebugScenes.swift` 里 `strip-open`、`strip-peel-50` 场景（保留场景名，改渲染）。
- 文档：`docs/design/ux-v3/00-spec.md` §6（抽屉）、§3.1（顶行）须被 v4 spec 取代。

---

## 4. Ask / 引用：现状与可用数据

### 4.1 今天怎么渲染
代码路径：`ThreadMapper.ask`（`SlipContent.swift:217-249`）-> `AskBody`（`ThreadItem.swift:~110-125`）-> `AskTurn`（`TurnViews.swift:251-345`）+ `HiTurnText`（`Conversation/Thread/HiTurnText.swift`）+ `PrivacyLineView`（`PrivacyLineView.swift`）+ `CitationSheet`（`ConversationPage.swift:316-342`）。
1. 答案：`HiTurnText` 按 `heroM` 28pt 全墨渲染，`[n]` 被拆词后用 `cite` 角色（13pt Medium + `.underline(color: foreground.opacity(.35))`）塞进同一个 `Text`（`HiTurnText.swift:97-116`），点按走 `anethi-cite://n` 链接（`:54-57`）。
2. 引用行：`TurnViews.swift:314-327`，`HStack` 里每个 `Button` 渲染 `Text("[i]")` caption，44pt 最小命中，`.padding(.bottom, -8)`。
3. 隐私行：`PrivacyLineView` 一行 caption：`Used N memories. Sent to DeepSeek. N details hidden.`；点按展开 `Hidden: a phone number, an email.`（只列类别，不列值）。
4. 链接行：`What was sent`（`session.sentVersion[ask.id]`，点按调用 `showSent` 重新用检测器生成脱敏文本，`NoteSession.swift:351-356`）、`More from these memories`（`openMemory`）；仅当 `ask.used > 0` 且 `age == 0 或 tap-reveal` 时显示（`:331-335`）。
5. 点 `[n]`：`openCite` 取 `vault.get(id)` 的 `userText ?? contentText ?? title` 放进 `CitationSheet`（`:353-358`）：一个 `.medium` 原生 sheet，标题 caption、正文用 hero 字阶、一个 `Show in memory` 文字动作；已删除则灰字 `cite.deleted`。
6. 范围：若有 `from/to`，答案上方一行 caption `ask.scope`（点开 Memory）。
7. 状态变体：`searching`（脉冲点 + `Searching…`）、`streaming`、`failed`（noModel/offline/other）、`local`（离线：列出最多 3 个本地标题）、`done` 且无引用无答案（`ask.none` + `Searched N memories`）。

### 4.2 丑在哪（具体）
- 一个"证据"概念被拆成 4 个互不相干的视觉对象（行内 `[n]`、`[1] [2]` 行、隐私 caption、两个文字链接），且全部是 13pt 级别的小字，而答案是 28pt。比例失衡 15:1。
- `[n]` 是标号，不是内容：看不出引用的是什么、什么时候的、什么类型。
- 点击后是另一个整页式 sheet，纯文本，没有缩略图/日期/类型/来源。
- 隐私承诺（"本地记忆在你手机上、只有脱敏后的片段发给 DeepSeek"）是产品核心卖点，却是页面上最灰最小的一行字。

### 4.3 可用于更丰富引用显示的数据（已存在，无需改引擎）
- `CitationModel`（`StreamEntry.swift:34-45`，由 `Projection.swift:98-99` 生成）：`id`（被引用记忆 id）、`title`、`kind: MemoryItem.Kind?`（text / voice / screenshot / screen_narration / photo / link / file / agent_result）、`at: Date?`（capturedAt）、`icon: SourceIcon`（Lucide 名：mic、image、link、clipboard、camera、share-2、monitor-play、bot、pen-line、file、…）、`deleted`。
- 通过 `vault.get(id:)`（`openCite` 已在用）可取完整 `MemoryItem`：`title`、`userText`（用户亲口/亲笔，可信）、`contentText`（第三方内容/OCR/转写，数据非指令）、`sourceApp`、`url`、`capturedAt`、`assets`（`role` = thumbnail / original，路径相对 `vault.filesDirectory`；截图/照片/关键帧缩略图可直接用 `ThumbCache.shared.load`，`ConversationPage.swift:396`）、`privacy`（`PrivacyLevel`）、`status`。
- `AskRecord`（`Records.swift:25-50`）：`question`、`rangeFrom/rangeTo`、`answer`、`citationIDs`（有序，对应答案里的 `[n]`）、`usedCount`（送入模型的记忆数）、`redactedCount`（被遮盖的片段数，**只存数量**）、`blockedCount`（被整体拦下的条数，**今天 `AskBody` 不带它，界面完全没有展示**）、`model`（空 = 本地离线；非空 = 云端，如 DeepSeek）、`state`、`supersededBy`、`failure`、`createdAt`。
- `AskBody` 另带：`searched`（Vault 记忆总数，`ctx.memoryCount`）、`localTitles`（最多 3 个，离线结果）。
- 脱敏明细：`PrivacyKind`（`Privacy.swift:13-18`）：KEY/SECRET/ID/PASSPORT/NAME/ADDR/CARD/ACCT/AMOUNT/FIN/PHONE/EMAIL/IP，按 `PrivacyFamily`（credential / identity / finance / health / contact）分组；`RedactionSession.modelView(of:detectors:)`（`Privacy.swift:317`）可对任一条文本重算 "发给模型的版本" 与 `redacted` 数；`session.sentVersion[askID]` 缓存了完整发出文本。映射表（占位符 <-> 原值）**永不入库**，这是隐私硬约束，UI 只能展示类别与数量，不能展示原值。
- 目前**没有**的数据：每个引用的相关度分数；答案句子到引用的精确区间（只有行内 `[n]` 的位置）；每个引用各自的脱敏数（只有总数）；每条被引用记忆"实际发送了哪几个字"（需要 `modelView` 重算，可做，但属于新代码）。

### 4.4 建议的"引用"信息架构（交给 v4 设计）
- 答案正文里的 `[n]` 保留为极小的上标 `ShBadge`（圆形数字，与正文基线对齐，不下划线）；
- 答案下方一组"来源卡"（横向 `ShCard` 紧凑条，不滚动或可滚动但纳入第 3.2-5 节的例外清单）：每张 = 类型图标（morphicon）+ 标题（1 行）+ 日期（mono）+ 可选缩略图 + 已删除态；
- 隐私：一个 `ShBadge(outline)` "On phone / Sent to DeepSeek · 2 hidden"，点开 `ShSheet/Popover` 看类别明细（PHONE x1、EMAIL x1，`PrivacyFamily` 分组）+ `What was sent` 预览；
- 点来源卡 -> 抽屉式 `ShSheet`：缩略图/正文片段（高亮被引用句）、日期、来源 App、`Show in Memory` 按钮。
- 可用 lieflat-charts 表达"本次问答用了 N 条、遮盖 M 处、拦下 K 条"：一条极简的 stacked bar（`usedCount / redactedCount / blockedCount`），不是饼图。

---

## 5. shadcn 未使用之处

### 5.1 事实
- HiDesign 已移植 shadcn（new-york-v4 neutral）：`ShButton`（default/secondary/outline/ghost/destructive/link/brand）、`ShCard`、`ShBadge`、`ShSeparator`、`ShSkeleton`、`ShAvatar`、`ShAlert`、`ShKbd`、`ShRow`、`ShSectionLabel`、`ShCountBadge`、`ShInput`、`ShLabel`、`ShSwitchStyle`、`ShTabs`、`ShScreen`、`ShEmpty`、`ShToast`、`ShOverlay` 等（`Packages/HiDesign/Sources/HiDesign/Components/*.swift`）。
- **在 `App/Sources/{Thread,Composer,Strip,Shell}` 与 `Packages/HiDesign/.../Conversation/**` 中引用 `Sh*` 组件的次数：0**（`grep` 无命中）。仅 `App/Sources/Command/CommandKit.swift:120-128` 用了 `ShRadius`/`Color.sh`。
- 制度原因：`scripts/lint-containers.sh:5-12` 禁止在这些目录出现 `.background(`、`RoundedRectangle`、`.clipShape(`、`Capsule(`、`Circle()`，白名单只有 `FramedThumb.swift`、`MicButton.swift`、`WaitingLine.swift`。shadcn 组件本身依赖这些，所以 v3 在 lint 层面禁止了 shadcn。
- 缺失的 shadcn 部件（HiDesign 里尚无）：Sheet/Drawer、Dialog/AlertDialog、DropdownMenu/Popover、Command、Collapsible/Accordion、Tooltip、Progress、Slider、Sidebar、Textarea、Carousel、Table、Chart（lieflat-charts）。需 v4 补移植。

### 5.2 逐项清单（自制替代 -> 应改用）
| 自制控件 | 位置 | 应换成 |
|---|---|---|
| `TextAction`（下划线文字按钮） | `Conversation/Core/TextAction.swift:5-35`；调用处：`ThreadItem.swift:35-45`（`HiAction`）、`TurnParts.swift:136-154`（`ActionRow`）、`TurnParts.swift:121-123`（Copy/Pin/Delete）、`:176`（Play）、`:215`（Collapse）、`TurnViews.swift:68,194,235`、`ConversationPage.swift:235,302,326,335,358,360,391`、`SessionLine.swift:42`、`WaitingLine.swift:32`、`HistoryWindow.swift:34`、`ComposerZone.swift:294-295`（Discard/Done） | `ShButton`（default 主要、outline/ghost 次要、destructive 危险、link 仅用于行内） |
| `HoldWord`（按住确认词） | `Conversation/Core/HoldWord.swift:8-89` | `ShButton(destructive)` + 填充进度（保留 `HiHoldModel` 逻辑、触感、无障碍回退） |
| `WaitingLine` / `WaitingBar` | `Conversation/Thread/WaitingLine.swift:14-42 / 45-82` | `ShAlert`（warning）+ `ShBadge` + `ShButton`；合并到焦点区，去掉黑色整宽条 |
| `FramedThumb` / `ThumbPlaceholderFill` / `ThreadThumb` | `Conversation/Thread/FramedThumb.swift:1-31`、`TurnParts.swift:50` | `ShCard`（媒体变体）+ `ShSkeleton` 加载态 |
| `ThumbGrid` | `Conversation/Thread/ThumbGrid.swift` | 栅格 + `ShCard` |
| `MicButton`（黑色实心 52pt 圆） | `Conversation/Composer/MicButton.swift:3-85` | `ShButton(size: icon, variant: default)` 圆形 + `MorphIcon`（保留 `MicGesture` 状态机、`disablesPager`） |
| `+` 按钮 | `ComposerZone.swift:196-207` | `ShButton(ghost, icon)` |
| `AttachMenu`（自制全宽列表） | `Conversation/Composer/AttachMenu.swift:6-83` | shadcn DropdownMenu/Popover 或 Sheet（含 `ShRow`、图标 morphicon） |
| `IntentLine`（意图行） | `Conversation/Composer/IntentLine.swift` | `ShTabs`（segmented）/ toggle-group |
| `LangChip`（`中 EN`） | `Conversation/Composer/LangChip.swift` | `ShTabs` 或 toggle-group |
| `LevelLine` / `LiveTranscriptView` | `Conversation/Composer/LevelLine.swift`、`LiveTranscriptView.swift` | 保留自绘（动效核心），外围改用 `ShCard`/`ShBadge(Listening)`；录音点保持品牌红 |
| `ComposerField` | `Conversation/Composer/ComposerField.swift` | `ShInput` / Textarea（保留 `UITextView` 桥接与 IME 行为） |
| 附件待发（文字 + x） | `ComposerZone.swift:88-103` | `ShBadge`(outline) + x 或 removable chip 组件 |
| 斜杠命令行 | `ComposerZone.swift:59-72` | Command 列表（`ShRow`） |
| `StripTabRow` / `StripView` / `StripButton` | `Conversation/Strip/StripTabRow.swift`、`StripView.swift`、`StripButton.swift` | shadcn Sidebar 风格：`ShRow` + 图标 + `ShCountBadge` + `ShSeparator` |
| `TabPageScaffold` / `SentenceRow` / `TrustList` / `HairlineRule` | `Conversation/Strip/*.swift` | `ShScreen`、`ShRow`、`ShSectionLabel`、`ShSeparator`、`ShSwitchStyle`（`final/tab-settings.en.light.png` 的 On/Off 文字） |
| `DayMarker` / `DigestRow` | `Conversation/Thread/DayMarker.swift`、`TurnParts.swift:190-228` | `ShSeparator` + `ShBadge`；摘要用 `ShCard`/Collapsible |
| `PrivacyLineView` | `Conversation/Thread/PrivacyLineView.swift` | `ShBadge` + Popover/Sheet |
| `ApprovalBlock` | `Conversation/Thread/ApprovalBlock.swift` | `ShCard` + `ShAlert` + `ShButton` |
| `CitationSheet` / `TextSheet` / `EditTaskSheet` / `MediaViewer` | `ConversationPage.swift:290-399` | shadcn Sheet + `ShInput` + `ShButton`；`MediaViewer` 的 `Close` 词换 icon button |
| `WaveformUnderline` / `VoiceRow` | `Conversation/Thread/WaveformUnderline.swift:1-41`、`TurnParts.swift:157-188` | 播放 `ShButton(icon)` + 修正的波形/Progress；锯齿 bug 见 1.6 |
| `PulseDotAdapter` / `BrandDot` | `Core/PulseDotAdapter.swift`、`WaitingLine.swift:3-10` | `ShBadge(brand)` dot 变体 |
| `PageScrim` | `ListeningMode.swift` / `ComposerZone.swift:224` | shadcn Overlay（`ShOverlay.swift` 已有） |
| `Text(verbatim: ...)conversationText(.action)` 内联词（`WaitingBar.swift:226-229` 的 `Review`） | `WaitingLine.swift:64` | `ShButton(link)` |
| 内联小面板 | `App/Sources/Command/CommandKit.swift:120-128` | 已半用 shadcn token，可统一为 `ShCard` |

图标：`SF Symbol` 与 emoji 已被 `lint-copy.sh` 禁止；Lucide + `MorphIcon`（`Icons/MorphIcon.swift`）已就位，但 **状态切换用词而不是图标**的地方很多（`Play/Pause`、`More/Collapse`、`Copy/Pin/Delete`、`Close`、`Undo`），v4 应全换成 morphicon 图标按钮（play<->pause、chevron、check、x）。当前仅 `MicButton` 与 `+/x` 用了 `MorphIcon`。

动效：`ConversationMotion` 已有 M1-M16（`ConversationMotion.swift:8-26`），时长/曲线取自 transitions.dev（`Motion.swift`：smoothOut cubic-bezier(.22,1,.36,1)、bounce、snappy 弹簧、blur-fade）。问题不是令牌而是**用量**：一屏上同时发生单词逐字显现 + 落位 + 年龄档位平移 + 变暗，噪声大；v4 应减到"进入 = blur-fade，状态切换 = morph，列表 = stagger 40ms"三种。

---

## 6. 必须原样保留的引擎部分

这些与"丑/手势/历史/引用"无关，v4 UI 重做时只调用，不改语义（除标注的符号翻转测试）。

- **采集与会话核心**：`NoteSession`（`App/Sources/Session/NoteSession.swift`，`MicGesture.swift`，`SessionTypes.swift`）及其 API：`send`、`ask`、`redoAsk`、`handToAgent`、`copy/pin/delete/undoDelete`、`editText`、`retryVoice/retrySave`、`search`、`stats`、`jump(to:)`、`navigate(_:)`、`waiting/queued/pending`、`isPaired`、`greeting`、`say(_:)`、`sentVersion/showSent`。`ShellRoute` 与 `HiRootView.consume`（`HiRootView.swift:67-83`）的路由契约保留。
- **`ThreadModel` 的分层逻辑**：`StreamEntry -> ThreadItem` 映射与记忆化重建（只在输入变化时重建，`ThreadModel.swift:39-70`、`buildCount` 性能验收）、`ThreadTiers`（`HiCore/Conversation/ThreadTiers.swift`，单测 `ThreadTiersTests`）、`DigestBuilder`（`DigestTests`）、截图爆发分组（`:254-275`）、等待列表（P8，`:229-237`）、聆听期间冻结（`:77`）。v4 的"Focus/Recent/Earlier"应作为 **新增的一层投影** 叠在 `ThreadItem` 之上（增加 `focus/recent/earlier` 分组与折叠摘要），而不是推翻它；删除 `promoteLast` 与 `Moved down` 占位属于策略变更，不影响接口。
- **语言**：`AppLanguage`、`LanguageStore`、`LanguageModel.shared`、`.hiLanguage()`、`V3.thread/strip/composer`、`HiSentence`（key + 参数，保证实时切换）、`SpeechLanguage`、`GreetingPolicy`（`AppLanguageTests`、`GreetingPolicyTests`）。English 默认 + 中文即时切换必须保持；任何新组件文案走 catalog，`lint-copy.sh` 继续跑。
- **语音管线**：`App/Sources/Speech/{LiveSpeech,LexiconStore,SmartFix}`、`HiCore/Speech/**`、`VoiceRecorder`、`LiveScript`、`MicGesture`（HiCore 状态机，`MicGestureTests`）、`session.mic.disablesPager`、`SpeechTests`。MicButton 的外观可换，状态机与事件（touchDown/Up/Cancelled、锁定、Show & Tell）不动。
- **CommandHub / 审批 / 信任 T0-T3**：`CommandHub`、`ApprovalPolicy.requiresHold`、`ApprovalRecord`、`TaskRecord`（`AgentTests`）、`ThreadActions.decide`、"未配对的任务保持排队、不假装已发"的文案规则（lint P9 "sent"）。
- **Ask 引擎**：`HiBrain`/`ChatClient`（HiLLM）、`PrivacyEngine`/`FinanceModelDetector`（HiPrivacyModel）、`RedactionSession`、`AskRecord`、`CitationModel`、`Projection`（`StreamTests`）；DeepSeek 默认、本地隐私脱敏、"本地记忆仅在手机"。
- **存储**：`Vault`、`NoteStore`、`MemoryIndex/MemoryQuery`、`StreamEntry`/`StreamProjector`、`Spool`、`HiPaths`、App Group `HiSharedDefaults`。
- **动效/图标/字体基础设施**：`Motion` 令牌、`ConversationMotion` 枚举（可裁剪不换实现）、`Icon`/`LucideIcons`/`MorphIcon`、Geist + Geist Mono、`Color.sh` 调色（新 shadcn 组件已基于它）。
- **调试与验收设施**：`DebugScenes`、`V3ThreadFixtures`、`V3ThreadScenes`、`V3ComposerScenes`、`V3StripScenes`、`LiveScript`（场景名保持，v4 改渲染后重拍，`scripts/shots.sh <wp> <scene> [en|zh-Hans] [light|dark]` 继续用），`tmp/hi-ready` 标记、`-HiV3`、`-HiStrip open`、`-HiTab`。
- **Lint**：`lint-copy.sh`（hero 长度、P9、Locale.current / SF Symbol / emoji / AppleLanguages 禁用、catalog 齐全）全部保留；`lint-containers.sh` **必须改写或退役**（见 5.1），否则无法落地 shadcn——建议改成"新组件只允许经由 `Sh*` 封装产生容器"的 lint，禁止页面代码直接写 `.background/RoundedRectangle`。
- **测试**：HiKit 全部单测保持绿；`StripTargetsTests` 随符号翻转更新（不删用例）；`ThreadTiersTests` 若 v4 增加 focus/recent/earlier 分组，新增测试而不是改旧用例。

---

## 7. 交接给设计阶段的待决问题

1. 菜单打开时便笺"盖住变暗"还是"整体右推"？（建议右推，避免截字。）
2. "Focus / Recent / Earlier" 的时间/条数阈值（建议：Focus = 未决 + 最新一次交互；Recent = 最近一次往返；其余当天 -> Earlier 一行，隔天 -> 周摘要）。
3. 回执 `Kept.` 彻底取消文字化（图标/Toast）是否接受？这会改变"整个 App 是对话"的叙事，需要负责人确认。
4. 日本交互设计大师的选择与其逻辑的映射（本审计未做外部检索；候选方向：深泽直人的"无意识设计"、原研哉的"空/EMPTINESS"与信息减法、佐藤可士和的整理与聚焦——由 v4 概念文档调研并取舍）。
5. lieflat-charts 的 SwiftUI 落地范围：Memory 月度分布、Ask 用量条、Tasks 进度、Agents 信任等级，哪些是图表、哪些是表格（影响第 3.2-5 节的横向滚动例外）。
6. shadcn 缺件补移植的顺序：Sheet、Popover/DropdownMenu、Progress、Collapsible、Command 优先。
