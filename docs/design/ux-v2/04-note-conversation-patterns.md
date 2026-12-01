# 04 便笺式对话:模式研究(Note x Conversation Patterns)

日期:2026-12-01。方向:全局是一个对话,手感像"交互便笺"(memo pad);风格化但克制(shadcn 中性色、Geist/Geist Mono、Lucide、morphicons、transitions.dev、无 emoji、品牌红只用于 logo/录音中/未读点)。
方法说明:本文基于对各产品公开行为、官方文档与发布说明的已有知识整理,未联网复测、未实机逐一验证;"来源"列出可核对的官方出处,落地前应在对应产品上复核。不含代码改动。

---

## 0. 结论先行:七个设计判断

1. **一条流,两种声音,靠排版区分而非气泡。** 用户的话是"手写便笺"(Geist Sans,实色墨,左对齐,无气泡);Hi 的话是"批注/回执"(Geist Mono 小字或缩进+左侧细竖线,次级灰)。不用左右气泡,避免通用聊天 App 的长相。
2. **一条流 = 一本摊开的便笺簿**:按日分隔(日期做成"页眉条"),条目间用细分隔线/行距而非卡片阴影;只有"结构化物"(任务、审批、引用、录音、截图)才升格为**便签条(slip)**——一个 1px 边框、小圆角、顶部带 mono 小标签的容器。
3. **AI 输出可就地改**:Hi 的回答不是终稿,是"草稿便笺"——长按/点按即进入编辑,编辑后变成用户自己的条目(来源标记变化)。借鉴 Notion AI / ChatGPT canvas / Drafts。
4. **输入框 = 便笺本的最后一行**,不是独立底栏。它与流同字体、同左边距,光标就是"下一行"。附件、语音、粘贴都是这一行上的小动作。
5. **导航靠"流内手段"**:日期页眉可点开成日历跳转;顶部是搜索即输入(过滤同一条流);钉住(pin)项悬在页眉下;类型过滤是 chip 行,不另开页面。
6. **批注(marginalia)承担元信息**:时间、来源(语音/截图/分享)、隐私占位替换数、信任级别,都放在条目右侧/下方的 mono 小字,而非徽章堆。
7. **风格来自约束**:单色 + 一个强调(红仅限三用)+ mono 标签 + 点阵/细线 + 印章式状态(DONE / WAITING / DENIED)。参考 Teenage Engineering / Nothing OS 的"工业标签"语言,但不拟物(不做纸纹理、撕边、阴影便签)。

---

## 1. 产品与可偷的装置

### 1.1 笔记 + AI 混合类

| 产品 | 具体装置 | 可借鉴 | 避免 |
|---|---|---|---|
| **Apple Notes + Apple Intelligence** | 笔记正文是主体;AI 通过选区工具(Writing Tools)与"摘要/转写"出现在笔记内;录音与转写作为笔记内的附件块 | AI 作为**笔记内的块**而非另一个窗口;录音块带转写可折叠 | 工具入口深(菜单里),可发现性差 |
| **Drafts** | 打开即空白可写("捕获优先");动作(Action)列表处理文本;草稿有 inbox/flagged/archive 状态,标签与工作区过滤 | "先落地后整理";**打开即输入**;动作托盘 = 对条目的后置处理 | 动作系统对新用户过重 |
| **Bear** | 内联 #标签、Markdown 实时样式、极致排版;侧栏标签树 | 内联 `#` 标签式整理(Hi 可让 Hi 自动加,用户可点掉);排版即品牌 | 多栏结构,移动端导航层级多 |
| **iA Writer** | 单一等宽/准等宽字体、焦点模式、AI 文本以不同**颜色/灰度**区分("Authorship"标记谁写的) | **"谁写的"用字体颜色区分而非容器**;Authorship 思路适用于"用户原文 vs Hi 补写" | 过度禁欲导致无结构物可放 |
| **Craft** | 块文档、卡片(card)式页面内嵌、每块可折叠、AI Assistant 在文档里生成块 | 块可折叠;结构物以块嵌入文本 | 文档型导航(文件夹树)与单流冲突 |
| **Tana**(移动捕获 + supertags) | 大纲节点 + 超级标签,标签赋予字段(如 #task 有日期/状态);移动端强调快速捕获到 inbox,AI 命令将节点转为带标签的结构 | **"一行文字 → 被标成 task/person/idea 并长出字段"**:Hi 的"丰富化"可展示为文本下方出现的小字段行(due、who),可点掉 | 概念负担(supertag 要教学) |
| **Mem(Chat/Heads Up)** | 自动整理、对笔记问答并给出来源;"Heads Up"在写作时浮出相关旧笔记 | 回答附**来源笔记引用**;写时浮出相关记忆 = 页边批注(margin note) | 早期"全自动整理"让用户失去掌控感,需可见可撤销 |
| **Reflect** | 日记式日页(daily note)作为入口、反向链接、AI 面板、语音笔记 | **以"今天"为默认页**;反向链接 = 页边"另见" | 双栏桌面思维 |
| **Notion AI(移动)** | 在页面内唤起 AI,结果以"预览 + 接受/丢弃"呈现 | 就地**接受/丢弃/再来**三选的小操作条 | AI 面板遮挡正文 |
| **Granola** | 用户记要点,AI 在会后**补全**,AI 补写的内容以不同颜色(灰 vs 黑)区分;笔记内可对话 | **用户的字与 AI 补的字在同一段里以灰度区分**——最贴近"交互便笺"的范例 | 偏会议场景,捕获源单一 |
| **Day One** | 日记时间线,条目带元数据(天气/位置/来源)、"此日"回顾、媒体网格、日历跳转与地图视图 | 元数据批注行;日历跳转;"那年今日"作为流内偶发条目 | 元数据过多变噪 |
| **Things 3**(Quick Entry) | 全局快捷输入,一次写标题、日期用自然语言、解析后以淡色 chip 显示 | **自然语言解析结果就地显示为可点的小 chip**;"Magic Plus"可拖到插入位置 | 无 |
| **Cosmos** | 极简、视觉流为主、安静的元素聚合 | 密度与留白控制;安静的非文本条目(截图/图)排布 | 偏灵感收藏,无对话 |

### 1.2 对话/搜索类

| 产品 | 装置 | 可借鉴 | 避免 |
|---|---|---|---|
| **Perplexity threads** | 回答带编号脚注式引用,来源条横排于答案上方;追问建议 | **编号引用 [1][2] 点开看来源原文**——Hi 的"引用记忆"同构(来源=本机条目) | 来源条占首屏过多 |
| **Arc Search** | "Browse for me":搜索结果被改写为一页排版好的摘要 | 回答是**一页成品**而非聊天气泡串 | 外部网页源与 Hi 的本机记忆不同 |
| **ChatGPT canvas / Claude Artifacts(移动)** | 长内容从对话"升格"到侧面/全屏画布,可就地编辑,版本保留 | **长 AI 输出折叠成便签条,点开全屏编辑再回到流**;一屏只留 3 行摘要 | 双屏切换若无过渡会失去空间感(需 transitions.dev 的共享元素过渡) |
| **Linear** | 排版克制:小字号、等宽标识符、状态用图标+文字,键盘/手势快 | 状态 = 小图标 + 一个词;ID/时间用 mono | 无 |
| **Humane AI Pin / Rabbit R1** | 硬件上"语音问→卡片答"、卡片可翻页;批评点:慢、不可确认、无可回看记录 | **每次语音输入必须留下可回看的文字条目**;延迟时给"我在听/在想"实时态;确认步骤不能省 | 无屏可纠错的盲操作;承诺过大 |
| **Teenage Engineering / Nothing OS** | 点阵字、等宽标签、单色加一个强调色、"小工具即 UI"、状态用硬朗的小标签和计数 | **风格化的主要来源**:mono 大写小标签、点阵/分隔线、印章式状态、单强调色(Hi 的红仅三用) | 点阵字体全局滥用降低可读性(中文无点阵,只用于数字/标签,中文走 Geist 回退字体) |

---

## 2. 具体装置清单(落地到 Hi)

### 2.1 条目排版(entries)
- **用户条目**:正文无容器;行首一个 mono 时间(`09:41`),随后正文。语音条目正文是转写,右侧小波形图标(Lucide `audio-lines`)可点回放。
- **Hi 条目**:缩进 + 左 1px 竖线(像便笺边注);字号小一档,颜色 muted-foreground;首词可用 mono 标签(`NOTE`、`ASK`、`DONE`)。
- **系统/回执**:单行 mono,居中或左缩进,如 `saved · 3 placeholders restored`,3 秒后淡为极浅色,不消失(流是档案)。
- **多源**:来源以 Lucide 图标 + mono 小字置于条目页边(mic / image / share / clipboard)。

### 2.2 声音区分(谁在说话)
- 排版三档:**用户=墨色 Sans 常规**;**Hi=灰度 Sans 小一号,左竖线**;**结构物/系统=Mono**。参考 iA Writer Authorship 与 Granola 的灰度区分。
- Hi 修改了用户原文(纠错、加标签)时,改动以浅灰下划线标出,点按展示"原话",可一键还原——保持"我们替用户做,但可见可撤销"。

### 2.3 页边批注(marginalia)
- 右侧窄栏(约 56pt)放:时间、来源图标、隐私占位计数(`3x`)、未读红点。窄屏(13 Pro Max 6.7" 仍足够)下批注折到条目下方一行。
- 相关记忆浮出(Mem Heads Up 式):在条目下方出现 1 行 `see also · 11-28 meeting`,点开展开,忽略则静默。

### 2.4 内联结构物(slips)
统一骨架:1px 边框、顶行 mono 标签 + 状态印章、正文、底部操作行(最多 2 个按钮,主按钮永远在"安全"侧)。
- **任务 slip(派给 agent)**:标签 `TASK`;信任级 T0-T3 以 4 格小刻度(非颜色)显示;进度行单行滚动更新("reading 3 files…");完成后印章 `DONE`,可折叠。
- **审批 slip**:标签 `APPROVE`;一句话说清动作+对象+风险;按钮 `Deny`(主,左)/ `Allow once`;"始终允许"藏在长按。未处理时流顶部同时悬挂一条钉住提示(未读红点)。
- **引用(citation)**:行内上标编号 + 条目底部列出来源 chip,点开半屏查看原条目并可"在流中定位"(滚动高亮 1 秒)。
- **录音 slip**:录制中——红点 + mono 计时 + 波形(Show & Tell 同时显示被录屏幕缩略);完成——转写前 2 行 + 时长。
- **截图/照片 slip**:缩略图 + OCR 文字前一行;"识别到:发票 / 日程"以 Tana 式 chip 给出,可一点确认生成任务/日程。
- 动效:slip 出现用 transitions.dev 的"从输入行上滑落入并轻微放大回弹";状态变更用 morphicons(播放→勾、锁→解锁)。

### 2.5 时间戳与日分隔
- 日页眉:`TUE 02 DEC` 的 mono 条,sticky;点击展开周日历(Day One / Reflect 式)跳转。
- 同日内不逐条显示日期;间隔 > 30 分钟的条目前显示 mono 时间,其余靠行首小时间。
- 偶发"那年今日"/周回顾作为 Hi 条目插入流(可关)。

### 2.6 输入行(composer)
- 默认就是流末尾的空白行,placeholder 为 mono 提示(`write, talk, paste…`)。
- 行内右侧只留两个动作:语音(按住说话/点按切换,morphicons: mic ↔ 波形 ↔ stop)、`+`(拍照/截图/文件/粘贴)。有文字时语音图标形变为发送(arrow-up)。
- 智能识别前缀:`?` 或疑问语气 → 走 Ask(回答条目);`@` 选 agent;`/` 极少量命令(不教学,出现 3 次后才提示)。Things 的自然语言解析 chip 就地出现在输入行上方。
- 粘贴/分享来的内容直接成条目(Drafts 式),不弹确认。

### 2.7 就地编辑 AI 输出
- 点按 Hi 条目 = 进入编辑,出现 **接受 / 丢弃 / 再来** 三联小操作条(Notion AI);接受后条目归属变为用户并去掉左竖线。
- 长内容折叠为 slip(Canvas 式),点开全屏编辑,返回时共享元素过渡回原位。

### 2.8 滑动手势
- 条目左滑:钉住 / 转任务;右滑:删除(软删除,5 秒撤销 toast 以 mono 回执呈现);长按:复制 / 隐私查看("显示发给模型的版本",展示占位符)/ 分享。
- Slip 内操作不依赖滑动,保证可发现性。

### 2.9 单流可导航性
- **搜索即输入**:下拉或点顶部 `search` 图标后,输入行变为过滤行,流实时过滤并高亮命中(Bear/Notes 式);回车若看起来是问题则提供"问 Hi"一键(把过滤升级为 Ask)。
- **类型过滤 chip 行**:`all / voice / shots / tasks / asks / pinned`,单选,状态记忆。
- **钉住**:悬于日页眉之下的一行折叠栏("2 pinned"),展开为单行列表;审批 slip 自动钉住直到处理。
- **日期跳转**:点日页眉;或在滚动条上拖动,出现 mono 日期浮签(Day One 风格)。
- **未读**:红点仅用于 Hi 主动产生且用户未见的条目(审批、agent 完成);进入视口后 1 秒熄灭。
- **回到底部**:离开底部时右下 `arrow-down` 小钮,带未读数。

### 2.10 设置与引导也在对话里
- 引导 = Hi 在流里写的前 5 条便笺,每条一个 slip(权限请求、语言、模型来源、隐私说明),完成后留作档案。
- 设置:对话式修改("把默认信任级改成 T0")落成 `SETTING` slip 展示变更前后与撤销;保留一个**极简设置页**(备份、权限状态、语言、关于)作为例外,理由:需要可预期的"总开关"位置与审计。
- 例外屏幕清单(须论证):①全屏编辑(长内容)②系统权限页跳转 ③图片/录屏回放 ④设置总览。其余全部在流内。

---

## 3. 风险与对策

| 风险 | 对策 |
|---|---|
| 单流变成垃圾堆,难找 | 钉住 + 类型 chip + 日跳转 + 搜索即输入;Hi 每晚自动生成"今日小结"条目(可折叠)做锚点 |
| 风格化压过可读性(mono/点阵) | mono 仅用于标签/时间/数字;正文用 Geist Sans;中文走系统回退并加行距;动态字体全面适配 |
| 审批在长流中被淹没 | 审批 slip 自动钉住 + 通知/Live Activity 直达;锁屏上也可审批 |
| 拟物 kitsch | 禁用纸纹、阴影、撕边;"便笺感"来自排版、行距、分隔线、边注、印章标签 |
| 对话式设置易误触 | 所有变更落为带撤销的 slip,危险项二次确认 |
| 隐私:云端问答 | 发送前在条目上显示 `3 redacted` 批注,长按可看发给模型的版本 |

---

## 4. 来源(均需落地前复核)

- Apple Notes / Apple Intelligence Writing Tools:https://support.apple.com/guide/iphone/iph3fa8e8a9d/ios 、https://www.apple.com/apple-intelligence/
- Apple Journal(捕获后整理、建议):https://support.apple.com/guide/iphone/iph9ec8c5f19/ios
- Drafts(inbox/flag/actions):https://docs.getdrafts.com/
- Bear(标签、排版):https://bear.app/faq/
- iA Writer(Authorship、Focus Mode):https://ia.net/writer/support/editor/authorship
- Craft:https://www.craft.do/ 、https://support.craft.do/
- Tana(supertags、mobile capture):https://tana.inc/docs/supertags 、https://tana.inc/
- Mem(Chat、Heads Up):https://get.mem.ai/ 
- Reflect:https://reflect.app/ 
- Notion AI:https://www.notion.com/help/guides/category/ai
- Granola:https://www.granola.ai/ (AI 补写与用户笔记以不同颜色区分)
- Day One(元数据、日历、此日):https://dayoneapp.com/guides/
- Things 3 Quick Entry、自然语言日期:https://culturedcode.com/things/support/
- Cosmos:https://www.cosmos.so/
- Perplexity(引用、threads):https://www.perplexity.ai/hub
- Arc Search "Browse for Me":https://arc.net/ 
- ChatGPT canvas:https://openai.com/index/introducing-canvas/
- Claude Artifacts:https://www.anthropic.com/news/artifacts
- Linear 设计与排版:https://linear.app/method 、https://linear.app/now/how-we-redesigned-the-linear-ui
- Humane AI Pin / Rabbit R1 评测与教训:The Verge 对两款设备的评测(2024-04);Marques Brownlee "Worst Product I've Ever Reviewed";
- Teenage Engineering(OP-1 / EP-133 排版与标签语言):https://teenage.engineering/ ; Nothing OS 设计语言(点阵字、单色):https://nothing.tech/pages/nothing-os
- 内部:docs/design/ux-v2/02-jobs.md、03-patterns.md;docs/research/21-competitors-context-capture.md
