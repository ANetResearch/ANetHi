# ANet Hi 设计 v1

日期：2026-12-01。输入：`../input/2026-12-01-product-definition-v2.md`（产品负责人定稿方向）+ `ANetHi-design-v0.md`（调研派生的工程草案）+ `../research/`。
v1 与 v0 冲突处以 v1 为准。v0 中的威胁模型、连接协议细节、风险登记仍然有效。

---

## 0. 已定决策

| # | 决策 | 来源 |
|---|---|---|
| K1 | 名称 **ANet Hi**，Hi = Human Interface | 产品负责人 |
| K2 | **长期记忆存在手机本机**；家机/Agent 不是记忆的权威存储 | 产品负责人 |
| K3 | **低侵入、低摩擦**：由系统替用户完成采集与整理，用户不为记录而操作 | 产品负责人 |
| K4 | 三个界面：Hi（首页）/ Memory / Activity；无底部 Tab；配对、隐私、模型等全部二级 | 产品负责人 |
| K5 | 同一输入框 Auto / Remember / Execute；分享和截屏默认 Remember | 产品负责人 |
| K6 | v0.1 十项（见 §4），不做聊天机器人、Agent 市场等 | 产品负责人 |
| K7 | 开发环境：MacBook M5 Pro（ssh `mac` / `mac-ts`），Xcode 27.2，iOS 27.2 模拟器，真机 iPhone 18 Pro Max 已连；团队 **CHATCHAT TECHNOLOGY (HK) LIMITED**（`JDE8LX3UR4`，Company）已在 Xcode 登录 | 环境核查 |

---

## 1. 把"低侵入、低摩擦"变成可检验的工程规则

| 规则 | 含义 | 验收方式 |
|---|---|---|
| R1 采集零决策 | 任何采集入口都不要求填标题、选分类、选模式；默认 Remember | 每个入口的必需操作数（见 §4 表）不超标 |
| R2 不为记录打开 App | 高频采集（录音、截屏、分享、拍照）全部可在 App 外完成 | 在其他 App 内完成采集后 1 次返回原 App |
| R3 整理是系统的事 | 标题、摘要、主题、实体、关联全部由端侧自动生成；用户可改但永不被要求 | 时间线上没有"未命名"项 |
| R4 安静 | 不发营销/提醒类通知；通知只有三类：需要你批准、任务完成、采集失败需要处理 | 通知类型白名单 |
| R5 权限按需 | 首次启动不弹权限墙；某入口第一次用到时才申请对应权限 | 首次启动 0 个系统弹窗 |
| R6 设置一次 | 系统入口（Action Button、截屏自动化、背面轻点、控件）由"一次性引导"完成，之后不再打扰；引导能自检是否失效 | 引导完成后自检通过 |
| R7 重活趁充电 | 长音频转写、说话人区分、关联计算、嵌入向量放在充电+空闲时（BGProcessingTask）；采集当下只做必需的最小处理 | 采集路径不阻塞在模型推理上 |
| R8 永不丢 | 先落盘后处理；任何崩溃、被杀、断网都不丢采集 | 飞行模式 100 次采集 + 强杀 3 次 = 0 丢失 |

"我们替用户做采集"在 iOS 上的边界：系统不允许 App 自行创建快捷指令自动化、自行绑定 Action Button、后台监听截屏或剪贴板。所以"替用户做"体现为：**一次性引导把系统开关配好（能深链的深链、能给 iCloud 快捷指令链接的给链接），之后一切自动**。

---

## 2. 记忆存在手机本机：后果与设计

### 2.1 存储
- 位置：主 App 容器内的 **Vault**：SQLite（GRDB，FTS5 全文，向量列）+ 加密文件库（原图、音频、录屏关键帧）。扩展只往 App Group spool 写文件，主 App 单写入库（避免共享 SQLite 被挂起时 0xdead10cc）。
- 加密：iOS Data Protection（`complete` 或 `completeUntilFirstUserAuthentication`）+ 应用层文件加密，密钥在 Keychain（`ThisDeviceOnly`）。
- 容量预算（粗估，待实测）：语音 AAC 32–64 kbps ≈ 15–30 MB/小时；截图 HEIC ≈ 0.3–1 MB/张；录屏只长期保留关键帧+转写，原视频默认保留 N 天（设置可改）。"存储"二级页显示占用并可一键清理原视频。

### 2.2 备份（必须有，否则丢手机 = 丢全部记忆）
提议：**端到端加密备份**，密钥只在用户手里（设备 Keychain + 一份恢复密钥，引导时让用户存好）。
备份目标可选：(a) iCloud Drive / CloudKit 私有库（只放密文）；(b) 用户自己的 anet 节点（家机只存密文 blob，读不了）。
默认不开，引导页提一次。**需要产品负责人决定（Q1）**。
同时要把 Vault 排除出普通 iCloud 设备备份（`isExcludedFromBackup`），否则"本地优先"的说法不成立。

### 2.3 Recall 在手机上做
- 检索 = FTS5 关键词 + 端侧嵌入向量（小模型，Core ML）+ 时间/类型过滤，结果一律带**原始引用**（录音时间点、截图、网页链接、Agent 结果）。
- 回答合成（"当时怎么决定的？"）需要 LLM，分三档：
  1. **端侧**：Apple Foundation Models（国区第三方可用性未确认）或自带小模型（MLX，几百 MB 到 2 GB）。
  2. **自己的可信 Agent**：PrivacyKit 只把检索命中的最小片段（按需脱敏）随请求发给用户指定的机器（如 cmax 上的 kLLM），结果回来在手机上复敏。
  3. 外部模型：默认关闭。
- 没有任何模型可用时，Ask Memory 退化为"检索结果列表 + 原始引用"，仍然可用。

### 2.4 Agent 怎么用手机上的记忆
记忆在手机上，而手机常常在后台被冻结，所以 Agent **不能随时来拉**。规则：
- **推送模型**：下发任务时，手机按隐私策略把所需 Context **随任务一起送出**（最小化、可脱敏），Agent 拿到的是这一份快照。
- **Context Request**：Agent 执行中需要更多记忆时，发起一条"记忆请求"，在 Activity 里和审批并列显示："Office Agent 想查看：与 AutoDL 相关的 3 条记忆 [查看] [允许] [拒绝]"。手机在线时可按规则自动允许（例如"office-mac 可以查看工作类、L1 脱敏后"）。
- 这正好是"每个 Agent 只拿完成任务所需的最小 Context"的落地方式，也让隐私成为所有 Agent 访问个人 Context 的必经机制。

---

## 3. 界面

```
            ┌──────────── Hi（首页）────────────┐
 Memory ◀── │ Hi.                               │ ──▶ Activity
 (左上/左滑) │ What's on your mind?              │  (右上/右滑；有待办时显示红点数字)
            │ ┌───────────────────────────────┐ │
            │ │ Tell me anything…        [🎙] │ │  ← 键盘可立即输入；按住麦克风说话
            │ └───────────────────────────────┘ │
            │  Auto ▾   [📷] [⏺] [📋]           │  ← 模式 + 拍摄 / 录屏 / 粘贴
            │                                   │
            │  （有待处理时的一行提示）            │
            │  ⚠ 1 个批准请求 · 2 个任务进行中     │
            │                                   │
            │  ● Your network is connected       │
            └───────────────────────────────────┘
```

- **Hi**：打开即可输入（冷启动键盘聚焦），这就是"快速文字"的主路径。Auto 模式下回车后显示一行识别结果："记住了" / "查询记忆…" / "将发给 office-mac：xxx [发送] [改为记住]"。Execute 永远至少一次确认（显示目标、附带的 Context、隐私等级），R1 只约束采集，不约束下发。
- **Memory**：时间线（今天/昨天/更早）+ 顶部自动主题（系统生成）+ 底部 "Ask your memory…"。详情页：系统理解、原始内容（音频可跳到时间点）、关联记忆、数据权限、**Continue with this context**（基于这条生成 PRD / 找相关调研 / 让某个 Agent 做 X）。
- **Activity**：Needs your attention（批准、记忆请求）/ In progress / Completed。任务详情：原始指令、引用的 Context、执行方、权限范围、状态时间线、结果、审计；可追加要求、暂停、取消、改派。
- 二级页：网络与配对、隐私（含 Privacy Inspector）、采集入口引导与自检、存储与备份、诊断。

---

## 4. v0.1 十项：实现方式与可行性

| # | 功能 | 实现 | 必需操作 | 可行性 / 风险 |
|---|---|---|---|---|
| 1 | Hi Voice 快速录音 | Action Button → App Shortcut（`AudioRecordingIntent` + Live Activity）；控制中心/锁屏 Control；端侧 SpeechAnalyzer，充电时做说话人区分 | 按 1 次开始，1 次结束 | API 存在。**锁屏不解锁能否直接开录无证据**，首批真机验证；不行则退为"解锁后自动开录"（Face ID 无感，+0 次点击） |
| 2 | Hi Snap 截图入库 | iOS 27 Shortcuts "截屏" 自动化 → `IngestScreenshots` Intent → PhotoKit 按水位线取新截图、哈希去重；打开 App 时补扫；OCR 用 Vision | 截屏后 0 | 触发器存在；是否免确认、连拍、被杀可靠性待测。需"完整相册权限" |
| 3 | Hi Screen 录屏+录音（Show & Tell） | ScreenCaptureKit（iOS 27）全屏+麦克风；结束后端侧抽关键帧、OCR、带时间戳转写、识别链接/项目，生成一条 Memory + 可下发任务 | 开始 3（含系统选择器），停止 1 | 仅真机；选择器每次是否都弹、电量、TestFlight 审核待测。兜底：系统录屏→分享 |
| 4 | Hi Lens 快速拍照 | 锁屏/控制中心 → LockedCameraCapture 扩展拍照（可按住口述）→ 解锁后主 App 入库；App 内相机 + 文档扫描 | 2 | **记忆存本机后，锁屏扩展"不能联网"不再是问题**，v0 降 P2 的理由消失，回到 v0.1。锁屏时麦克风可用性待测 |
| 5 | Hi Share 分享入库 | Share Extension，宽类型；默认直接保存后自动关闭（无确认页），可选点"Command"加一句指令 | 2（分享→选 Hi） | 稳；国内 App 分享出的具体内容待真机探测 |
| 6 | Hi Note 快速文字 | 首页即输入；控制中心/锁屏 Control 打开到输入状态；Siri/快捷指令"告诉 Hi …"；`UIPasteControl` 一键粘贴 | 1 + 输入 | 稳；冷启动到可输入耗时需测（目标 <0.5s） |
| 7 | Memory Timeline | 本地 Vault + 自动标题/摘要/主题 | — | 端侧摘要依赖模型（见 §2.3）；无模型时用规则标题（首句/OCR 首行/网页标题） |
| 8 | Ask Memory | FTS5 + 端侧向量 + 带原始引用的回答 | — | 回答合成的模型路线待定（Q3） |
| 9 | ANet Command | 配对家节点、下发 Task、进度、结果、批准、Context Request | — | 依赖 ANet 侧：配对命令、Hub 推送、审批通道（v0 §6 / D8） |
| 10 | Privacy Core | Vault 加密、鉴敏（本地规则 + 小模型）、脱敏/复敏映射留本机、外发前检查、Privacy Inspector | — | 规则部分可在 Linux `swift test`；Whisper/TokenBox 现有实现需对接（待查仓库） |

另：**双击背面 = 采集当前画面**。做法：提供一个 iCloud 快捷指令链接，内容为"截屏 → 交给 ANet Hi"，用户在引导里一键添加并绑定到背面轻点。快捷指令的"截屏"动作能否在其他 App 前台下拿到画面，需真机验证。

---

## 5. Task Object v0

```jsonc
{
  "schema": "anethi.task/0",
  "id": "task_01J…",                 // 手机生成 ULID，同时作为幂等键
  "instruction": "把这个项目拉下来在服务器上跑一下，看能不能接入 kLLM",
  "instruction_origin": "user_voice", // 只允许 user_typed / user_voice；采集内容永远不进 instruction
  "context_refs": [                    // 引用本机 Memory；随任务发送的是按隐私策略生成的快照
    { "memory_id": "mem_…", "parts": ["keyframes","transcript","links"], "privacy": "L1" } ],
  "target": { "mode": "auto|explicit", "node": null, "agent": null },
  "scope": { "capabilities": ["read","run_code"], "max_risk_without_approval": "low" },
  "state": "draft|queued|sent|working|input_required|completed|failed|canceled",
  "events": [ /* 状态变化、追加要求、Context Request、审批，全部带签名与时间 */ ],
  "result_memory_ids": [],             // 结果回写为新的 Memory（provenance = agent_generated）
  "audit": { "sent_snapshot_digest": "…", "approvals": [] }
}
```

映射到 anet4：`instruction`→`TaskDoc.Goal`，Context 快照→`Attachments`，`id`→幂等键与 `Metadata["anet.ctx.id"]`，状态与 A2A 七态对齐（v0 §6.3）。

---

## 6. 实现顺序（v0.1 内部）

1. **地基**：工程空壳（App + Share + Widgets/Controls + Live Activity + LockedCamera + NSE 目标），Linux→Mac→真机 的开发闭环，Vault + spool + 采集管线（先落盘后处理）。
2. **首批真机验证**（与地基并行）：锁屏录音、截屏自动化、Show & Tell 选择器、背面轻点快捷指令、锁屏相机+麦克风、国内 App 分享内容、SpeechAnalyzer 中文。产出 `docs/research/40-spike-results.md`。
3. **本地闭环**：Hi Note、Hi Share、Hi Voice、Hi Snap、Timeline、自动标题/摘要。此时不需要 ANet 也每天能用。
4. **Show & Tell + Hi Lens**。
5. **Ask Memory**（随模型路线决定）。
6. **ANet Command**（与 ANet 侧需求并行推进）。
7. **Privacy Core** 贯穿 1–6：加密在第 1 步，鉴敏/脱敏在第 6 步发数据之前必须完成。

---

## 7. 待产品负责人决定

| # | 问题 | 我的建议 |
|---|---|---|
| Q1 | 备份：默认开不开？备到哪？ | 引导时推荐开启端到端加密备份到"你自己的 anet 节点"（没有节点则 iCloud 密文）；恢复密钥由用户保存 |
| Q2 | Agent 查记忆的自动允许规则 | 默认每次问；用户可按"节点 × 记忆类别 × 隐私等级"设规则 |
| Q3 | Ask Memory 的回答用什么模型 | v0.1：检索端侧完成；回答优先用用户自己的节点（cmax/kLLM），端侧小模型作离线兜底；外部模型默认关 |
| Q4 | Bundle ID 与 App 显示名 | 例如 `chat.anet.hi`，显示名 "Hi" 或 "ANet Hi"；Bundle ID 上架后不可改 |
| Q5 | 中国区 | 团队主体为香港公司，大陆 App 备案通常需要大陆主体；v0.1 只走 TestFlight，国区另议 |
| Q6 | 端侧模型下载体积上限 | 首次安装不下载大模型；转写模型用系统自带（SpeechAnalyzer），摘要/嵌入模型首次充电+Wi-Fi 时后台下载（<500 MB） |
