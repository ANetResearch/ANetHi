# 竞品 1：手机端远程 Agent 终端（截至 2026-12-01）

状态标记：CONFIRMED = 见到一手来源；PARTIAL = 只有二手/部分；UNVERIFIED = 未能验证；FALSE = 与来源矛盾。
调研方法：WebSearch + WebFetch 官方文档/新闻稿/GitHub。未接触任何密钥文件。

## TL;DR

1. **"手机遥控自己的机器上的 agent"已是 2026 年各大厂标配**，且架构高度趋同：本机/守护进程只发起出站连接，经厂商云 relay 与手机汇合（Anthropic Remote Control、OpenAI Codex、Cursor 全是这一型）；唯一"自建 gateway + 本地发现 + 设备配对审批"的是 OpenClaw（MIT 开源），Happy 是"开源 + E2E 加密 relay"。**没有任何一家是真正的 P2P**；ANetHi 若能走 anet 的 P2P 网络，这是真实的结构性差异。
2. **简报里的竞品说法需修正**：
   - Claude Cowork **Dispatch 正在退役**，不对新用户开放（官方 support 写明 "Dispatch is being retired"、不对新用户开放；同页点名后继为 Projects (beta) 与 Cowork in the cloud，并写明 "Remote Control for Claude Code isn't affected"）。简报把它当作活跃竞品，过时。**FALSE/过时**。
   - Codex Mobile（2026-05-14）确认存在，但它是 ChatGPT App 内的预览功能，要求 macOS/Windows 宿主上的 ChatGPT 桌面端，**不是独立 App**；Windows 配对在发布时标"coming soon"。
   - OpenClaw iOS 官方 App 确认已上架（2026-06-29 前后，MacRumors 报道），免费，要求 iOS 26.2+。"手机作为节点"确认。
   - ChatGPT agent（2025-07）已 **"no longer available"**，被 ChatGPT Work 取代（OpenAI help center）。
3. **审批（Approve）已是必备项**：Claude RC 的权限提示/AskUserQuestion 转发到手机，推送；Codex 手机可 approve commands；OpenClaw 有原生 exec-approval 卡片，且 approval push 需要独立 scope。ANetHi 的 "Approve" 动词方向正确，但不是差异化点，需要做得更好（风险分级、逐能力授权、Face ID）。
4. **上下文采集是几乎所有竞品的空白**：Claude RC 只有"发图/文件"，Cursor 有语音+截图标注（Design Mode），OpenClaw 最接近（Share extension、相机、屏幕快照命令、Health、Watch），但 OpenClaw 的 camera/screen 命令要求 App 前台。**没有一家做"系统截屏自动入库 / 录屏+口述 / 锁屏录音"**——这正是 ANetHi 的差异化空间（对应简报的三件最优先事）。
5. **中国侧**：手机 Agent 主流路线是"在手机上操作手机"（豆包手机助手、AutoGLM、千问任务助理），而非"手机遥控别的机器"。没有找到与 Remote Control 同类的中国产品（扣子 3.0 有手机端，但"手机远程触发电脑端任务"无官方文档可证）。

## 一、对比总表

| 产品 | 手机端做什么 | 配对/连接 | 任务下发 UX | 状态/进度 | 审批 | 通知 | 离线 | 价格/平台 | 开源 |
|---|---|---|---|---|---|---|---|---|---|
| **OpenClaw iOS**（官方 App，iOS 26.2+） | 聊天、Talk/Voice Wake、作为 node 暴露 screen snapshot/camera/location/Health（opt-in）、Share extension、Watch、只读 workspace 浏览 | 自建 Gateway(WS)；Bonjour/tailnet/手动 host；Control UI 生成 setup code 或 QR，Gateway 侧 `devices approve`；官方 App 的推送经托管 relay（App Attest + StoreKit） | 聊天式；agent 在 Gateway 侧运行 | 聊天流、node 状态事件 | 原生 exec approval 卡片 + agent 提问卡片；需 `operator.approvals` scope | 静默推送唤醒 + 审批推送；Watch notify | 缓存会话离线可读；文本 outbox 最多 50 条、离线 48h 过期、按序不重复冲刷 | App 免费；需自备模型 API key；Gateway 在 Mac/Linux/WSL2 | Gateway 仓库 MIT（~395k stars）；`apps/ios` 目录确认在仓库中（含 ShareExtension、ActivityWidget、WatchApp、fastlane；可见列表无独立 LICENSE；iOS 文档页只提 About 含 third-party licenses），是否适用根目录 MIT 需读 LICENSE，复用前勿假设 |
| **Claude 手机 App：Remote Control** | Code tab 中驱动本机 Claude Code 会话；发图/文件；子 agent/workflow 进度同步 | 本机进程只出站 HTTPS 轮询 Anthropic API；QR/会话列表；需 claude.ai 订阅账号，API key 不可用；可选 Trusted Devices（18h 后 Face ID/passkey） | `claude remote-control`（server 模式，默认最多 32 并发，`--spawn worktree`）或 `/remote-control` | transcript 存于 Anthropic 服务器，多端同步 | 权限提示与提问转发到手机，一直保持到回答；手机不能选 Bypass permissions | 两个开关：Push when Claude decides / Push when actions required；在终端打字时跳过推送 | 机器休眠/断网后自动重连；server 模式连续 403 约 10 分钟退出；presence 心跳失败约 30 分钟需手动重连；转发的其他对话框 5 分钟过期 | Pro/Max/Ultra/Team/Enterprise；iOS/Android/web | 否（CLI 闭源；Happy 为第三方开源替代） |
| **Claude Cowork Dispatch** | 手机向桌面 Claude 发消息，单一持久线程；Claude 自选 Code 或 Cowork | 手机 + Claude Desktop 配对（细节官方未写） | 单线程，不能开多线程 | 只推结果，不推每一步 | 删除/修改文件前发手机审批 | 完成/需审批时推送 | 电脑必须唤醒且 Desktop 在运行 | 受限 beta，**正在退役，不接新用户** | 否 |
| **Claude 云端会话**（Code tab） | 选 repo+分支下发任务，云端跑，手机关了仍继续 | 账号 + GitHub | 表单式 | 会话列表 | Accept edits/Plan/Auto | — | 云端继续 | 同上 | 否 |
| **OpenAI Codex（ChatGPT App 内，2026-05-14 预览）** | 跨线程查看、approve 命令、换模型、新建线程、看实时截图/终端/diff/测试 | 桌面 ChatGPT App → Settings → Connections → "Control this Mac or PC" → 扫码；同账号/workspace，MFA/SSO；relay；SSH 主机亦可经 relay | 手机新建线程 | 实时 | 可 approve 命令；沙箱与审批规则仍在宿主执行 | 完成/需要关注时通知 | 宿主需醒着、在线、已登录；休眠即断；不支持 Codex cloud 环境 handoff | 所有计划含 Free/Go；iOS+Android；宿主仅 macOS/Windows（Windows 发布时 coming soon，后续状态未复核） | 否 |
| **ChatGPT agent** | — | — | — | — | 曾有"重要动作前询问""Take over browser" | 完成推送 | — | **已下线**，改用 ChatGPT Work | 否 |
| **Cursor iOS / Grok Build iOS**（2026-06-29 公测；docs.grok.com 官方页写明 App Store 1.21.0 之前名称为 "Cursor"，此后为 "Grok Build"，即已改名；所有权页面未述） | 起/跟/审/合并 cloud agent 的 PR；语音输入；Design Mode 标注截图/照片；Siri；iPad；Live Activities（最多 8 个 agent） | 云 agent 走账号；本机 agent 用 Remote Control（agent loop 在云，工具调用在本机，代码与密钥留本机） | 手机新建 agent，选 cloud/pool/My Machines；本地 plan 可推云端 | Live Activity + 推送 | 文档未描述显式审批步骤，核心是 review/merge | 完成/需输入/待 review 推送 | 本机需醒着；"Keep this computer awake" | 所有付费计划（博文）；iOS/iPadOS 26.0+、仅英文（docs.grok.com）；Android 博文未提，"计划中"无依据 | 否 |
| **GitHub Copilot cloud agent（GitHub Mobile）** | 新建 session、指派 issue 给 Copilot、选模型/自定义 agent、语音听写、跟踪 | GitHub 账号，云沙箱 | New Session / assign issue | Agents 列表 | 文档页未提 | 完成推送（2025 年 changelog） | 云端继续 | 所有付费 Copilot 计划 | 否 |
| **Devin Mobile** | 起/看 coding session（云或本机） | 账号 | — | — | — | — | — | 仅 beta waitlist（二手来源称 2026-09-28），无公开日期；且 Cognition 于 2026-07 收购 Poke（iMessage 内 agent）（二手来源） | 否 |
| **Manus**（iOS 17+） | 通用云 agent，任务异步云端跑，完成推送 | 账号 | 对话式 | 通知 | — | 完成通知 | 云端继续 | 订阅，区域定价；已非 Meta 所有（北京令取消收购，二手来源） | 否 |
| **Happy**（slopus/happy） | Claude Code/Codex/Grok/Gemini 的手机/Web 客户端；多人观看/steer；会话在桌面与手机间切换 | 装 `happy` CLI，relay 为 `happy-server`（零知识 E2E）；QR 配对细节页面未写；Cloudflare Worker 推送（APNs/FCM） | 手机发消息 | 同步 | 权限请求推送 | 有 | — | App 免费；GitHub ~24.9k stars | **MIT**（iOS 原生 Swift/UIKit，Android Kotlin） |
| **Omnara** | 手机/Web 控制 Claude Code、Codex；review diff、批准下一步 | `pip install omnara` 包装 CLI | — | — | 有 | 有 | — | YC S25；**旧开源版已停止维护**，转向 omnara.com 的 voice-first agent 平台 | 旧版开源，已弃 |
| **Google Jules** | **无官方 App**；响应式 web；GitHub Mobile 给 issue 加 `jules` 标签触发；第三方 API 客户端存在 | — | — | — | — | — | — | — | 否 |
| **Warp Oz** | 手机经 Oz web app 起/跟踪云 agent；未找到原生 iOS App | — | — | — | — | — | — | — | 否 |
| **豆包手机助手**（字节） | 在手机本机操作 App（看屏幕、规划、执行）；独立 AI 键；个人上下文/记忆 | 系统级，非远程 | 语音/文字 | — | 操作需用户授权；屏幕自动化声明协议 SAEP | — | — | 消费者版 2026-09-14，努比亚 NaviX Ultra；"操作手机"仍为 Beta；某媒体 70 次任务整体成功率约两成（单一媒体、样本小） | 否 |
| **AutoGLM / Open-AutoGLM**（智谱） | 开源 Phone Agent 框架 + AutoGLM-Phone-9B，截图→VLM→ADB/HDC 执行；支持敏感操作确认、登录/验证码人工接管 | ADB/HDC | — | — | 敏感操作确认 | — | — | 2025-12-09 开源，MIT/Apache-2.0 | **开源** |
| **千问 App**（阿里） | 任务助理（邀测）、淘宝闪购点外卖、飞猪订机票、AI 付 | 账号，云端生态内 | 对话 | — | AI 付 | — | — | 2026-01 发布，是否已全量待核 | 否 |
| **扣子 Coze 3.0**（字节） | 网页/电脑/手机三端；多人多 Agent；每 agent 可有云设备、7x24 后台（均为二手博客） | 账号 | — | — | — | — | — | 2026-06 左右发布 | 否 |
| **Kimi Claw**（Moonshot） | Kimi App 内的云端 OpenClaw 套件，24/7 定时任务、长期记忆；Claw 群聊 | 账号，云端 | — | — | — | — | 云端 | App Store 描述为依据 | 否 |
| **Claude Channels**（附带） | 经 Telegram/Discord/iMessage 向本机 Claude Code 推事件/提问 | 插件 | 聊天 | — | — | — | — | — | — |

注：表中"—"表示未找到该项的一手说明，不代表不存在。

## 二、OpenClaw iOS 深挖：工程教训

来源：[iOS 文档](https://docs.openclaw.ai/platforms/ios.md)（CONFIRMED，已读全文）、[pairing.md](https://unpkg.com/openclaw@2026.6.6/docs/gateway/pairing.md)（CONFIRMED，npm 包内文档）、[MacRumors](https://www.macrumors.com/2026/06/29/openclaw-ios-app/)、[GitHub 仓库](https://github.com/openclaw/openclaw)（MIT，`apps/` 下有 ios/android/macos/shared 等；`apps/shared/OpenClawKit` 为共享 Swift 包的说法来自镜像站，PARTIAL）。

### 设备配对与身份
- **角色模型**：WS 连接时声明 `role`（operator / node）和 scope；node 配对是独立 store（`node.pair.*`），不控制 WS 握手本身。
- **配对请求**：node 发 `node.pair.request`，Gateway 存 `pending.json`，5 分钟过期，幂等（同 node 重复请求返回同一个并刷新声明命令快照）；`silent: true` 只是自动审批提示。
- **审批产生新 token**：approve 总是签发新 token，request 绝不返回 token；每次重新配对 token 轮换；`node.pair.verify {nodeId, token}`。
- **审批所需 scope 取决于声明的命令**：无命令 `operator.pairing`；非 exec 命令 + `operator.write`；`system.run*` 需 `operator.admin`。scope 升级、公钥变化必须重新人工审批。
- **设置码**：Control UI 的 "Connect a device" 选择访问级别后生成 setup code / QR；明文 `ws://` LAN 连接自动降权，完整权限要求 `wss://` 或 Tailscale Serve。
- **自动审批**：默认关；仅可信 CIDR 内、全新 node 角色、无 scope 请求。
- **身份细节**：文档只提 "device id/公钥"，未公开 keypair 生成方式（pairing.md 明确未述）。握手细节在 protocol 文档子页（connect.challenge、签名、TLS pinning），我们未读到字段级内容 -> UNVERIFIED，建议直接读 `packages/gateway-protocol/src/schema.ts`。

### 能力声明（手机作为 node）
- node 连接时**声明命令列表**，再经 Gateway 全局 `allowCommands/denyCommands` 过滤；**未审批前声明的命令全部禁用，审批前排队的命令被丢弃而不是延迟执行**（2026.3.31 起）。
- 已见命令：`talk.ptt.start/stop/cancel/once`，Watch 的 `device.info`、`device.status`、`system.notify`；核心能力 screen snapshot、camera、location、Voice Wake、Health 汇总（只读 HealthKit，多重同意）。
- **前台约束**：camera/screen 命令 App 不在前台时返回 `NODE_BACKGROUND_UNAVAILABLE`。这是 iOS 现实，ANetHi 的"能力声明"应带 `requires_foreground` 属性，且调度侧提前知道。
- 权限逐项在使用点请求（通知、相机、麦克风、语音、定位、通讯录、日历、提醒、照片）。

### 重连与后台
- 前台自动重连；后台依赖三种唤醒：静默推送、BackgroundTasks 刷新、significant-location。唤醒后短暂重连并发 `node.presence.alive`，Gateway 返回 `handled: true` 才记录 last-seen；已连接且上次心跳 <10 分钟则跳过；significant-location 唤醒至多每 3 分钟一次。
- 唤醒时 outbox 最多冲刷 8 秒。
- 重装后 Keychain 配对 token 被清，需重新配对；Cloudflare Access 过期只需重新登录，配对密钥保留。

### 离线队列与会话
- 缓存最近会话与转写，离线可打开；文本 outbox 持久化，**上限 50 条、按序、去重、48h 过期**；待审批/提问重连后由 Gateway 重新下发（即：审批状态以 Gateway 为准，不由手机持有）。
- 附件上限：文档 100MB；Gateway 不声明限制时非图片文件总计约 19.46MB，图片处理后 5MB。
- 多 Gateway：可保存多个，但同一时刻只有"聚焦"的那个持有 device-capability node session。
- **Share extension 局限**：不对重试去重；旧 Gateway 不确认入库；文本上限 20,000 UTF-16 单元；Access 保护的 Gateway 需从前台 App 发送；Share 扩展拥有**独立的 node-only 凭证**（最小权限，值得抄）。

### 推送
- 官方 build 不把原始 APNs token 交给 Gateway：App 用 **App Attest + StoreKit transaction** 向托管 relay 注册，relay 返回 handle + 绑定该 Gateway 身份的 send grant，App 通过 `push.apns.register` 转给 Gateway。App Store 版不能改 relay URL；自编译版需 Gateway 持有 APNs 密钥。这解决了"自托管 Gateway 如何发 iOS 推送"的核心难题，**ANetHi 必然遇到同一问题**（anet daemon 不持有 APNs 证书）。
- 审批推送需要 `operator.approvals` + `operator.read`。

### 其他可见的限制（避免重蹈）
- Watch 直连需 `wss://` 且证书受 watchOS 信任；不携带审批提示；独立语音需 UDP 可达无 TURN。
- 简报说 OpenClaw "iOS 客户端、Gateway 配对、手机作为节点"：**CONFIRMED**。
- 安全面：MacRumors 提到 prompt injection 风险与广泛系统权限。评论区关于"过去一年大量安全问题"为读者评论，未核实 -> UNVERIFIED。

## 三、简报声明核对

| 简报声明 | 状态 | 说明 |
|---|---|---|
| OpenClaw：iOS 客户端、Gateway 配对、手机作为节点 | CONFIRMED | 见上；官方 App 已上架，iOS 26.2+ |
| Claude Code Remote Control | CONFIRMED | 订阅账号（Pro/Max/Ultra/Team/Enterprise），API key 不支持；Team/Enterprise 需 Owner 开启开关。"v2.1.51+" 在当前文档页未复现，降为 UNVERIFIED |
| Claude Cowork Dispatch 作为竞品 | PARTIAL/过时 | 存在但**正在退役**、不对新用户开放，不应作为设计参考的活跃目标 |
| OpenAI Codex Mobile（2026-05） | CONFIRMED | 2026-05-14 公布，预览，作为 ChatGPT App 内功能 |
| 竞品列表缺失 | — | 简报漏了 Cursor iOS（Live Activities，值得抄）、GitHub Mobile 的 Copilot cloud agent、Happy（MIT）、Poke（iMessage 内 agent）、Cognition Devin Mobile、Kimi Claw |

## 四、值得偷（What to steal）

1. **出站连接 + relay 汇合**（Claude/Codex/Cursor/Happy）：守护进程不开入站端口，手机与机器穿 NAT 零配置。anet 若已有 P2P/中继层，配对时直接复用即可，不必另建。
2. **配对 = 二维码 + 桌面端人工批准 + 逐 scope 授权**（OpenClaw）：审批所需权限由节点声明的命令集推出；升级必须重批；审批前的命令丢弃不延迟。
3. **推送中继模型**（OpenClaw）：App Attest + StoreKit 注册，relay 发出绑定特定 Gateway 身份的 send grant，自托管端无需 APNs 证书。ANetHi 应做同类，或让 anet 网络内某节点运营推送 relay。
4. **审批以 Gateway 为权威，重连后重新下发**（OpenClaw、Claude RC 的"转发对话框一直开着直到回答"）：手机不持有审批状态，避免双写冲突。
5. **离线 outbox**：持久化、有上限、按序、去重、带 TTL。OpenClaw 的数字（50 条 / 48h）可作起点；但其 Share extension 未去重——我们要给每条采集生成客户端 idempotency key。
6. **Share extension 使用独立 node-only 凭证**（OpenClaw）：扩展被攻破影响面更小。
7. **Live Activities + 推送分两档**（Cursor：最多 8 个 agent 同屏；Claude：decides/actions required 两个开关）。
8. **Trusted Devices**（Claude）：高风险 session 操作时要求 Face ID/passkey，18h 过期；对应我们的"高风险操作单独授权"。
9. **通知抑制**：用户在桌面终端打字时不推手机（Claude `CLAUDE_CLIENT_PRESENCE_FILE`）。
10. **每端按能力声明**（OpenClaw `requires foreground`）：调度器知道手机的相机/录屏只能前台，不在后台盲发。
11. **Cursor Design Mode**：在截图/照片上标注 + 语音，直接变成任务——与"截屏即任务"高度重合。
12. **权限模式白名单**：手机端不允许选 Bypass permissions（Claude）。

## 五、ANetHi 的差异化点

| 维度 | 竞品现状 | ANetHi 机会 |
|---|---|---|
| 采集 | 仅发图/文件、聊天、语音输入；OpenClaw 相机/屏幕需前台；无系统截屏自动入库、无录屏+口述、无锁屏一键录音 | 采集是一等公民（Remember），采集可一键转任务；这三件事在已调研竞品里都未见到 |
| 网络 | 厂商云 relay 或自建 Gateway，单点（Gateway/账号）；Remote Control 依赖 Anthropic 账号，API key 与第三方不可用 | 面向 anet P2P agent 网络：多机、多 agent、不依赖单一厂商账号；需验证 anet 自身的配对/寻址能力（见开放问题） |
| Agent 绑定 | 各绑自家 agent（Claude、Codex、Cursor、Copilot）；Happy 部分例外（多 agent 支持 ACP） | 路由到网络中任意装了 anet 的 agent，自动选择 |
| Context 复用 | 竞品基本是"会话"，没有跨任务的个人 Context 库 | Context 时间线 + provenance + 隐私分级，历史 Context 可附加到任务 |
| 隐私 | Claude RC transcript 存 Anthropic 服务器；Codex 经 OpenAI relay；Cursor 要求 Privacy Mode + 云存储 | L0-L3 分级、本地优先；Happy 是 E2E 的先例，可对标 |
| 离线 | 多为文本排队 | 多模态（音频、视频）采集离线入库，恢复后上传 |

风险提示：Claude/OpenAI/Cursor 的手机端会持续吃掉"远程驱动 coding agent"这块；ANetHi 不应与其在 coding agent 手机客户端上正面竞争，而应聚焦"采集 + 跨机分发 + 审批"。

## 六、各项来源（主要一手）
- OpenClaw：https://docs.openclaw.ai/platforms/ios.md ；https://unpkg.com/openclaw@2026.6.6/docs/gateway/pairing.md ；https://github.com/openclaw/openclaw ；https://www.macrumors.com/2026/06/29/openclaw-ios-app/
- Claude：https://code.claude.com/docs/en/remote-control ；https://code.claude.com/docs/en/mobile.md ；https://support.claude.com/en/articles/13947068-assign-tasks-to-claude-from-anywhere-in-cowork
- OpenAI：https://openai.com/index/work-with-codex-from-anywhere/ ；https://learn.chatgpt.com/docs/remote-connections ；https://help.openai.com/en/articles/11752874-chatgpt-agent
- Cursor：https://cursor.com/blog/ios-mobile-app ；https://docs.grok.com/build/agents-window/cloud-agent/mobile ；https://9to5mac.com/2026/06/29/cursor-releases-iphone-and-ipad-app/
- GitHub：https://docs.github.com/en/copilot/how-tos/use-copilot-agents/cloud-agent/use-cloud-agent-on-mobile
- Happy：https://github.com/slopus/happy
- Omnara：https://github.com/omnara-ai/omnara
- Manus：https://apps.apple.com/us/app/id6740909540
- Poke/Cognition：https://techcrunch.com/2026/07/24/why-cognition-bought-poke-ai-personality-is-becoming-a-competitive-advantage/
- AutoGLM：https://www.ithome.com/0/903/463.htm 及 zai-org/Open-AutoGLM（二手报道）
- 豆包：https://www.news.cn/tech/20251226/a25b822dd8c545e2b238baa9b37910a1/c.html ；https://finance.eastmoney.com/a/202602243652122660.html（二手）

## 待验证/开放问题

1. **OpenClaw iOS 源码许可证**：仓库 MIT，`apps/ios` 在仓库内，但官方 iOS 应用目录的许可证与是否可直接复用未确认；且 `OpenClawKit` 共享包路径只来自镜像站。需直接读 `apps/ios`、`apps/shared`、`packages/gateway-protocol/src/schema.ts` 与 LICENSE。
2. **OpenClaw 握手细节**：connect.challenge、nonce、签名、TLS pinning、idempotency key 的字段级定义未读到。
3. **Cursor 与 Grok Build 的关系**：复核已确认 App 改名（1.21.0 起 App Store 名为 Grok Build，原名 Cursor）；页面未写 xAI/SpaceX 所有权，不要写死归属。
4. **Dispatch 退役时间**：官方分阶段关闭，账号关闭前 7 天通知，无统一日期。继任者官方已点名：Projects (beta)、Cowork in the cloud；Remote Control 不受影响（原"无继任声明"作废）。
5. **Codex 手机端 Windows 配对**是否已上线；relay 的加密模型（是否 E2E）官方未说明。
6. **Happy**：QR 配对、E2E 密钥交换、自托管说明在 README 页未见；需读源码（`happy-server`、`happy-cli`）。其 iOS 是否真为原生 Swift/UIKit（README 称 `happy-ios`）与主 repo 的 Expo 应用关系需核对。
7. **Devin Mobile**：仅二手来源提到 waitlist；官方公告未取得。
8. **Omnara 新产品**（omnara.com，Claude Agent SDK 为基础）细节未核。
9. **中国侧**：扣子 3.0 手机端、千问任务助理现状、Kimi Claw 的手机远程能力均只有二手/商店描述；豆包 70 次任务成功率只来自单一媒体。未核实各家是否有"手机遥控自己电脑上的 agent"功能。
10. **ANet 自身能力**：anet 的配对/身份/relay/推送方案尚不在本调研内；设计 ANetHi 配对流程前需对照 anet daemon 现状（是否已有设备身份、能否出站穿透、谁来运营 APNs relay）。
11. Warp Oz 是否有原生 iOS App（只确认 web 与营销图中 "Oz Mobile"）。
12. Google Jules 官方手机 App：截至 2026-07 的来源为一家竞争厂商的指南，仍需官方确认。

## 复核记录（verify pass）

复核日期 2026-12-01；对决策关键项独立重取一手来源。未触碰任何密钥文件。

| 原结论 | 复核结果 | 修正 / 来源 |
|---|---|---|
| OpenClaw iOS 已上架、iOS 26.2+、App Attest+StoreKit relay、outbox 50/48h、camera/screen 需前台 | CONFIRMED | https://docs.openclaw.ai/platforms/ios.md 原文吻合。outbox 仅针对文本消息。 |
| OpenClaw 仓库 MIT、~395k stars | CONFIRMED | https://github.com/openclaw/openclaw （MIT，395.5k stars） |
| OpenClaw `apps/ios` 许可证 | UNVERIFIED（补充事实） | https://github.com/openclaw/openclaw/tree/main/apps/ios 目录存在，列表无 LICENSE；可参考结构，不可默认可抄 |
| Dispatch 为活跃竞品 = FALSE | CONFIRMED FALSE | https://support.claude.com/en/articles/13947068 "Dispatch is being retired"，不对新用户开放；后继 Projects (beta)/Cowork in the cloud；Remote Control 不受影响。原"无继任声明"已更正 |
| RC 出站 HTTPS、经 Anthropic API、transcript 存服务器 | CONFIRMED | https://code.claude.com/docs/en/remote-control 安全章节："outbound HTTPS requests only"、transcript stored on Anthropic servers；订阅计划、API key 不支持、Trusted Devices 18h、push 两开关、打字时跳过推送均吻合 |
| RC 要求 v2.1.51+ | 降级 UNVERIFIED | 当前文档页未见该门槛 |
| RC 在中国大陆可用性（原报告漏） | PARTIAL | 文档无区域说明；https://www.anthropic.com/legal/supported-regions 不含中国大陆，并限制中国控股实体；生效日期来源冲突（页面 2026-05-12 vs 台媒 2026-11-12）。结论：大陆用户应视为不可用，ANetHi 中国市场不能依赖 Anthropic 账号链路 |
| Codex 手机端 2026-05-14 预览、relay、approve、含 Free/Go | CONFIRMED | https://openai.com/index/work-with-codex-from-anywhere/ ；官方原文宿主为 macOS 上的 Codex app，Windows "coming soon"。原表"ChatGPT 桌面端 / macOS+Windows"措辞应以此为准（Windows 现状未复核） |
| ChatGPT agent 已下线 | CONFIRMED | https://help.openai.com/en/articles/11752874-chatgpt-agent "ChatGPT agent is no longer available"，改用 ChatGPT Work（页面正文仍按可用描述，以顶部通知为准） |
| Cursor iOS 公测 2026-06-29、Live Activities、Remote Control | CONFIRMED（功能）；改名 CONFIRMED | https://cursor.com/blog/ios-mobile-app （all paid plans）；https://docs.grok.com/build/agents-window/cloud-agent/mobile （iOS 26.0+，英文，1.21.0 起改名 Grok Build）。所有权仍 UNVERIFIED。"Android 计划中"无依据 |
| Happy MIT、~24.9k stars、多 agent、原生 iOS | CONFIRMED（README 层） | https://github.com/slopus/happy ：MIT；Claude/Codex/Grok/Gemini，OpenCode 与任意 ACP agent；`packages/happy-ios` 称 native Swift/UIKit。E2E 仅一句声明无细节，强度 UNVERIFIED；无自托管说明 |
| Devin Mobile 仅 waitlist | PARTIAL 不变 | 搜索只得二手（alphasignal 等）；https://docs.devin.ai/tutorial-library/ios-app.md 不涉及手机端，无官方一手 |
| Omnara、Jules、Warp、中国侧各项 | 未重取，维持 PARTIAL/UNVERIFIED | 本轮未复核，不作设计依据 |

### 报告漏掉的议题（补充）
1. 区域可用性：Claude 链路在中国大陆不在支持区；若 ANetHi 目标含大陆用户，P2P/自托管 + 国产模型是真实差异，但需单独验证 anet 跨境连通。
2. 过审风险：OpenClaw `apps/ios` 含 `APP-REVIEW-NOTES-APPLE.md`（仅见文件名，未读内容），说明"远程执行类 App"需准备 App Review 说明，ANetHi 需预案。
3. 竞品变化极快（Dispatch 退役、ChatGPT agent 下线、Cursor 改名 Grok Build）：竞品表需带日期与复核周期。
4. iOS 26/27 系统 API 约束本报告未覆盖：文中"iOS 现实"仅来自 OpenClaw 文档，不是 Apple 一手，应由系统 API 专项报告负责。
