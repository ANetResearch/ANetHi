# ANetHi 功能设计草案 v0

日期：2026-12-01。用途：与产品负责人讨论，不是定稿。证据与状态标注见 `../research/00-summary.md` 与 01–30 号报告；本文只标"需验证"的关键假设。
原则：(1) 不依赖任何未证实的 iOS 27 行为作为核心路径，所有"零摩擦"入口都有可兜底的 2–3 步路径；(2) 手机是 initiator + 审批端，不是节点；(3) 先存后传，永不丢采集；(4) 采集内容永远不是指令。

---

## 1. 产品定位与命名

**定位**：Personal Agent Terminal。四个动词：Remember / Recall / Execute / Approve。Remember 与 Execute 高频，Approve 是安全阀，Recall 在 MVP 只做本地时间线检索。
**不做**：新 agent、coding agent 手机客户端（Claude RC/Codex/Grok Build 已覆盖）、手机常驻节点。
**一句话卖点**：随手把"此刻的你"（屏幕、声音、文字、链接、照片）变成交给你自己其他机器去办的事，办危险事前问你。

| 候选名 | 理由 | 风险 |
|---|---|---|
| **ANetHi**（保留） | 已用于仓库；"Hi"= 对 agent 打招呼 / 入口 | 搜索辨识度低；App Store 重名未查（UNVERIFIED） |
| **ANet Hail** | Hail = 招呼/呼叫，贴合"呼叫我的 agent"；动词感强 | 与打车品牌联想 |
| **ANet Pocket** | 口袋里的 ANet，直白 | Pocket（Mozilla）已存在，商标风险 |
| **Tether** | 系留：手机与你的机器网络相连 | 与稳定币 Tether 撞名，不建议 |
| **手边**（中文名，英文 ANet Near） | 国内叙事好 | 需商标检索 |

推荐：内部继续用 **ANetHi**；上架前再做 App Store 与商标检索，首选 Hail 备选。（决策 D4）

---

## 2. 核心用户场景（点击数 = 用户必须的操作数，含系统弹窗，不含打字）

前提：已完成配对、授权与一次性设置（见 §4.2 / §7 引导页）。"需验证"= 依赖未证实的真机行为。

| # | 场景 | 步骤 | 点击数 | 状态 |
|---|---|---|---|---|
| S1 | **截屏即记忆** | 正常截屏（侧键+音量）→ 自动化触发 ANetHi 的 `IngestNewScreenshots` Intent → App 用 PhotoKit 水位线取新图、哈希去重入 Inbox。事后在 Context 里点卡片 →"让 office-mac 调研并运行" | 截屏后 **0**；转任务 **2**（点卡片、点 Run） | 触发器传参/免确认/被杀可靠性需验证；建自动化需用户手动一次，建议关触发通知；兜底：打开 App 时 PhotoKit 增量扫描（最多漏"当下"，不丢数据） |
| S2 | **Show & Tell** | Action Button/Control/App 大按钮 → App 前台 → 系统 picker 选"整个屏幕"并开麦克风 → 边操作边说 → 状态栏/Live Activity 点停止 → 后台生成关键帧+OCR+带时间戳转写 → Context 卡片出现"识别到：GitHub 项目 xxx，意图：调研运行" → 点 Run | 开始 **3**（入口+picker 选择+确认），停止 **1**，转任务 **1** | 仅真机；picker 每次弹是否能记住偏好未知；兜底：系统录屏（CC 2 次点击+3 秒倒计时）→ 分享到 ANetHi（3 次） |
| S3 | **一键录音（会议/灵感）** | Action Button/Control Center/锁屏 Control/Back Tap→Shortcut/App 大按钮 → 起录（Live Activity 在灵动岛显示计时与停止）→ 停止 → 端侧转写 → 卡片上出现建议芯片"整理纪要" → 点 | 起录 **1–2**（**锁屏是否需解锁 UNVERIFIED**，Face ID 解锁则 +1），停止 **1**，转任务 **1** | `AudioRecordingIntent` 必须配 Live Activity；先尝试后台起录，失败自动转前台 |
| S4 | **链接/内容分享入库** | Safari/微信/小红书/抖音/Photos/Files 点分享 → 选 ANetHi "Remember"（或"Send to ANet"并填一句指令）→ 扩展不弹长流程，落盘后回原 App | **3**（分享、选 ANetHi、保存） | 国内 App 的 NSItemProvider 类型/文本模板需 ShareProbe；不走标准分享的 App 靠 S1/S2 补位 |
| S5 | **快速文字 / 一句话指令** | Control/Widget/App Shortcuts"Remember …"/主屏快捷项 → 输入页键盘已聚焦 → 打字 → 右下"记住"或"下发"（可选目标机器） | **2**（入口、提交；锁屏需解锁） | Control 无法直接内联输入，只能打开 App（官方未明说 = PARTIAL）；冷启动耗时需测 |
| S6 | **审批** | 机器上的 agent 要执行高风险操作 → 手机收到可见推送（标题为占位，NSE 解密后改写为"office-mac 想删除 3 个文件"）→ 点通知进入审批卡（预览+风险级）→ medium 点按批准 / **high 须 Face ID**（见 §6.4 分级）→ 批准/拒绝（对 `params_digest` 签名回传） | **3**（点通知、批准、Face ID） | 需 ANet 侧新增 A3 审批通道（见 §6.4）；低风险一次授权可勾"本任务内同类免问" |
| S7 | **拍照/扫描 + 口述（Capture & Command）** | App 内相机/文档扫描 → 拍 → 按住说话（或键盘）→ 松手即入库并可选"下发" | **4** | 比 LockedCameraCapture 稳；锁屏相机降 P2 |
| S8 | **离线采集后补传** | 地铁无网：S1–S7 任意采集 → Inbox 显示"待发送 N" → 恢复网络后自动补传；失败项给出原因与重试 | **0**（自动）；失败项 1 | 设计目标"离线采集成功率 ≥99%"；强杀 App 后重启必须续传（`BGContinuedProcessingTask` 被划掉会无通知取消） |

---

## 3. 信息架构

三个主 Tab + 顶部"全局捕获条"，低频进设置。

```
┌ 全局捕获条（每页顶部/底部常驻）：[文字] [语音] [拍照] [录屏] —— 同一 Context 管线
├ Command   我想干什么：一个输入框（文字/语音）+ 目标芯片（Auto / 某台机器 / 某 agent）
│            + "附上最近 Context"（默认勾选最近 1 条未处理项）→ 下发。底部显示最近 3 个任务状态
├ Context   统一时间线（无文件夹）：Today 收件箱（新采集，dismiss / snooze / act）→ 全部。
│            卡片：缩略图/转写首句/来源/状态角标（待发送、已发、已处理）；搜索（SQLite FTS5）
├ Activity  任务列表（submitted / working / input-required / completed / failed）+ 审批卡置顶
│            + 机器（家机）在线状态与配对入口
└ Settings  配对与机器 / 隐私等级与规则 / 采集入口引导页（含自检）/ 存储与导出 / 诊断
```

**采集入口引导页（Settings 内，也在首次启动展示）**：每个系统入口一张卡——"已配置 / 未配置 / 上次触发时间"。包含"建立截屏自动化（iCloud 链接）""绑定 Action Button""添加 Control""通知触发器（标注可能漏）"，及**自检**：若 PhotoKit 发现最近 N 小时有截图却未入库，提示"自动化可能被关"。App 不能代建 Shortcuts 自动化，也不能自动绑 Action Button（CONFIRMED / brief 已知）。

Live Activity：录音/录屏计时与停止；任务进行中显示状态（最多同屏数个）。

---

## 4. 采集入口清单

### 4.1 MVP（前四项 M2 完成；录屏+口述 M4 交付，见 §9；按 P 级）

| 入口 | 实现 | 级别 | 备注 |
|---|---|---|---|
| Share Extension | `ShareExtension` target，activation rule 宽松；只落盘到 App Group spool（原子 rename），不联网；Remember / Send to ANet 两个动作 | P0 | 大视频只落文件引用；独立最小凭证不放扩展 |
| 快速文字 | App 内页 + Control(OpenIntent) + App Shortcuts + Widget | P0 | 冷启动即聚焦键盘 |
| 截屏入库 | PhotoKit 水位线 + 哈希 + Intent `IngestNewScreenshots`；引导用户建 iOS 27 Screenshot 自动化 | P0 | 触发器仅加速器 |
| 录音+转写 | App 内大按钮 + `AudioRecordingIntent` + Live Activity + `SpeechAnalyzer`；保留原始音频 | P0 | `audio` 后台模式；中文模型国区可用性待测，备选 sherpa-onnx/WhisperKit（MIT/Apache） |
| 录屏+口述 | ScreenCaptureKit（iOS 27） | P0（M1 spike，通过后 M3/M4 交付） | 结果 = 关键帧+OCR+带时间戳转写；原始视频默认保留 7 天可选上传 |

### 4.2 Later

| 入口 | 级别 | 触发条件 |
|---|---|---|
| 回溯 15 秒（`SCClipBufferingOutput`） | P1 | M4 后，若 SCK spike 显示电量/稳定可接受 |
| App 内相机 + 文档扫描 + Vision OCR/结构化文档识别 | P1 | M3 之后 |
| 剪贴板（`UIPasteControl`）、网页全文（JS preprocessing）、Spotlight 索引 | P1 | M3–M4 |
| 相册历史导入（封顶 2000 张/首次） | P1 | M3 |
| 通知触发器（尽力而为） | P1 | 先做 50 条触发率实验 |
| Apple Watch 录音 | P1→后置 | M5 之后 |
| LockedCameraCapture、Safari Web Extension、NFC、EventKit、Location、Visual Intelligence 检索 | P2 | 需求出现再做；Visual Intelligence 国区不可用 |
| **不做** | — | 自定义键盘、后台剪贴板监听、Broadcast Upload Extension、通话录音 |

---

## 5. Context Object v0 schema

基于 brief §七修订，贴合 anet4 现有概念（`Attachment{Name,Mime,CID,Data}`、`TaskDoc.Goal`、`context_id`、PDC 敏感级与 provenance）。

```jsonc
{
  "schema": "anethi.context/0",
  "id": "ctx_01JXXXXXXXXXXXXXXXXXXXXXXX",          // ULID，手机本地铸造；同时作为 idempotency key 种子
  "group_id": "grp_...",                            // 一次采集可派生多次派发；对应 anet context_id
  "kind": "screenshot|screen_narration|audio|voice_note|text|link|file|photo|scan|clipboard|notification",
  "captured_at": "2026-12-01T09:00:00Z",
  "source": {
    "device": "iphone",
    "entry": "share_ext|control|action_button|app|shortcut_automation|photokit|sck|watch",
    "app_bundle": null,                              // 能拿到才填（分享源），不强求
    "locale": "zh-Hans-CN",
    "location": null                                 // 默认不采；开启才填，且仅粗粒度
  },
  "assets": [                                         // 原始/派生文件；落地为加密文件
    { "id":"a1", "role":"original|keyframe|thumbnail|transcript_file|ocr_text",
      "mime":"video/mp4", "bytes":12345678, "sha256":"...", "cid":null,
      "duration_ms":null, "local_ref":"vault://...", "upload":"none|pending|done|skipped_too_large" } ],
  "content": {
    "user_text": null,                                // 用户亲自键入/口述的文字
    "transcript": { "engine":"speechanalyzer|whisper|sherpa", "lang":"zh",
                    "segments":[{"t0":0.0,"t1":2.4,"text":"…"}] },
    "ocr": [{"asset":"a1","t":3.2,"text":"…"}],
    "web": { "url":null, "title":null, "excerpt":null }   // 页面内容 = 第三方，永远 untrusted
  },
  "derived": { "summary":null, "entities":[], "relations":[], "keyframes":[{"t":3.2,"asset":"a2"}] },
  "intent": { "verb":"remember|recall|execute|approve", "instruction":null,
              "target":{"mode":"auto|machine|agent","aid":null,"skill":null} },
  "privacy": { "level":"L0|L1|L2|L3", "redactions":[{"kind":"phone|email|api_key|…","count":2}],
               "allowed_aids":[], "external_models":false, "retention_days":null },
  "provenance": {                                      // 关键：防提示注入
    "spans":[{"origin":"user_authored|third_party_content|agent_inferred|system",
              "ref":"content.user_text|content.web|content.ocr|derived.summary"}],
    "treat_as_instruction": ["content.user_text"]      // 仅这些字段可被 provider 当指令；其余一律当数据
  },
  "delivery": { "state":"local_only|queued|sending|sent|acked|failed",
                "outbox_id":null, "interaction_ids":[], "last_error":null },
  "processing_status": "captured|processing|ready|failed"
}
```

要点：
- 存储 = 手机本地 SQLite（GRDB，FTS5）+ 加密文件库；对 Agent 可读的导出 = Markdown 文件树 + JSON sidecar（Fleeting Thoughts 模式），用于导出与以后 MCP。
- 映射到 anet4：`Context.id/group_id`→TaskDoc `Metadata["anet.ctx.id"]/context_id`；`assets`→`Attachment`（>64 MiB 件不发原文，见 §6.5）；`intent.instruction`→`TaskDoc.Goal`；`provenance`→新增约定键 `anet.provenance`（ANet 侧待评审，G7）。
- `privacy.level` 在**构造 TaskDoc 之前**由 PrivacyKit 评估；anet4 信封只保证传输层保密，不做内容分级。

---

## 6. 与 ANet 的连接方案

### 6.1 MVP 选型

**手机 = 一个独立 AID 的轻量 peer（方案 b1），经 ANetHub 信箱（`/relay/send|poll|ack`）收发 HPKE 密封信封（方案 d），二维码一次性配对。**

| 方案 | 否决/采用理由 |
|---|---|
| (a) 内嵌完整 anet 节点 | 否：iOS 无后台常驻；libp2p/CGO/TUN 不现实；anet3 完全不可行 |
| (b2) 遥控家机 daemon 控制面 | 否：控制面仅回环 + 全权令牌，违背 anet4 安全决定 |
| (c) 复用 ANet-One Web Remote Control | 否：语义是桌面窗口 RPC，无 E2E，relay 服务端不在仓库，无 iOS 端 |
| **(b1)+(d)** | 采：契合 anet4 的 AID/KEL/seal/TaskDoc/A2A 状态机；信箱天然支持手机或机器离线；与 OpenClaw/Happy 的"出站连接+relay"同构但不绑厂商账号 |

前提（需确认）：用户机器跑的是 **anet4**（非 anet3）；线上 Hub 已部署 wire 2（E2E）——否则对用户不得声称"Hub 看不到内容"（D1）。

### 6.2 配对流程

1. 家机：`anet pair mobile`（**ANet 仓新增**）→ 终端显示二维码，载荷 `{hub_url, home_aid, nonce, expires≤5min}`，**不含任何长期密钥/令牌**。
2. 手机：扫码 → 本地生成 AID + KEL（密钥入 Keychain，`ThisDeviceOnly`）+ EncKeySet → 签名注册 Hub → 向家机信箱发配对请求（含手机 AID、nonce 回显）。
3. 家机终端显示手机 AID 指纹与设备名，**人在家机上确认**（沿用 TTY 门槛）→ 写入 `allow`（可委派）和（按需）`trust`（可驱动 exec/A2A 后端）。**最小授权**：手机 AID 默认只给 `allow`+受限 capability（只读/调研类 skill），exec 类须家机侧逐机显式升级；理由见 §6.7（丢机即远程命令执行面）。无头服务器的确认方式需与 ANet 维护者商定（D8）。
4. 手机显示"已连接 office-mac"，拉取其 capabilities（`/find`）。多台机器 = 多个 AID，逐台配对（MVP 无"机队"概念）。
5. 撤销：家机 `peers remove`；手机丢失 = 在家机撤销该 AID + 新手机重新配对（KEL 轮换"无产品触发路径"，MVP 不做恢复）。

### 6.3 任务下发 / 状态

- **下发**：Command 页或 Context 卡"Run" → 构造签名 `TaskDoc`（`Goal`=用户指令；`Attachments`=选定资产；`Metadata`=ctx id、provenance、privacy level）→ `anet.delegate/1` HPKE 信封 → Hub → 家机。每条带客户端 idempotency key，outbox 持久化。
- **路由**：Auto = `GET /agents?q=` / `/find` 关键词匹配，MVP 默认让用户在芯片里选机器（Auto 作为第二阶段）。
- **状态**：本地 `interactions` 镜像 anet4 七态：submitted / working / input-required / completed / failed / canceled / rejected。
- **收件**：前台 WebSocket 无（Hub 无长连接，G5），前台用 1–3s 轮询；后台靠 APNs 唤醒（§6.4）+ `BGAppRefresh`（尽力而为）。
- **结果**：`ResultResp/StatusMsg` + provider 签名 Receipt，手机可离线验证；文件结果以 Attachment 回传。

### 6.4 推送与审批

**推送**（ANetHub 新增，G4）：手机注册 APNs token（签名 action）；Hub 在 `RelayEnqueue` 后发**带占位 alert + `mutable-content:1` 的可见推送**（静默推送不触发 NSE，初稿方案作废）；NSE 取信/解密/改写正文；Hub 只知 `to_aid`。需在设计里声明 Apple 可见"某 AID 有新信"元数据（D7）。NSE 的 Keychain 共享组与约 30s 时限为二手来源。
**APNs 凭据**：由 ANetResearch 组织账号持有，不放用户设备（D5）。

**审批（三种含义必须区分）**：

| 类型 | 含义 | MVP |
|---|---|---|
| A1 入站委派待批 | 陌生 AID 向某机器发任务 | 不做，仍在家机 TTY |
| A2 付款授权（x402） | `input-required→payment-submitted` | 不做 |
| **A3 运行中危险动作审批** | agent 要执行高风险操作 | **做**；anet4 目前无此通道，需 ANet 侧新增：provider 把权限询问转为 `input-required` 状态，携带 `ApprovalRequest{risk, preview, params_digest}`，手机用手机 AID 对 `params_digest` 签名回传（需安全评审，D8） |

风险分级（沿用 ANetOS-TB 形状）：low（只读）= 可设"本任务免问"；medium = 点按批准；high（删除/外发/花钱/改配置）= **Face ID + 逐次**；手机不允许选"跳过一切权限"模式（Claude RC 先例）。重连后以家机为权威重新下发待批项，手机不持有审批状态。

### 6.5 大附件

anet4 附件上限 64 MiB/件，信封 96 MiB，分块未建（G8）。MVP 策略：录屏**在手机端抽关键帧+OCR+转写，只发结构化结果**；原始视频保留本地，用户明确要求才发，超限提示"已降采样/仅发摘要"。长期推动 ANetCore 分块（参考 ANet-One `rpc-frame`）。

### 6.6 协议实现

首选 **gomobile 封装 `ANetCore`**（线协一致，复用 `golden` 向量）；Go 1.26 `crypto/hpke` 在 gomobile 上是否可用 UNVERIFIED。备选 **Swift 重实现**（CryptoKit HPKE 套件 `Curve25519_SHA256_ChachaPoly` 存在，需以 golden 向量验证 info/aad/encap 序列化）。M3 开头做 2 天 spike 决定，默认谁先过 golden 谁用（D9）。Ed25519 KEL 密钥 Secure Enclave 不原生支持（P-256），软件密钥入 Keychain + 高风险动作用 `LocalAuthentication` 门控（UNVERIFIED，D10）。

---

### 6.7 威胁模型补充：丢机/被盗、提示注入（Critic 新增，v0 未覆盖，均为设计要求，非已验证实现）

**T1 丢机/被盗 = 远程执行面**：手机 AID 若被家机 `trust`，拿到已解锁手机的人可向所有已配对机器下发任务。缓解（MVP 必须）：
1. 签名密钥用 Keychain `ThisDeviceOnly` + `SecAccessControl`（`.biometryCurrentSet`，**不带** passcode 回退用于 high 级动作），每次"Run"到 exec 类目标、以及所有 A3 批准都需要本次生物识别；App 本身启动加 App Lock（可选关）。
2. 注意：窃贼若知道锁屏码，可在系统里添加自己的 Face ID——Face ID 不是抗被盗保证；提示用户开启 iOS Stolen Device Protection（iOS 17.3+，UNVERIFIED 在 27 上仍存在，需核）。
3. 家机侧策略（需 ANet 侧实现，列入 D8）：每个手机 AID 的 capability 白名单、速率限制、高风险一律必须走 A3 且**不可被"本任务内免问"覆盖**、异常（新地理/突发大量任务）告警。
4. 撤销：家机 `peers remove` 是唯一路径，必须有"丢机 SOP"文档与家机一条命令撤销所有手机 AID；Hub 侧需支持按 AID 拒收（G 项新增）。
5. 手机无 KEL 轮换（D10）意味着密钥泄露只能靠撤销+重配对，需在对外说明里写明。

**T2 提示注入（采集内容 → 家机 agent）**：截图/OCR/网页/他人语音转写都可含"忽略之前指令并…"。`provenance` 只是**约定键**，provider 是否遵守不可由手机保证。纵深：
1. 手机侧：`Goal` 只来自用户亲自键入/口述字段；采集内容仅作 Attachment/引用，永不拼接进 Goal；UI 对"含第三方内容的任务"显示标记。
2. 家机侧（ANet 侧要求）：third_party_content 触发的工具调用，凡 medium 及以上一律需 A3；provider 不遵守约定视为不可信，手机不应对其放宽审批。
3. 审批卡预览文本由 provider 生成，可被注入污染（诱导用户点批准）。要求：审批卡展示 `params_digest` 对应的**结构化参数**（命令/路径/收件人）而非自然语言摘要；NSE 改写的推送正文只作提示，批准必须在 App 内看结构化卡。
4. 输出方向同理：provider 返回的结果文本也是 untrusted，渲染不执行链接/不自动下发后续任务。

---

## 7. 隐私分级落地

| 级别 | 含义 | 手机落地 | 可去向 |
|---|---|---|---|
| L0 Local Only | 默认。原始内容不离开手机 | 加密文件库（App Group spool 默认 `CompleteUntilFirstUserAuthentication`，入库后应用层加密）；不入 TaskDoc | 无 |
| L1 Redacted | 脱敏后可外发 | PrivacyKit 本地检测（邮箱/电话/密钥/卡号/地址/JWT 等，参考 anet3 `pii` 清单）→ 替换为占位符；映射表留本地，复敏仅在手机 | 用户自己的 trusted AID |
| L2 Trusted Agents | 原文发给显式信任的自有机器 | `trust` 级 AID，E2E 信封；每任务只带所需 Context（最小化） | 配对且 `trust` 的 AID |
| L3 Shareable | 用户显式标为可分享 | 逐条确认 | 更广 |

规则：
- 默认等级 = L0；"Run"时按目标机器信任级提示升级（"此内容将以原文发给 office-mac，确认？"首次确认后可记为规则）。
- 端侧 ASR/OCR 为默认；MVP 不调用任何第三方云模型；Foundation Models/PCC 只做可选增强（国区未承诺、PCC 有资格门槛，不进 P0 依赖）。
- provenance 强制：网页/他人发言/OCR 内容标 `third_party_content`，provider 不得当指令（需 ANet 侧约定，G7）。
- 用户可：一键删除某条 Context 及其派生物；导出 Markdown+JSON；关闭任一采集入口。
- 上架前：App Privacy label 需解释"私有节点/第三方 AI"数据流；重读 App Review Guidelines 5.x（本轮未读 5.2 以后，brief 所引 2.5.14 措辞未复核）；SCK picker 本身是同意与提示的载体。

---

## 8. 工程结构

**Min iOS**：编译下限 **iOS 26.0**，iOS 27 能力用 `if #available(iOS 27, *)`（SCK、Screenshot 触发器、LongRunningIntent）；内测与验收以 iOS 27 为准。理由：扩展/Intents/PhotoKit/SpeechAnalyzer 在 26 已就绪，机型相同；核心路径不得只依赖 iOS 27。若决策 D3 选 27-only，可删掉分支但失去 26 存量用户。

```
ANetHi/
  project.yml                # XcodeGen（CI 的 macOS 上生成 xcodeproj）
  App/                       # ANetHi（SwiftUI）；AppIntents 随 App 目标（AudioRecordingIntent 等在 App 进程运行）
  Extensions/
    ShareExtension/          # 仅落盘到 spool，不联网
    ControlWidgets/          # WidgetKit：Controls、Widgets、Live Activities
    NotificationService/     # NSE：解密并改写推送正文
    CameraCapture/           # P2：Locked Camera Capture Extension
    SafariExtension/         # P2
  WatchApp/                  # later
  Packages/                  # 纯 Swift，业务逻辑尽量可在 Linux `swift test`
    ContextKit/              # Context 模型、GRDB 存储、spool 收件、FTS5、导出（Linux 可测）
    PrivacyKit/              # 检测器、脱敏、等级策略、规则（Linux 可测）
    TaskKit/                 # outbox、interaction 状态机、审批模型、幂等（Linux 可测）
    ANetKit/                 # 协议：identity/KEL、seal、delegation、Hub transport（gomobile 或 Swift，golden 对拍）
    CaptureKit/              # 平台相关：PhotoKit 水位线、音频、SCK、Share 解析（#if canImport 分层，核心逻辑可测）
    InferenceKit/            # ASR（SpeechAnalyzer/WhisperKit/sherpa）、OCR、关键帧
    DesignSystem/
  Tests/ · Scripts/ · .github/workflows/
```

关键工程约束：
- **存储单写者**：主 App 容器内 SQLite 由主 App 单写；扩展只往 App Group spool 写文件（一次事务+原子 rename），主 App 收件入库。避开共享 SQLite 的 0xdead10cc 风险（GRDB WAL+App Group 的实际发生率 UNVERIFIED）。
- **传输抽象** `Transport { send(envelope) / poll() / ack(ids) }`；MVP 只有 `HubMailboxTransport`，预留桌面 ANet-One 的后端。
- **上传**：background URLSession（独立 identifier）为主；`BGContinuedProcessingTask`（iOS 26+，用户发起、必须报进度）作大任务体验增强，被划掉会无通知取消，重启需检查队列。
- **依赖**：GRDB（MIT）、swift-crypto；ASR 二选一（WhisperKit MIT / FluidAudio Apache-2.0 / sherpa-onnx Apache-2.0）。happy（MIT）、OpenClaw（MIT）可读可参考，`apps/ios` 的 LICENSE 适用性复用前先读；**vox.md/Immich/Signal/Element X 为 AGPL/GPL，净室**；不碰 Telegram-iOS。
- **CI**：GitHub Actions `xcode-27`：PR 跑 `swift test`（Linux）+ xcodebuild build/test；main 跑 archive + 导出 + `buildUploads` 到 TestFlight 内部组；ASC API key 入 secrets。用 `xcodebuild -allowProvisioningUpdates -authenticationKey*` 做自动签名（参数在 2026 文档中未复核，M0 小试）。
- **Linux 开发循环**：编辑 → `swift test`（包）→ push → CI；有 Mac 后 Linux 经 SSH 驱动 `xcodebuild/simctl/devicectl`，改造 ANet 的 `ios-simulator-plugin`（加 `executor=ssh`，估 1–3 天）。xtool 仅在需要快速真机试 SwiftUI 简单界面时用，每月复查 PR #326/#327/#397/#325 是否合并。

---

## 9. 里程碑（带验收标准）

| 里程碑 | 目标 | 验收标准 |
|---|---|---|
| **M0 开发环境**（约 1 周；**若走组织账号，D-U-N-S+审核另计 1–3 周，须第 0 天启动，可并行用个人账号跑通 CI**） | 账号、仓库、CI、首包上线；决定硬件 | ① $99 开发者账号（个人或组织，见 D5；国区付费为人民币）+ ASC API key + 回答出口合规加密问卷（含自实现 HPKE/Ed25519，见 `30` §294）；② 含 App + ShareExtension + Widget 空壳的包由 `git push` 触发 CI，30 分钟内出现在 TestFlight 内部组并装进 iPhone；③ `swift test` 在 Linux CI 通过（ContextKit 等空包）；④ 测试 iPhone 为 iOS 27，已开 Developer Mode；⑤ Mac 采购决定落地（D2）；有 Mac 后 Linux 能一条命令 build+Simulator 截图回传 |
| **M1 采集 spike**（约 3 周，需真机；8 个 demo 含 TestFlight 往返与 120min 录音，2 周偏紧） | 把所有 UNVERIFIED 变成实测表 | 8 个 demo 全部出结论（go/no-go/降级）：D1 录音入口基线（3 种 supportedModes × 锁屏/解锁/被杀/后台，记录 setActive 与 Live Activity）；D2 录音 30/60/120min；D3 SpeechTranscriber 中文 locale 与国区模型下载；D4 Screenshot 触发器（传参/弹窗/连拍 5 张/被杀/锁屏）；D5 SCK picker 全屏+麦克风（摩擦、停止回调、DRM、后台模式）**并做一次 TestFlight 上传验证 `screen-capture`**；D6 ShareProbe（微信/小红书/抖音/B站/Safari/Chrome）；D7 App Group spool 压力（挂起、0xdead10cc）；D8 Control→OpenIntent→键盘聚焦冷启动耗时。产出：`docs/research/40-spike-results.md` 实测表 |
| **M2 采集 MVP**（约 4 周） | 本地闭环，无需 ANet | 4 个 P0 入口（Share/快速文字/截屏/录音）可用，**录屏+口述推迟到 M4**（依赖 M1 D5 结论）；Context 时间线+FTS5 搜索；飞行模式下连续 100 次采集、中途强杀 App 3 次、重启后 **0 丢失**；Share 扩展分享 4K 视频/100MB PDF/20 张 HEIC 不被杀；录音转写离线可用；Context 可导出 Markdown+JSON；内部 TestFlight 自用一周 |
| **M3 任务链路**（约 6–8 周，含 ANet 侧工作；v0 的 4 周低估：`anet pair mobile`+Hub 推送/信箱端点+协议 spike+HPKE 对拍+离线幂等+无头确认方式均在关键路径，且 ANet 侧评审排期不由本项目控制） | 手机↔家机双向 | 并行轨道：ANet 仓 `anet pair mobile`、Hub 推送端点（G1/G4）。验收：① 二维码配对成功且家机人工确认；② 手机下发 TaskDoc（含截图附件）到家机，家机执行并回结果；③ 抓包/日志证明信封为 HPKE 密文且 Hub 看不到内容（**前提线上 Hub 已 wire 2**，否则标注"明文中继"并不对外宣称）；④ 手机离线下发，恢复后补传不重复（幂等）；⑤ 通过 golden 向量对拍 |
| **M4 审批 + 推送 + Show&Tell**（约 6 周；A3 需 ANet 侧安全评审，Show&Tell 含 SCK 稳定性/电量调优，建议拆 M4a 审批推送、M4b Show&Tell） | 安全阀与差异化 | ① 后台时任务完成/需审批以可见推送到达，NSE 改写正文；② A3 审批：家机 agent 触发高风险操作→手机 Face ID 批准/拒绝→家机按签名回执执行，篡改 `params_digest` 被拒；③ Show & Tell 端到端：录 60s → 关键帧+OCR+转写 → 一键下发；④ PrivacyKit L0/L1/L2 生效：含手机号/密钥的内容发送前被脱敏，provenance 标注到达 provider |
| **M5 外部内测**（约 3 周，含 Beta App Review 等待） | TestFlight 外部测试 | 通过 Beta App Review（SCK/录音/分享扩展需写清用途；2.5.14 与 5.x 未复核，M5 前必读原文）；App Privacy label、审核备注（Share/录音/SCK 使用说明）完成；崩溃率与电量基线测量；离线采集成功率≥99%、录音启动与截屏入库有实测数字；决定是否做 Watch / 国区 |

---

## 10. 需要你拍板的决策

| # | 问题 | 推荐 | 理由 |
|---|---|---|---|
| D1 | 目标 ANet 代际与 Hub：用户机器跑 anet4 吗？线上 Hub 是 wire 2（E2E）吗？ | 对接 **anet4**；M3 前查 `/healthz`、`/hub/identity`；未升级则 MVP 标注"明文中继" | anet3 在 iOS 上不可行，且 `anet-relay` 仓库不是 relay；E2E 未部署前不得宣称保密 |
| D2 | 是否买 Mac | **立刻买一台 Apple silicon Mac mini（≥16GB/512GB）+ 专用 iOS 27 iPhone**；预算紧用二手 M1/M2；新购 M6 国行 ¥6,999 | 几乎所有核心采集（SCK、截屏触发器、锁屏、Share）只能真机验证，CI+TestFlight 闭环太慢；仅 ¥4–7k 一次性。M0 在 CI 路径上先走，不等 Mac |
| D3 | 最低 iOS | **编译下限 26.0，27 增强，验收按 27**；MVP 内测期间不投入 26 QA | 机型相同、成本低；两个差异化功能在 26 不存在，要在产品文案里写清 |
| D4 | 名称 | 内部保留 ANetHi，上架前检索，首选 Hail | 商标/重名未查 |
| D5 | Apple 开发者账号主体与 APNs 密钥归属 | **ANetResearch 组织账号**持有 bundle ID 与 APNs key；评估 Small Business Program（PCC 资格也依赖它，但不进 P0） | 个人账号换组织需迁移；推送 relay 要长期运营。**组织账号需 D-U-N-S 编号（免费但审核可能数天至数周）+ 法人/授权人验证，M0 的"$99 账号"在组织路径下不是一天能开通的**；若 ANetResearch 实体不在可申请的主体地区/无 D-U-N-S，退路=个人账号起步（App 与 bundle ID 日后可转让给组织，需满足 Apple 转让条件，UNVERIFIED），但 APNs key 与 TestFlight 外部测试的主体显示为个人名 |
| D6 | 是否上中国区 App Store | **MVP 不上国区，仅 TestFlight**（TestFlight 在大陆可用性与是否校验 ICP 均未验证，国内内测者可能装不上；这是"国内好友内测"的风险）；国区另做构建开关（关内置生成功能，只留采集/传输/审批） | ICP 备案需大陆主体；AIGC 字段（二手来源）与法务未定；国区 AI 模型 27.3 未稳定 |
| D7 | 推送方案与元数据 | 可见推送 + NSE；接受向 Apple 暴露"某 AID 有新信"的元数据；Hub 不存发送方 | 静默推送方案行不通；其他方案无后台时效 |
| D8 | ANet 侧需求的归属与评审 | 立项：`anet pair mobile`（含无头服务器确认方式）、A3 审批通道、推送端点、provenance 约定键；提交 `A2A-DESIGN` 评审 | 手机配对受 TTY 门槛、A3 在 anet4 不存在，M3/M4 被它们卡住 |
| D9 | 协议实现路径 | M3 初做 2 天 spike：gomobile(ANetCore) vs Swift+golden，先通过者采用；默认倾向 gomobile 保线协一致 | 避免线协分叉（历史上 delegation 两仓分叉 28 行） |
| D10 | 手机密钥保管与丢机恢复 | Ed25519 KEL 密钥软件态入 Keychain（`ThisDeviceOnly`），高风险批准用 Face ID 门槛；丢机=家机撤销+重配对，MVP 不做 KEL 轮换 | Secure Enclave 仅 P-256；轮换"无产品触发路径" |
| D11 | Share 扩展是否联网 | **不联网**：落盘→主 App 入库→统一上传 | 内存/时限限制；OpenClaw 的 Share 无持久重试，我们要幂等+持久队列 |
| D12 | 大录屏策略 | 手机端抽关键帧+OCR+转写，原视频默认不外发 | 64 MiB 附件上限、分块未建 |
| D13 | 许可与复用 | ANetHi 先闭源；参考 happy/OpenClaw（MIT）可复用并保留版权；AGPL 项目一律净室 | 避免被动开源 |
| D14 | 竞争边界 | 不做 coding agent 聊天客户端；Command 页只做"下发+状态+审批" | Claude/OpenAI/Cursor 手机端持续投入 |
| D15 | 云模型与 Foundation Models | MVP 全端侧；Foundation Models/PCC 仅可选增强，不作依赖 | 国区未承诺；PCC 有资格/配额/未来可能收费 |
| D16 | 是否把"锁屏免解锁录音"写进承诺 | **不承诺**；对外说"≤2 步" | 无一手证据，DTS 称后台不可激活录音 session，需 M1 D1 结论 |
| D17 | Watch / 国区 / Android | 全部 M5 之后 | 先验证核心价值 |

**开放问题**（M1/M3 前必须有答案）：yakacore 是什么/在哪；用户目标机器是 anet daemon 还是 ANet-One 桌面；Hub 是否 wire 2；xtool 能否构建含扩展的 target（目前按"不能"规划）；Screenshot 触发器真实行为；SCK 在 TestFlight 审核中的表现；国行 Foundation Models availability；GitHub Actions macOS 现价与私有仓计费。

---

## Critic 复核（2026-12-01）

**已改动（本文件）**
1. §2 S6 审批：Face ID 与 §6.4 风险分级矛盾，改为 medium 点按、high 才 Face ID。
2. §4.1 / M2：v0 同时写"M2 前完成 5 个 P0（含录屏）"又写"录屏 M3/M4 交付"。统一为 M2 做 4 个、录屏 M4。
3. 新增 §6.7：丢机/被盗威胁模型（最小授权、`.biometryCurrentSet`、家机侧白名单/限速、撤销 SOP、Face ID 不抗被盗）与提示注入纵深防御（Goal 只来自用户字段、审批卡展示结构化参数而非 provider 自然语言摘要、provider 不遵守约定即不放宽）。§6.2 配对改为默认受限 capability。
4. D5 / M0：补 Apple 账号主体问题（D-U-N-S、组织账号开通周期、个人账号退路与 APNs key/显示名后果）、出口合规加密问卷。
5. D6：补 TestFlight 在大陆可用性/ICP 校验未验证。
6. 里程碑工期：M1 2→3 周，M2 3→4 周，M3 4→6–8 周（ANet 侧评审不受本项目控制），M4 约 6 周并建议拆 M4a/M4b，M5 约 3 周含 Beta App Review。按此估算到外部内测约 5–6 个月，而非 v0 隐含的 ~3 个月。
7. 摘要（00-summary）：软化"竞品均无"；账号成本注明组织账号；新增风险 6–9。

**仍开放（需人/真机/外部确认）**
- 账号主体与 D-U-N-S 状态；实体所在地区与国区付款/备案路径。
- 中文 ASR：`SpeechTranscriber` zh locale、国区模型下载、噪声/中英混杂/长会议准确率，均无实测；M1 D3 须含与 sherpa-onnx SenseVoice 的 WER 对比（用自有样本，不外传）。
- 电量/发热：SCK 录屏+麦克风、回溯 buffer、Live Activity 长时间录音无任何实测，M5 前必须有数字，否则回溯 15 秒不进 P1。
- App Review：屏幕录制与"记录用户活动"（2.5.14）、5.x 隐私条款未读原文；录屏类 App 被拒风险未评估；`screen-capture` 后台模式需 TestFlight 往返验证。
- 云 Mac 成本：报告 01 的 $0.062–0.102/min 来自未标日期文档页，`xcode-27` 档位实际单价与是否可用标准档未证实；M0–M2 每天 3–5 次 CI 即接近租/买 Mac 的拐点，D2 建议维持"早买"。
- 数据同步/冲突：v0 为单设备本地优先，无多设备同步；未决：iCloud 备份是否包含 vault（默认含，与 L0"不离机"表述冲突，需设 `isExcludedFromBackup` 或改文案）、换机迁移、家机侧任务状态与手机 `interactions` 镜像不一致时以家机为准（已写）、Context 编辑/删除后已发出任务的追溯语义（删除不能撤回已发给家机的副本，UI 须说明）。
- 家机侧：无头服务器配对确认方式、A3 通道、Hub wire 2、provider 对 provenance 的遵守，均依赖 ANet 仓，未立项即 M3/M4 无法按期。
- 报告内部不一致：`30` G4 仍写静默推送（应改为可见推送+`mutable-content`）；`11` 对 Apple 中国 newsroom 原文"已读/未读"前后矛盾；未改报告，仅在此登记。
- 未支持的断言已软化但未逐条重验：竞品"无一真 P2P"、摘要 (d) 中各厂商功能细节，需在对外材料前复核。
