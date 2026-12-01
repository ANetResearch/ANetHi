# 21 竞品 2：个人 Context 采集 / AI 记忆（截至 2026-12-01）

> 方法：WebSearch + WebFetch，优先 App Store 官方页、厂商 help/docs、TechCrunch/9to5 等一手或权威报道。状态标记：CONFIRMED（见到一手来源）/ PARTIAL / UNVERIFIED / FALSE。
> 注意：App Store 页面的版本日期常缺年份；价格各页互相矛盾处已标出。中国区产品多来自二手报道，深度有限，已标注。

## TL;DR

1. **没有一个竞品同时做到“零摩擦采集 + 把采集转成对其他机器的任务”**。这正是 ANetHi 的空位。最接近的是 Drafts（MCP+CLI 仅 Mac 端，iOS 为 Shortcuts/App Intents）、Voicenotes（MCP）、Readwise（MCP+CLI），它们都是“让 AI 读我的库”，不是“让我的库触发远端 Agent 执行”。
2. **MCP 已成个人知识类产品的标配**：Voicenotes（官方托管，OAuth+DCR）、Readwise（MCP+CLI）、Raindrop（官方，Pro）、Drafts 52.0（Mac 端 MCP+`drafts` CLI）、Otter、飞书 CLI（开源 MIT）、Get笔记（社区）。ANetHi 的 Context 层若不提供 MCP/CLI/开放 API，则落后于基线。
3. **brief 的竞品清单大体真实，但有三处需修正**：(a) Pixel Screenshots 2026-06 的 v1.26.134.11 设置文案已改为“设备上或云端”，不再能称“纯端侧”（与 Private AI Compute 的关联仅是 9to5Google 推测，PARTIAL）；(b) “CloudShots” 实为 “CloudShot”，只找到厂商自己的页面，无独立评测（PARTIAL）；(c) Limitless 确认被 Meta 收购且 Rewind 已关停，不能再当对手，应当作“独立挂件类被并购吞没”的警示。
4. **截屏入库的现实对手是 Captr、CloudShot、Fabric 的 share-sheet 截屏**：均靠“用户主动分享/或 App 打开后扫相册”，没有谁做到系统级零操作自动入库——这仍是 ANetHi 可凭 iOS 27 Screenshot Automation（见其他调研文件）拉开差距的点，但竞品证明了“相册增量导入 + 去重 + 批量导入 2000 张旧截图”是用户要的。
5. **录音是最拥挤赛道**：Granola（锁屏一键、小组件、Watch、通话录音）、Voicenotes（widget/Action Button/Watch/锁屏/分享，全有）、Notion（移动端仅麦克风）、Plaud/钉钉 A1/讯飞录音卡等硬件。**价格/订阅是主要用户不满源**（Plaud 订阅 $99.99/年、Fabric 无退款、mymind 被指订阅昂贵）。
6. **最值得抄的 UX**：Fleeting Thoughts 的“落盘为纯 Markdown + `_AGENT_README.md`”；Captr 的“Today 流：dismiss/snooze/act”；Granola 的锁屏一键 + 会前 Briefs；Plaud NotePin S 的“录音时短按打标记 highlight”；Pixel Screenshots/mymind 的“可一键关闭云端 AI 并删除已生成摘要”隐私开关；vox.md 的 Capture Presets。
7. **vox.md 许可证为 AGPL-3.0（CONFIRMED）**：只能参考设计，不能把代码并入非 AGPL 的 ANetHi，除非整体 AGPL 化。
8. **国内**：多数“闪记/录音”已硬件化（钉钉 A1 Pro 1299 元、讯飞 AI 录音卡 999 元、讯飞录音环 1099–1299 元）；软件侧以“微信入口”（flomo）和“知识库+微信文件”（ima）为特色。“钉钉闪记”未找到该名称（UNVERIFIED，可能指 AI 听记/A1）。

---

## 1. 对比总表（Top 15 深度，其余见 §4）

图例：Y=确认有；?=未确认；—=无。iOS 采集入口列：Share=分享扩展、SS=截屏同步、Act=Action Button、Wd=小组件、Wa=Apple Watch、Lock=锁屏。

| 产品 | iOS 入口 | 处理 | 检索/AI | 导出/API/MCP | 隐私 | 价格（US，易变） | 状态 |
|---|---|---|---|---|---|---|---|
| **Voicenotes** | Wd, Act, Wa, Lock, Share（官网自述，含 Wear OS） | 60+ 语言转写、摘要、行动项 | 跨笔记 AI 问答、语义搜索 | **官方 MCP** `https://api.voicenotes.com/mcp`；API | 官网称 SOC2 II、GDPR、不训练 | 官网未列价 | CONFIRMED（MCP、入口为官网自述） |
| **Fabric (fabric.so)** | Share（含直存截屏 v0.8.15）、浏览器扩展、语音、相机手写扫描、照片/文件同步；**列表未提 widget** | 转写、手写 OCR、会议录制 | 带引用的问答、定时 AI agent、Gmail/Slack 等连接器 | Fabric API、CLI、邮件入库；**未见官方 MCP** | 标签：关联用户的内容/搜索历史；云端 | 官网 Plus $8、Pro $18、Max $54/月；App Store 另列周/月/年多档，不一致 | CONFIRMED（功能）/ PARTIAL（价格） |
| **mymind** | Share（4.0 起原生重写，离线）、Siri/Shortcuts（4.2.0）、Spotlight（Research Labs） | 自动标签、图像 OCR、Smart Spaces；4.3.0 可选“Allow Advanced AI” | 搜索、Serendipity、Same Vibe | App Store 版本记录称 4.1.0（Sep 25）起有 MCP 及 Claude/ChatGPT/Raycast 集成；社区称无公开 API | 4.3.0 可选 AI 会把内容发往第三方模型（Bedrock/Cloudflare/Google） | $4.99/$7.99/$12.99 月，年 $79/$129（App Store） | CONFIRMED（App Store）/ PARTIAL（MCP 细节无厂商文档） |
| **Drafts** | Act、Control、Wd（含新 Grid/单稿 widget）、Wa、Shortcuts、Share | 本地文本；Action 脚本 | AI：Apple/Anthropic/OpenAI Chat Console（54.0，需 Pro、OS 27、Apple Intelligence） | **MCP Server + `drafts` CLI（52.0；changelog 明示 Mac 端，iOS 无）**、Shortcuts、AppleScript、URL scheme | 本地+iCloud；支持 ADP | 免费+Pro 订阅 | CONFIRMED（changelog） |
| **Readwise Reader** | Share（含播客转稿）、浏览器 | 高亮、TTS、Ghostreader | 文档内问答带引用、摘要/标签 | **MCP+CLI+API**；可改库 | 云端 | 全套 $9.99/月年付；Reader 单买 App Store $12.99/月、$119.99/年 | CONFIRMED（价格口径不一致） |
| **Raindrop.io** | Share、浏览器 | 存档、全文 | AI Assistant、语义搜索（Pro） | **官方 MCP**（官方页未标 beta；免费可用但无搜索，Pro 才有全文/语义搜索；OAuth 2.1 或 API token；20 个读写工具） | 云端 | 第三方称 $3/月、$28/年（未见官方价） | CONFIRMED（MCP）/ PARTIAL（价格） |
| **Mem** | iOS app 2.6.x（iOS 17+）；入口未细查 | AI 整理 | “Mem Agent”、对话检索 | ? | ? | 2026 年多次调价（二手） | PARTIAL |
| **Google Pixel Screenshots** | Android only（非 iOS）；系统截屏后自动处理 | OCR+摘要+元数据 | “Search your screenshots with AI” | — | 2026-06 v1.26.134.11（未广泛推送）设置文案改为“设备上或云端”；是否即 Private AI Compute 仅为推测；关闭开关可删除已生成摘要（据报道） | 随机 | PARTIAL（文案变化 CONFIRMED，实际云端行为 UNVERIFIED） |
| **Captr** | SS（检测系统截屏→Today 流）、Share、widget、批量导入 2000 张旧截图（3.0.30） | 分类：商品/地点/食谱/文章/活动，提取字段 | 智能动作：加日历/提醒/买/导航；近重复检测 | — | 截图同步到其云；标签含 tracking 声明；开发者称不出售 | 免费（两页描述不一致） | CONFIRMED |
| **CloudShot（brief 称 CloudShots）** | SS（自动同步相册 Screenshots）、Mac/iPhone/iPad/Watch | 全文搜索 | — | — | **仅存用户 iCloud** | 免费(Mac 本地)+Pro 终身 $24.99 | PARTIAL（仅厂商页，无独立评测；`cloudshot-dxl.pages.dev`） |
| **Fleeting Thoughts** | iPhone/Watch 录音、Share（链接/截图/视频/录屏/PDF）、扫描、照片 | 端侧转写、OCR、可选 Apple Intelligence 清理 | Spotlight/Siri 搜索 | **纯 Markdown 文件入你选的文件夹**，`_AGENT_README.md` | “Data Not Collected”，无账号，无服务器 | $9.99 买断 | CONFIRMED（App Store；v1.8；仅 5 个评分） |
| **Murble** | 录音 | **本地**转写+摘要+行动项（Apple Intelligence） | 智能文件夹、会议笔记聊天（v1.4） | ? | 声称无云处理、无账号 | 免费；Pro $2.99/月、$19.99/年、$59.99 终身 | CONFIRMED（App Store/Product Hunt） |
| **Granola** | **Lock 一键开始/停止**、Wd（锁屏+主屏）、**外呼电话录音**、Watch（2026-07-28）、语音键盘（1.16.3） | 实时转写、增强笔记、Briefs（会前提要） | 问答、跟进草稿 | ? | 自述收集 audio data | 免费起步 | CONFIRMED（App Store+MacRumors/TechCrunch 报道 Watch） |
| **Notion** | 移动端 AI Meeting Notes（3.2，2026-01）；Notion Agents iOS 单独 app（仅一篇三方博客，PARTIAL） | 转写+摘要 | Agent | API | 移动端音频上传后删除；**仅麦克风，无法录到耳机里的另一方** | 需 Business/Enterprise 或含 AI 的移动订阅 | CONFIRMED（help 页） |
| **Apple Notes / Journal (iOS 27)** | 系统级 | — | Siri 可新建/追加笔记；Image Playground | — | PCC | 免费 | CONFIRMED（9to5Mac 称 Notes **无新增采集/音频/扫描功能**；Journal 增加 streak、时间戳等） |
| **Limitless / Rewind** | Pendant | — | — | 导出 | **被 Meta 收购（2025-12-05）**，停售硬件，Rewind 关停，老用户送 Unlimited 一年 | — | CONFIRMED（TechCrunch） |
| **Plaud NotePin / Note** | 硬件 + iPhone App；NotePin S 实体键、短按 highlight | 转写+模板 | Plaud Intelligence | ? | BLE 同步，一次只能连一台手机；不支持通话录音 | NotePin $159，S $179，Note Pro $189；订阅 Pro $99.99/年、Unlimited $239.99/年；Pro 2026 年由 $79 涨至 $99.99 | CONFIRMED（价格多源） |
| **Otter** | Siri Shortcut、home widget、AirPods 录音 | 转写+AI Chat | **MCP server**（据二手）；Mac 端做企业搜索 MCP client | API（Enterprise） | — | — | PARTIAL（MCP 在手机端是否可用 UNVERIFIED） |

---

## 2. 深度条目（Top 10 相关度）

### 2.1 Voicenotes —— 语音采集最完整的基线
- 入口（官网自述，CONFIRMED 为厂商声称）：widget、Action Button、Watch、锁屏、分享表单；还有 Chrome 扩展、macOS/Windows。<https://www.voicenotes.com>
- **MCP（CONFIRMED，官方 help）**：4 个工具 `search_notes`（语义）、`list_notes`（按日期/标签）、`get_transcript`、`create_text_note`；浏览器 OAuth，**Dynamic Client Registration**；Streamable HTTP；Claude 需 Pro/Max/Team/Enterprise 才能加自定义连接器。<https://help.voicenotes.com/en/articles/14336494-voicenotes-mcp> ；Claude 用法 <https://help.voicenotes.com/en/articles/14336494-how-to-use-voicenotes-mcp-server-in-claude>
- 注意：MCP 里**没有“触发动作”工具**，只读+新建文本笔记。ANetHi 若暴露 MCP，可多一类“dispatch_task/approve”。
- 价格：未取到（官网无价）；App Store 页 404，**UNVERIFIED**。
- 可抄：四个工具的最小化设计；OAuth+DCR 免配置。

### 2.2 Fabric —— 最像“统一 Context 库”的对手
- 入口：share sheet **直接存 iOS 截屏**（0.8.15，Nov）、手写/白板扫描（0.8.13）、手机照片/文件同步（0.8.14）、语音、会议录制、浏览器扩展。App Store 页**未提 widget**（所以 brief 里若暗示有，PARTIAL）。<https://apps.apple.com/app/fabric-notes-files-ai-chat/id6449003046>
- AI：带引用问答、定时 AI agent（摘要/周报）、Gmail/Slack/Drive 连接器且 AI 可执行动作（发邮件）。
- 定价（官网 <https://fabric.so/pricing-and-plans>）：Plus $8/月、Pro $18/月、Max $54/月；**“年付省 25%”与页面年价（=12×月价）矛盾**；**不退款**。App Store 另有周费 $2.99/$4.99 等档，三方评测站（Stork，称 2026-11-02 核对）又写 Teams $20/人，数字互不一致 → 价格 PARTIAL。
- MCP：官网未提；搜到的 `fabric-mcp` 是 Daniel Miessler 的另一个同名开源项目，**不是 fabric.so（勿混淆）**。
- 用户不满（App Store，272 评 4.6）：界面拥挤老旧、动画卡、字体无法修改。
- 可抄：“截屏作为一等分享类型”；定时 agent 简报。

### 2.3 mymind —— 视觉/零整理的标杆，但封闭
- 4.0 重写为原生（离线、更快），4.1 iPad，4.1.0（Sep 25）版本记录称增加 **MCP 及 Claude/ChatGPT/Raycast 集成**（App Store 自述，无文档）；4.2.0 增 Siri/Shortcuts、Spotlight，4.3.0 加 Smart Spaces 和 **可选“Allow Advanced AI”隐私开关**。<https://apps.apple.com/app/mymind-extend-your-mind/id1520332347>
- 社区项目 `iamumeransari/mymind-mcp` 声明“mymind 目前无公开 API，靠内部接口”→ 官方 MCP 的**文档**未找到（PARTIAL）。
- 隐私标签自述“Data Not Collected”（Apple 未核实），但 4.3.0 可选 AI 会把保存内容送第三方模型 → 与“不收集”叙事存在张力。
- 用户抱怨：订阅贵、免费价值有限；更新后卡片“…”菜单被拿掉，分享变难。
- 可抄：**AI 增强默认关闭、单独开关并说明去向**；离线先存后同步。

### 2.4 Drafts —— “打开即写”与自动化基线
- changelog（<https://docs.getdrafts.com/changelog>，无日期，仅版本序）：52.0 **MCP Server + `drafts` CLI + ADP（changelog 51.0/52.0 明确为 Mac 端：iOS 无 MCP/CLI）**；54.0 **OS 27 / Siri AI APIs 支持**、Chat Console（Pro，需 OS 27 + Apple Intelligence，可选 Apple/Anthropic/OpenAI 模型）、新听写界面（自定义词典、后台听写）、Grid widget；55.0 新 editor App Intents、重做 widget。
- 结论：brief “Drafts 哲学”成立，且 Drafts 已在 OS 27 上跟进 Siri AI API——说明 OS 27 的 Siri/App Intents 面确实存在可用的第三方接入点（细节见其他调研文件）。
- 可抄：**CLI + MCP 同源**；写完再决定去向（Action 列表）。

### 2.5 Readwise Reader —— 稳妥的“读后稍后”基线
- Share 扩展支持播客转稿；Ghostreader 在文档里带引用问答；**MCP+CLI 能读也能改库**。<https://apps.apple.com/app/id1567599761>
- 价格口径冲突：官网全套 $9.99/月（年付）；App Store Reader 月 $12.99/年 $119.99 → 比价时需同口径。
- App Store 页出现的“GPT-6 Luna / Sol / Terra / Astra”模型名我无法独立核实，**UNVERIFIED**，不要引用。

### 2.6 Granola —— 录音 UX 的最佳样板（移动）
- 锁屏一键开始/停止、锁屏与主屏 widget、**外呼电话录音**、Briefs（会前提示“你上次聊过什么”）、Watch app（2026-07-28 起，需 watchOS 11+，TechCrunch/MacRumors）、v1.16.3 语音键盘。<https://apps.apple.com/us/app/id6739429409> ；<https://techcrunch.com/2026/07/28/granola-launches-an-apple-watch-app/>
- 抱怨：电话 UI 重叠、显示号码而非联系人、免费版导出丢格式。
- 可抄：Lock Screen 控件一键录音；Briefs 把历史 Context 主动推回。

### 2.7 Google Pixel Screenshots —— 截屏即记忆的“产品化证明”
- （复核降级：云端为“选项”，Private AI Compute 为作者推测）2026-06 v1.26.134.11：设置从 “on-device AI” 改为 “Search your screenshots with AI”，描述“secure, isolated environment on your device or in the cloud”，疑与 Private AI Compute 相连；Play 更新说明未提；用户可关开关并**一键删除已有 AI 摘要与元数据**。<https://9to5google.com/2026/06/17/pixel-screenshots-cloud-ai/>
- 评论区最高赞反对：选它就因为纯端侧。→ **“默认端侧、云端需显式同意”是用户底线**，对 ANetHi 的 L0–L3 隐私分级是正面验证。
- 同时 Android 版“Desktop”形态在 Play 出现（Android Authority，PARTIAL）。

### 2.8 Plaud / 硬件录音类（含国内）
- NotePin S：实体键、长按开始/停止、**短按打 highlight**；BLE 同步到手机，一次仅一台；不支持通话录音。（macfan.book.mynavi.jp 等，PARTIAL）
- 订阅：Starter 免费（二手称 300 分钟）、Pro $99.99/年或 $17.99/月（由 $79/$12.99 上调，老用户 grandfather）、Unlimited $239.99/年。<https://www.plaud.ai/pages/plaud-ai-plan-pricing>
- 抱怨：App 慢、同步问题、订阅成本、转写错误（厂商自家评测引用 36 条抱怨，需打折扣）。
- 国内：钉钉 A1 Pro（2026-04-30 发布，1299 元，可给手机反向充电，赠 6 个月每月 1500 分钟；最早 A1 为 799/499 元）；讯飞 AI 录音卡 999 元（2026-06）、讯飞录音环 2026-10-22 发布，听见会员版 1099、标准版 1299 元，**称可通话录音**（PARTIAL，未见厂商页）；安克“录音豆”接入飞书（鸿蒙版支持，2026-07 报道）。

### 2.9 Fleeting Thoughts / Murble / vox.md —— 本地优先“小而美”三兄弟
- Fleeting Thoughts v1.8（$9.99 买断，iOS/watchOS/macOS/visionOS 26+）：落盘 **Markdown 到你选的文件夹**；`_AGENT_README.md` 让本地 Agent 读懂目录；无账号、无服务器；Share 支持链接/截图/视频/录屏/PDF。<https://apps.apple.com/app/id6759990909> 注意：仅 5 个评分，成熟度低。
- Murble：纯本地转写+摘要+行动项，Pro $2.99/月、$19.99/年、$59.99 终身；v1.4 用 Apple Intelligence 增强。
- vox.md：开源（**AGPL-3.0**），Capture Presets（每个预设决定处理/格式/目的地）、Apple Speech + 可选 Whisper/Parakeet、键盘扩展、Control Center、Live Activity、Watch 队列同步、Mac 伴侣；导出 TXT/MD/JSON/YAML。<https://github.com/CodyBontecou/vox.md> → 最接近 ANetHi 采集层的参考实现，**只可借鉴设计**。

### 2.10 Captr / CloudShot —— 截屏整理类
- Captr（Aza IQ）：检测截屏→AI 分类为商品/地点/食谱/文章/活动并抽取字段→“Today”流可 dismiss/snooze/act→智能动作（加日历/提醒/买/导航）、近重复检测、价格追踪；云同步后可清本机副本；3.0.30 支持首次批量导入最多 2000 张旧截图。<https://apps.apple.com/app/id6738889624> 隐私标签含 tracking 声明，与“不出售”描述需区别看待。
- CloudShot：Mac/iPhone/iPad/Watch 汇入**用户自己的 iCloud**，跨设备全文搜索；Pro 终身 $24.99（厂商页）。无独立评测。

---

## 3. brief 声明核查

| brief 声明 | 状态 | 说明 |
|---|---|---|
| Voicenotes（有 MCP） | CONFIRMED | 官方托管 MCP，4 个工具，OAuth+DCR |
| Fabric、mymind 是采集“Fabric/mymind 化”的标杆 | CONFIRMED | 但 mymind 封闭、Fabric 无官方 MCP |
| Drafts 哲学“打开即写” | CONFIRMED | 另已有 MCP/CLI（仅 Mac），54.0 起适配 OS 27 Siri API |
| Mem | PARTIAL | 仍在更新（2.6.x），未见关停；细节二手 |
| Google Pixel Screenshots | PARTIAL，**需修正** | 2026-06 设置文案暗示可走云端；Android only |
| Captr | CONFIRMED | App Store 真实存在（Aza IQ） |
| CloudShots | PARTIAL | 实名 CloudShot；仅厂商自述页；另有同名/近名无关产品（如 CloudApp/Zight、CloudTether） |
| Readwise Reader、Raindrop.io | CONFIRMED | 两者都有官方 MCP |
| Fleeting Thoughts、Murble | CONFIRMED | 均 App Store 真实，体量小 |
| vox.md 开源，“需查许可证” | CONFIRMED | AGPL-3.0 |
| Limitless 被 Meta 收购（任务提问） | CONFIRMED | 2025-12-05，硬件停售，Rewind 关停 |
| Apple Notes/Journal | CONFIRMED | iOS 27 Notes 无新采集能力，Siri 可建/追加笔记 |
| “钉钉闪记” | UNVERIFIED | 未找到该名；找到 A1 录音卡 + AI 听记 |
| “锤子闪念胶囊” | PARTIAL | 2017 SmartisanOS v3.6.0 长按 Home 语音记录；非 2026 产品 |

---

## 4. 其余产品速览（深度有限）

| 产品 | 已查到 | 状态 |
|---|---|---|
| Reflect | iOS 16.1+，对笔记聊天；语音转写旧描述；本次未找到 2026 变更 | PARTIAL |
| Tana | iOS 17+，语音备忘+AI 转写需 IAP；Plus $10/Pro $17.99 月（页面版权 2025） | PARTIAL |
| Capacities | 未找到 2026 iOS 信息 | UNVERIFIED |
| Heptabase | iOS 版主要读卡片/日志，白板读为主（App Store） | PARTIAL |
| Saga | AI 工作区，免费增值；移动/离线状态 UNVERIFIED | UNVERIFIED |
| Recall（getrecall.ai） | 价格页 recall.it 称 Free/Plus $10；App Store 同名 app 多个，无法确认哪个是它 | UNVERIFIED |
| Sublime | App Store 为 “Sublime Internet”，保存链接/笔记/文章/PDF | PARTIAL |
| Otter | iOS 16+，Siri Shortcut、home widget、AirPods 录音；MCP 存在（二手） | PARTIAL |
| flomo | iOS 有 AI 语音转写、洞察、小组件+推送回顾；**微信里输入也能记**；API 快速录入；国际区美元价 Pro $1.99/月、$14.99/年、Max 月 $5.99/年 $39.99 | CONFIRMED（App Store 页）/ 国区价格 UNVERIFIED |
| Get笔记（得到） | 社区 `@getnote/mcp` 1.5.x；官方开放平台 biji.com/openapi 需 API Key + Client ID；支持链接/图片笔记创建进度查询 | PARTIAL（官方功能细节未查到） |
| 腾讯 ima | 知识库为核心，支持微信文件、公众号文章、图片、音频、录音纪要、共享知识库；微信小程序入口（2024-12 来源）；截屏能力未确认 | PARTIAL |
| 飞书妙记 | 飞书 CLI 开源（MIT，2026-03-28）并含会议/纪要能力；官方 MCP 未查到；与安克录音豆集成 | PARTIAL |
| 通义听悟 | 阿里云 API 文档齐（转写/摘要/思维导图/发言人；文件≤6GB、≤6 小时）；手机端细节仅三方 | PARTIAL |
| 讯飞听见 | App 用户“破亿”（二手）；2026 新硬件见 §2.8 | PARTIAL |
| 豆包 | 记忆功能 2025 年底起灰度；2026-10 “豆包工作”支持从 ChatGPT/Claude Code 导入记忆（**说明跨产品记忆迁移已成需求**）；有用户反馈记忆没存上 | PARTIAL |
| 印象笔记 | 国际 Evernote v11 有 AI Assistant、可复用 AI 工作流（TidBITS）；国内网页版 AI Agent 模式（年份不明） | PARTIAL |
| 钉钉 | 见 §2.8 | PARTIAL |

---

## 5. 每种采集模态的最佳实践（Best-in-class）

| 模态 | 最佳 | 理由 | 缺口 |
|---|---|---|---|
| 截屏 | **Captr**（iOS）/ **Pixel Screenshots**（系统级） | Captr：检测→分类→抽字段→Today 流→智能动作；批量导入旧图。Pixel：系统级自动处理+隐私开关 | iOS 无人做到“零操作自动入库+转任务”；ANetHi 的机会 |
| 录屏+口述 | **无人**（Fleeting Thoughts 仅把录屏当文件收下） | — | **Show & Tell 是真空，**不应设竞品期望，也要警惕技术可行性（系统授权，见其他文件） |
| 快速录音 | **Granola**（锁屏一键+widget+Watch）/ **Voicenotes**（入口最全） | 一键、多入口 | 都不能“录完直接下发给远端 Agent” |
| 会议/在场录音 | Granola、Plaud（硬件） | Briefs、实体键 highlight | 电话录音受 iOS 限制（Granola 仅外呼） |
| 快速文字 | **Drafts** | 打开即写+动作路由+CLI/MCP | — |
| 分享/收藏 | **Fabric**（含截屏）、**Raindrop/Readwise**（生态） | Share 全类型；MCP | — |
| 相机/手写 | **Fabric**（手写/白板扫描） | OCR 入库 | — |
| Watch | **Granola**（2026-07）、**Fleeting Thoughts**、**vox.md**（队列同步） | 离线队列、回手机转写 | — |
| 本地优先/可移植 | **Fleeting Thoughts**、**vox.md**、Murble | Markdown+文件夹；无账号 | — |
| Agent 可读/MCP | **Voicenotes**（语义检索+创建）、**Drafts**（MCP+CLI）、**Readwise**（CLI+MCP+可写） | OAuth+DCR、CLI 同源 | 都不能“触发”远端动作 |
| 主动召回 | **Granola Briefs**、**Captr Today**、flomo 每日回顾（推送+widget） | 把历史 Context 推给你 | — |
| 中国市场入口 | **flomo**（微信里记）、**ima**（微信文件/公众号） | 绕过 iOS 沙盒 | — |

---

## 6. 建议采用的具体 UX 模式（可落地清单）

1. **锁屏一键录音，状态实时反馈**（Granola）：Control/Lock Screen 控件 + Live Activity，录音期间用物理/软件“highlight”标记时间点（Plaud NotePin S 短按标记）。→ 录音 Context 自带“关键时刻”索引。
2. **Today 收件箱，而非文件夹**（Captr）：新 Context 先进入“待处理”，用户可 dismiss / snooze / act（转任务）。对应 brief 的 Context 线+Activity。
3. **Capture Presets**（vox.md）：每个预设决定“处理方式 + 格式 + 去向（本地/某 Agent）”。ANetHi 可定义“预设=采集+默认路由到哪个 Agent”。
4. **落盘为人和 Agent 都能读的普通文件**（Fleeting Thoughts）：Markdown + 附件 + `_AGENT_README.md`；给 ANet 节点同步用同一结构，降低 provenance 复杂度。
5. **隐私开关与可逆性**（Pixel Screenshots、mymind 4.3.0）：云端 AI/重处理需显式开关，告知去向（模型提供方），并提供“删除已生成摘要和元数据”按钮。映射 L0–L3。
6. **相册增量导入 + 首次批量导入上限**（Captr 3.0.30，2000 张）：避免第一次打开处理数万张图；需配合哈希+近重复检测。
7. **Briefs：会前主动推历史 Context**（Granola）。
8. **MCP 最小工具集**（Voicenotes）：`search` / `list` / `get_transcript` / `create`；ANetHi 额外暴露 `dispatch_task`、`list_tasks`、`approve`（竞品空白），并用 OAuth 2.1 + DCR。
9. **CLI 与 MCP 同源**（Drafts `drafts` CLI；Readwise CLI；飞书 CLI MIT）：同一能力给人脚本、给 Agent。ANet 本就是 CLI+daemon，天然契合。
10. **录音的“另一方听不到”问题要提示**（Notion 移动端仅麦克风）：UI 在检测到耳机/通话场景时提醒，避免用户误以为录全了。
11. **对话式跨产品记忆迁移**（豆包工作的导入同步）：提供 Context 导入/导出（Markdown/JSON），降低迁入成本，也符合“数据控制权个人化”。
12. **低摩擦付费**：反面教材——Plaud 订阅涨价、Fabric 不退款、mymind 被指订阅贵。ANetHi 若走本地优先，可参考买断（Fleeting Thoughts $9.99）+ 可选订阅（Murble 同时给月/年/终身）。

---

## 7. 用户抱怨汇总（可作为反例）

| 主题 | 产品 | 来源 |
|---|---|---|
| 订阅贵/涨价/无退款 | Plaud、Fabric、mymind | 价格页/评测 |
| 默认改为云端未公告 | Pixel Screenshots | 9to5Google/Android Authority |
| 改版后常用菜单消失、变慢 | mymind 4.x | App Store 评论 |
| UI 杂乱老旧、字体不可改 | Fabric | App Store 评论 |
| App 慢、BLE 同步问题 | Plaud | App Store/评测（部分为厂商自评） |
| 电话录音界面重叠、显示号码 | Granola | App Store 评论 |
| 免费版导出丢格式 | Granola | App Store 评论 |
| 记忆没存上，一周后才发现 | 豆包 | 人人都是产品经理 |
| 隐私标签与“不收集”叙事不一致 | mymind、Captr | App Store 隐私标签自述 |

---

## 8. 对 ANetHi 的含义

- 采集层“基线”已被 Voicenotes/Granola/Drafts 抬高：**锁屏 / Action Button / Watch 一键、本地转写、离线队列、MCP/CLI**是及格线，不是亮点。
- **差异化只剩三点**（注：Drafts 的 MCP/CLI 仅 Mac，iOS 侧“Agent 可读”仍空缺）：① 系统级截屏零操作入库（取决于 iOS 27 Screenshot Automation 实测）；② 录屏+口述的多模态 Context；③ 采集→一步下发到自己的其他机器/Agent，并带审批。竞品没有一个覆盖其中任何一个的完整形态。
- Context 对象建议同时以 **Markdown 文件树 + JSON sidecar** 存储，既满足“Agent 可读”（Fleeting Thoughts）又承载 provenance。

---

## 待验证/开放问题

1. **Voicenotes 价格、移动端 App Store 页与 Action Button/Widget 的实际一次点击路径**（本次 App Store 页 404，入口来自官网自述）。
2. **mymind 官方 MCP**：App Store 称 4.2.0 有 Claude/ChatGPT/Raycast 集成，但未找到官方文档；社区称“无公开 API”。需要实机/官网确认。
3. **Fabric 是否有官方 MCP**；官网价与 App Store 价、三方评测价三者不一致，需实测。
4. **Mem 2.0 的 2026 调价与 Agent 功能**：仅有二手来源。
5. **CloudShot** 是否真有 Watch/iOS 实装与独立评测；与 brief 的“CloudShots”是否同一产品。
6. **iOS 上 Captr 等如何做到“检测截屏”**（相册观察 vs. 系统事件）及后台可靠性；对 ANetHi 的 Screenshot Automation 对照实验。
7. **Granola 外呼电话录音的实现方式**（iOS 对通话录音有限制），可作为 ANetHi 录音能力边界的参考。
8. **Plaud Starter 免费分钟数**（目前来自二手），**讯飞录音环“可通话录音”**的合规与实现（二手）。
9. **国内产品**：flomo 国区价格与快捷指令支持、Get笔记官方功能（闪记/录音）、通义听悟手机端、钉钉“闪记”名称、豆包记忆在手机端的采集入口、印象笔记国内版 AI —— 本次均仅二手或未查到，需用国区 App Store/官网补查。
10. **Capacities / Saga / Heptabase / Reflect / Tana / Sublime / Recall** 的 2026 iOS 采集入口未深查，优先级低，可后补。
11. **Notion Agents iOS 独立 app** 仅一篇三方博客，需 App Store 核实。
12. **Readwise App Store 页出现的模型名**无法核实，不要引用。
13. **Apple Notes iOS 27** 的“无新增采集能力”来自 9to5Mac 单篇，需对照 Apple 官方 iOS 27 新功能页。（复核：MacRumors 等一致，iOS 27 Notes 新增 section links、Markdown 粘贴、分隔线、Siri AI 建/写笔记、Image Playground，无新增采集能力；未找到 Apple 官方页，仍 PARTIAL）


---

## 复核记录（verify pass）

复核日期 2026-12-01。方法：独立 WebFetch 一手页面，不依赖原作者引用。

| # | 原结论 | 复核结论 | 来源 |
|---|---|---|---|
| 1 | Voicenotes 官方 MCP，4 工具，OAuth+DCR | **upheld CONFIRMED**。补：Streamable HTTP；ChatGPT 全计划，Claude 需 Pro/Max/Team/Enterprise | https://help.voicenotes.com/en/articles/14336494-voicenotes-mcp |
| 2 | Drafts 有 MCP+CLI（52.0），54.0 适配 OS 27 | **corrected**。MCP/CLI 在 changelog 中明确为 **Mac 端**（51.0/52.0），iOS 无；54.0 的 Siri AI 集成（Siri 理解内容/屏幕状态、可建/开笔记）、Chat Console、Grid widget 属实；changelog 无日期 | https://docs.getdrafts.com/changelog |
| 3 | Pixel Screenshots 不再纯端侧（标 FALSE） | **downgraded 为 PARTIAL**。v1.26.134.11 未广泛推送，仅设置文案变为“设备上或云端”；Private AI Compute 为 9to5Google 的 “presumably” 推测；离线手动处理仍可用。TL;DR/表格已改 | https://9to5google.com/2026/06/17/pixel-screenshots-cloud-ai/ |
| 4 | Limitless 被 Meta 收购、Rewind 关停、硬件停售 | **upheld**（2025-12-05；Rewind winding down；停售硬件；用户暂转 Unlimited 并可导出/删除；老硬件支持一年）。原文“送 Unlimited 一年”不准确，应为“暂时转 Unlimited” | https://techcrunch.com/2025/12/05/meta-acquires-ai-device-startup-limitless/ |
| 5 | vox.md AGPL-3.0 | **upheld CONFIRMED**（README+LICENSE）。补：iOS 17.6+，本地转写，Obsidian/Markdown 定位。AGPL 与 App Store 分发的兼容性有争议，仅借鉴设计 | https://github.com/CodyBontecou/vox.md |
| 6 | mymind 有 MCP（4.2.0） | **corrected**：版本记录写于 **4.1.0（Sep 25）**；仍无厂商文档，PARTIAL。订阅价与 IAP 列表一致 | https://apps.apple.com/app/mymind-extend-your-mind/id1520332347 |
| 7 | Raindrop MCP（beta，Pro 才有完整搜索） | **corrected**：官方页未标 beta；免费可用但无搜索；OAuth 2.1 或 Bearer token；20 个工具含删除/合并 | https://help.raindrop.io/integrations/mcp |
| 8 | Notion 移动端仅麦克风 | **upheld**；补：需 Business/Enterprise 或含 AI 的移动订阅；戴耳机听不到对方 | https://www.notion.com/help/ai-meeting-notes |
| 9 | Granola 锁屏一键、widget、外呼电话、Watch | **partially corrected**：App Store 确认锁屏一键、Lock/Home widget、Watch（版本记录 1.15.0 Jul 20；watchOS 11+；iOS 18+）；电话功能措辞为 “take notes on outbound phone calls”，非明说录音，实现 UNVERIFIED；TechCrunch（07-28）只报道 Watch，未提电话与 watchOS 版本 | https://apps.apple.com/us/app/id6739429409 ；https://techcrunch.com/2026/07/28/granola-launches-an-apple-watch-app/ |
| 10 | iOS 27 Notes 无新增采集能力 | **PARTIAL 维持**：多家媒体一致列出 section links、Markdown 粘贴、分隔线、Siri AI 建/写笔记（iPhone 15 Pro+）、Image Playground；均为 beta 期报道，未找到 Apple 官方页 | https://macrumors.com/2026/06/17/ios-27-apple-notes-app-new-features |
| 11 | Fabric MCP / CloudShot / 国内产品 | 未能独立升级，**维持** UNVERIFIED/PARTIAL | — |

### 补充遗漏议题
- **MCP 的承载位置**：多数 MCP 是云端托管（Voicenotes、Raindrop）或 Mac 本地（Drafts）；iOS App 内本地 MCP server 基本不可行，ANetHi 的“Agent 可读”应经云端或 ANet 节点。
- **许可/商店风险**：AGPL 代码避免直接拷贝；AGPL 与 App Store 条款争议本次未核实（UNVERIFIED）。
- **中国区可用性**：Voicenotes/Fabric/Granola 国区上架与大陆可达性，及 Apple Intelligence/Siri AI 在大陆的可用性，均未核查（UNVERIFIED），不应作为国内卖点前提。
- **价格**：各页价格互相矛盾，不应直接用于定价决策。

**复核后 TL;DR**：竞品空位判断（“采集→转任务→审批”无人覆盖）基本成立；但 Drafts MCP 仅 Mac、Pixel 云端为推测、mymind MCP 版本与文档缺失，原报告在这三处过度确定，已修正。
