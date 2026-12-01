# ANet Hi UX v2 最终规格:《便笺》(The Note)

> 状态:定稿,可开工。日期:2026-12-02。范围:仅设计,不改代码。
> 方向(车主 2026-12-02 拍板):**风格化;全局都是对话的部分,像是个交互便笺。**
> 基底:概念 A「一页无尽便笺」(评委加权 275 / 251 / 232,三位评委一致选 A)。
> 本文自包含。细节出处:`10-concept-endless-note.md`(基底),`10-concept-memo-slips.md`、`10-concept-notes-as-threads.md`(嫁接来源)。调研 01-04 已被吸收,不必再读。

---

## 0. 一句话与取舍

**Hi 不是聊天窗口,是一张永远写不完的纸。** 你写、说、贴;Hi 在你的字旁边用另一种字体做批注;录音、截图、链接、Agent 任务是写在纸上、会就地更新的「条」(slip)。日子是折线。整个 App 就是这一页。

### 0.1 嫁接与否决(明确列出)

| 来源 | 嫁接(采用) | 否决(不采用) | 理由 |
|---|---|---|---|
| **A 无尽便笺** | 全部骨架:单页、双声字体、页边栏、折线日页、条的升格规则、输入行即纸的末行、搜索即输入、SETTING/PERMISSION 条、长按 0.6s 批准、四格信任刻度 | 印章微旋转 -1.5 度;输入行作为 LazyVStack 末项;「含问号即自动 Ask」的启发式 | 旋转有 kitsch 风险且 VoiceOver/减少动态下无意义;末项输入行单手够不到、键盘滚动跳;启发式会静默误判 |
| **B 便签条** | ①反相实心 `WAITING` 章(全流唯一高对比实心块) ②审批待办夹固定在输入行上方 ③审批 `EXPIRED` 策略(超时不自动批准) ④P0 原文外发单独成条 ⑤`STACK` 折叠密集簇 ⑥「Hi 无下一步就不说话」⑦搜索/保存与「问 Hi」两个显式动作 ⑧mono 仅用于标签/章/时间/ID,保护中文可读性 ⑨里程碑 0 spike 清单 ⑩每个手势都有等价的长按菜单/自定义无障碍动作 ⑪Share 扩展失败时不自动关闭 ⑫Ask 的可编辑时间范围 chip | 每条采集都是带边框的 slip;灰色书桌底;Clip 连接线;`Desk` 作为设置索引;钉住折角;「撕掉」删除动词;三联滑动;右侧 40pt 边注栏 | 每条上框会变成卡片流,背离「纸」;Hi 回复若是另一张 slip 则像聊天;Hi 与你的区分靠字体而不是盒子;灰底+折角+clip 三重装饰超出 shadcn 克制;边注栏我们已有左侧 44pt 页边栏 |
| **C 线程便笺** | ①标题下沿露出两条下层便笺边缘,仅作**装饰性识别符号**(不导航) ②编辑 Hi 的批注后变成你的墨(竖线消失、字变深) ③较早的日自动折叠成一行日页眉,使「今天」保持短 ④「归档为」批注与一键改(用作**标签/主题**,非独立便笺)的后续能力 ⑤仅在 ≥3 条相似时以提问方式提议主题 ⑥首个真实记忆 60 秒内,首屏 0 系统弹窗 ⑦「待你处理」常驻计数 | 主题便笺栈、跨便笺 transclusion、便笺栈 sheet、静默自动归档 | 增加一层「放哪儿」的导航与概念,让 App 变回笔记 App,违背「全局一页对话」;误归档损害信任 |

### 0.2 与车主三条原则的对齐

- 低侵入/低摩擦:冷启动待录、0 弹窗首启、采集即完成、整理后置、不自动弹键盘。
- 记忆只在手机:所有 UI 文案反复、具体地说「只存在这部手机上」,隐私行显示「已脱敏 N 处」。
- 美学铁律:shadcn neutral + Geist / Geist Mono;Lucide + morphicons;transitions.dev 动效;零 emoji;零 SF Symbols(唯一例外见 §11.1);品牌红只出现于 logo、LIVE 红点、未读点。

---

## 1. 设计原则(可测试)

| # | 原则 | 如何验收 |
|---|------|----------|
| P1 | **一页,零导航。** 日常任一动作(采集/回想/下指令/批准)不离开主页。例外页恰好 4 个(§3.3)。 | 代码里 `NavigationStack`/`TabView` 出现次数 = 0;自写 `sheet`/`fullScreenCover` 只用于 E1–E4。**不算页面的覆盖物**:系统选择器(`PhotosPicker`/`ShareLink`/ScreenCaptureKit picker/`PasteButton`)、日期下拉、`Menu`/`confirmationDialog`、Face ID 系统框。 |
| P2 | **保存永远先于理解。** 内容落盘与「已存」反馈 <300ms,不依赖模型/网络;转写、标题、OCR、摘要后置。 | 飞行模式 + 无模型下三类采集仍出现条;`SAVED` 章在 300ms 内落下(Instruments 打点)。 |
| P3 | **两种声音,不用气泡。** 你=Sans 墨色、无容器;Hi=Mono 灰、左侧 1px 竖线、永远小一号淡一档。全 App 不存在圆角气泡/头像。**唯一例外**:`ASK` 条内的回答正文用 Sans(`.hiAnswer`),因为它是长文且在条的容器内,身份由 `ASK` 标签栏承担,不再另加竖线。 | 截图审查:任何非结构化文字无背景、无边框;条外的 Hi 文字全部带竖线。 |
| P4 | **只有结构化的东西升格为条。** 录音/截图/链接/照片/录屏/任务/审批/结果/设置/权限 = 条(1px 边框 + mono 标签栏 + 章)。纯文字永远是纯文字。 | 条的 `kind` 枚举封闭;纯文字行的视图树里无 `border`。 |
| P5 | **Hi 无下一步就沉默。** Hi 的批注只在:有标题/实体可告知、有建议动作、需要你确认、出错 时出现;无超时、无催促、不推送。 | 采集 20 条**普通文字**:批注出现率 ≤ 30%(语音/链接/截图的标题批注不计入);零通知。 |
| P6 | **「谁在等我」永远一眼可见。** 任何待批/待发/待澄清:出现在输入行上方待办夹 + 页眉计数,且跨日 sticky;通知关闭时仍可见。 | 把 Agent 审批放在 30 天前翻页位置:待办夹仍可见并可一键处理。 |
| P7 | **不猜意图,不静默执行。** 回车=保存(搜索态=搜索);问 Hi 是显式第二个动作;任何会产生外部副作用的命令必先出确认条;ANet 未连接时存为 `QUEUED`,不假装已发。 | 无任何路径 text→Agent 不经 DRAFT 条;未配对时无 `SENT` 状态。 |

---

## 2. 视觉身份系统

### 2.1 六个签名(一眼认出)

1. **页边栏 (margin rail)**:左侧固定 44pt,放 mono 时间、来源 Lucide 图标、未读红点。所有正文、批注、条对齐其右缘(x=60)。
2. **双声字体**:Sans 墨 vs Mono 灰。
3. **章 (stamp)**:矩形 1px 描边 mono 小标 + 反相 `WAITING`。**不旋转**。
4. **折线日页 (day break)**:虚线横贯 + 居中 mono 日期与条数;兼作 sticky 导航与日历下拉入口。
5. **光标即输入行**:固定在底部、无背景、无圆角框;有 1.5pt 闪烁光标和仅在此处出现的横格线;另加页眉处**两条下层便笺边缘**(装饰,3pt 高×2,各缩进 6pt,0.5pt `border` 描边),暗示「下面是一叠」。
6. **页边线 (margin rule)**:从页眉下沿到输入行,贯穿整页的一根 1px 竖线,位于 x=54(`border` 60%;rail 内的时间/图标右对齐到 x≤46,不压线),像便笺本的页边线;正文/批注/条都在线右侧。它由**一个** `Rectangle` 作为滚动内容的 `background` 绘制,不逐行绘制。折线、横格线在此线处断开。AX 字号下与 rail 一并隐藏。**不是红色。**

### 2.2 字体角色(映射 HiDesign)

现有 `ShSize` 没有 10/11pt,新增文件 `Theme/NoteTypography.swift`,全部 `relativeTo:` 对应 TextStyle 以随 Dynamic Type 缩放。

| 角色 | 字体 | 规格 | 用途 | `HiFont` 入口 |
|---|---|---|---|---|
| note | Geist Regular | 16/24(zh 16/28) | 用户文字、条正文 | `.hiNote` (= `.sh(.base)`) |
| note-strong | Geist SemiBold | 16/24 | 条标题 | `.hiNoteStrong` |
| answer | Geist Regular | 15/24(zh 15/26) | **Ask 长回答正文**(保护可读性,不用 mono) | `.hiAnswer` |
| margin | Geist Mono Regular | en 12/18;**zh 13/20(PingFang 回退,不强求等宽)**;`mutedForeground` | Hi 批注 | `.hiMargin` |
| stamp | Geist Mono Medium | 11/13 caps +0.06em;zh 章用 12pt 两字(10pt 低于可读下限,已上调) | 章、条标签栏、日页眉 | `.hiStamp` |
| time | Geist Mono Regular | 11/14 tabular | 页边时间、计时器 | `.hiTime` |

规则:mono **只**用于 margin / stamp / time / ID / 代码样式占位符;正文与回答永不 mono。上限:`stamp`、`time` 封顶 `.xxxLarge`;`note`、`margin`、`answer` 到 AX5。批注对比度 ≥4.5:1(`mutedForeground` light #737373 on #FFF = 4.74,dark #A1A1A1 on #0A0A0A ≈ 7.6,满足,**不得再淡**)。设置项「批注字号 +1」放 E4。

### 2.3 面与线

| 元素 | 规格 | token |
|---|---|---|
| 页面 | 纯 `background`,无纹理、无阴影 | `Color.sh.background` |
| 条 | 1px 边框、圆角 `ShRadius.sm`(6)、无填充;标签栏底 `muted` 50% | `Color.sh.border` / `muted` |
| 批注竖线 | 1px,`border`,Hi 文字左缩进 12pt | `Color.sh.border` |
| 折线 | 1px 虚线 `[3,3]`,`border` | 同上 |
| 横格线 | **只**在输入行与空页:`border` 40% | 同上 |
| 高亮(引用跳转/搜索命中) | 背景 `accent` 脉冲 600ms | `Color.sh.accent` |
| 玻璃 | **只有**页眉滚动后的系统 glass;输入行/待办夹不用玻璃,背景用 `background` 渐变遮罩(顶部 12pt 渐隐) | 系统 |
| 阴影 | 无(`shShadow` 不使用) | — |

### 2.4 章(stamp)集合

两档颜色:`foreground`(默认)、`mutedForeground`(次要)。**无红、无绿**。

**默认态不留章(降噪总规则)**:`SAVED` 是默认成功态,章落下后保持 1.2s 即淡出为 0(VoiceOver 仍播报「已存」),**不常驻**;下文线框里的 `[已存]` 仅表示 1.2s 内的瞬态。常驻的章只表示**非默认**状态:`LIVE / RUNNING / WAITING / QUEUED / DRAFT / DONE / ALLOWED / DENIED / FAILED / RETRY / NOT SAVED / EXPIRED / DUP / LOCAL`。这样一屏条流不会变成一排章。
- 描边章:`SAVED 已存` `DONE 完成` `DENIED 已拒` `ALLOWED 已允` `QUEUED 待发` `DRAFT 草稿` `RUNNING 进行中` `LIVE`(前缀 brand 红点)`RETRY 重试` `NOT SAVED 未保存` `FAILED 失败` `EXPIRED 已过期` `LOCAL 本机` `DUP 重复`。
- **反相章**:`WAITING 待批` —— `foreground` 实心底、`background` 字;全流唯一实心块。dark 下为白底黑字。
- 动画:scale 1.15→1.0 + 透明度,120ms `Motion.smoothOut`;**无旋转**。Reduce Motion:无 scale,仅淡入。
- AX 字号(≥ accessibility1):章去掉描边框,变为前置 mono 文字 `[待批]`,保证不挤压。

### 2.5 色彩用法(light + dark)

| 用途 | light | dark | 说明 |
|---|---|---|---|
| 正文 | foreground #0A0A0A | #FAFAFA | |
| Hi 批注 | mutedForeground #737373 | #A1A1A1 | 不再淡 |
| 线/边框 | border #E5E5E5 | 白 10% | 高对比模式自动加深(已有) |
| 反相章 | #0A0A0A 底 | #FAFAFA 底 | |
| **品牌红 brand** | #F52717 | #FF3B2B | **仅** logo、`LIVE` 点、波形录制中、未读点 |
| destructive | #E7000B | #FF6467 | **仅**E4 内「清空全部/删除所有数据」的确认按钮文字;页内删除走系统 `Menu(role: .destructive)`(系统自渲染);不用于章/错误。注:它不是品牌红,不得出现在流内 |
| success | #16A34A | #22C55E | **不使用**(`SAVED` 是中性章,无 Toast) |
| 错误 | foreground 一行 + 一个动作 | 同 | 统一语法:中性一行 + 一个动作,不红 |

**零新增色值。** 新增语义别名放 `Theme/NoteTokens.swift`:

```swift
public enum HiNote {
    public static let rail: CGFloat = 44          // 页边栏宽
    public static let gutter: CGFloat = 16        // 页面左右边距
    public static let contentX: CGFloat = 60      // gutter + rail
    public static let annotationInset: CGFloat = 12
    public static let rowGap: CGFloat = 12        // 行间(同簇 6)
    public static let slipRadius = ShRadius.sm
    public static let hold: Double = 0.6          // HiHoldToConfirm 秒
    public static let undoSeconds: Double = 5
    public static let foldAfterDays = 3           // 早于此的日默认折叠
    public static let inactiveStamp = Color.sh.mutedForeground
    public static let ruled = Color.sh.border.opacity(0.4)
}
```

### 2.6 动效个性:「落笔」

新内容像被写上去,不是弹出来。全部用 `Motion` 现有令牌(无新曲线):

| 场景 | 动效 | 令牌 |
|---|---|---|
| 新行/条落入 | `blurFade(blur: 2, dy: 6)` | `Motion.fast`(0.15)+`smoothOut` |
| 章落下 | scale 1.15→1 + fade | 120ms `smoothOut` |
| Hi 批注 | 行级 stagger | `Motion.stagger` 0.04s/行 + blurFade |
| 条展开/折叠 | height spring | `Motion.smooth`(.482/1.0) |
| 条→全屏 E1/E2 | `matchedTransitionSource` + `navigationTransition(.zoom)` | 系统 |
| 主按钮图标 | MorphIcon | `MorphSpring.snappy` |
| 任务步骤图标 | MorphIcon circle-dashed→loader→check | snappy |
| 搜索进入 | 输入行图标 search→x;无关条收拢为 `· · · N hidden` | `Motion.base` |
| 引用跳转 | ScrollViewReader 滚动 + accent 脉冲 600ms | `smoothOut(0.6)` |
| 撤销行倒计时 | 细线线性 5s | linear |
| 待办夹出现 | 自下 blurFade + 高度 spring | `smooth` |
| 折叠日展开 | 行逐条 stagger(上限 8 条,其余同时) | `stagger` |

**Reduce Motion**:所有位移/scale 去掉,只留 120ms 交叉淡入;MorphIcon 直接切换;stagger 取消;录音波形改为静态电平条;脉冲高亮改为静态 accent 背景保持 1s。

---

## 3. 信息架构

### 3.1 页内(90%)

采集、回想(搜索/问 Hi)、指令(派任务/进度/审批/结果)、引导、权限预热、设置变更(`SETTING` 条)。

### 3.2 页面骨架(430pt 宽,iPhone 13 Pro Max)

```
 x=0                                                     x=430
 ┌───────────────────────────────────────────────────────┐
 │ 状态栏                                                │
 │ [smile]  ANET HI           待办 2   ⌕    ⋯            │ 页眉 h44(↓)
 │ ┌─────────────────────────────────────────────────┐  │ 两条下层便笺边缘(装饰 6pt)
 │ ├╌╌╌╌╌╌╌╌ TUE 02 DEC · 7 ╌╌╌╌╌╌╌╌┤                 │ sticky 折线
 │ 08:41 mic 接客户前再对一遍报价                        │
 │       ┃ 客户报价复核 · 00:23 · 已存                  │
 │ ...                                                   │
 │ ┌ APPROVE · Mail ─────────── ▐待批▌ ┐                │ 待办夹(固定,跨日)
 │ │ ...                               │                │
 │ ├───────────────────────────────────┤                │
 │ ▌说点什么,或按住说话             ◉    +             │ 输入行(固定,无底)
 └───────────────────────────────────────────────────────┘
```

页眉控件(≥44×44 触控):
- `smile` logo:轻点=回到最新;长按=打开 E4 档案。
- `待办 N` mono chip:仅当 N>0 出现;含待批 + 待澄清 + `QUEUED`。轻点=滚动到待办夹并展开。chip 上**无任何圆点**(不红、不中性);待批的强调只由反相 `WAITING` 章承担。
- `search`:进入搜索态。
- `ellipsis`:菜单 `类型筛选 · 跳到日期 · 导出本日`。

### 3.3 四个例外(不再增加)

| # | 例外 | 形态 | 自证 |
|---|---|---|---|
| E1 | 全屏编辑器 | `fullScreenCover`,从条 zoom 展开 | 长文/选区需完整键盘;页内编辑抢输入行焦点。>8 行内容与失败降级使用 |
| E2 | 媒体回放 | `fullScreenCover`(AVPlayer/缩放图/录屏) | 手势(缩放、拖进度)与页内滚动冲突 |
| E3 | 系统设置 | `UIApplication.openSettingsURL` | 无法避免;页内有 `PERMISSION` 条引导 |
| E4 | 档案 (Index) | `.sheet` 半屏→可上拉,`presentationDetents([.medium,.large])` | **配置账本,不是导航**:备份、权限状态、语言说明、已授权 Agent、模型来源/自带 Key、隐私检查器、关于。从 logo 长按/`⋯`/设置条的「更多」进入 |

深度最多 1;关闭=下拉,zoom 回到原位。

**E4 不是普通设置页(风格化约束)**:它是便笺的「背面」——同一页边线、同一 mono 小标 + Sans 正文、行与行之间用折线虚线分隔,**不使用** `ShRow` 的卡片/分组背景;每一项的**修改**不在 E4 内就地生效,而是写回主页形成 `SETTING` 条(关闭 E4 后可见,可撤销);E4 只负责「看状态 + 入口」。顶部一条 mono 搜索行(`找设置`)过滤各项。另含 `最近删除(7 天)`:列出软删除条目,可恢复,超期物理删除(补全 5s 撤销之后的找回路径)。

### 3.4 在无尽页里找旧东西(优先级最高的风险缓解)

1. **默认折叠旧日**:早于 `foldAfterDays`(3 天)的日只显示一行 `NOV 28 · 12 · 3 语音 4 截图 ▸`(Hi 生成的计数,来自 SQL 聚合,零成本);点击在原位展开(逐条 stagger,上限 8 条动画)。待批/钉住条永不折叠。
2. **搜索即输入**:点 `search`,输入行变过滤行(图标 morph `search`→`x`,placeholder `搜索便笺`),本机 FTS 边打边出(<150ms,首批),命中高亮,无关条折叠为 `· · · 12 hidden`;折叠日自动展开命中。**回车=搜索,不触发 Ask。** 输入非空时上方出现 `问 Hi` chip:一点升级为 Ask(§5.12)。**搜索态同样有可编辑 `范围` chip**(默认全部时间;点它出 `今天 / 本周 / 上月 / 自选`),把「上个月某条东西」从「滚/翻」变成「输入关键词 + 点一下范围」(3 点内)。**可搜索字段**:文字正文、语音转写、OCR 文字、链接标题/域名/摘要、Ask 的问题与回答、任务标题与结果、批注文字(含改写后);不搜审批 payload 原文。
3. **类型 chip 行**(`⋯` 打开或搜索态自动出现,单选/多选):`全部 · 语音 · 截图 · 链接 · 任务 · 问答 · 钉住`。
4. **日期跳转**:点 sticky 折线 → 下拉**月历**(有记忆的日期下有点;左右/上下切月,点月份标题切年;顶部三个 mono 快捷:`今天 · 上周 · 上月`,点后落到该范围首日);拖右缘滚动条显示 mono 日期浮签 `NOV 28`,浮签随速度加速(月为单位)。远日期=异步重定位窗口(§9.3),重定位期间显示 `ShSkeleton` 三行,≤250ms。
5. **钉住**:钉住条在其日页眉下方出现 `钉住 2 ▸` 折叠行;全局 `钉住` chip。
6. **DAY NOTE**:每日首次进入后或 21:00 前后,Hi 在当天末尾写一条可折叠的 `DAY NOTE`(3 行:条数、待办、未完成任务),是当天书签。
7. **自然语言**:`问 Hi` 时时间词被解析为**可编辑时间范围 chip**(`RANGE NOV 24 – 30  ✎`)(嫁接自 B);改它重新检索。
8. **回到最新**:离底部 >2 屏时,输入行上方出现 `arrow-down` mono 小钮(带未读数)。
9. **主题提议(后续,v0.2+)**:仅当 ≥3 条相似,在批注里以提问提议 `加上标签「报价」?`;打标签是视图过滤,不是移动内容。

### 3.5 手势(快捷方式,全部有等价长按菜单与 VoiceOver 自定义动作)

| 手势 | 作用 | 限制 |
|---|---|---|
| 轻点条标签栏 | 展开/折叠 | |
| 轻点自己的正文 | 就地编辑(一次只开一个,>8 行转 E1) | |
| 轻点 Hi 批注 | 三联:`接受 / 丢弃 / 再来`;接受或手动改字后**批注变成你的墨**(竖线消失、字色升为 foreground) | |
| 长按行/条 | 菜单:复制 · 钉住 · 看发给模型的版本 · 分享 · 删除 | 唯一必须可发现的入口 |
| 右滑 | 软删除 + 5 秒撤销行 | 仅纯文字行与采集条;**任务/审批条不滑动** |
| 左滑 | 钉住 | 同上 |
| 下拉(在顶) | 载入更早一日 | |

滑动实现为自定义 `HiSwipeRow`(`DragGesture`,水平主导且位移 >16pt 才捕获,不与竖滚冲突;**M0 spike 必验**);SwiftUI `swipeActions` 仅 `List` 可用,故不依赖。

---

## 4. 采集/回想/指令的统一模型

### 4.1 条(slip)通用结构

```
 ┌ KIND · 副标签 ────────────────── [章] ┐   标签栏 h24,muted 50%,mono
 │ 正文区(Sans)                          │
 │ ...                                    │
 │ [chip] [chip]                          │   动作 chip,最多 2 个
 └────────────────────────────────────────┘
   ┃ Hi 批注(mono,≤2 行,可展开)
```
- 条内**最多 2 个按钮**;主按钮永远在**安全侧**(`取消/拒绝` 在左)。
- 条不覆盖页边栏;页边栏的时间/来源图标属于该条首行。
- 条宽 = 430 − 60 − 16 = 354pt。
- **两种「簇」不要混淆**:(a)rail 时间簇——间隔 ≤30 分钟且同日,只决定是否显示时间;(b)`STACK` 折叠簇——**同种类**(截图/语音/照片)≥3 条且相邻间隔 ≤10 分钟,才折叠为 `HiCluster`。待批/任务/审批条永不进 STACK。
- **条正文行数上限(折叠态)**:语音/OCR/摘要 2 行;链接标题 2 行;文字行 6 行(超出 `展开 ▾`,>8 行展开进 E1);Ask 回答折叠态 6 行 + `展开 ▾`,引用 chip 始终完整。

### 4.2 页边栏规则

- 每条首行在 rail 显示 mono 时间 `14:02`;**同一簇内(间隔 ≤30 分钟且同日)只首条显示时间**,其余显示 12pt 来源图标。
- 来源图标(Lucide):`mic` `image` `link` `clipboard` `camera` `share-2` `monitor-play` `bot`(Agent 来源) `pen-line`(手写文字)。
- 未读点:Hi 主动产生且用户未见——**仅** Agent `RESULT`、待批审批、失败的 Ask/任务(DAY NOTE 与普通批注**不**产生未读点,保持沉默) → rail 右上 6pt brand 红点;条进入视口 ≥1 秒熄灭(0.2s fade)。
- AX 字号:rail 消失,时间/图标改在条标签栏左端。

---

## 5. 逐块规格

> 符号:`▌`=光标;`┃`=Hi 批注竖线;`▐x▌`=反相章;`[x]`=描边章或按钮。线框为 430pt 宽,每字符 ≈ 7pt。
> 所有文案 zh / en 成对;en 小写起头的 mono 批注可用,章永远大写。
> 通用无障碍:VoiceOver 顺序=页眉 → 待办夹(如有)→ 流(自旧到新,默认焦点落在最新)→ 输入行;每条读作「种类,时间,正文,状态,可用动作」。

### 5.1 页眉 `HiNoteHeader`

| 状态 | 表现 |
|---|---|
| 默认 | smile logo(brand 红,唯一红色常驻)+ `ANET HI` mono + 右侧图标;背景透明,下沿两条下层便笺边缘 |
| 滚动后 | 背景系统 glass,边缘线隐藏 |
| 搜索态 | 标题区变 `搜索` mono,`search`→`x` |
| 待办 N>0 | `待办 N` / `WAITING N` chip(outline,mono)出现 |
| 离线/未配对/无模型 | **页眉永不显示**状态(无 wifi-off) |

a11y:logo 读「ANet Hi,回到最新」,hint「长按打开档案」。

### 5.2 日折线 `HiDayBreak`

```
 ├╌╌╌╌╌╌╌╌╌╌ TUE 02 DEC · 7 ╌╌╌╌╌╌╌╌╌╌┤        今天
 ├╌╌╌╌╌╌╌╌╌╌ 周二 12月2日 · 7 条 ╌╌╌╌╌╌╌╌┤     (zh)
 ├╌╌╌ NOV 28 · 12 · 3 语音 4 截图  ▸ ┤          折叠态
```
- sticky(当日)。点击→日历下拉。zh 日期格式用系统 `Date.FormatStyle`。
- 空日不显示。

### 5.3 纯文字行 `HiNoteLine`

```
 14:02 周五前把 demo 发给小林
       ┃ 周五 12-05 · 小林                     ← 批注(仅有价值时)
```
- 保存即有:行落入 + rail 时间 + `SAVED` 章落下 1.2s 后淡出(不留痕,见 §2.4)。
- 长文字行(>6 行)折叠态显示前 6 行 + `展开 ▾`;展开内联,>8 行内容的编辑进 E1。
- 状态:`saving`(行半透明 60%,<300ms)→ `saved`;失败 → 行尾 `NOT SAVED` 章 + chip `重试`(**不吞字**,文本保留在输入行)。
- 批注三种语气:`已存`(默认不显示)、`改为:`(Hi 改了你的字:浅灰下划线;点按看原话,`还原`)、`建议:`(次级 chip,一次一个)。

### 5.4 输入行 `HiComposer`(固定,无背景)

```
 默认      ─────────────────────────────────────────────
           ▌说点什么,或按住说话                  ◉    +
 打字      ─────────────────────────────────────────────
           [问 Hi]                                          ← 仅非空时,行上方 chip
           给小林发 demo▌                         ↑    +
 录音(按住)  ● 00:12 ▁▃▆▃▁▂▅  ← 左滑取消  ↑上滑锁定      ■
 录音(锁定)  ● 00:47 ▁▃▆▃▁▂▅  「…含税还是…」         ■
 附件      [shot.png ×] [link ×]▌                  ↑    +
 S&T       ◉ SHOW & TELL 00:08  正在录屏              ■
 搜索      search  搜索便笺▌                          ×
 展开 +    照片  截图  录屏讲解  粘贴  拍照              (行上方,mono 动词)
```
- **主按钮**(右,44×44):`mic`(idle)→`audio-lines`(按住)→`square`(锁定/停止)→`arrow-up`(有文字);MorphIcon `snappy`。
- **回车键 = 保存**(键盘 `submitLabel(.send)`,标签「保存 / Save」);**换行**:键盘附件条左侧的 mono 键 `↵ 换行`、或外接键盘 ⇧Return;粘贴的多行文本保留换行。设置 `回车键:保存 / 换行`(默认保存,E4「显示」)。**`↑` 按钮长按**弹 `Menu`:`保存 · 问 Hi · 交给 Agent`(加速器,不是唯一入口)。
- `问 Hi` chip(outline,mono)只在文本非空时出现在输入行上方,**从不自动选择**;文本以 `?`/`?` 结尾时 chip 变 primary 反相(仅视觉强调)。点它=§5.12。
- 轻点 mic = 开始并**锁定**;按住 = 按住说话,松手结束;左滑取消,上滑锁定。
- `+` 在输入行上方展开 mono 动词行(非 sheet):`照片 image · 截图 scan · 录屏讲解 monitor-play · 粘贴 clipboard · 拍照 camera`;点后收起。照片=系统 `PhotosPicker`(无需相册权限);截图=选最近截图;粘贴=系统 `PasteButton`(无系统弹窗)。
- 剪贴板有链接/图片:行上方出现一枚 `PasteButton` 风格 chip `粘贴 mp.weixin…`(只提示一次/变化一次)。
- **`交给 Agent` chip**:仅当本机规则检测到命令动词(zh:发/约/订/提醒/整理/帮我…;en:send/book/remind/schedule/draft…)时与 `问 Hi` 并排出现,否则不出现(降噪);`↑` 长按菜单中始终可选。点后进 §5.13 草稿条。
- **`/` 命令**:输入行首输入 `/` 展开 mono 动词列表(`/设置 云端提问 · /设置 模型 · /权限 · /备份 · /最近删除 · /档案`),**确定性命令,不是自然语言猜测**;选中后在页内生成 `SETTING` 条(§5.17)或打开 E4 对应行。这让设置也在对话里,同时可被发现(`+` 行末也有 `更多 /`)。
- Hi 解析 chip(Things 式):`周五 · 小林 · Mail`,可点掉,保存后成批注。**仅 v0.1 做日期**(`NSDataDetector`,本机、<50ms);人名/Agent 解析属 v0.2。
- **限额**:附件 ≤10 个,超出时 `+` 行禁用并批注 `一次最多 10 个`;单段录音 ≤60 分钟,到点自动保存并续开新段(批注 `已存 60 分钟 · 已续录`);文字单条 ≤20k 字,超出提示拆分(粘贴时自动存为文本文件条 `FILE`)。
- **方向**:v0.1 仅竖屏,iPhone only;不适配横屏/iPad(写入 §14 D6)。
- 路由提示 `将交给 Mail · T1` 仅在检测到命令意图并点了 `交给它` 之后出现(不在打字时)。
- **冷启动默认待录**(设置项 `启动时:待录 / 键盘`,默认待录)。**不自动弹键盘。**
- 键盘出现:输入行随键盘上移(`safeAreaInset(.bottom)` 的**透明**容器,行内无背景),流内容最后一条自动保持可见。

| 状态 | 表现与文案 |
|---|---|
| 麦克风/语音被拒 | 输入行上方 `PERMISSION` 条(§5.16 denied 版),mic 图标变灰仍可点击(再次引导) |
| 转写进行中 | 语音条内 `转写中…`(§5.5),不阻塞输入 |
| 离线/无模型 | 输入行无变化;`问 Hi` 降级 §5.12 |
| 录音中被打断(来电) | 自动停止并保存已录部分,条印章 `SAVED` + 批注 `被打断 · 已存前 00:18` |
| 存储满 | `NOT SAVED` + `释放空间`(打开系统存储设置) |

a11y:主按钮标签随状态变:`开始录音 / 停止录音 / 保存`;AX 字号时 `+` 动词行改垂直列表。

### 5.5 语音条 `HiSlip(.voice)`

```
 录制中:
 08:41 ┌ VOICE ─────────────────────── ● LIVE ┐
       │ 00:12  ▁▃▆▃▁▂▅▃▁                      │
       │ 「…报价那里再核对一下含税还是不…      │  实时转写,灰
       └───────────────────────────────────────┘
 完成:
 08:41 ┌ VOICE · 00:47 ──────────── [已存] ┐
       │ ▶ ▁▃▆▃▁▂▅▃▁▂                          │
       │ 接客户前再对一遍报价,含税价和…        │  转写前 2 行
       │ 展开 ▾                                │
       └───────────────────────────────────────┘
       ┃ 客户报价复核 · 本机转写
```
状态:`LIVE`(红点 + 计时)→ `转写中…`(波形保留,正文 skeleton)→ `SAVED` 章 + 前 2 行 → 失败 `RETRY 重试`(音频保留,「转写没成功 · 重试」)。录音红点是唯一大面积红色。点 ▶ 就地播放(不进 E2);展开显示全文,可选择复制;长按转写文字 = 编辑(E1)。
a11y:读作「语音,时长 47 秒,已存,正文…」,播放按钮标签「播放」。

### 5.6 截图/照片条 `HiSlip(.shot / .photo)`

```
 10:30 ┌ SHOT · 屏幕截图 ───────────── [已存] ┐
       │ ┌─────┐ 订单号 8832-1190              │
       │ │thumb│ 实付 ¥1,280.00                │  OCR 前 2 行
       │ └─────┘ 11-30 · 来自相册               │
       │ [发票]  [加到日程]                      │  识别 chip,≤2
       └─────────────────────────────────────────┘
```
- 缩略图轻点 → E2。OCR 全文展开可复制。重复(哈希相同)→ 原条显示 `DUP` 章,不新增条。
- **簇**:同一小时内 ≥3 张截图/短语音折叠为 `HiCluster`:`STACK · 3 张截图 10:30–10:34` + 缩略图并列(最多 4),轻点原位展开。
- **汇总行**(打开 App 时、自上次打开后自动入库的截屏):`截屏 3 张已入库 · 2 张重复已合并 ▸`(一行,非通知,点开簇)。
- 状态:`processing`(OCR 中 skeleton 行)、`SAVED`、OCR 失败不报错(仅无文字,批注 `没认出文字`)。
- 相册未授权:见 §5.16(`PERMISSION` 条,「截屏自动入库」预热)。

### 5.7 链接条 `HiSlip(.link)`

```
 09:15 ┌ LINK · 微信 ──────────────── [已存] ┐
       │ 关于新一代…(标题,note-strong)        │
       │ mp.weixin.qq.com                      │
       └───────────────────────────────────────┘
       ┃ 摘要稍后在本机生成
```
- URL 一律识别为 LINK;抓取标题/封面在本机请求,失败仍保留链接(章不变)。来源 App 记入 rail(`share-2` + 批注 `来自 微信`)。

### 5.8 Show & Tell 条 `HiSlip(.showAndTell)`

```
 进行中 ┌ SHOW & TELL ───────────────── ● LIVE ┐
        │ 00:08 屏幕录制中 · 同时在听你讲        │
        │ 「这里的按钮位置不对,应该…」           │
        └────────────────────────────────────────┘
 完成   ┌ SHOW & TELL · 01:12 ─────────── [已存] ┐
        │ [帧1][帧2][帧3][帧4]                   │  关键帧(本机选取)
        │ 转写: 这里的按钮位置不对…              │
        │ [交给 Agent 改这一页]                  │  建议 chip(次级)
        └────────────────────────────────────────┘
```
状态补充:系统 picker 被取消 → 该条淡出,批注 `已取消 · 没有录屏`;录屏中被系统结束(如来电)→ 保存已录部分,批注 `被打断 · 已存前 {t}`;模拟器/不支持 → 批注 `这台设备不能录屏`,条消失。
开始前 Hi 写一条批注:`系统会让你选「整个屏幕」,点开始即可 · 3 秒后开录`。点帧 → E2。

### 5.9 Hi 批注 `HiMarginNote`

规格:左缩进 12pt + 1px 竖线;`.hiMargin`;≤2 行,更长 `展开 ▾`;出现用 stagger。
交互:轻点 → 内联三联 `接受 / 丢弃 / 再来`(mono chip);接受或直接改字 → 竖线 fade out(160ms)、字色→foreground(**变成你的墨**)。
a11y:前缀「Hi 的批注:」。

### 5.10 撤销行 `HiUndoRow`

```
 ┌╌ 已删除 · 撤销 ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌┐
 └▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬ 5s 倒计时线
```
原位替换被删条(不用 Toast,不遮输入行);超时塌缩;点 `撤销` 条原位 blurFade 回来。同时只保留最近 3 个。a11y:`已删除,撤销,按钮`,倒计时线不读。

### 5.11 待办夹 `HiPendingTray`(嫁接 B)

固定在输入行上方、跨日 sticky;内容 = 待批(反相章)> 待澄清 > `QUEUED` 待发(折为一行 `待发 3 ▸`)。
- 多条时只展开最紧迫一张,其余折为 `另有 2 条待批 ▸`。
- 处理后条缩成三行落回其时间线位置(章 `ALLOWED`/`DENIED`),待办夹塌缩。
- **持久入口**:页眉 `待办 N` chip。通知全关时也成立。
- a11y:待办夹在 VoiceOver 顺序最先,作为 `landmark`(`accessibilityAddTraits(.isHeader)`)。

### 5.12 问 Hi(Ask)条 `HiSlip(.ask)`

触发:点输入行上方 `问 Hi` chip(语音:录完的 VOICE 条上出现 `问 Hi` chip,以转写为问题,可先编辑)、`↑` 长按菜单、Siri `问 Hi`;**回车不触发,不从语音内容里猜关键词**(与 P7 一致)。

```
 11:20 上周和老王讨论的方案是什么?
       ┌ ASK ────────────────────────── [完成] ┐
       │ RANGE NOV 24 – 30  ✎                   │  可编辑时间范围
       │ 11-27 的会议里,你们讨论了三个方案,    │  .hiAnswer(Sans 15,非 mono)
       │ 倾向方案二[1];老王要求下周补成本表[2]。│
       │ [1] 11-27 语音 · 会议        ↗        │  HiCitationChip
       │ [2] 11-28 文字 · 补成本表    ↗        │
       │ ───────────────────────────────────── │
       │ shield-check 用了 2 条记忆 · 已脱敏 3 处│  HiPrivacyLine
       │ 发送至 DeepSeek · 本机还原             │
       └─────────────────────────────────────────┘
       ┃ 接着问…
```
- 顺序:引用 chip 先出现 → 回答行级 stagger 流出 → 隐私行最后。
- 引用点按:页面滚动到原条 + accent 脉冲 600ms;原条若被折叠/过滤自动展开。
- 日常显示本机「复敏」后的正常文字;占位符 `‹PERSON_1›`(outline `ShBadge`)只在长按 `看发给模型的版本` 与 E4 隐私检查器(Face ID 后三栏)出现。
- 长按回答:复制 · 重来 · 钉住。
- 追问:就是输入行(批注 `接着问…` 只是提示)。

| 状态 | 表现 |
|---|---|
| 检索中 | 条标签 `ASK · 检索中`,引用位 3 个 `ShSkeleton` |
| 回答中 | 引用已出,正文 stagger |
| 无相关记忆 | 正文 `没找到相关记忆。` + chip `改为搜索 "…"` |
| 离线 / 无模型 / 未设 Key | 标签 `ASK · 本机`;内容=相关记忆列表(同引用 chip 样式);批注 `没有网络 · 先给你相关的记忆`(无 Key:`没有可用的云端模型 · 先用本机检索` + chip `设置`) |
| 部分外发被阻断 | 隐私行下 `2 条因含敏感信息未发送 ▸`(点开列出两条) |
| P0 原文需外发 | **单独成条** `APPROVE`(§5.15),绑定具体记忆,不与其他审批合并 |
| 失败 / 流式中被杀进程 | 条印章 `FAILED` + chip `重试`;批注一行原因(不暴露原始 error 字符串);重启后 `streaming` 状态的 ask 统一落为 `failed` |
| 引用的记忆已被删除 | 该 chip 灰显 `已删除`,不可跳转;回答文字保留(事实不重算) |

### 5.13 派任务:草稿条 `HiSlip(.taskDraft)`

触发:建议 chip `交给它`、或用户在条上长按 `交给 Agent`、或输入明显命令后点 `交给它`。**永远出确认条至少一次。**

```
 ┌ TASK · 新建 ────────────────── [草稿] ┐
 │ 周五前把 demo 发给小林                 │
 │ ───────────────────────────────────── │
 │ 交给   Mail Agent  ▾                   │  ShSelect 风格内联展开
 │ 信任   ▮▯▯▯  每步询问 · T1             │  HiTrustMeter
 │ 到期   周五 12-05                      │
 │ 将发送 本条文字 + demo.key             │
 │ 隐私   已脱敏 1 处                     │
 │ ───────────────────────────────────── │
 │ [取消]                       [下发 →]  │  取消左(默认焦点)
 └────────────────────────────────────────┘
```
- 未配对(今天的现实):标签 `TASK · 待发送`,右键变 `存为待发送`,章 `QUEUED`,批注 `还没连上 ANet · 先存着,连上就发`。Agent 选择显示 `任意可用 Agent`(灰)。**无任何 `SENT`/`RUNNING` 假状态。**
- **连上后不静默发送**:配对成功后,所有 `QUEUED` 任务汇入待办夹一行 `待发 N · 全部下发 / 逐条看`,**必须用户确认**才下发(P7:外部副作用先确认)。`QUEUED` 条随时可 `编辑` / `撤回`(撤回=软删除回草稿)。
- 演示模式(设置 E4 `演示 Agent`,默认关,仅 DEBUG/内测):`DemoANetClient` 模拟 Mail Agent 的排队→运行→待批→完成,用于评审与截图。
- 信任调整:点 `信任` 行 → 内联展开 4 档 `只看 / 每步询问 / 本任务可信 / 自动(限范围)`;**降档零摩擦;升 T2 需确认;升 T3 需 Face ID + 范围 + 到期,无永久 T3**。缺省 T1 在其他场合**不显示**徽标(省噪)。
- 通知预热:首个任务**下发后**才出 `PERMISSION · 通知`(§5.16)。

### 5.14 任务进度条 `HiSlip(.task)`

```
 ┌ TASK · Mail ─────────────────── [进行中] ┐
 │ 周五前把 demo 发给小林                   │
 │ ✓ 找到 demo.key                          │  check
 │ ✓ 起草邮件                               │
 │ ◌ 等待发送…                              │  loader(旋转)
 │ ▮▯▯▯                                     │  仅非 T1 才显示
 └──────────────────────────────────────────┘
```
- 条在原位更新,图标用 MorphIcon(`circle-dashed`→`loader`→`circle-help`(等你)→`check`/`x`)。
- 折叠态只显示当前一行(默认,已完成步骤折叠为 `✓ 2 步`),轻点标签栏展开。
- 完成:章 `DONE`;条折叠成 2 行;**结果以一条新的采集条写回页末**(`RESULT`,来源 `bot`,批注 `来自 Mail Agent · 已存入记忆`),成为普通记忆(带未读红点)。
- 失败:`FAILED` + `[重试] [改派]`。取消中:`RUNNING` 章 → `已取消`。
- Live Activity 同步(§10.3)。

### 5.15 审批条 `HiSlip(.approve)`

```
 ┌ APPROVE · Mail ──────────────── ▐待批▌ ┐
 │ 要把邮件发给 xiaolin@…                  │
 │ 内容 14 行 · 附件 demo.key (2.1 MB)     │
 │ 风险  ▮▮▯ 中 · 对外发送                 │
 │ 将发出的内容  看脱敏后版本 ▾            │
 │ ─────────────────────────────────────── │
 │ [拒绝]                    [允许一次 ▾]  │
 │        按住 0.6 秒 · 本任务都允许(T2)    │
 └──────────────────────────────────────────┘
```
- 一句话讲清**动作 · 对象 · 风险**;`拒绝`(outline,左)默认焦点;`允许一次`(primary,右)的 chevron 含 `允许一次 / 本任务都允许(升 T2)/ 限时允许`。**没有「总是允许」**。
- **高风险**(对外发送原文、付款、删除、不可撤回):右键改为 `HiHoldToConfirm`:按住 0.6s,按钮内环形填充,期间 `Haptics.select` 渐密,完成 `Haptics.success`;**不弹二次对话框,不做滑动批准**。
- 锁屏/Live Activity:低风险给 `允许一次`/`拒绝`;**高风险只给 `打开`**(必须解锁并 Face ID)。
- 同一任务多次审批合并为一条(条内逐项);**P0 原文外发永远单独一条**。
- 过期:未处理超过设定时限(默认 24h)→ 章 `EXPIRED`,视同拒绝,Agent 收到 `denied:expired`。**永不自动批准。**
- 已处理:`ALLOWED`/`DENIED`(描边章),条缩成三行落回时间线。
- 三类通知之一(§10.5)。

### 5.16 权限与引导条 `HiSlip(.permission)`

```
 ┌ 麦克风 ─────────────────────── [需要] ┐
 │ 要录音,需要麦克风和语音识别。          │
 │ 音频与转写只存在这部手机上。            │
 │                          [继续]        │  → 系统弹框
 └─────────────────────────────────────────┘
 被拒后:
 ┌ 麦克风 ─────────────────────── [关闭] ┐
 │ 麦克风已关闭 · 打开设置                 │  → E3,不重复弹
 └─────────────────────────────────────────┘
```
**补充状态**:

| 状态 | 表现 |
|---|---|
| 相册 Limited | `PERMISSION · 相册 [部分]`:`只读到你选的照片 · 管理`(`PHPhotoLibrary.presentLimitedLibraryPicker`,一行,不重复) |
| Live Activity 被关 | 页内无任何提示;录音照常,状态由系统橙点 + 控件 toggle 状态承担;E4 权限行显示 `实时活动 关`+`打开设置` |
| 通知被关 | 页内无打扰;待办夹 + 页眉 `待办 N` 承担(P6);E4 显示一行说明 |
| 语音识别模型未就绪(SpeechAnalyzer 首次需下载 zh/en 资源) | 语音条正文 `语音模型下载中…`,录音照常保存;就绪后自动补转写 |
| Face ID 不可用 | 回退设备密码;都不可用 → T3 与隐私检查器不可用并说明 |

顺序(**用到才问**,首启 0 弹窗):麦克风+语音(首次录音)→ 相册(开启截屏自动入库;优先 Limited)→ 屏幕录制(首次 S&T)→ 相机(首次拍照)→ 通知(首个任务下发后)。每条文案见 §8。

### 5.17 设置条 `HiSlip(.setting)`

```
 ┌ SETTING ──────────────────────── [完成] ┐
 │ 云端提问   开 → 关                       │
 │ 之后只在本机作答。            [撤销]     │
 └──────────────────────────────────────────┘
```
入口:输入行 `/设置 …` 命令(§5.4)/ E4 内更改 / 引导条里选择,**所有变更在页内留痕**,可撤销(撤销=反向写回)。**不做自然语言设置解析**(原稿「把模型换成本机」属猜意图,已删)。

### 5.18 引导条 `HiSlip(.setup)`

首屏(空页,键盘不弹):

```
 ├╌╌╌╌╌╌╌╌╌ TUE 02 DEC ╌╌╌╌╌╌╌╌╌┤
 14:02 ┃ 这是你的便笺。写、说、贴,什么都行。
       ┃ 我来整理。全部只存在这部手机上。
 ┌ STEP 1/3 ────────────────────── [现在] ┐
 │ 试一句。按下面的麦克风说话,或直接打字。│
 └──────────────────────────────────────────┘
 ─────────────────────────────────────────
 ▌说点什么,或按住说话                ◉   +
```
- Step 1 试一句:真实采集一条后 Hi 批注 `已存。以后控制中心也能这样存。`(目标:首条记忆 ≤60 秒)。
- Step 2 云端提问:`内置 DeepSeek(默认)/ 自带 Key / 仅本机`,segmented;自带 Key 在 E4。选后留 `SETTING` 条。
- Step 3 更快的入口(第 3 条记忆后或使用 3 天后才出现):控制中心 / 锁屏 / 背面轻点 / 截屏自动入库,每项 `添加`/`已就绪`(自检),可跳过;3 次不理后不再出现。
- 全部可跳过(`跳过` 在标签栏右),完成后留作档案可折叠。**无首屏弹窗。**

### 5.19 空页与空结果

- 空页(首启后清空):横格线 + `这页还是空的。说一句,我来记。`(en `This page is empty. Say something and I'll keep it.`)。
- 搜索空:`没找到「报价」。` + chip `问 Hi`。
- 过滤空:`这个类型下没有内容`。

### 5.20a 其余条:FILE / RESULT / DAY NOTE / 信息

```
 FILE:   ┌ FILE · PDF ────────────────────┐   RESULT: ┌ RESULT · Mail ─────────────────┐
         │ 合同_v3.pdf                    │           │ 已把 demo 发给小林(14:22)      │
         │ 2.1 MB · 12 页                 │           └────────────────────────────────┘
         └────────────────────────────────┘           ┃ 来自 Mail Agent · 已存入记忆
 DAY NOTE:
 ┌ DAY NOTE · 周二 ───────────────────┐
 │ 7 条 · 待办 1 · 未完成任务 0         │   折叠态 1 行,展开 3 行;确定性生成,不调模型
 └────────────────────────────────────┘
```
- **FILE**:标题=文件名,元信息 mono(大小/页数/类型);点开=系统 QuickLook(E2 同类全屏);超大文件(>100 MB)只存引用并批注 `只存了引用`。
- **RESULT**:普通记忆(`agentResult`),带未读点;可被搜索/引用/再次交给 Agent。
- **DAY NOTE**:当日条数 ≥3 时,在**该日已结束后的下一次渲染**(今天则 21:00 之后)作为该日最后一行**惰性生成一次并持久**;纯本机计数(条数/待办/未完成任务),**不调模型、不产生未读点、不推送**。
- **信息**:长按菜单 `信息` → 条下内联展开 mono 元信息(`2026-12-02 08:41 · 来源 微信 · 本机转写 · 1.2 MB · 条目 ID`),替代旧「记忆详情」页。
- **任务/审批条的删除**:进行中任务不可删(先 `取消`);`DONE/FAILED/EXPIRED/DENIED` 的任务条长按可 `删除`(仅隐藏记录,不影响已写回的 RESULT 记忆);审批记录不可删(审计),只可折叠。

### 5.20 E1 编辑器 / E2 媒体 / E4 档案

- **E1**:全屏,标题栏 mono `编辑`,左 `取消` 右 `完成`;正文 Sans 16;从条 zoom 展开,返回回原位。
- **E2**:全屏黑底(图/视频/录屏),双指缩放;关闭=下拉;底部 mono 元信息(时间、来源、大小)与 `分享 / 删除`。
- **E4 档案**(`ShRow` 列表,单页无二级):
  1. 本机:`记忆 1,284 条 · 占用 2.3 GB`、备份(`待定 / TBD`)
  2. 云端提问:来源三选一、`模型 DeepSeek v3`、`高级`折叠(Endpoint/Key/测试连接,**测试结果只显示 成功/失败+原因**)
  3. 隐私:`今日外发 2 次(已脱敏)`、隐私检查器(Face ID)
  4. 权限:麦克风/语音/相册/相机/通知 状态 + `打开设置`
  5. 更快的入口:同引导 Step 3 的可自检清单
  6. 已授权 Agent:列表(名称 · 信任档 · 最后使用 · `撤销`);未连接时 `ANET · 未连接  配对 [即将推出]`(置灰)
  7. 显示:批注字号 +1、启动时:待录/键盘
  8. 关于:版本、语言说明(`跟随系统 · 简体中文 / English`)
  9. 最近删除(7 天):恢复/彻底删除
  10. 实时活动 / 通知:状态 + `打开设置`

---

## 6. 关键流程(点击数与耗时)

| 流程 | 步骤 | 次数 | 反馈 |
|---|---|---|---|
| 锁屏语音 | 锁屏控件/控制中心「录一段」→(首次权限条 +1)→ 说 → 点 Live Activity ■ | **2 点**,无需解锁 | LA 红点计时+实时转写;停止时 success;打开 App 见 VOICE 条 |
| App 内语音 | 热启动 → 点 ◉ → 说 → 点 ■ | **2 点**(按住=1 手势) | 条增长;■ 时 success + `SAVED` |
| 快速文字 | 打开(待录)→ 点输入行 → 写 → 回车 | **3 步**;控制中心「快速写」直达键盘 = 2 步 | 行落入 + 0.4s `SAVED` |
| 微信分享 | 分享 → 选 Hi | **2 点**,零确认页 | 扩展 slip `SAVED` 0.8s 后自动返回;失败不关闭 |
| 截图自动入库 | 截屏 | **0 点**(已授权) | 打开 Hi 见汇总行 |
| Show & Tell | 控制中心「讲给 Hi」→ 系统 picker 3 点 → 3s → 讲 → 停止 | ≈5 点(系统决定) | LIVE 条;完成关键帧 |
| 搜索 | 点 search → 输入 → 点命中 | 2–3 | 命中高亮 |
| 问 Hi | 输入 → 点 `问 Hi`(语音:说完点 `问 Hi`) | **1 次额外点击** | 引用→回答→隐私行 |
| 派任务 | 点建议 chip → 核对 → `下发` | **2 点**(未配对:`存为待发送`) | DRAFT→(QUEUED/RUNNING) |
| 批准 | 通知/待办夹 → `允许一次`;高风险按住 0.6s | **1 点 / 1 次长按**;中位 ≤5s | 章落下 + success |
| 找上周的东西 | 点日折线 → 点日期 | **2 点** | 窗口重定位 |
| 删除 | 右滑(或长按→删除) | 1 | 撤销行 5s |
| 找上个月的东西 | 点 search → 输入关键词 →(可选)点 `范围 上月` → 点命中 | **3 点** | 命中高亮、折叠日自动展开 |
| 不知道关键词 | 点日折线 → `上月` 快捷 → 点日期 | **3 点** | 月历有记忆日带点;DAY NOTE 作书签 |
| 改一个设置 | 输入 `/` → 选项 | **2 点**(留 `SETTING` 条,可撤销) | 页内留痕 |
| 用键盘存文字(控制中心 `快速写`) | 点控件 → 写 → 回车 | **2 步** | 行落入 |

---

## 7. 动效、触感

### 7.1 触感图(`.sensoryFeedback` / `Haptics`)

| 事件 | 触感 |
|---|---|
| 开始录音 | impact medium |
| 锁定录音 | impact light |
| 保存成功(录音停止、分享落盘、文字回车) | success |
| 取消录音 | warning |
| 章落下 DONE/DENIED/ALLOWED | impact light |
| 高风险按住 | selection 渐密 → 完成 success |
| 失败(每次操作至多 1 次) | error |
| 撤销触发 | impact light |
| 滚动、折叠、chip 切换 | 无 |

### 7.2 Reduce Motion / Reduce Transparency / 增强对比度

- Reduce Motion:见 §2.6。
- Reduce Transparency:页眉 glass → 实色 `background` + 1px 底线。
- 增强对比度:`border` 已有高对比分支;章描边升 1.5pt。
- **按住类操作的无障碍替代**:`HiHoldToConfirm` 在 VoiceOver / Switch Control / Voice Control 下改为**两步确认**:第一次激活→按钮标签变 `再点一次确认(5 秒内)`,第二次才执行,不弹对话框;按住录音同理,VO 下 mic 为点按锁定录音。
- **触控目标**:条内 chip、章、`展开 ▾` 视觉可小,但命中区 ≥44×44(`contentShape` + 垂直外扩),相邻 chip 间距 ≥8pt。
- **VoiceOver 导航**:提供 Rotor `日 / 条 / 待办 / 批注`;日折线读作标题(heading);Hi 批注读前缀「Hi 的批注:」;滚动加载时用 `AccessibilityNotification.LayoutChanged` 而不是逐条。
- **Dynamic Type**:`note/margin/answer` 到 AX5;条内布局在 ≥AX1 变为纵向(缩略图在上、chip 竖排)。**Reduce Motion 下录制 `LIVE` 点不闪烁**(静态)。
- **Increase Contrast 下页边线升为 `border` 100%**。
- VoiceOver:章读作文字(「待批」);波形隐藏;`LIVE` 读「正在录音」;状态变化用 `AccessibilityNotification.Announcement`(「已存」「审批待你处理」)。

---

## 8. 文案总表(zh-Hans / en)

### 8.1 语气准则
短(批注 ≤2 行,句 ≤20 字/12 words);陈述事实不寒暄;先说做了什么再说能怎样;承认不确定;不道歉不卖萌;隐私说具体数字;不用感叹号、不用 emoji、不暴露 Remember/Execute/L0/L1/Endpoint 等内部词。

### 8.2 字符串(key 前缀按 WP 的 String Catalog 表,见 §13)

| Key | zh-Hans | en |
|---|---|---|
| composer.placeholder | 说点什么,或按住说话 | Write, or hold to talk |
| composer.search.placeholder | 搜索便笺 | Search the note |
| composer.ask | 问 Hi | Ask Hi |
| composer.send | 保存 | Save |
| composer.mic.start / stop | 开始录音 / 停止录音 | Start recording / Stop recording |
| composer.hint.lock | 上滑锁定 | Slide up to lock |
| composer.hint.cancel | 左滑取消 | Slide left to cancel |
| plus.photo / shot / tell / paste / camera | 照片 / 截图 / 录屏讲解 / 粘贴 / 拍照 | Photo / Screenshot / Show & Tell / Paste / Camera |
| paste.chip | 粘贴 {host} | Paste {host} |
| header.pending | 待办 {n} | Waiting {n} |
| day.today | 今天 | Today |
| day.count | {n} 条 | {n} items |
| day.folded | {n} · {summary} | {n} · {summary} |
| stamp.saved | 已存 | SAVED |
| stamp.done | 完成 | DONE |
| stamp.waiting | 待批 | WAITING |
| stamp.allowed | 已允 | ALLOWED |
| stamp.denied | 已拒 | DENIED |
| stamp.queued | 待发 | QUEUED |
| stamp.draft | 草稿 | DRAFT |
| stamp.running | 进行中 | RUNNING |
| stamp.live | 录音中 | LIVE |
| stamp.retry | 重试 | RETRY |
| stamp.notsaved | 未保存 | NOT SAVED |
| stamp.failed | 失败 | FAILED |
| stamp.expired | 已过期 | EXPIRED |
| stamp.dup | 重复 | DUP |
| saved.local | 已存 · 仅在这部手机上 | Saved · only on this phone |
| undo | 撤销 | Undo |
| deleted.undo | 已删除 · 撤销 | Deleted · Undo |
| voice.transcribing | 转写中… | Transcribing… |
| voice.retry | 转写没成功 · 重试 | Couldn't transcribe · Retry |
| voice.interrupted | 被打断 · 已存前 {t} | Interrupted · saved first {t} |
| shot.ocr.none | 没认出文字 | No text found |
| shots.summary | 截屏 {n} 张已入库 · {m} 张重复已合并 | {n} screenshots saved · {m} duplicates merged |
| link.later | 摘要稍后在本机生成 | Summary will be made on this phone |
| tell.hint | 系统会让你选「整个屏幕」,点开始即可 | The system will ask for "Entire Screen". Tap Start. |
| note.edit.accept / discard / redo | 接受 / 丢弃 / 再来 | Accept / Discard / Redo |
| note.changed | 已改:{orig} → {new} · 还原 | Changed · Revert |
| ask.range | 范围 {a} – {b} | Range {a} – {b} |
| ask.used | 用了 {n} 条记忆 · 已脱敏 {k} 处 | Used {n} memories · {k} redacted |
| ask.sentTo | 发送至 {model} · 本机还原 | Sent to {model} · restored on this phone |
| ask.blocked | {n} 条因含敏感信息未发送 | {n} not sent: sensitive |
| ask.offline | 没有网络 · 先给你相关的记忆 | Offline · here are related memories |
| ask.nomodel | 没有可用的云端模型 · 先用本机检索 | No cloud model · searching on this phone |
| ask.empty | 没找到相关记忆。 | Nothing relevant found. |
| ask.followup | 接着问… | Ask more… |
| ask.viewSent | 看发给模型的版本 | See what the model got |
| search.empty | 没找到「{q}」。 | Nothing for "{q}". |
| search.hidden | {n} 条已隐藏 | {n} hidden |
| task.new | 新建任务 | New task |
| task.handTo | 交给 {agent} | Hand to {agent} |
| task.send | 下发 | Send |
| task.saveQueued | 存为待发送 | Save as queued |
| task.queued | 还没连上 ANet · 先存着,连上就发 | Not on ANet yet · queued, will send once paired |
| task.cancel | 取消 | Cancel |
| task.retry / reassign | 重试 / 改派 | Retry / Reassign |
| task.result.from | 来自 {agent} · 已存入记忆 | From {agent} · saved to memory |
| trust.t0 | 只看 · T0 | Look only · T0 |
| trust.t1 | 每步询问 · T1 | Ask every step · T1 |
| trust.t2 | 本任务可信 · T2 | Trusted for this task · T2 |
| trust.t3 | 自动(限范围)· T3 | Autopilot in scope · T3 |
| approve.title | 需要你批准 | Needs your approval |
| approve.allow | 允许一次 | Allow once |
| approve.allowTask | 本任务都允许 | Allow for this task |
| approve.allowTimed | 限时允许 | Allow for a while |
| approve.deny | 拒绝 | Deny |
| approve.hold | 按住 0.6 秒允许 | Hold to allow |
| approve.risk.{low,mid,high} | 低 / 中 / 高 | Low / Medium / High |
| approve.viewRedacted | 看脱敏后版本 | See the redacted version |
| approve.openApp | 打开 Hi 处理 | Open Hi |
| approve.expired | 已过期,视为拒绝 | Expired, counted as denied |
| perm.mic.body | 要录音,需要麦克风和语音识别。音频与转写只存在这部手机上。 | To record I need the mic and speech recognition. Audio and text stay on this phone. |
| perm.photos.body | 要自动存下截屏,需要读取相册里的截屏。只读截屏,不上传。 | To save screenshots automatically I need to read them from Photos. Read-only, never uploaded. |
| perm.screen.body | 讲给我听时需要录制屏幕。录屏只存在这部手机上。 | To watch while you talk I need to record the screen. It stays on this phone. |
| perm.camera.body | 拍照需要相机。照片只存在这部手机上。 | Photos need the camera. They stay on this phone. |
| perm.notif.body | 只在三种情况通知你:需要批准、任务完成、采集失败。 | I only notify you for: approvals, finished tasks, failed captures. |
| perm.continue | 继续 | Continue |
| perm.denied.{mic,photos,camera,notif} | 麦克风已关闭 · 打开设置 (等) | Microphone is off · Open Settings (etc.) |
| setting.cloud | 云端提问 | Cloud answers |
| setting.after.local | 之后只在本机作答。 | From now on, answers stay on this phone. |
| onboard.welcome | 这是你的便笺。写、说、贴,什么都行。我来整理。全部只存在这部手机上。 | This is your note. Write, talk, paste. I'll tidy up. Everything stays on this phone. |
| onboard.step1 | 试一句。按下面的麦克风说话,或直接打字。 | Try one. Tap the mic below and talk, or just type. |
| onboard.step1.done | 已存。以后控制中心也能这样存。 | Saved. You can do this from Control Center too. |
| onboard.skip | 跳过 | Skip |
| empty.page | 这页还是空的。说一句,我来记。 | This page is empty. Say something and I'll keep it. |
| lock | 已锁定 · 只看 | Locked · look only |
| error.generic.retry | 没成功 · 重试 | Didn't work · Retry |
| notsaved.free | 空间不足,没存上 · 释放空间 | Not saved: storage full · Free up space |
| share.saved | 已存入 Hi | Saved to Hi |
| share.failed | 没存上 · 重试 | Not saved · Retry |
| composer.newline | ↵ 换行 | ↵ New line |
| composer.askAgent | 交给 Agent | Hand to agent |
| composer.menu.save / ask / agent | 保存 / 问 Hi / 交给 Agent | Save / Ask Hi / Hand to agent |
| composer.cmd.more | 更多 / | More / |
| composer.limit.attach | 一次最多 10 个 | 10 at a time |
| voice.split | 已存 60 分钟 · 已续录 | Saved 60 min · continued |
| voice.model | 语音模型下载中… | Downloading speech model… |
| tell.cancelled | 已取消 · 没有录屏 | Cancelled · nothing recorded |
| tell.unsupported | 这台设备不能录屏 | This device can't record the screen |
| range.chip | 范围 | Range |
| range.week / lastMonth / today / custom | 本周 / 上月 / 今天 / 自选 | This week / Last month / Today / Custom |
| cal.jump.lastWeek / lastMonth | 上周 / 上月 | Last week / Last month |
| setting.search | 找设置 | Find a setting |
| recent.deleted | 最近删除(7 天) | Recently deleted (7 days) |
| citation.deleted | 已删除 | Deleted |
| info.menu | 信息 | Info |
| file.refOnly | 只存了引用 | Stored as a reference only |
| daynote.title | {weekday} 小结 | {weekday} summary |
| daynote.body | {n} 条 · 待办 {p} · 未完成任务 {t} | {n} items · {p} waiting · {t} open tasks |
| perm.photos.limited | 只读到你选的照片 · 管理 | Reading only your selected photos · Manage |
| queued.confirm | 待发 {n} · 全部下发 / 逐条看 | {n} queued · Send all / Review |
| queued.edit / withdraw | 编辑 / 撤回 | Edit / Withdraw |
| hold.vo.confirm | 再点一次确认(5 秒内) | Tap again to confirm (within 5 s) |
| text.limit | 太长了 · 已存为文件 | Too long · saved as a file |
| tell.interrupted | 被打断 · 已存前 {t} | Interrupted · saved first {t} |
| goto.latest | 回到最新 | Jump to latest |
| pin.row | 钉住 {n} | Pinned {n} |
| filter.all / voice / shot / link / task / ask / pinned | 全部 / 语音 / 截图 / 链接 / 任务 / 问答 / 钉住 | All / Voice / Shots / Links / Tasks / Asks / Pinned |
| menu.copy / pin / viewSent / share / delete / info | 复制 / 钉住 / 看发给模型的版本 / 分享 / 删除 / 信息 | Copy / Pin / See what the model got / Share / Delete / Info |

(zh 章字符数固定两字;en 章全大写。)

---

## 9. 数据模型含义(给 AppModel / HiCore)

### 9.1 原则

- **不新增并行时间线。** 流 = 对 Vault 多张表的**按日只读投影**。视图只吃值类型 `StreamEntry`,不直接读 `MemoryItem`。
- **持久化**事实,**派生**呈现。

### 9.2 持久化(Vault,新增迁移 v2,均 SQLite 表,沿用 `Vault.migrate()`)

| 表 | 内容 | 与现有关系 |
|---|---|---|
| `memories`(现有) | `MemoryItem`(text/voice/screenshot/screenNarration/photo/link/file/agentResult) | 不改结构;`kind=.agentResult` 即 RESULT 条;`userText` 保存**用户原话**永不被 Hi 覆盖 |
| `annotations` | `id, memoryID?, entryRef, kind(title/entity/suggest/rewrite/info), text, original?, state(shown/accepted/dismissed/ownInk), createdAt` | 新。Hi 批注;`rewrite` 保存 `original` 以便还原;`ownInk` = 用户接受/编辑后 |
| `asks` | `id, question, rangeFrom?, rangeTo?, answer, citationIDs[], redactedCount, usedCount, model, state(searching/streaming/done/failed/local), createdAt` | 新。回答与引用是**事实**,不重新生成(「重来」产生新 ask 行并 supersede) |
| `tasks` | `id, sourceMemoryID?, title, agent?, trust(0–3), dueAt?, state(draft/queued/sent/running/done/failed/cancelled), steps[json], resultMemoryID?, createdAt, updatedAt` | 新。未配对只能到 `queued` |
| `approvals` | `id, taskID, summary, risk, kind(normal/p0raw), payload(redacted json), memoryRefs[], state(waiting/allowed/denied/expired), scope(once/task/timed), decidedAt?, expiresAt` | 新。P0 原文外发 `kind=p0raw`,不合并 |
| `setting_events` | `id, key, from, to, createdAt, undone` | 新。`SETTING` 条的来源;设置本体仍在 `kv`(`Vault.setValue`) |
| `stream_marks` | `id, kind(setup/permission/daynote/shotsSummarySeen), key, state, payload, createdAt` | 新。引导/权限条状态、DAY NOTE 内容(DAY NOTE 文本是生成物,需持久,避免重复调用模型)、汇总行已读水位 |
| `pins` | `entryRef, pinnedAt` | 新 |
| `deleted` | 软删除:`memories.deletedAt`(加列) | 5s 撤销后+7 天回收,之后物理删除 |

### 9.3 派生(不入库)

日折线(按本地日历日聚合)、折叠态的计数摘要、rail 时间可见性、簇(STACK)、汇总行(由 `memories` 中 `entry=screenshotAutomation` 且 `capturedAt` > 水位计算)、待办夹内容、`待办 N`、搜索命中高亮与 `hidden` 折叠、引用解析(`citationIDs` → 渲染时取原条)。

### 9.4 投影类型(工程契约)

```swift
// HiCore/Stream/StreamEntry.swift
public enum StreamEntry: Identifiable, Hashable, Sendable {
    case dayBreak(DayBreak)                     // 派生
    case line(NoteLineModel)                    // kind=.text
    case slip(SlipModel)                        // 其余结构化
    case cluster(ClusterModel)                  // 派生 STACK
    case summary(SummaryRow)                    // 派生 截屏汇总
    case undo(UndoRowModel)                     // 瞬态
    public var id: String { get }
}
public struct SlipModel: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable { case voice, shot, photo, link, showAndTell, file, ask, taskDraft, task, approve, result, setting, permission, setup, dayNote }
    public var id: String               // 与源表主键一致:mem_/ask_/task_/appr_/set_/mark_
    public var kind: Kind
    public var at: Date
    public var stamp: StampKind?
    public var title: String?, body: String?
    public var sourceIcon: LucideIcon
    public var annotations: [AnnotationModel]
    public var payload: SlipPayload     // 按 kind 的关联值
    public var unread: Bool
}
public struct StreamWindow { public var entries: [StreamEntry]; public var hasMoreBefore: Bool; public var anchor: String? }

public protocol NoteStreaming: AnyObject, Observable {
    func window(around day: Date, filter: StreamFilter) async -> StreamWindow
    func loadEarlier() async
    func entry(_ id: String) -> StreamEntry?               // 引用跳转
    func submitText(_ text: String, attachments: [Attachment]) async -> String   // 返回 entry id;先落盘
    func ask(_ question: String, range: ClosedRange<Date>?) -> AsyncStream<AskEvent>
    func delete(_ id: String) ; func undoDelete(_ id: String)
    func pin(_ id: String, _ on: Bool)
    func acceptAnnotation(_ id: String) ; func dismissAnnotation(_ id: String) ; func revertRewrite(_ id: String)
}
public protocol CommandCenter: AnyObject, Observable {   // WP4
    var pending: [PendingItem] { get }                     // 驱动待办夹与 header 计数
    func draftTask(from memoryID: String?, text: String) -> TaskDraft
    func submit(_ draft: TaskDraft) async -> TaskState     // 未配对 → .queued
    func decide(_ approvalID: String, _ d: ApprovalDecision, scope: ApprovalScope) async
}
```
- **AppModel 适配**:删除 `Mode`(auto/remember/execute)与 `Outcome` 及按长度分流;`AppModel` 退化为组合根,持有 `vault / brain / privacy / NoteStore(: NoteStreaming) / CommandHub(: CommandCenter)`。`HiBrain.ask` 增加 `range` 与 `AskEvent` 流(`.citations([id])`、`.text(chunk)`、`.privacy(used,redacted,blocked,model)`、`.failed(reason)`)。
- **保存先于理解**:`submitText` 同步写 `memories(status=.captured)` 并回出 entry;标题/实体/OCR/转写由后台任务写 `annotations`,再 `status=.ready`。
- **Share 扩展**:仍写 Spool;主 App 前台/BGProcessing 入库;**新增**:扩展写完同时写 `spool/receipts`,主 App 打开时对应条出现并且来源批注 `来自 {App}`。
- **隐私**:占位符映射表永不入库于 `asks`(只存 redactedCount),复敏在本机内存里完成;`看发给模型的版本` 由当次重新脱敏渲染(确定性),不存。

### 9.5 长流性能预算(写进 WP2/WP3 验收)

| 风险 | 规则 |
|---|---|
| 5000+ 行滚动掉帧 | 内存窗口 ≤400 行,`loadEarlier` 以日为单位分页(≤120 行/页);`LazyVStack(pinnedViews: .sectionHeaders)` 以**日**为 section;行 id 稳定(源表主键),不用 `\(index)` |
| `blurFade` 全屏模糊开销 | 入场动效**只对本次会话新插入且在视口内的行**执行;滚动进入视口的历史行无动画;同时动画行 ≤6,其余直接出现 |
| 波形/计时器 | 波形用 `Canvas` + `TimelineView(.animation(minimumInterval: 1/20))`,仅录制中的那一条;计时用 `Text(timerInterval:)` |
| 缩略图 | ImageIO 降采样到显示尺寸 ×3,`NSCache`(≤64 MB),滚出视口取消;不在行模型里存 `UIImage` |
| 大字段 | `SlipModel` 只带 ≤200 字摘要;OCR 全文/转写全文/回答全文在展开时按 id 取;AttributedString 批注按需生成 |
| 页边线/横格线 | 各自一个 `background`,不逐行 `overlay` |
| 搜索 | FTS5 `unicode61` + 中文 bigram 预切;边打边出 debounce 80ms;命中高亮只对**视口内**行计算 |
| 折叠日 | 折叠态是**一行**视图(不实例化子行);计数来自 SQL `GROUP BY`,缓存于 `stream_marks` 之外的内存表 |
| 引用跳转 | 目标不在窗口时先 `window(around:)` 重定位再滚动;最长 250ms,期间 skeleton |
| 跨午夜 | 前台时用 `NSCalendarDayChanged` 在末尾插入新的 `dayBreak`,不重载整个窗口 |
| 验收 | iPhone 13 Pro Max 实机,5000 条 fixture:持续滚动 ≥55fps(Instruments Hitches <5ms/s)、内存增量 <150 MB、键盘弹出输入行无跳动 |

---

## 10. 系统表面

### 10.1 控制中心 / 锁屏控件(iOS 18+ `ControlWidget`)

| 控件 | 类型 | 动作 | 图标(Lucide→自定义 symbol) |
|---|---|---|---|
| 录一段 | Toggle(`SetValueIntent`) | 开/停录音(`StartRecordingIntent`),不需解锁 | `mic` / `square` |
| 讲给 Hi | Button | 打开 Hi 的 S&T 流程(`openAppWhenRun`) | `monitor-play` |
| 快速写 | Button | 打开 Hi,**键盘聚焦**(一次性覆盖「待录」) | `pen-line` |
| 锁定 Hi | Toggle | 进入 T0:Hi 拒绝一切下指令,只采集(会议/借手机) | `lock` |

锁屏控件槽(13 Pro Max 无 Action Button):`录一段` + `快速写`。背面轻点:系统不提供 API 配置或检测,E4「更快的入口」只引导用户在 `设置 › 辅助功能 › 触控 › 轻点背面` 绑定快捷指令 `录一段`,状态为用户手动勾选「我已设置」,**永不显示自动的 `已就绪`**。

### 10.2 Live Activity(录制)—— 锁屏 + 灵动岛

迷你便笺条,**与 `HiSlip` 共享 `HiLiveSlipView`**(位于 HiDesign,Widget Extension 与 Share 扩展均链接)。

```
 锁屏(横幅,高 ≈ 92)
 ┌ VOICE ─────────────────────── ● LIVE ┐
 │ 00:47   ▁▃▆▃▁▂▅                      [■ 停止] │
 │ 「…含税还是不含税…」                  │
 └───────────────────────────────────────┘
```
灵动岛(13 Pro Max 无,但需支持其他机型):
- compact leading:`● ` brand 点;trailing:`00:47` mono。
- minimal:红点。
- expanded:leading `mic` + `VOICE`;trailing `00:47`;center 实时转写一行;bottom `[■ 停止]`。
刷新:计时用 `Text(timerInterval:)`(不耗更新预算);转写文字 ≤1 次/2 秒更新 `ContentState`。

### 10.3 Live Activity(Agent / 审批)

- **Agent 运行**:`TASK · Mail · 进行中` + 当前步骤一行;`ContentState{ stage, stepText, trust }`。
- **审批**:`APPROVE · Mail` + 一句话动作;低风险 `允许一次 / 拒绝`(`LiveActivityIntent`,不开 App);高风险只 `打开 Hi 处理`。
- **T3 生效**:显示倒计时与 `收回`。
- **未配对时不启动**任何 Agent 类 Live Activity。

### 10.4 Share 扩展

不是表单,是**一张小便笺**自底部落下:

```
 ┌ SHARE → HI ───────────────────────────┐
 │ 关于新一代…  mp.weixin.qq.com          │  内容预览 1 行
 │                              [已存]    │  章 0.8s 落下,随后自动收起并回原 App
 └────────────────────────────────────────┘
```
- 无「附言」输入、无保存按钮(摩擦);用户**未触碰**则 0.8s 后自动保存收起。
- **失败不自动关闭**:`NOT SAVED` + `重试 / 取消`。
- 内存:不加载模型;只写 spool(文本≤2MB、图片降采样、视频仅拷贝引用)。
- 条数据由 `HiLiveSlipView(kind: .share)` 绘制。

### 10.5 Siri / App Shortcuts / Intents

`记一笔`(文字)、`录一段`、`问 Hi`(问题 → mono 短答 + `在 Hi 里查看`,不外发原文,走脱敏)、`存入 Hi`(用于「截屏 → 存入 Hi」个人自动化补充相册扫描)。短语 zh/en 双份。

### 10.6 Widget(小/中)与通知

- 小:一个大 `mic` 按钮(`录一段`);中:最近 3 条记忆标题 + `待办 N`(中性,无红色计数)。
- **通知仅三类**:需要你批准、任务完成、采集失败需处理;同任务多次审批合并;禁止营销/日报/每张截图一条;通知文案只含任务名与动作,不含原文敏感内容。

---

## 11. Agent 指令、审批与信任档位(今天 vs 将来)

### 11.1 今天 vs 将来

| 能力 | 今天(ANet 未实现) | 接口(为将来预留) |
|---|---|---|
| 派任务 | 草稿 → `QUEUED`;`存为待发送` | `ANetClient.submit(task)` |
| 审批 | 无真实来源;**演示模式**(`DemoANetClient`)可注入 | `ANetClient.events: AsyncStream<ANetEvent>`(`.step`, `.approvalRequested`, `.finished`, `.failed`) |
| 配对 | E4 灰显「即将推出」 | `ANetClient.pair(code)` |
| Agent 列表 | `任意可用 Agent`;演示显示 Mail/Calendar | `ANetClient.agents()` |
```swift
public protocol ANetClient: Sendable {
    var isPaired: Bool { get }
    func agents() async throws -> [AgentInfo]
    func submit(_ task: TaskSubmission) async throws -> RemoteTaskID
    func cancel(_ id: RemoteTaskID) async throws
    func decide(_ approval: ApprovalID, _ decision: ApprovalDecision) async throws
    var events: AsyncStream<ANetEvent> { get }
}
public struct UnpairedANetClient: ANetClient { /* submit throws .notPaired → UI 落到 QUEUED */ }
public final class DemoANetClient: ANetClient { /* 时间线脚本化 */ }
```
- **设计决策待负责人签字(D1)**:控制中心/锁屏控件的图标必须是 SF Symbol 格式。方案:把 Lucide SVG 通过 SF Symbols 模板导出为自定义 symbol(`.symbols` asset),**只用于 `ControlWidget`(控制中心/锁屏控件必须是 SF Symbol 格式)**;Live Activity、灵动岛、Share、Widget 内的图标是普通 SwiftUI 视图,直接用 HiDesign 的 Lucide(Widget 扩展链接 HiDesign);App 内一律 Lucide。

### 11.2 信任档位 UI 角色

| 档 | 展示 | 设定/变更 |
|---|---|---|
| T0 只看 | `▮▯▯▯` 仅在偏离默认时显示 | 零摩擦降档;`锁定 Hi` 控件一键 |
| T1 每步询问(默认) | **不显示**徽标 | — |
| T2 本任务可信 | 任务条 `▮▮▮▯`;审批条的 chevron `本任务都允许` | 选 `本任务都允许` 时确认一次;任务结束自动失效 |
| T3 自动(限范围) | `▮▮▮▮` + 倒计时 | **升档**:Face ID + 选范围(Agent × 动作类别)+ 到期(≤24h);无永久 T3;生效期间 Live Activity 倒计时 + `收回` |
| 「永不自动」 | 外发原文、付款、删除 | 不提供「总是允许」 |

连续 3 次对同类请求选 `允许一次` → 页内给**一次性**批注建议:`这类请求你总是允许 · 要在本任务内放行吗?`(可忽略,不弹窗,不重复)。

### 11.3 `HiTrustMeter` 展示

4 格 6×10pt 矩形,实心=已达档,空心=未达,`foreground` / `border`;无颜色;a11y 读「信任等级 1/4,每步询问」。

---

## 12. 新增 HiDesign 组件(Swift API)

全部位于 `Packages/HiDesign/Sources/HiDesign/Note/`,前缀 `Hi`,只依赖现有 `Sh*`/`Icon`/`MorphIcon`/`Motion`。

```swift
public enum HiStampKind: Sendable { case saved, done, waiting, allowed, denied, queued, draft, running, live, retry, notSaved, failed, expired, dup, local, custom(String) }
public struct HiStamp: View { public init(_ kind: HiStampKind, animate: Bool = true) }       // waiting 为反相

public struct HiSlip<Content: View, Actions: View>: View {
    public init(label: String, sub: String? = nil, stamp: HiStampKind? = nil,
                collapsed: Binding<Bool>? = nil,
                @ViewBuilder content: () -> Content, @ViewBuilder actions: () -> Actions = { EmptyView() })
}
public struct HiMarginRow<Content: View>: View {                                             // rail + 内容 + 批注槽
    public init(time: Date?, showTime: Bool, source: LucideIcon?, unread: Bool = false,
                @ViewBuilder content: () -> Content)
}
public struct HiMarginNote: View {
    public init(_ text: String, style: Style = .hi, editable: Bool = true,
                onAccept: (() -> Void)? = nil, onDiscard: (() -> Void)? = nil, onRedo: (() -> Void)? = nil)
    public enum Style { case hi, ownInk }
}
public struct HiDayBreak: View { public init(date: Date, count: Int, folded: Bool = false, summary: String? = nil, onTap: () -> Void) }
public struct HiCluster: View { public init(title: String, thumbs: [Image], range: String, expanded: Binding<Bool>) }
public struct HiComposer: View {
    public enum Mode { case idle, typing, recording(locked: Bool), attach, showAndTell, search }
    public init(text: Binding<String>, mode: Binding<Mode>, level: Float, elapsed: TimeInterval,
                onMic: @escaping (MicGesture) -> Void, onSend: @escaping () -> Void, onAsk: @escaping () -> Void,
                onPlus: @escaping (PlusVerb) -> Void, pasteChip: PasteChipModel?, chips: [ParseChip])
}
public struct HiTrustMeter: View { public init(level: Int, showsLabel: Bool = true) }
public struct HiCitationChip: View { public init(index: Int, title: String, source: LucideIcon, onTap: @escaping () -> Void) }
public struct HiPrivacyLine: View { public init(used: Int, redacted: Int, blocked: Int = 0, model: String?, onTap: () -> Void) }
public struct HiUndoRow: View { public init(_ text: String, seconds: Double = HiNote.undoSeconds, onUndo: () -> Void, onExpire: () -> Void) }
public struct HiHoldToConfirm: View { public init(_ title: String, duration: Double = HiNote.hold, onConfirm: () -> Void) }
public struct HiPendingTray<Content: View>: View { public init(count: Int, @ViewBuilder content: () -> Content) }
public struct HiSwipeRow<Content: View>: View { public init(leading: [HiSwipeAction], trailing: [HiSwipeAction], @ViewBuilder content: () -> Content) }
public struct HiLiveSlipView: View {                                                          // Widget / Share 共用
    public enum Kind { case recording(elapsed: ClosedRange<Date>, transcript: String), task(stage: String, step: String), approve(summary: String, risk: Int), share(preview: String, state: ShareState) }
    public init(_ kind: Kind)
}
public struct HiNoteHeader: View { public init(pending: Int, onLogo: ..., onSearch: ..., onMore: ...) }
```
**新增 Lucide 图标**(`LucideIcons.swift` 内,WP1 专属):`pen-line`, `audio-lines`, `square`, `arrow-up`, `arrow-down`, `scan`, `monitor-play`, `clipboard`, `camera`, `share-2`, `bot`, `shield-check`, `lock`, `circle-dashed`, `loader`, `circle-help`, `check`, `x`, `search`, `ellipsis`, `pin`, `chevron-down`, `play`, `link`, `image`, `mic`(多数已存在,WP1 先 diff 后补)。

---

## 13. 实施计划

### 13.1 全局约束
- 每个 WP 只改自己名下的文件(下表);跨 WP 的契约来自本文 §9.4、§11.1、§12 的 Swift 签名。
- **本地化**:各 WP 使用**独立 String Catalog 表**避免冲突:`HiDesign`(WP1)、`Note`(WP3)、`Command`(WP4)、`Onboarding`(WP5)、扩展各自既有 `Localizable.xcstrings`(WP6)、`Core`(WP2,错误/文案模板)。取串一律 `String(localized:table:)`;zh/en 同时提交。与「正在进行的本地化 workflow」冲突处以其框架为准,本文只提供 key 与文案。
- 禁止 emoji、SF Symbols(§11.1 D1 除外)、新增色值。
- **String Catalog 表与 key 前缀映射**:`stamp.* / hold.* / citation.* / goto.* / filter.* / range.*` → `HiDesign`(WP1,扩展经 `Bundle.module` 复用);`composer.* / day.* / ask.* / search.* / empty.* / menu.* / info.* / pin.* / voice.* / shot.* / link.* / tell.* / note.* / daynote.* / file.* / header.* / paste.* / plus.* / undo / deleted.* / cal.* / text.*` → `Note`(WP3);`task.* / trust.* / approve.* / queued.* / saved.local` → `Command`(WP4);`perm.* / setting.* / onboard.* / recent.* / lock` → `Onboarding`(WP5);`share.*` → Share 扩展(WP6);`error.* / notsaved.*` → `Core`(WP2)。
- **未归属文件的归属**(原稿遗漏):`VoiceRecorder.swift`、`ShowAndTell.swift`、`ScreenshotIngestor.swift`、`Titler.swift`、`Privacy.swift` → **WP2**(采集引擎层:`level` 流、锁定/取消、来电中断保存、转写流、60 分钟分段、S&T 取消/中断、截屏水位);`DebugLaunch.swift`、`SelfTest.swift` → **WP3**(加启动参数以直达各状态,用于出截图);`ModelBench.swift`、`IconGallery.swift` 不动。
- **工程配置**(`project.yml`、Info.plist、entitlements、App Group、URL scheme、Live Activity/Speech/ControlWidget 声明)**无 WP 拥有**:由**集成人(单人)串行**修改,各 WP 只在 PR 描述中提需求。与「本地化 workflow」冲突时,所有 WP 先基于其合入后的分支。
- **Lucide 图标**:WP1 在第 1 天一次性补齐 §12 清单;其他 WP 需要新增图标时写在各自文件 `Icons/LucideIcons+{WPn}.swift`,避免改同一文件。
- **SlipContentProvider 契约**(WP3 第 1 天交付,`App/Sources/Note/SlipRegistry.swift`):`protocol SlipContentProvider { func content(for: SlipModel) -> AnyView? }`;WP4(task/approve/result/taskDraft)、WP5(setting/permission/setup)各自注册 provider,WP3 的流只依赖协议。**WP3 不写这三类条的内容视图。**
- **E4 入口契约**:WP5 第 1 天交付 `IndexView` 公共入口(可先空壳);WP3 页眉只调用它。
- **WP2 第 1 天交付完整 Vault 迁移 v2(全部表,含 WP4 的 tasks/approvals)**,否则 WP4 被阻塞;`AppModel` 在 WP3 合入前保留兼容 shim(旧 `Mode/Outcome` 标 deprecated 但可编译),WP3 合入后删除。
- **合入顺序与切换**:WP1,WP2 → WP3(用 stub provider)→ WP4,WP5 并行 → WP6 → **切换提交(WP3 负责人)**:删除 `MemoryView/MemoryDetailView/ActivityView` 与旧 Tab,确认 WP5 的 E4 已取代旧 Settings。WP6 依赖 WP2 的 `submitText`/spool receipts 与采集引擎,故在 WP2 之后。

### 13.2 依赖图

```
WP1 HiDesign 便笺组件 ──┬──> WP3 便笺主屏
                        ├──> WP4 指令/审批 (用 HiSlip 等)
                        ├──> WP5 引导/权限/档案
                        └──> WP6 系统表面 (HiLiveSlipView)
WP2 数据与流模型 ────────┼──> WP3 / WP4 / WP5   (WP3-5 先对 §9.4 协议 + Fixture 开发)
```
WP1、WP2 可立即并行;WP3–WP6 先用 WP1 的 `NoteGallery` 与 WP2 的 `StreamFixtures`(两者在各自 WP 的**第 1 天**先交付)开工,不阻塞。

### WP1 — HiDesign 便笺组件与令牌(**首包**;无依赖)
- **拥有文件**:`Packages/HiDesign/Sources/HiDesign/Note/*.swift`(新)、`Theme/NoteTokens.swift`、`Theme/NoteTypography.swift`(新)、`Icons/LucideIcons.swift`(补图标)、`Resources/HiDesign.xcstrings`(新,a11y 串)、`App/Sources/NoteGallery.swift`(新,调试画廊;**不改** `IconGallery.swift`)、`Packages/HiDesign/Tests/*`。
- **内容**:§12 全部组件;`HiFont`;动效接入 `Motion`;Reduce Motion/AX 回退。
- **验收**:
  1. 每个组件的所有状态(§5 表格)在 `NoteGallery` 可见;预览 compile 通过。
  2. AX5 与 Reduce Motion/Transparency 下无截断重叠。
  3. `HiHoldToConfirm`:松手 <0.6s 取消、满 0.6s 触发一次;有单元/UI 测试。
  4. `grep` 无 SF Symbols、emoji、新色值。
- **截图**(artifacts/ux-v2/wp1/):`gallery-{slips,stamps,composer,tray,citations}-{en,zh}-{light,dark}.png`(20 张)+ `gallery-ax5-light.png`。

### WP2 — 数据与流模型(无依赖)
- **拥有文件**:`App/Sources/{VoiceRecorder,ShowAndTell,ScreenshotIngestor}.swift`、`HiCore/{Titler,Privacy}.swift`(见 §13.1)、`Packages/HiKit/Sources/HiCore/Stream/*.swift`(新:`StreamEntry`、`NoteStore`、投影、簇/汇总/折叠逻辑、`DayNote` 生成)、`HiCore/Vault.swift`(迁移 v2 + 表访问)、`HiCore/Memory.swift`(仅加 `deletedAt`)、`Packages/HiKit/Sources/HiLLM/HiBrain.swift`(`AskEvent` 流与 `range`)、`App/Sources/AppModel.swift`(退化为组合根;删 Mode/Outcome)、`App/Sources/StreamFixtures.swift`(新:各种状态的假数据,含 5000 条)、`Packages/HiKit/Tests/*`。
- **验收**:迁移从 v1 库无损升级;5000 条下 `window(around:)` 冷启动 <120ms(另含 §9.5)、日期跳转 <250ms;FTS 首批 <150ms;`submitText` 返回 <50ms 且已落盘(杀进程后仍在);断言 `userText` 不被任何批注路径覆盖;`StreamFixtures` 覆盖 §5 全部状态。
- **截图**:无 UI;交付测试日志与性能数据 `artifacts/ux-v2/wp2/perf.txt`。

### WP3 — 便笺主屏(依赖 WP1;使用 WP2 协议/Fixture)
- **拥有文件**:`App/Sources/{DebugLaunch,SelfTest}.swift`、`App/Sources/Note/*.swift`(新:`SlipRegistry`、`NoteScreen`、`NoteStreamView`、搜索态、日期跳转、手势、Ask 渲染、E1/E2 容器)、`App/Sources/HiView.swift`(改为薄壳转到 `NoteScreen`)、`App/Sources/ANetHiApp.swift`、**删除/停用** `MemoryView.swift`、`MemoryDetailView.swift`、`ActivityView.swift`(导航与 Tab 移除)、`App/Resources/Note.xcstrings`(新)。
- **验收**:
  0. §9.5 性能预算全部达标。
  1. 无 `NavigationStack`/`TabView`;冷启动待录、不弹键盘、0 弹窗。
  2. §6 流程「App 内语音 / 快速文字 / 搜索 / 问 Hi / 删除撤销」点击数达标。
  3. 5000 条 fixture 滚动 ≥55fps(iPhone 13 Pro Max 实机)。
  4. 引用点按滚动并高亮;折叠日展开;日期跳转可达。
  5. 键盘出现时输入行不遮挡最后一条;AX5 可用。
- **截图**(artifacts/ux-v2/wp3/):`first-run`、`typical-day`、`dense-day`、`composer-{idle,typing,recording,search}`、`ask-{done,offline,blocked}`、`undo`、`empty-search`,每张 `{en,zh}×{light,dark}`(=64);真机 `device-typical-day.png`。

### WP4 — 指令、审批与信任(依赖 WP1;WP2 协议)
- **拥有文件**:`Packages/HiKit/Sources/HiCore/Agent/*.swift`(新:`ANetClient`、`UnpairedANetClient`、`DemoANetClient`、`TaskModel`、`ApprovalModel`、`CommandHub`)、`App/Sources/Command/*.swift`(新:任务草稿/进度/审批/结果 slip 的内容视图,`PendingTrayHost`)、`App/Resources/Command.xcstrings`、`Packages/HiKit/Tests/Agent*`。
- **验收**:未配对下 `submit`→`QUEUED`,代码中无路径出现 `SENT/RUNNING`;演示模式脚本走完 DRAFT→RUNNING→WAITING→ALLOWED→DONE→RESULT 并写回记忆;高风险批准仅能长按;`EXPIRED` 视同拒绝;P0 单独成条;`待办 N` 与待办夹一致;T3 需 Face ID + 范围 + 到期。
- **截图**(artifacts/ux-v2/wp4/):`task-{draft,queued,running,done,failed}`、`approve-{low,high-hold,expired,denied}`、`trust-picker`、`pending-tray-multi`,各 `{en,zh}×{light,dark}`(=56)。

### WP5 — 引导、权限预热与档案(依赖 WP1;WP2 协议)
- **拥有文件**:`App/Sources/Onboarding/*.swift`(新:SETUP/PERMISSION/SETTING 条的内容与状态机、`PermissionCoordinator`)、`App/Sources/Index/*.swift`(新:E4 档案)、`App/Sources/Settings.swift`(**重写为 E4 的数据层**,移除开发者表单)、`App/Resources/Onboarding.xcstrings`。
- **验收**:首启 0 系统弹窗;5 种权限均在「第一次用到」时出现 PERMISSION 条且被拒后只剩一行 `打开设置`;`SETTING` 条可撤销;E4 无二级页面,Key 表单折叠在「高级」且测试连接只显示 成功/失败+原因;「更快的入口」自检(控制中心/锁屏/截屏自动入库可检,背面轻点手动勾选);3 次不理后引导不再出现。
- **截图**(artifacts/ux-v2/wp5/):`setup-1…3`、`perm-{mic,photos,screen,camera,notif}-{ask,denied}`、`setting-undo`、`index-{top,permissions,agents,advanced}`,各 `{en,zh}×{light,dark}`(=88)。

### WP6 — 系统表面(依赖 WP1 的 `HiLiveSlipView`)
- **拥有文件**:`Extensions/Widgets/*`(控制中心/锁屏控件、Live Activity 三种、小/中 Widget)、`Extensions/Share/*`(便笺式 UI,自动保存、失败不关闭)、`App/Sources/Intents/*.swift`(新:App Intents、App Shortcuts)、`App/Sources/LiveActivityBridge.swift`(新)、各扩展 `Localizable.xcstrings`、symbol 资源 `Extensions/Widgets/Symbols.xcassets`(D1 签字后)。
- **验收**:锁屏录音 2 点完成且无需解锁;LA 在 13 Pro Max 锁屏渲染正确,同时 Dynamic Island 三形态在模拟器 iPhone 17 Pro 渲染正确;Share:未触碰 0.8s 自动保存返回,失败不关闭并可重试;Siri `问 Hi` 走脱敏;审批 LA 高风险无批准按钮;Control Center 无红色(仅录制时 LIVE 点)。
- **截图**(artifacts/ux-v2/wp6/):`lockscreen-{recording,task,approve-low,approve-high}`、`island-{compact,expanded,minimal}`(模拟器)、`share-{saved,failed}`、`widget-{small,medium}`、`controls`,`{en,zh}×{light,dark}` 适用者(≈60)。

### 13.3 里程碑 0 Spike(WP3 + WP2 在 WP 开始前 2 天内完成,结论写入本文件附录)
1. 5000 条混合内容的 `ScrollView+LazyVStack` 长流滚动、sticky 折线、日期跳转(失败降级:`UICollectionView` + `UIHostingConfiguration`)。
2. `HiSwipeRow` 与竖滚冲突(失败降级:仅长按菜单)。
3. `AttributedString` 点按范围(改写下划线、引用)(降级:`TextRenderer`/`UITextView`)。
4. 固定无背景输入行 + 键盘 + `safeAreaInset` 行为。
5. Live Activity 在 13 Pro Max 锁屏的录制 + 转写刷新频率。
6. Share 扩展 0.8s slip 动画与内存。
7. `submitLabel(.send)` + 附件条 `↵ 换行` 在中文输入法(拼音/手写)下不误触发保存(组合态回车=选字,不得保存)。
8. `matchedTransitionSource` + `.zoom` 在懒加载行滚出视口后的回退表现。
9. 旧日折叠行 → 展开的 `LazyVStack` 高度跳变与 sticky 折线的交互。

### 13.4 全局验收(合并门槛)
- 无 emoji、无 SF Symbols、无新色值(自动脚本 `scripts/` 内 grep);品牌红只出现在三处。
- `{en,zh}×{light,dark}` 截图齐备;AX5 与 Reduce Motion 各一张。
- §1 七条原则逐条对照验收通过。

---

## 14. 待负责人决定(各有默认值,不阻塞开工)

| # | 问题 | 默认 |
|---|---|---|
| D1 | 控制中心/Live Activity 使用 Lucide 转换的自定义 symbol(唯一的「非 SF Symbols」折中) | 同意(否则系统表面无图标) |
| D2 | 冷启动默认待录还是键盘 | 待录;设置可切 |
| D3 | 备份(Q1)形态 | 仍待定,E4 显示 `待定` |
| D4 | 演示 Agent 是否随正式包 | 仅 DEBUG/内测 |
| D5 | 审批默认过期时长 | 24h |
| D6 | v0.1 仅竖屏 iPhone | 同意 |
| D7 | 回车键默认=保存(而非换行) | 保存;设置可切 |

---

## 15. 评审修订记录(2026-12-02,完整性与质量评审)

| # | 发现的问题 | 类别 | 处理(所在章节) |
|---|---|---|---|
| 1 | 风格化不足:骨架偏「干净的聊天流」,缺一个贯穿全页、一眼可认的纸感元素 | 方向稀释 | 新增第 6 个签名「页边线」(1px、非红、单个 background 绘制)§2.1;横格线/折线在线处断开 |
| 2 | E4 档案用 `ShRow` 列表,是被推回的常规设置页 | 方向稀释 | E4 改为便笺「背面」:同页边线/mono 小标/折线分隔,修改不在 E4 内生效而是写回 `SETTING` 条;`找设置` 搜索行 §3.3 |
| 3 | 设置只能靠 E4 或「自然语言」,后者违背 P7 且不可发现 | 矛盾/不可发现 | 删除自然语言设置;新增确定性 `/` 命令(`/设置 …`)§5.4、§5.17;§6 增加「改一个设置 2 点」 |
| 4 | 语音里说「问 Hi」触发 Ask,是关键词猜意图,违背 P7 | 矛盾 | 改为录完的 VOICE 条上显式 `问 Hi` chip §5.12 |
| 5 | 「回车=保存」与 iOS 多行/中文输入法冲突,无换行方案 | 规格含糊 | 定义 `submitLabel(.send)`、`↵ 换行` 附件键、⇧Return、设置项、D7、M0 spike 7 §5.4/§13.3 |
| 6 | 非 `问 Hi` 的 `交给 Agent` 没有可见入口;`交给它` chip 来源不明 | 点击数/可发现 | `交给 Agent` chip(命令动词规则)+ `↑` 长按菜单 §5.4 |
| 7 | `[已存]` 章在每条上常驻 → 一排章,违背降噪 | 视觉/噪声 | 总规则「默认态不留章」,SAVED 1.2s 后淡出 §2.4 |
| 8 | §2.5 success 行语句残缺;「待办」chip 的「中性点」自相矛盾;destructive 红的使用范围含糊 | 矛盾/红色规则 | 三处改写 §2.5、§3.2 |
| 9 | DAY NOTE 触发含糊,且会产生未读红点 → 违背 P5 与红点规则 | 含糊/违规 | 确定性本机计数、惰性生成一次、无未读点 §5.20a、§4.2 |
| 10 | 两种「簇」(30 分钟 rail 簇 vs STACK)未区分,工程会猜 | 含糊 | 定义两者并列出 STACK 条件 §4.2 |
| 11 | 条/正文折叠行数、长文本、超大文件、附件数、录音时长、文字上限无规定 | 含糊 | 行数上限表、限额、`FILE` 条 §4.2、§5.4、§5.20a |
| 12 | `FILE`、`RESULT`、`DAY NOTE` 在枚举里却无规格;「记忆详情」无替代 | 缺块 | 新增 §5.20a(含 `信息` 内联元数据) |
| 13 | 找「上个月」只有周日历,滚动条;搜索无时间范围 | 回想路径 | 月历 + `今天/上周/上月` 快捷 + 搜索态 `范围` chip + 可搜索字段列表 §3.4;§6 增行 |
| 14 | 5 秒撤销后无找回路径 | 缺块 | E4 `最近删除(7 天)` §3.3/§5.20 |
| 15 | 引用的记忆被删后的 Ask 行为未定义;流式中杀进程 | 缺状态 | §5.12 状态表补两行 |
| 16 | 配对后 `QUEUED` 自动发送 = 静默外部副作用 | 违背 P7 | 配对后汇入待办夹,须用户确认;`编辑/撤回` §5.13 |
| 17 | 缺状态:相册 Limited、Live Activity/通知被关、语音模型下载、Face ID 不可用、S&T 取消/中断/模拟器 | 缺状态 | §5.16 补充状态表、§5.8 补状态 |
| 18 | 任务/审批条能否删除未定义 | 含糊 | §5.20a |
| 19 | 长按 0.6s 对 VoiceOver/Switch Control 不可用 | 无障碍 | 两步确认替代 §7.2 |
| 20 | 10pt stamp 偏小;触控目标;Rotor;AX 布局;Increase Contrast | 无障碍 | stamp 11/12pt §2.2;命中区≥44;Rotor、AX 纵向布局、对比度 §7.2 |
| 21 | 长流性能风险无预算(blur、波形、缩略图、折叠日、搜索高亮) | 性能 | 新增 §9.5,并写入 WP2/WP3 验收 |
| 22 | D1 范围过宽(把 Live Activity 也算作需 SF Symbol) | 矛盾 | 仅 `ControlWidget` 需自定义 symbol §11.1 |
| 23 | 背面轻点条文自相矛盾 | 含糊 | 重写 §10.1,永不自动显示「已就绪」 |
| 24 | P1 的「sheet 仅 E1–E4」与系统选择器/日期下拉冲突 | 矛盾 | 明确非页面覆盖物清单 §1 |
| 25 | P3 与 Ask 回答用 Sans 冲突 | 矛盾 | 声明唯一例外 §1 |
| 26 | P5 验收被语音/链接标题批注稀释 | 含糊 | 限定为普通文字行 §1 |
| 27 | WP 冲突/隐含依赖:`VoiceRecorder/ShowAndTell/ScreenshotIngestor/Titler/Privacy/DebugLaunch/SelfTest` 无人拥有;`project.yml`/Info.plist/entitlements 无人拥有;WP3 渲染 WP4/5 的条无契约;WP4 依赖 WP2 的表;WP3 删旧页先于 WP5;WP6 依赖 WP2;图标文件多人改;String Catalog key 无映射 | WP 冲突 | §13.1 补归属、集成人、`SlipContentProvider`、E4 入口契约、迁移第 1 天交付、合入顺序与切换提交、图标分文件、key 前缀映射;WP2/WP3 拥有文件更新 |
| 28 | 文案缺项(新增控件/状态/菜单无 zh/en) | 文案 | §8.2 追加 30+ 行 zh/en 成对 |
| 29 | 范围:未声明方向 | 含糊 | D6 仅竖屏 iPhone |
| 30 | M0 spike 遗漏(中文输入法回车、zoom 回退、折叠展开高度跳变) | 风险 | §13.3 增 7–9 |

**评审后仍保留的取舍**:`HiSwipeRow` 若 M0 失败则只保留长按菜单;冷启动默认「待录」(D2)使文字采集为 3 步,以「控制中心 `快速写`=2 步」弥补;E4 仍是 sheet(例外,有自证)。
