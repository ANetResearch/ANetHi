# 13 · iOS 采集 4：分享扩展 / Safari / 剪贴板 / 快速文字 / 快捷指令自动化 / 通知 / Widget·Spotlight·键盘·NFC

调研日期：2026-12-01（iOS 27.0.x 已发布，iOS 27.2 在 beta/近期）。
状态标记：CONFIRMED（见到一手来源）/ PARTIAL / UNVERIFIED / FALSE。
本报告的取证方式：WebSearch + WebFetch，未在真机上验证。凡标 UNVERIFIED 的项必须在 Demo 阶段用真机测。

## TL;DR

1. **"Notification Automation (iOS 27)" 真实存在（CONFIRMED）**：Apple 官方 "New in iOS 27" 与 WWDC26 session 310 都列了三个新触发器：Notification / Keyboard / Screenshot。通知触发器按"某个 App 的通知"触发，可对 title / subtitle / body 做关键词过滤，给 shortcut 一个 `Notification` magic variable（body 文本、是否 time-sensitive、date）。**但有严重可靠性问题**：开发者论坛 iOS 27.0.1 上报 10 条通知只触发 7 条，另有用户 20+ 次测试 0 次触发，Apple 未回应。**结论：只能当"尽力而为的增强通道"，不能当核心采集路径**。
2. **"Screenshot Automation" 也存在（CONFIRMED）**，触发词是 "When a screenshot is saved"（iOS/iPadOS/macOS）。**但"自动化直接给截图对象"未证实**：目前唯一的实操文章是用 `Get Latest Screenshots`(count=1) 去取图，且触发器上有"通知"开关，关掉后不再每次弹提示。screenshot/keyboard 触发器给什么数据，session 310 transcript 没说。→ 简报里"自动化是否直接给截图对象"仍 UNVERIFIED，设计上应假定"触发 + 自己取最新截图"。
3. **Share Extension 仍是最可靠的非媒体采集入口（P0）**。官方文档确认：用 `NSExtensionActivationRule`（字典或 predicate）、App Group + background `URLSession`（`sharedContainerIdentifier`）上传，扩展完成后随时可能被杀，所以"落盘到 App Group 队列 → 立即 complete → 由主 App/后台会话上传"是正解。~120MB 内存上限只有开发者报告支撑（无 Apple 官方数字），照 120MB 设计、永远走文件 URL 而非 `UIImage(data:)`。
4. **国内 App（微信/小红书/抖音/B站）分享什么：基本 UNVERIFIED**。搜到的间接证据：小红书/抖音分享文本是"文案 + 短链(xhslink.com / v.douyin.com)+口令"混合体，第三方工具都是"粘贴整段文本再用正则抠链接"；Obsidian 插件 Share to Save 说明微信公众号文章经系统分享表可作为 URL 入队。**没有任何官方文档或用户报告给出 `NSItemProvider` 到底是 public.url 还是 public.plain-text**。→ 必须做一个"分享内容探针"Demo（把 NSExtensionContext 的全部 attachments 类型+内容 dump 出来），这是 Phase 1 第一件事。扩展的 activation rule 必须同时声明 URL + text，处理逻辑要 "URL 优先，否则从 text 里正则抠 URL，原文整体保留"。
5. **剪贴板**：CONFIRMED —— iOS 16+ 程序化读取会弹粘贴提示；`UIPasteControl`（iOS 16+）无提示；`detectPatterns` 只探测有无 pattern、"系统不会通知用户"。无后台监听。→ Capture 页放 `UIPasteControl` + 用 `detectPatterns` 决定是否高亮它。
6. **Safari Web Extension 能读 DOM（content script），但 iOS 上每站点要用户授权（Ask/Allow/Deny；一次/一天/始终）**，对"随手存网页全文"体验偏重。更轻的替代：Share Extension + `NSExtensionActivationSupportsWebPageWithMaxCount` + JS preprocessing（Action extension 机制）能在分享时拿到 `document` 内容，**无需每站点授权**（该 JS 机制在本次未取得 Apple 现行文档，PARTIAL）。推荐 P1：先做"Share + preprocessing JS 抓 title/selection/正文"，Safari Web Extension 放 P2。
7. **快速文字入口全家桶都成立**：Control（Control Center / 锁屏 / Action Button，官方文档确认）、interactive widget、App Shortcuts、Spotlight（IndexedEntity）、Siri、Home Screen quick action。**限制：Control 按钮不能内联打字**，只能执行 intent 或 `OpenIntent` 打开 App（需 App+Widget extension 同时是 target member）。"打开即写"只能由 OpenIntent 拉起 App 来做，或让 intent 弹 `requestValueDialog`（Siri/快捷指令里问一句话）。
8. **iOS 27 新增的 App Intents 能力对我们有用**：`LongRunningIntent`（突破 30s、系统用 Live Activity 显示进度和停止按钮）、`CancellableIntent`、`IndexedEntityQuery`（Spotlight 重建索引；Apple 文档页存在，但 WWDC26/345 transcript 未提及）、`ExecutionTargets`、`EntityCollection`。LongRunningIntent 须报告进度（基于 ProgressReportingIntent）、通常搭配 CancellableIntent；官方页未给 OS 版本，按 iOS 27+ 处理。——上传大文件/长录音后处理可以放进 LongRunningIntent。
9. **App Review**：2.5.14 CONFIRMED（录屏/麦克风/记录用户活动必须显式同意+清晰提示）；4.4.1 键盘必须无需 Full Access 也可用、不得因此限制功能；4.4.2 Safari 扩展"不应（should not）"声明超出必要的站点（措辞是 should 而非 must）；2.5.16 扩展必须与 App 功能相关；5.1.2(i) 向第三方 AI 共享个人数据需明确披露+许可——**我们把 Context 发给 yakacore/私有节点/远端 agent 都落在这条里**，需要设计一次性、可见的授权和数据标签。
10. **简报要纠偏的点见 §9**（共 6 条，含 "后台读通知历史" 的措辞、"一键安装自动化" 等）。

---

## 1. 能力矩阵（非媒体采集入口）

| 入口 | 能拿到什么 | 用户动作量 | 后台/锁屏 | 关键限制 | 状态 | 优先级建议 |
|---|---|---|---|---|---|---|
| Share Extension（系统分享表） | URL / 文本 / 图片 / 影片 / PDF / 文件 / 网页（附 JS 预处理） | 点分享 → 点 ANetHi（1–2 次点击） | 仅在宿主 App 前台时；扩展 complete 后随时被杀 | 内存~120MB（UNVERIFIED，无官方）；需 App Group；宿主决定给什么类型 | CONFIRMED（机制） | P0 |
| Share Extension 无 UI 模式（"保存即消失"） | 同上 | 点击一次，无二次确认 | 同上 | 需要自己做 `NSExtensionPrincipalClass` 无视图/快速 complete；提示靠 haptic/banner | PARTIAL（Drafts 类做法为已知实践，本次未取得一手文档） | P0（默认模式） |
| Action Extension + JS preprocessing | Safari 页面 `document`、selection、URL、title | 分享表里"动作"区点一次 | 前台 Safari | 结果须 plist 可序列化；Apple 现在主推 Safari Web Extension | PARTIAL | P1 |
| Safari Web Extension | 页面 DOM、选中文本、可注入脚本；native messaging 回主 App | 工具栏/More 菜单点一次 + **首次每站点授权** | 前台 Safari | Ask/Allow/Deny；一次/一天/始终；iOS 26 有 popup 不开的论坛报告 | CONFIRMED（权限模型）/ PARTIAL（体验） | P2 |
| UIPasteControl | 剪贴板内容 | 点一下按钮，**无弹窗** | 仅前台 | 只能作为 App 内按钮；iOS 16+ | CONFIRMED | P1 |
| 程序化读 `UIPasteboard.general` | 同上 | 触发系统"允许粘贴"弹窗 | 仅前台 | iOS 16+ 弹窗 | CONFIRMED | 避免 |
| `detectPatterns` | 只知道有无 URL/数字/…，不读内容 | 0 | 仅前台 | **系统不通知用户**；不是内容本身 | CONFIRMED | P1（驱动 UI 提示） |
| 后台监听剪贴板 | — | — | — | iOS 不允许 | CONFIRMED（无 API） | 不做 |
| Control（Control Center/锁屏/Action Button） | 触发 intent；官方文档未提供文本输入控件（"不能内联输入"为据文档只有 button/toggle 的推断，PARTIAL） | 1 次 | 锁屏可用，可要求认证 | `OpenIntent` 才能开 App；perform() 返回前必须保存完 | CONFIRMED | P0 |
| Interactive widget | 按钮跑 intent（iOS 17+） | 1 次 | 主屏/锁屏 | 不能打字；iOS 27 有 `RunSystemShortcutIntent`（第三方博客，PARTIAL） | PARTIAL | P1 |
| App Shortcuts / Siri | 语音参数 + `requestValueDialog` | 说一句话 | 锁屏可 | 无须用户配置即在 Spotlight/Siri 出现 | CONFIRMED（框架） | P0 |
| Spotlight（IndexedEntity） | 找回；App Intent 动作 | 下拉搜索 | — | 需 `OpenIntent`；iOS 27 增 `IndexedEntityQuery`；"Siri 是否使用 IndexedEntity"有论坛反映尚未 | CONFIRMED / PARTIAL | P1（找回） |
| Home Screen quick action（长按图标） | 触发 App 内入口 | 长按+点 | 前台启动 | 最多约 4 项（UNVERIFIED 本次） | UNVERIFIED | P1 |
| Shortcuts 个人自动化（用户自建） | 见 §3 | 一次性配置 | 部分可无询问 | 用户必须自己建 | CONFIRMED | P1–P2 |
| 自定义键盘（Full Access） | 键入内容、可访问网络 | 切键盘 | 仅前台 | 隐私红线；可跳过 | CONFIRMED | 不做 / P3 |
| NFC 标签 | 用户自建自动化触发 shortcut | 贴一下 | 可无询问 | 需用户配置 | CONFIRMED（可无询问列表） | P2 |

---

## 2. Share Extension 深入

### 2.1 Activation rule（CONFIRMED，[Apple Extension Programming Guide](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/ExtensionScenarios.html)）
- `NSExtensionActivationRule` 可为字典（每个 key = 最大数量，0/缺省 = 不支持）或 predicate 字符串（`SUBQUERY(extensionItems, ...)`，可限制"恰好 1 个 PDF"）。
- 常用 key：`NSExtensionActivationSupportsWebURLWithMaxCount`、`...SupportsText`、`...SupportsImageWithMaxCount`、`...SupportsMovieWithMaxCount`、`...SupportsFileWithMaxCount`、`...SupportsWebPageWithMaxCount`（**访问网页内容的分享/Action 扩展必须声明且 >0**，CONFIRMED）、`...SupportsAttachmentsWithMaxCount`。
- `TRUEPREDICATE` 开发期可用，**提交时必须替换，否则被拒**（CONFIRMED）。
- PDF 无专用字典 key，需 predicate：`UTI-CONFORMS-TO "com.adobe.pdf"`（CONFIRMED 示例）。`attributedContentText`：本次未取得一手说明（UNVERIFIED），按 `NSExtensionItem.attributedContentText` 取，需在真机探针里确认。
- 建议：**用 predicate 做"宽进"**（URL ∨ 文本 ∨ 图 ∨ 影片 ∨ PDF ∨ 任意文件 ∨ 网页），不要用"任何类型都行"的 TRUEPREDICATE。

### 2.2 内存、时间、"保存即走"
- 内存：开发者报告 ~120MB 触发 `EXC_RESOURCE ... limit=120 MB`（[Trello 缺陷报告引用](https://jira.atlassian.com/browse/TRELLO-12)等，**非 Apple 官方**，UNVERIFIED）；另有帖称 iOS 17+ 才开始严格执行（来源为用户个人页，不可信）。最常见 OOM 原因：`UIImage(data:)` 解码成完整位图。→ 全部走 `loadFileRepresentation`/文件 URL，**拷贝文件而不是加载**；缩略图用 ImageIO `CGImageSourceCreateThumbnailAtIndex`。
- 时间：没有官方秒数。官方只说"complete 之后系统可随时终止扩展"。→ 策略：落盘 + 写队列记录（SQLite WAL 或文件 + 原子 rename）→ 立即 `completeRequest`；上传全部交给后台会话。
- 后台上传（CONFIRMED）：扩展里用 `URLSessionConfiguration.background(withIdentifier:)` + `sharedContainerIdentifier`；**每个 target 必须独立 identifier**（同一时刻只有一个进程可用某个后台 session）；扩展没在运行时由系统后台拉起**主 App**回调 `handleEventsForBackgroundURLSession`。共享容器的并发访问用 Core Data / SQLite / POSIX 锁 / `NSFileCoordinator`。
- 注意：后台 session 上传的文件必须是**磁盘文件**（不能是内存 data），所以"落盘到 App Group"本来就是前置步骤。
- 但 ANet 通道若是 P2P/自有协议而非 HTTP，不能直接用 URLSession 上传 → **扩展只负责落盘入队，真正转发由主 App（BGProcessingTask / 前台 / push 唤醒）或一个 HTTP 中继端点完成**。这是架构决策点，见 §8。

### 2.3 UX：Remember / Send to ANet
- 默认"无 UI 保存"：点 ANetHi → 扩展立即写队列 → 触发轻量反馈（系统 banner 样式的 SwiftUI toast ≤0.6s + haptic）→ complete。
- 第二个入口：同一个扩展，**长按/二次入口**不存在于系统分享表，所以做成两个独立 Share Extension target（"Remember" 与 "Send to ANet…"）或在同一 UI 里 0.8s 内可点"加指令"；Apple 允许同一 App 有多个 Action/Share extension，但分享表里图标占位变多——建议 **一个 Share（默认无 UI 保存，带小 chip "＋指令"）+ 一个 Action（"Ask ANet…"，带输入框）**。UNVERIFIED：具体 UX 以真机为准。

### 2.4 国内 App 实际分享内容（重点标注：未验证）
| App | 简报声明 | 本次证据 | 状态 |
|---|---|---|---|
| 微信（公众号文章/网页） | "常不走标准分享" | 微信的系统分享表入口行为无官方文档。Obsidian 插件 [Share to Save](https://community.obsidian.md/plugins/share-to-save) 称可从微信公众号文章经系统分享表保存，且"入队项是 URL"，间接说明至少文章链接能到达第三方分享扩展；**未明确是 public.url 还是文本**。微信聊天消息/小程序卡片不暴露系统分享。 | UNVERIFIED |
| 小红书 | 同上 | 第三方工具（[XHS-Downloader](https://github.com/JoeanAmier/XHS-Downloader/issues/389)、Obsidian XHS Importer Pro）都说"粘贴分享文本或链接"，链接形式 `xhslink.com/...`、`xhslink.cn`、带 `xsec_token` 的 explore/discovery 长链。暗示分享文本= 文案 + 短链。 | PARTIAL（文本形态）/ UNVERIFIED（NSItemProvider 类型） |
| 抖音 | 同上 | 搜到的信息：分享"口令"约 24 小时失效；链接在微信内可能打不开。丢掉口令文字可能让链接失效。 | PARTIAL |
| B 站 | 未提 | 本次没有找到任何证据。 | UNVERIFIED |
- 实操建议：①做探针 Demo，dump 每个 App 的 `attachments[*].registeredTypeIdentifiers` 与内容，写入 `docs/research/` 的真机附录；②解析规则：URL 优先 → 文本里正则抽 URL（http(s)://、`xhslink`、`v.douyin.com`、`b23.tv`）→ 原文整体存为 `raw_share_text`；③**不要自动抓取/解析短链内容**（反爬、合规、被判定为抓取），由 Agent 侧按需抓取。

---

## 3. Shortcuts 自动化（iOS 26 → 27）

### 3.1 已确认的事实
- iOS 27 新增三个触发器（[Apple "New in iOS 27"](https://support.apple.com/en-us/149045)、[WWDC26 session 310](https://developer.apple.com/videos/play/wwdc2026/310)）：
  - Notification："When I receive a notification from <App>"（平台未列）
  - Keyboard："When my keyboard is connected"（iOS/iPadOS；指外接/硬件键盘连接，与自定义键盘扩展无关，对采集无直接价值）
  - Screenshot："When a screenshot is saved"（iOS/iPadOS/macOS）— CONFIRMED
- Notification 细节：[MacStories iOS 27 review](https://www.macstories.net/stories/ios-and-ipados-27-review/13/) — 针对"特定 App"，可选过滤 title / subtitle / message；shortcut 内得到 `Notification` magic variable，可读 body、是否 time-sensitive、date。session 310 示例用关键词 "arriving" 过滤。→ **CONFIRMED**（payload 至少含 body/time-sensitive/date；是否含 App 标识、threadID、attachments：UNVERIFIED）。
- 一个 shortcut 可叠多个自动化触发器；自动化入口现在在 Shortcuts 动作列表里而非独立 Tab（CONFIRMED，[MacStories](https://www.macstories.net/stories/ios-and-ipados-27-review/13/) / 9to5Mac）。
- **可靠性（重要）**：Apple 开发者论坛 [thread 852334](https://developer.apple.com/forums/thread/852334)：iOS 27.0.1，Instagram 通知 10 条（15 秒内）只触发 7 条（#2 #4 #6 丢），FB25255777；另一位在 iPhone 18 Pro 上 20+ 次银行转账通知触发 0 次。无 Apple 回应。→ 不保证投递；也没有"被跳过"的指示。
- Screenshot 触发器取图方式：[Classmethod 实测](https://dev.classmethod.jp/en/articles/ios27-confidential-info-auto-hide-shortcut/) 用 `When a Screenshot is Saved` → `Get Latest Screenshots (1)` → OCR；**触发器上有"通知"开关，关掉后不再每次提示**；约 2 秒完成检测。文章并未说触发器直接给 Screenshot 变量。→ 简报"直接给截图对象"：UNVERIFIED，且更像 FALSE（目前证据指向"事件 + 自己取最新"）。
- 新增 Shortcuts 动作（[MacStories](https://www.macstories.net/stories/ios-and-ipados-27-review/13/) / [9to5Mac](https://9to5mac.com/2026/09/29/ios-27s-shortcuts-app-adds-35-new-improved-actions-heres-whats-new/)）：Store/Get/Delete Stored Content（iCloud 同步存储）、Get Selected Text、改进的 Get What's On Screen、Use Model（可吃 App Entity，session 310 说明）。→ 这些是我们的 App Intent 在用户自建流程里被消费的新方式。

### 3.2 "不询问直接运行"清单
Apple 官方 [Add automations to Shortcuts](https://support.apple.com/guide/shortcuts/apdfbdbd7123/) 页面（本次抓到的版本未含 iOS 27 新触发器）列出可以无需确认运行的触发器：Time of Day、Alarm、Sleep、Arrive、Leave、CarPlay、Email、Message、Transaction、Wi-Fi、Bluetooth、Apple Watch Workout、NFC、App、Airplane Mode、Do Not Disturb、Low Power Mode、Battery Level、Charger、Sound Recognition。需在 shortcut → Info → Privacy → "Allow Running When Locked" 打开（CONFIRMED）。
- **Notification / Screenshot 是否可无询问：** 该页未列（页面疑似旧版）；Classmethod 实测暗示可通过关掉触发器通知开关做到（PARTIAL）。**Focus**：不在本次抓到的列表字面上（"Do Not Disturb"在），UNVERIFIED。
- 单个动作可能仍需"自动运行"授权（页面提示），例如有些动作每次要求确认。

### 3.3 App 能否预装自动化？
- **不能**（与简报一致）：自动化只能用户自己创建/开启。MacStories：他人分享的 shortcut 带来的自动化**默认关闭、灰色**，用户必须手动打开总开关（CONFIRMED）。
- 可行的"一键"路径：①**iCloud 分享链接**（用户点链接→"添加快捷指令"→再手动开自动化开关）；②**App Shortcuts**（零配置出现在 Spotlight/Siri/Shortcuts 里，但是动作，不是自动化）；③ App 内 "Shortcuts 引导页"：截图/步骤动画，教用户 30 秒建好。
- 第三方做法参考：Deflector 用"自发通知"触发 Shortcut（见 [MacStories 赞助页](https://www.macstories.net/ios/deflector-turns-ios-27-notification-triggers-into-a-shortcut-launcher/)），说明**本地通知 + Notification 触发器 = 让 App 间接运行一个 shortcut**的奇技，但受上面可靠性问题影响（PARTIAL）。

### 3.4 对 ANetHi 的含义
- 截屏即记忆：路径 A（零配置）是用户自己建 `When a screenshot is saved → Run Shortcut/ANet App Intent "Archive latest screenshot"`；路径 B 是 App 开着时用 PhotoKit 增量。两条都需要，并做内容哈希去重（连续截图一次触发一次但可能同时触发多次——UNVERIFIED，需测）。
- 通知采集：对用户**自选的 App**（银行、订单、快递）建自动化，把 `Notification` 变量传给我们的 App Intent。**不是**读通知历史；简报"读通知历史 iOS 不允许"仍然成立，这是用户逐 App 授权的订阅。可靠性不保证 → UI 文案不能承诺"不丢"。

---

## 4. 剪贴板

- [UIPasteControl](https://developer.apple.com/documentation/uikit/uipastecontrol)（iOS 16+）：官方原文"iOS 16 and later, programmatic pasting raises a user alert … Use this class to paste without a user prompt." CONFIRMED。目标需实现 `UIPasteConfigurationSupporting`（UITextView 等），SwiftUI 可用 `PasteButton`（本次未取证，PARTIAL）。
- [detectPatterns](https://developer.apple.com/documentation/uikit/uipasteboard/detectpatterns(for:inItemSet:completionhandler:)-29iwn)：官方原文"only detects for the presence of patterns and does not read the contents… the system doesn't notify the user"。**注意：该重载标注可用 iOS 14–15**（页面 availability 为 iOS 14.0–15.0）；iOS 16+ 的对应 API 为 `detectPatterns(for:completionHandler:)`/`detectValues`（本次抓取 404，状态 PARTIAL）。→ 先在真机上验证 iOS 27 仍可用。
- 后台监听：无。快捷指令里"获取剪贴板"是用户触发/自动化触发的，不是被动监听。
- iOS 16.4+ 设置里有"粘贴自其他 App → 询问/拒绝/允许"（UNVERIFIED 本次）。

## 5. Safari

### 5.1 Safari Web Extension（[权限文档](https://developer.apple.com/documentation/safariservices/managing-safari-web-extension-permissions)，CONFIRMED）
- manifest 声明 `permissions`/`host_permissions`/`activeTab`/`optional_permissions`/`content_scripts.matches`。
- iOS：用户在**扩展 More 菜单**里选授权选项；设置 > Safari > 扩展里可按站点设为 Ask/Allow/Deny；Safari 17+ 对某站点授权会覆盖所有 Profile 与无痕。
- 论坛：未授权站点 Safari 不注入 content script（[forum 720885](https://developer.apple.com/forums/thread/720885)）；iOS 26 有 popup 打不开的静默失败报告（[forum 825155](https://developer.apple.com/forums/thread/825155)，PARTIAL，未知是否修复）。
- Review 4.4.2：扩展"不应请求超出必要的站点"，用 `<all_urls>` 要有正当理由。→ 我们若只做"当前标签页采集"应使用 `activeTab`。
- 读页面全文：content script 可读 `document`（标准 WebExtension 能力）；主 App 通信用 native messaging（Apple 文档页面本次抓取为空，通用机制 PARTIAL）。

### 5.2 Action Extension + `NSExtensionJavaScriptPreprocessingFile`
- 本次未取得 Apple 现行文档（旧版 Action 页面抓取未覆盖 JS 预处理）；机制按通用知识：JS 文件定义 `ExtensionPreprocessingJS.run(arguments)`，在页面上下文取 `document`/selection，`completionFunction` 回传 plist 序列化数据。→ PARTIAL，Demo 阶段验证。
- 优点：**无需每站点授权**；缺点：只在分享时取一次快照；Apple 主推 Web Extension。

### 5.3 建议
P1 做 Share/Action 一次性快照（URL + title + selection + readability 正文）；P2 才做 Safari Web Extension（"存此页并发给 agent"、选中文字一键存）。

## 6. 快速文字与系统入口

- Control：[官方文档](https://developer.apple.com/documentation/widgetkit/creating-controls-to-perform-actions-across-the-system) CONFIRMED —— 控件可在 Control Center、锁屏、Action Button 执行动作、打开 App 或启动 locked camera capture extension；可要求设备认证；按钮/开关两种；`OpenIntent` 打开 App；`perform()` 返回前须保存完状态；Controls 会随 APNs 推送刷新。**无文字输入。**
- "打开即写"：Control → `OpenIntent`（打开到 Quick Text 页，输入框自动聚焦）。冷启动延迟需测（简报"录音启动 <1s"的指标对打字同样适用，UNVERIFIED）。
- Siri / "Type to Siri"：App Shortcut 的参数用 `requestValueDialog` 询问内容，语音或打字都行（CONFIRMED 机制；Type to Siri 的 iOS 27 行为 UNVERIFIED）。注意 [iOS 27 Siri AI](https://www.techrepublic.com/article/news-ios-27-ai-shortcuts-automations/) 目前 beta、仅英文起步、需 Apple Intelligence 设备（PARTIAL，来自搜索摘要）。
- 交互式 Widget：按钮可跑 App Intent；iOS 27 新增 `RunSystemShortcutIntent` 让 widget 按钮运行系统动作（来源仅第三方博客，[blakecrosley](https://blakecrosley.com/blog/app-intents-ios-27-background-execution)，PARTIAL）。
- Spotlight：[官方文章](https://developer.apple.com/documentation/appintents/making-app-entities-available-in-spotlight) CONFIRMED —— `IndexedEntity`、`CSSearchableIndex(name:).indexAppEntities`、`associateAppEntity(_:priority:)`、`OpenIntent`、`ShowInAppSearchResultsIntent`（>10 结果时）、`IndexedEntityQuery` 重建索引。**要用命名 index，别用默认 index**。找回(Recall) 的核心基础设施。
- iOS 26 的"Spotlight 里直接跑 App 动作"：检索只确认 WWDC25 session 260 说 Shortcuts 动作可在 **Mac** Spotlight 运行；iOS 侧 UNVERIFIED。
- Action Button：用户在设置里选"控制"→挑我们的 Control；**App 无法自行配置**（UNVERIFIED，通用知识）。需要 App 内引导页。
- Home Screen quick action：UNVERIFIED（本次未取证）。

## 7. 自定义键盘（不推荐）
- [官方](https://developer.apple.com/documentation/uikit/configuring-open-access-for-a-custom-keyboard)：默认无网络、不可写共享容器（可读）、无麦克风；Full Access 打开后才有网络/共享容器写/定位/通讯录；用户在设置里手动开；`hasFullAccess` 可查询。
- Review 4.4.1：必须无 Full Access 也能用；不能启动 Settings 之外的 App；不得把按键重新用于其他行为。
- 对我们价值：想"在任何 App 里打字时顺手存到 ANet"——价值低、审核/信任风险高，**放弃**。快速文字用 Control + Siri + Share 足够。

## 8. NFC 与其他触发
- NFC 触发器可无询问运行（见 §3.2）；贴标签 → 运行 shortcut → 调用 ANetHi App Intent（如"开始会议录音"）。纯 P2、需用户建。
- App 自身读 NFC（Core NFC）与自动化是两回事，本次未研。

## 9. 对简报的核对

| 简报说法 | 判定 | 说明 |
|---|---|---|
| Notification Automation (iOS 27) 存在 | **CONFIRMED** | Apple 官方 + WWDC26/310。但可靠性有 FB25255777。 |
| Screenshot Automation (iOS 27) 存在 | **CONFIRMED** | "When a screenshot is saved"。 |
| 自动化直接给截图对象 | **UNVERIFIED，倾向 FALSE** | 证据是 `Get Latest Screenshots`。 |
| "读通知历史"不允许 | CONFIRMED（但需修辞） | 不能读历史；用户可自建"逐 App 订阅"，非全局。 |
| "后台持续监听剪贴板"不允许 | CONFIRMED | |
| "安装后自动改快捷指令"不允许 | CONFIRMED | 他人分享的自动化默认关闭。 |
| 剪贴板用 "Shortcuts / PasteControl" | CONFIRMED | |
| Safari Extension 取网页全文 P1 | PARTIAL | 能做，但 iOS 每站点授权，建议降为 P2 并先用 Share+JS 预处理。 |
| 国内 App 常不走标准分享 | **PARTIAL/UNVERIFIED** | 没找到证据说它们**不**出现在系统分享表。更可能是分享的内容形态（文本+短链/口令）不规整，而不是"不走分享"。需真机探针。 |
| 2.5.14 录制同意 | CONFIRMED | 见 §10。 |
| "分享无需二次确认" 指标 | 可行 | 靠无 UI 保存模式 + 离线队列。 |
| Control + App Intent 作为快速文字 P0 | PARTIAL | Control 不能打字，只能拉起 App 输入页。 |
| 键盘扩展列入入口 | 可列，但不建议实现 | §7 |

## 10. App Store Review（原文引用自 [Guidelines](https://developer.apple.com/app-store/review/guidelines/)，CONFIRMED，页面本次未读完 5.2 以后）
- 2.5.4：背景服务只可用于 VoIP / 音频播放 / 定位 / task completion / 本地通知等目的。→ 不得为"保活队列上传"滥用后台模式；用 BGTaskScheduler、后台 URLSession、push 唤醒。
- 2.5.14：记录用户活动需显式同意 + 清晰视觉/听觉提示（含摄像头、麦克风、录屏）。→ 截屏自动化/通知自动化由用户在系统层自建，我们的 App 内仍应写清"开启后会把什么存到哪里"。
- 2.5.16：Widgets/extensions/notifications 须与 App 内容和功能相关。
- 2.5.18：广告不得出现在扩展、键盘、widget 中。
- 4.4：扩展须遵循 App Extension 指南；须在营销文案中如实披露提供了哪些扩展；扩展内不得有营销、广告、IAP。
- 4.4.1 键盘、4.4.2 Safari 扩展：见 §5、§7。
- 5.1.1(ii) 收集用户/使用数据需同意；5.1.1(iii) 尽量用系统 picker/分享表而不是申请完整访问（**偏向我们的做法：Share Extension 而非 PhotoKit 全库**）。
- 5.1.2(i)：必须清楚披露个人数据将被分享给第三方（**含第三方 AI**）并取得明确许可。→ Context 发给 yakacore/远端 agent 需要明确披露；data collection label 要把"用户内容"（照片、音频、文本、URL）与"链接到身份"勾选清楚。
- 注：本次未读取 Guidelines 末尾 14k 字符，也未确认 2026 年修订内容；上线前整页重读。

## 11. 推荐方案

### 优先级
1. **P0 Share Extension（无 UI 保存 + App Group 队列）**，宽 activation predicate，探针先行。
2. **P0 Control + App Intent**：Quick Text（OpenIntent 到输入页）；Quick Voice（AudioRecordingIntent，必须配 Live Activity，否则录音会被停止——官方文档原文 CONFIRMED，iOS 18+）。
3. **P0 App Shortcuts**（零配置出现在 Spotlight/Siri）：`Remember <text>`、`Send to ANet`、`Archive latest screenshot`。
4. **P1 剪贴板**：`UIPasteControl` + `detectPatterns` 驱动。
5. **P1 Spotlight 索引 Context**（IndexedEntity + 命名 index + OpenIntent + IndexedEntityQuery）。
6. **P1 引导用户创建自动化**（截图、通知、NFC）：iCloud 分享链接 + 引导页；明确告知"需要你手动开启"；通知触发器 UI 标注"可能漏"。
7. **P1 Share + JS 预处理抓网页正文**。
8. **P2 Safari Web Extension**（`activeTab`）。
9. **P2 NFC、Interactive widget、LongRunningIntent 上传**。
10. **不做**：自定义键盘、剪贴板后台监听。

### 工程要点
- 队列：App Group 内 SQLite(WAL)+文件目录；扩展写入=一个事务+原子 rename；主 App 与扩展共享 Swift package（CaptureKit）。
- 去重：URL 规范化 + 内容哈希（截图用 perceptual hash 辅助）。
- 传输：扩展**不要**直接连 ANet P2P。落盘→主 App；HTTP 中继可用后台 URLSession（独立 identifier）。
- 提示注入防护：provenance 里把"分享来的网页文本/通知正文"标为 `untrusted_external`，永不当作指令。
- 数据面：分享文本原文保留，URL 归一化后另存；短链不自动展开。

## 12. Demo 清单（Phase 1，真机）
1. **ShareProbe**：dump 微信/小红书/抖音/B站/Safari/Chrome/微博/知乎 的 `NSExtensionItem` 全部字段（含 `attributedContentText`、`attachments` UTI、`loadItem` 结果类型）。
2. **Share 无 UI 保存** 的内存峰值（分享 4K 视频、100MB PDF、20 张 HEIC）。
3. **Screenshot 触发器**：快速连拍 5 张、App 被杀、锁屏时、网络断开时触发多少次、`Get Latest Screenshots` 是否取到正确一张、是否还有确认弹窗。
4. **Notification 触发器**：对测试 App（自己发本地通知/远程推送）发 50 条，统计触发率（对照 FB25255777），包含锁屏/专注模式。
5. **Control → OpenIntent → 输入框聚焦** 冷启动耗时。
6. **JS preprocessing** 在 Safari/第三方浏览器是否生效；Safari Web Extension 授权摩擦。
7. **detectPatterns** 在 iOS 27 的可用性与行为。

## 来源汇总
- Apple：[New in iOS 27](https://support.apple.com/en-us/149045)；[WWDC26 310](https://developer.apple.com/videos/play/wwdc2026/310)；[WWDC26 345](https://developer.apple.com/videos/play/wwdc2026/345/)；[Extensibility Programming Guide](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/ExtensionScenarios.html)；[UIPasteControl](https://developer.apple.com/documentation/uikit/uipastecontrol)；[detectPatterns](https://developer.apple.com/documentation/uikit/uipasteboard/detectpatterns(for:inItemSet:completionhandler:)-29iwn)；[Safari web extension permissions](https://developer.apple.com/documentation/safariservices/managing-safari-web-extension-permissions)；[Controls](https://developer.apple.com/documentation/widgetkit/creating-controls-to-perform-actions-across-the-system)；[AudioRecordingIntent](https://developer.apple.com/documentation/appintents/audiorecordingintent.md)；[Spotlight entities](https://developer.apple.com/documentation/appintents/making-app-entities-available-in-spotlight)；[Keyboard open access](https://developer.apple.com/documentation/uikit/configuring-open-access-for-a-custom-keyboard)；[Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)；[Shortcuts automations](https://support.apple.com/guide/shortcuts/apdfbdbd7123/)；[dev forum 852334](https://developer.apple.com/forums/thread/852334)。
- 媒体/第三方：[MacStories iOS 27 review](https://www.macstories.net/stories/ios-and-ipados-27-review/13/)；[9to5Mac 35 actions](https://9to5mac.com/2026/09/29/ios-27s-shortcuts-app-adds-35-new-improved-actions-heres-whats-new/)；[Classmethod 截屏自动化](https://dev.classmethod.jp/en/articles/ios27-confidential-info-auto-hide-shortcut/)；[blakecrosley App Intents iOS 27](https://blakecrosley.com/blog/app-intents-ios-27-background-execution)；[Share to Save (Obsidian)](https://community.obsidian.md/plugins/share-to-save)；[XHS-Downloader issue](https://github.com/JoeanAmier/XHS-Downloader/issues/389)。

## 待验证/开放问题
1. 微信/小红书/抖音/B站 分享到第三方扩展时 `NSItemProvider` 的真实类型（public.url / plain-text / 两者都有）及文本模板——**零一手证据**。
2. Share Extension 官方内存上限与 iOS 27 下是否变化；无官方 Apple 数字。
3. Screenshot 触发器：是否直接提供截图变量；是否可无询问运行；连拍触发行为；App 被杀/锁屏表现。
4. Notification 触发器：payload 全字段（App bundle id、thread、attachments）；丢触发的根因与 Apple 态度（FB25255777 状态）；是否可对"任意 App"而非单 App 订阅；锁屏/专注模式下行为。
5. `attributedContentText` 在各宿主 App 的实际可用性。
6. `detectPatterns` 在 iOS 16+ 的现行重载及 iOS 27 行为；iOS 16.4+ 的"允许粘贴"设置项文案。
7. JS preprocessing 在 iOS 27 Safari 及第三方浏览器中的支持情况；Safari Web Extension 在 iOS 26/27 popup 问题是否修复。
8. iOS 26/27 Spotlight 是否能在 iPhone 上直接运行第三方 App Intent 动作（目前只确认 Mac）。
9. Home Screen quick action 数量上限与 iOS 27 行为；Action Button 能否被 App 引导式配置。
10. 扩展与主 App 间转发的最优通道：后台 URLSession 到 HTTP 中继，还是主 App 被推送唤醒后走 ANet P2P？
11. Review Guidelines 5.2 之后的段落与 2026 年修订；App Privacy label 如何填"第三方 AI/私有节点"。


## 复核记录（verify pass）

复核日期 2026-12-01，独立重抓一手来源。总体：核心结论成立，下列为修正/降级。

| 原论断 | 判定 | 修正与来源 |
|---|---|---|
| iOS 27 新增 Notification/Keyboard/Screenshot 触发器 | 维持 CONFIRMED（补注） | support.apple.com/en-us/149045 原文：Notification 平台未列；Keyboard = "When my keyboard is connected"（硬件键盘，非自定义键盘）；Screenshot = "When a screenshot is saved"（iOS/iPadOS/macOS）。已在 §3.1 补注。 |
| MacStories 作为 Screenshot 触发器佐证 | 更正 | MacStories review 第 13 页只讲 Keyboard 与 Notification，**未提** Screenshot；Screenshot 仅以 Apple 页 + Classmethod 为据。Notification 过滤 title/subtitle/message 与 Notification magic variable（body/time-sensitive/date）CONFIRMED；共享 shortcut 的自动化默认关闭且灰显 CONFIRMED。 |
| 通知触发器丢触发 | 维持（FALSE=不可靠） | forums/thread/852334：iOS 27.0.1，iPhone 16 Pro，10 条仅 7 条（FB25255777）；另一人 iPhone 18 Pro 20+ 条 0 次；无 Apple 回应。仅两个开发者的单帖报告，别当成普遍规律，但足以否定"可靠"。 |
| 截图自动化直接给截图对象 | 维持 UNVERIFIED | Classmethod 流程为 Get Latest Screenshots(1)→Extract Text→Use Model→Hide Photo；文章未说明触发器是否提供变量，未提"立即运行"选项。证据只能推出"未见"，不能判 FALSE，已将"倾向 FALSE"理解为"按需自取"的设计假设。 |
| AudioRecordingIntent 须配 Live Activity | 维持 CONFIRMED，补版本 | 官方页：iOS/iPadOS 18.0+；iOS/iPadOS/watchOS 上必须开始并保持 Live Activity，否则录音停止；系统显示录音指示器。 |
| LongRunningIntent/CancellableIntent/EntityCollection/ExecutionTargets | PARTIAL→基本 CONFIRMED（API 名） | WWDC26/345 transcript 含这四项及示例代码（LongRunningIntent 需 progress、performBackgroundTask/onCancel；EntityCollection 只传 identifiers；ExecutionTargets 取 .main/.appIntentsExtension/.widgetKitExtension）。**页面未给 OS 版本/@available**。IndexedEntityQuery 不在 345 中；Apple 文档页 developer.apple.com/documentation/appintents/indexedentityquery 存在（协议，扩展 EntityQuery，要求 entity 遵循 IndexedEntity）→ CONFIRMED（名称），签名以 Xcode 27 SDK 为准。 |
| Control 不能内联输入，打开 App 需 OpenIntent | 降级：前半 PARTIAL | 官方文档只列 button/toggle，要求 OpenIntent 且 target membership 须同时含 App 与 widget extension，perform() 返回前须存完状态；**文档并未明说"无文本输入"**，该结论为从可用控件类型推断。 |
| Review 4.4.1/4.4.2/5.1.2(i) | 维持，措辞更正 | 4.4.1 须"无需 full access 仍可用"（CONFIRMED）；4.4.2 为 "should not claim access to more websites than strictly necessary"（should，非 must）；5.1.2(i) 明文含 "including with third-party AI" 须披露并取得明确许可（CONFIRMED）；2.5.14、2.5.16、4.4 原文吻合。Guidelines 末尾 14k 字符仍未读。 |
| Share Extension 120MB | 维持 PARTIAL | 无官方数字，未找到新的一手来源。 |
| 微信/小红书/抖音/B站分享形态 | 维持 UNVERIFIED | 本次未新增证据。 |
| Share Ext/background URLSession、Safari 权限模型、UIPasteControl/detectPatterns | 未重验 | 沿用原状态；detectPatterns 重载仅标 iOS 14–15，需真机。 |

### 补充遗漏议题
- Keyboard 触发器易被误解为"键盘扩展入口"：它是硬件键盘连接事件，不属于采集通道，不要写进采集矩阵。
- Spotlight/Siri：论坛 thread 835563 反映 IndexedEntities 与 Siri AI 的联动问题，Siri 是否消费我们的索引实体需真机验证，不要把"Siri 能找回 Context"写成承诺。
- iOS 27 的 Siri AI 需 Apple Intelligence 设备且中国大陆可用性未核实（本报告引用的 TechRepublic 摘要为 PARTIAL）；面向国内用户的设计不应依赖它。
- 通知触发器用于"采集"他 App 通知正文，属 5.1.2(i)/2.5.14 覆盖的个人数据；需在 App 内说明数据流向，且通知正文须标 untrusted_external（已在 §11 提及，提升为上线门槛）。
- 未验证项仍须以真机实验清单（§12）收口；RunSystemShortcutIntent 仅有第三方博客来源，不得进入设计依赖。
