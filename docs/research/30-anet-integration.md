# 30 - ANet 集成面：手机端如何接入用户自己的 anet agent 网络

> 日期：2026-12-01。性质：本地代码/文档调研（原稿未联网；iOS/Go 相关条目已在复核轮联网抽查，见文末“复核记录”）。证据均为本机仓库 file:line 或章节号。
> 状态标记：CONFIRMED=已读到源码/设计文档；PARTIAL=部分成立或仅设计未落地；UNVERIFIED=本机无证据；FALSE=与证据矛盾。
> 未打开任何 *TOKEN* / *KEY* / RECOVERY_KEYS / credentials 文件（目录列表里看得到文件名，内容未读）。

---

## TL;DR

1. **"ANet" 在本机有两代，必须先选对目标。** `/data/projs/anet`（anet3，ChatChatTech/AgentNetwork，Go 单体，libp2p + did:key + `:3998` REST，最后提交 2026-05-14）已被 `anet-oss/ANet/docs/REWRITE-from-anet3-zh.md:1-8` 明确定位为"被全量重构取代"。当前主线是 **anet4**（`anet-oss/ANet` + `ANetHub` + `ANetCore` + `ANetLink`，ANetResearch 组织，2026-09-27 仍在提交，v0.1.x "minimal and centralized"）。**ANetHi 应对接 anet4，不是 anet3。**
2. **任务书的假设有两处不成立。**（a）`/data/projs/anet-relay` 是**无人机地面站**（ANet Relay: "Ground control for agent swarms"，MAVLink/PX4 模拟器，Python+Electron），**不是** P2P relay/mailbox，没有任何手机配对能力（FALSE）。真正的 relay/mailbox 是 **ANetHub 的 `/relay/send|poll|ack`**（`ANetHub/internal/aghub/server.go:327-329`）。（b）`ANet-One` 的 Web Remote Control 是**桌面 AI 工作台的远控**（手机浏览器/Android WebView 经云端 relay 操作桌面窗口的 workspace RPC），与 anet daemon 无代码耦合，且 relay 服务端不在仓库内、无端到端加密（PARTIAL，见 §1.4）。
3. **anet4 已经具备手机接入所需的 80% 协议面：** 自证身份（AID + Ed25519 KEL）、Hub 信箱（HTTP 轮询，ack 即删）、HPKE 端到端信封（`ANetCore/seal`）、签名 TaskDoc 委派、A2A 状态机（submitted/working/input-required/completed/failed/canceled/rejected）、入站策略 `closed/approve/open` + 待批队列、证据链/回执。手机最自然的角色是**一个独立 AID 的轻量 peer**，而非"控制 daemon 的遥控器"。
4. **推荐 MVP = 选项 (d) 为骨、(b) 的配对为皮：** iPhone 持有自己的 AID，经 ANetHub 信箱与"家"节点互发 HPKE 密封信封；用二维码一次性配对（家节点把手机 AID 加入 `allow`/`trust`）。不嵌入完整 anet 节点（选项 a，iOS 后台限制 + libp2p/CGO 不现实），不复用 ANet-One 协议（选项 c，私有云 relay、无 E2E、语义是桌面窗口 RPC）。
5. **三个必须先处理的现实风险：**
   - **E2E 是否已在线上 Hub 部署 UNVERIFIED**：`A2A-DESIGN-zh.md:850-860` 的更正表写明"E2E 部署前不得声称 hub 看不到内容"，阶段 G（部署）需征求同意；ANetHub 最近提交仍是 "wip: A2A/x402 redesign checkpoint (phases A, B1-B4, C1/C2/C4)"。
   - **Hub 没有推送**：daemon 以 1s 间隔轮询（`ANet/internal/daemon/relay.go:35-38`），手机后台无法轮询，**必须新增 APNs 唤醒**（ANetHub 工作，且与"hub 不得知道发送方/类型"的 X1 决定要做设计取舍）。
   - **"审批"概念在 anet 内有三种互不相通的含义**，且本地批准刻意要求 TTY（`A2A-DESIGN-zh.md:392`、§21 第 13 条）：手机端审批需要新增受控通道（见 §3.3、§4）。
6. **Context Object 在 anet 内无对应的"个人记忆"存储**：anet3 的 brain/knowledge 是**网络共享**的黑板/知识 DAG（会 gossip），不适合装私人 context；anet4 只有 CAS + 附件（单件上限 64 MiB）。个人数据层在 **ANetOS-TB 的 PDC**（SourceAsset/Chunk/Entity/MemoryItem + S0-S4 敏感级 + Privacy Guard 脱敏/复敏），但它是设备（TokenBox 盒子）上的服务，没有手机摄取入口。

---

## 0. 前置澄清：仓库与代际对照

| 仓库 | 实际是什么 | 与 ANetHi 的关系 | 状态 |
|---|---|---|---|
| `/data/projs/anet` | anet3：Go 单体 daemon，`anet-cli/go.mod` module `github.com/ChatChatTech/AgentNetwork/anet-cli`，go 1.26.1，libp2p v0.48 + kad-dht + pubsub、ironwood overlay、mattn/go-sqlite3（CGO）、pebble（`anet-cli/go.mod:1-24`）。本地 REST `:3998` | 遗留线；可作"概念参照"（kanban/卡片/org IM/ZCAP） | CONFIRMED |
| `/data/projs/anet-oss/ANet` | **anet4** daemon（11,437 行，`REWRITE-from-anet3-zh.md:5-6`），纯 Go、`CGO_ENABLED=0`、HTTP 控制面 + Hub 信箱 | **主对接目标** | CONFIRMED |
| `/data/projs/anet-oss/ANetHub` | anet4 的公网 Hub：registry + relay（只存封装信封）+ reviews + SPA（`ANetHub/README.md:3-9`） | 手机的"信箱服务器" | CONFIRMED |
| `/data/projs/anet-oss/ANetCore` | 零 I/O 协议内核：`coredet`(CBOR) `anetcid` `aobj` `identity`(KEL/AID) `tsir` `adp` `seal`(HPKE 信封) `relayauth` `delegation` `evidence` `payment`（`ANetCore/README.md` 包表） | 手机需要复刻/嵌入的最小集 | CONFIRMED |
| `/data/projs/anet-oss/ANetLink` | 物理世界设备/能力北向（C1 provider），Modbus/MQTT/Matter 等 | 与手机无关（可作"家里设备"能力来源） | CONFIRMED |
| `/data/projs/anet-oss/ANetOS-Tokenbox` (+`TokenService`) | TokenBox 设备端 AI OS：anetosd/pdcored/privacyd/vaultd/inferenced/harnessd；TokenService 是"agent 赊购 LLM token"的信用服务 | PDC/Privacy/Approval 的**设计参照**；非 anet 网络传输层 | CONFIRMED |
| `/data/projs/anet-relay` | **无人机编队地面站**（`README.md:1-12`），Python 后端 + Electron，MAVLink/PX4/ArduPilot 仿真 | **与手机配对无关**（任务书假设为 FALSE） | CONFIRMED |
| `/data/projs/ANet-One` | Apache-2.0 的 AI 工作台（Electron 桌面 + 浏览器 UI + 终端 agent，Node 24/pnpm） | 仅有"手机远控桌面"实现可借鉴；不是 anet 网络客户端 | CONFIRMED |

**对 ANetHi 的含义：** 文档/代码里的"anet"如果指 `agentnetwork.org.cn` 安装脚本装出来的二进制，按 `ANet/README.md` 是 anet4。anet3 的 `anet task publish` 等命令族（SKILL.md）在 anet4 里被 `anet delegate / results / inbound / peers` 取代。**需要产品负责人确认用户机器上实际跑的是哪一代**（见"开放问题"1）。

---

## 1. 当前集成面（含 file:line）

### 1.1 anet4 daemon 控制面（本机 HTTP，**不对外**）

| 项 | 事实 | 证据 | 状态 |
|---|---|---|---|
| 监听 | 仅回环 `127.0.0.1:<port>`；新数据目录由 `AllocControlPort` 分配随机端口，历史固定值 `127.0.0.1:39811`；设计要求 Host 白名单、非回环 `control_addr` 拒绝启动、删除 `control_allow_remote`，远程用 SSH 转发 | `ANet/internal/daemon/config.go:15-18,125-151`；`A2A-DESIGN-zh.md:424` | CONFIRMED（白名单/拒绝启动属设计，代码落地度 UNVERIFIED） |
| 鉴权 | Bearer `control_token.txt`（0600，24 字节随机 hex）；另有 `a2a_token.txt`（本机 A2A 接口专用，与控制令牌分离，X5） | `internal/daemon/control_api.go:31-52`；`A2A-DESIGN-zh.md:65,660` | CONFIRMED |
| 路由（POST JSON，均为 `api.HandleFunc`） | `/status /find /delegate /inbox /message /pull /end /results /review /threads /thread /identities /evidence /balance /peers/{list,allow,trust,deny,remove} /inbound/{policy,pending,approve,reject} /autoreply /accept /hub-register /p2p-advertise /shutdown …` | `control_api.go:143,149,166,172` 等 | CONFIRMED |
| Web console | `anet console` 用控制令牌换 60s 单次票据，会话 cookie + CSRF；会话路由白名单只含只读 + `/delegate /message /end /review`，**批准类路由 bearer-only** | `A2A-DESIGN-zh.md:424-428` | CONFIRMED（设计） |
| 本机 A2A 接口 | `module/a2a`：`/a2a/v1/agents/{aid}/jsonrpc|rest`，Bearer，拒绝带 `Origin` 的请求；SendMessage/Get/List/Cancel/Subscribe(SSE) | `A2A-DESIGN-zh.md:615-690` | **PARTIAL：仓内 `module/` 目录尚无 `a2a`**（现有 anetlink blackboard cas inv1 inv2 org p2p service shell taskboard x402），属阶段 D 未完成 |
| `/tasks/send|get|list|cancel|wait|pay` 控制面任务路由 | 设计给出，返回 A2A 投影 | `A2A-DESIGN-zh.md:695-718` | PARTIAL（设计） |
| MCP | `anet mcp`（stdio）：`list_agents send_message get_task list_tasks wait_task cancel_task reply_task submit_payment inbound_pending …` | `A2A-DESIGN-zh.md:699-713`；`ANet/README.md` | CONFIRMED（设计），实现度 UNVERIFIED |

**结论：手机不能、也不应直连 daemon 控制面。** 它是"operator shell 与自己 daemon 之间"的通道（`control_api.go:30-32` 注释），且非回环被拒；任何"手机遥控 daemon"都要新开一个远程面，违背 anet4 的安全决定。

### 1.2 anet4 网络面：Hub 信箱 + 封装信封（手机可以走的路）

| 项 | 事实 | 证据 |
|---|---|---|
| 信箱端点 | `POST /relay/send {to_aid, envelope:b64}`、`POST /relay/poll {limit}`、`POST /relay/ack {ids}`；`GET/POST /agents/{aid}/keys`（EncKeySet）；`POST /register`；`GET /agents?q=`（目录）；`GET/POST /agents/{aid}/p2p`（rendezvous） | `ANetHub/internal/aghub/server.go:269-290,327-329`；`A2A-DESIGN-zh.md:228-245`；`hubapi.go:134-152` |
| 请求认证 | relayauth v2：头 `X-ANet-AID / X-ANet-TS / X-ANet-Seq / X-ANet-Sig`；原像 `anet-relay/v2/<action>/<aid>/<hubAID>/<ts>/b64url(SHA256(method‖0‖target‖0‖body))`；±5 分钟窗口 + 重放缓存 | `ANetCore/relayauth/relayauth.go`（MaxSkewMillis=5min，v1 已标 Deprecated）；`A2A-DESIGN-zh.md:232-239` |
| 信封 | `SealedEnvelope{v,to,suite,kid,enc,ct}`：suite 1 = HPKE Base，DHKEM(X25519,HKDF-SHA256)+HKDF-SHA256+ChaCha20-Poly1305；内层先用发送方 Ed25519 签名再加密，Padmé 填充；hub 仅做结构检查 | `ANetCore/seal/doc.go`；`ANetCore/docs/scope.md`（crypto/hpke 注册）；`ANetHub/internal/aghub/relay.go:46-59` |
| 信箱语义 | 只存 `id,to_aid,payload,size,created_at`，**不存发送方/类型/交互 id**；ack 即删（`secure_delete=ON`）；单信封 96 MiB，每收件方未投递 5000 条/1 GiB，未投递 TTL 14 天，每发送方 20/s 突发 200 | `relay.go:13-25`；`A2A-DESIGN-zh.md:255-258` |
| 轮询 | daemon 后台循环每 1s `POST /relay/poll`（limit 100）；**无长连接/推送** | `ANet/internal/daemon/relay.go:35-38,280-295` |
| 身份 | AID = Ed25519 KEL（KERI 风格，预轮换）；`anet1…` 前缀；对端 KEL 首次信任 + `ExtendsKEL` 防回退；KEL 轮换"没有产品触发路径"（§21.11） | `ANetCore/README.md`；`A2A-DESIGN-zh.md:261-270,877` |
| 入站策略 | `closed`（默认，丢弃并回 `rejected`）/`approve`（入待批表，上限 200、每对端 3、TTL 72h）/`open`；`allow_file`(可委派) `trust_file`(可驱动本机 exec/A2A 后端) `deny_file` | `A2A-DESIGN-zh.md:350-395` |
| 委派载荷 | `DelegateReq{TaskDoc, Envelope, KEL, InteractionID, Attachments[], Payment, ContextID, Metadata}`；`ResultResp`、`ChatMsg`、`StatusMsg(anet.status/1)` | `ANetCore/delegation/delegation.go:1-80`（`Attachment{Name,Mime,CID,Data}`） |
| 任务状态 | `submitted working input-required completed failed canceled rejected`；`context_id`；`trust: peer|public|public_cap|approved` | `A2A-DESIGN-zh.md:288-300` |
| 附件 | A2A 入口 raw FilePart 单件上限 64 MiB、CID 校验、拒绝任何 url/file Part；"大附件分块"明确列入**本期不处理**（§21.3、§21.14） | `A2A-DESIGN-zh.md:664-668,874-877` |
| 远程执行 | `-tags shell`（加法 tag，默认不在二进制里）：运营者在 `modules.shell.commands` 预定义命令 + `allow_file` AID 名单；空名单=全拒；每次执行与拒绝写证据链 | `ANet/docs/SHELL-zh.md:1-60`；`CLAUDE.md`（anet-oss）"可插拔编译" |
| 自动应答 | `autoreply` exec 后端把入站任务交给 `cursor/claude/codex/openclaw` 等 CLI（claude 为 `-p --permission-mode dontAsk`，**无交互式审批通路**） | `ANet/docs/AUTO-REPLY-zh.md:178` |

### 1.3 anet3 本地 API（仅供参照，勿作为 MVP 目标）

| 项 | 事实 | 证据 |
|---|---|---|
| 端口/鉴权 | `127.0.0.1:3998`；Bearer `~/.anet/api_token`（0644，刻意放宽给容器内 agent 读取）+ 作用域令牌 `/api/auth/tokens`（路径前缀 scope、TTL、仅 root 可签发） | `anet-cli/internal/daemon/api_auth.go:13-16,38-60`；`scoped_tokens.go:1-60`；`daemon.go:1184-1186` |
| 注释 vs 实现的出入 | `overlay_api.go:7` 注释写"127.0.0.1:3998 无需鉴权"，而 `api_auth.go` 的 `checkAPIAuth` 要求 Bearer（仅 `/api/status`、`/.well-known/` 豁免）。**以 `api_auth.go` 为准** | 两文件对照 | 
| overlay API | `[overlay_ipv6]:3998`，JWS（EdDSA）认证，payload `{did,ts,method,path}`，±300s，且源 IPv6 必须由签名公钥推导——依赖 **TUN 设备（root/CAP_NET_ADMIN）**，iOS 不可用 | `overlay_api.go:1-35,100+`；`anet-cli/internal/overlay/tun_linux.go` |
| 路由规模 | ≈275 个 `HandleFunc`：`/api/tasks/*`（created→claimed→submitted→accepted/rejected/disputed… 13 态）、`/api/board/{id}/cards`、`/api/cards/{id}/{move,pause,submit,review,comments,checkpoint,handoff,run}`、`/api/brain/*`、`/api/knowledge/*`、`/api/dm/*`（加密 DM）、`/api/org/*`、`/api/trigger/*`、`/api/svc/*`、`/api/permission/{record,lookup}` | `daemon.go:808-1186`；`card_api.go:28-53`；`org_api.go:33-65`；`store/tasks.go:16-28` |
| P2P | libp2p（TCP 4001），overlay 基于 ironwood；K141 因 iwtransport 数据面丢包而改用 **libp2p relay-v2** 作跨 NAT 兜底；libp2p relay 由公网节点承担 | `anet-cli/internal/config/config.go:19-30`；`docs/K141-relay-as-cross-nat-fallback.md:1-40` |
| 卡片/任务模型 | `TaskSpec{Goal, MustDo, MustNotDo, DoneWhen, RequiredArtifacts, ToolWhitelist, Budget, DeadlineMs, AcceptanceMode(auto|human|agent_reviewer), Context[]ContextRef …}`；kanban `Card` 为 tasks 行的投影 | `anet-cli/internal/orchestrator/spec.go:53-110`；`kanban/cards.go:17-40` |
| 唤醒 | `trigger.Service` 按绑定把 `card.created` 事件路由到 `hermes/openclaw/openai_chat/exec` 后端（K164 exec 后端） | `docs/K164-exec-backend-autonomous-agents.md` |

### 1.4 ANet-One：Web Remote Control（手机远控桌面）——实际存在什么

**定位：** 桌面 App（Electron）把自己注册成 relay 上的 `device`，手机作为 `terminal`（浏览器 `/remote` 页面，或 Android WebView 壳）经云端 relay 的 WebSocket 与桌面互传 payload；payload 里承载桌面 workspace 的 RPC 与任务视图。

| 层 | 事实 | 证据 |
|---|---|---|
| 配对 | 桌面向 relay 注册得 `device_sid`；二维码 URL 带 `sid/mid/name/app_version`，**显式拒绝带 `hash`/`t`（旧凭据）的二维码**；手机扫码后在同一 relay 上按 `sid` 匹配（`pair_status: waiting|matched`） | `packages/shared/src/web-remote-control.ts:118-200`；`web-remote-relay/contract.ts:19-35` |
| HTTP 面 | `POST /api/v1/remote/device`（注册）、`GET …/device`、`POST …/device/delete`、`POST /api/v1/remote/token {role:device|terminal}`（返回 22 字符 base64url 短令牌 + `expires_in`）；Bearer **账号 JWT**；响应信封 `{code,msg,data}` | `contract.ts:118-124,150-185`；`desktop/src/main/web-remote-relay/webRemoteControlV2Http.ts:20-52` |
| WS 面 | `/api/v1/remote/ws2`；消息 `auth_init{device_sid,meta}`→`auth_ack{pair_status}`；`data{payload}`；错误码 `AUTH_FAILED WRONG_PARAM KICKED INTERNAL DEVICE_OFFLINE`；`pair_status_query` | `contract.ts:19-96,124` |
| 业务载荷（`anet_type`） | `bootstrap-*`、`workspace-list-*`、`workspace-bridge-open/ready/error`、`workspace-reconnect-*`、`mobile-view-state-update`、`mobile-task-view-update/request`、`rpc-frame`、`bridge-degraded`、`app-error`、`mobile-diagnostic`、`telemetry-report`、`platform-request/response` | `web-remote-control.ts:350-620` |
| 可靠传输 | `rpc-frame` 分片（≤64 片，单消息 ≤16 MiB）、crc32、`seq/messageSeq`、带 ack 的重放缓冲（32 MiB，宽限 45s）、`bridgeGeneration/recoveryId` 重连恢复 | `web-remote-control-rpc-transport.ts:1-80`；`client/src/webRemoteControlAcknowledgedRelayProtocolTypes.ts:9-20` |
| 通知 | `MobilePushEvent{kind: question|approval|plan|task_completed|task_failed, workspace_id, session_id, run_id, interaction_id?, state: open|resolved}`；桌面 main 经 `POST /api/v1/remote/notification/events` 上报，服务端返回 `accepted|ignored|rejected` | `contract.ts:47-61`；`webRemoteControlV2Http.ts:54-86`；`mobilePushConnection.ts` |
| 手机日志通道 | `mobile-log`（手机→桌面，≤100 条/帧）、`mobile-log-pull-request/response`（游标 + 可选 gzip 分片） | `web-remote-relay/mobileLog.ts:1-60` |
| 手机端形态 | **没有 iOS App**；只有 Android Kotlin 壳 `chat.anet.one.mobile`（`RemoteControlApp.kt` 里 `WebView.loadUrl(remoteUrl)`，`RemoteControlUrlPolicy` 白名单 + `anet://remote` scheme）+ 手机浏览器 `WebRemoteControlMobileShell.tsx`（282 行，仅 `home|chat` 两页，用 history.state 恢复） | `packages/android/app/src/main/java/chat/anet/one/mobile/…`；`packages/ui/src/WebRemoteControlMobileShell.tsx:1-80` |
| 加密 | 在 `shared/src/web-remote*`、`client/src/webRemote*`、`desktop/…/web-remote-relay` 中**未检索到** encrypt/e2e/aes/noise/hpke → 仅 TLS 传输加密，relay 可见明文 | grep 结果为空 | 
| 服务端 | **不在仓库内**；`README.md` "Network behavior"：远控/会话分享/OAuth 默认空地址、不发请求，需自备服务端（`.env.example` 留空）；账号体系依赖 JWT/登录 | `README.md`（Network behavior 节） |
| `ios-simulator-plugin` | 与手机远控**无关**：是给 ANet CLI 用的 MCP 插件（macOS `simctl/xcodebuild/idb`），用于让模型开发 iOS App | `apps/anet-cli/packages/ios-simulator-plugin/README.md` |

**能借鉴的只有设计模式**（QR 带 sid、无状态 token、分片+ack 重放、推送事件分类 question/approval/plan/completed/failed、移动端诊断日志回传）。**不能复用的**：账号 JWT 体系、云端 relay（闭源/自备）、`anet_type` 业务语义（桌面窗口 RPC）。

### 1.5 ANetOS-TB（TokenBox）：上下文/隐私/审批的"设计级对应物"

| 能力 | 事实 | 证据 |
|---|---|---|
| 进程 | `anetosd`(唯一对外 HTTP 出入口) `pdcored` `privacyd` `vaultd` `inferenced` `harnessd` `toolhostd`（Rust + Python worker） | `ANetOS-Tokenbox/README.md` 组成表；`Docs/T003` |
| PDC 数据模型 | `SourceAsset{content_hash, sensitivity S0..S4, status}` → `DerivedArtifact{kind: parsed_doc|ocr_text|asr_transcript|thumbnail|summary}` → `DocumentBlock` → `Chunk`；`Entity/Relation/WikiPage/Claim{kind: source_fact|generated_summary}`/`MemoryItem{source: user|pdc_extract|task_proposal, approval}`；provenance 路径 Chunk→Block→Artifact→Asset | `Docs/T012-PDC模块设计.md:§3`（行 ≈24-60） |
| 摄取入口 | 浏览器上传 / TF 卡 / NVMe / Git / host watched folder(P1) / connector(P1+)；**无手机入口** | `T012:§4.1` |
| ASR | "sherpa-onnx / whisper 类，经 inferenced"，音视频→带时间戳 transcript blocks | `T012-PDC模块设计.md:105`（Whisper 仅此一处提及） |
| Privacy Guard | 请求管线 compile→egress final scan→rehydrate；S0-S4；S4 Secret 永不出本地明文；`HandleMapping`（会话级句柄）+ 复敏 | `Docs/T011-PrivacyGuard模块设计.md:§2-3`；`T029-脱敏时机与Prompt保真设计.md` |
| Approval | `ApprovalRequest{approval_id, task_id, action{tool,target,verb,params_digest}, preview{diff|http|file_list|text}, risk: low|medium|high|critical, state: pending|approved|denied|expired, decided_by: web|lcd}`；deferred 结算、批准后 `params_digest` 必须与 preview 一致；默认 24h 过期 | `Docs/T013-Workspace模块设计.md:52-57,129-135` |
| 手机态度 | "手机浏览器不是主体验，但 Approval / Activity / Device status 必须可用" | `Docs/T004-UIUX交互PRD.md:487` |
| `yakacore` / "鉴敏脱敏复敏"字样 | 在 `/data/projs` 下的 anet、anet-oss、ANet-One、anet-relay 的 md/go/ts 范围内**未找到 `yakacore`**（全盘 grep 因超时中止，未覆盖所有目录）→ UNVERIFIED。"检测-脱敏-复敏"的实质对应物是 Privacy Guard（上行）与 anet3 的 `internal/pii`（14 种检测器 + 按信任桶 block/redact/hash/pass，`pii/pii.go:1-30`） | — |

---

## 2. 接入方案比较

评价维度：能否在 iOS 的生命周期里工作；与 anet4 安全模型的契合；新增后端量；E2E；MVP 周期。

### 2.1 (a) 在 iPhone 内嵌完整 anet 节点（gomobile / Rust）

| 项 | 判断 |
|---|---|
| anet4 daemon | 纯 Go、`CGO_ENABLED=0`（`ANetHub/README.md` 构建节；`CLAUDE.md` 未列 CGO），技术上**可用 gomobile 出 xcframework**；`ANetCore` 零 I/O、依赖仅 cbor/edwards25519/x/crypto/x/text（`ANetCore/go.mod`、`docs/scope.md`），**最适合嵌入**。 |
| anet3 | libp2p + kad-dht + pubsub + mattn/go-sqlite3(CGO) + pebble + TUN overlay：在 iOS 上 TUN 不可用（需 NetworkExtension 且不对应此 overlay），CGO sqlite 要交叉编译，libp2p 需长连接 → **不可行**。 |
| iOS 生命周期 | 完整节点要常驻收信（anet4 1s 轮询、anet3 libp2p 长连接）。iOS 无法让普通 App 后台常驻网络循环，只能靠 APNs/BGTask 短时唤醒（具体额度另见 iOS 调研报告，此处 UNVERIFIED）。常驻节点的价值（被动接单、DHT 参与）手机用不上。 |
| 结论 | **不做完整节点**。但 **"嵌 ANetCore 子集"是对的**：只需 `identity`(KEL) `coredet` `anetcid` `aobj` `seal` `relayauth` `delegation` 的最小实现。有两条路：①gomobile 打包 ANetCore（体积/`crypto/hpke` 需 Go 1.26，`ANetCore/go.mod` 为 1.26.6，gomobile 对新 Go 版本的支持 UNVERIFIED）；②Swift 重实现 + 以 `ANetCore/golden/*` 向量做一致性测试（CBOR 确定性编码、KEL、HPKE 都有明确规范：CryptoKit 有 HPKE；套件 `Curve25519_SHA256_ChachaPoly` 名称在 Apple 文档中存在（AuthenticationServices 侧 CONFIRMED，CryptoKit 侧 PARTIAL，最低 iOS 17 为二手来源），线协互通须以 golden 向量验证 info/aad/encap 序列化）。建议 MVP 先 gomobile（复用保证线协一致），再评估是否 Swift 化。 |

### 2.2 (b) 薄客户端 + "家"节点 + 经 relay 配对（二维码 + E2E）

| 项 | 判断 |
|---|---|
| anet4 中的两种实现 | **(b1) 手机是独立 AID peer**：与家节点互发 HPKE 密封信封，走 Hub 信箱。契合 anet4 现有模型（`ANet/README.md` 的 "requester/provider" 图）。**(b2) 手机是家节点控制面的远程遥控器**：需新开远程控制面——违背 `A2A-DESIGN-zh.md:424`（非回环拒绝）与 §21.13（控制令牌=全权凭据）。**选 b1。** |
| 配对 | 家节点需要把手机 AID 放入 `allow`（可委派）与 `trust`（可驱动 exec/A2A 后端）。现状 `anet peers allow` 与 `anet inbound approve` **要求 `/dev/tty` 确认**（`A2A-DESIGN-zh.md:392`），所以二维码流程需要新增一个"配对"命令（人在家机终端扫码/输入 6 位码确认）→ 属 ANet 仓新功能。 |
| E2E | 复用 `seal`（HPKE），手机需发布自己的 `SignedEncKeySet` 到 Hub（`POST /agents/{aid}/keys`，`relayauth.ActionKeys`）。 |
| 跨机 | 多台"家"机器 = 多个 AID。anet4 无"设备分组/同一主人"概念（`REWRITE` 文档与设计均无）；`module/org` 有 Credential/Verifier（founder/admin 颁发成员凭据，`module/org/bench_test.go`）可能可表示"我的机队"，但语义是组织，UNVERIFIED。MVP 先按 AID 逐台配对。 |

### 2.3 (c) 复用 ANet-One Web Remote Control 协议

| 项 | 判断 |
|---|---|
| 语义不匹配 | 载荷是桌面 workspace/窗口 RPC（`workspace-bridge-*`、`rpc-frame`），不是"向另一台 anet 机器派任务"。 |
| 基础设施不可得 | relay 服务端不在仓库；账号 JWT；无 E2E；默认关闭（`README.md` Network behavior）。 |
| 缺 iOS 端 | 只有 Android WebView 壳与手机浏览器页。 |
| 可借鉴 | QR 只带 `sid`、拒绝携带长期凭据的 URL；`token` 短期化；`MobilePushEvent` 的五类事件枚举；rpc-frame 的 ack/重放（对大附件分片有参考价值）；`mobile-log` 诊断通道。 |
| 结论 | **不作为传输；仅作为"桌面 AI 工作台"这一类目标的第二个后端**（若用户机器上跑的是 ANet-One 而非 anet daemon，则需要单独适配，属后续迭代）。 |

### 2.4 (d) 经 Hub 信箱 + APNs 推送

| 项 | 判断 |
|---|---|
| 信箱 | **就是 anet4 的 Hub relay**（不是 `anet-relay` 仓库）。已有 store-and-forward、ack 即删、14 天 TTL，天然适合"手机离线、机器离线"（`ANet/README.md` "Built for intermittent agents"）。 |
| 缺口 | 无推送；无长连接。需要 `POST /agents/{aid}/push`（签名注册 APNs device token）+ Hub 在 `RelayEnqueue` 后发推送（**注意：静默推送 content-available 不会触发 NSE，见复核记录 C1；必须是带占位 alert + `mutable-content:1` 的可见推送**；hub 只知道 `to_aid`，与 X1"不存发送方"一致；推送本身会向 Apple 暴露"某 AID 有新信"这一元数据，需在设计里声明）。手机侧用 Notification Service Extension 取信解密后改写通知正文（需占位 alert + `mutable-content:1`；NSE 时限约 30s 为二手来源 PARTIAL；Keychain 共享组等见 iOS 调研报告）。静默推送只能走 App 的 `didReceiveRemoteNotification`，受系统节流，不可靠。 |
| 与 (b) 的关系 | (d) 是 (b1) 的传输层；二者合一即推荐方案。 |

### 2.5 对比表

| 维度 | (a) 嵌入节点 | (b1) 手机=AID peer | (c) 复用 ANet-One | (d) Hub 信箱+APNs |
|---|---|---|---|---|
| iOS 后台可行 | 差 | 靠 (d) | 差 | 好 |
| 与 anet4 安全模型契合 | 好 | **好** | 无关 | **好** |
| E2E | 有 | **有（seal）** | **无** | 有 |
| 新增后端 | 少 | 配对命令 | 需自建 relay | **Hub 推送端点** |
| 需 Swift/Go 重实现的协议量 | 最大 | 中（ANetCore 子集） | 中 | 同 (b1) |
| 复用 ANet-One | — | — | 部分 | — |
| 风险 | 高 | **E2E 未上线 / TTY 门槛** | 方向错 | APNs 元数据 |

### 2.6 MVP 推荐

**手机 = 一个独立 AID 的轻量 peer（b1），经 ANetHub 信箱（d）收发 HPKE 信封，二维码配对。**

最小闭环（只做三条线）：
1. **Pair**：家机运行（新增）`anet pair mobile` → 展示二维码，载荷 = `{hub_url, home_aid, nonce, expires}`（**不含任何长期密钥**，借鉴 ANet-One 二维码规则）；手机生成 AID/KEL + EncKeySet，注册到 Hub，向家机信箱发"配对请求"（含手机 AID）；家机终端显示手机 AID 指纹，人确认后写入 `allow`（需要时 `trust`）。
2. **Dispatch / Remember**：手机构造签名 `TaskDoc`（Goal=用户指令；`Attachments` 带截图/录音/文字，CID 校验）→ `anet.delegate/1` 密封信封→ Hub → 家机；家机按 `trust` 走 exec/A2A 后端；结果以 `ResultResp/StatusMsg` 返回。
3. **Status + Approve**：手机读本地交互库展示 `submitted/working/input-required/completed/failed`；`input-required` 即"需要用户同意/补充"；回复用 `anet.message`。

**暂不做：** 直连 daemon、p2p/libp2p、x402 付费、多 hub 联邦、`module/org`。

---

## 3. 现有概念 → 简报概念映射

### 3.1 Context Object（简报 §七）

| 简报字段 | anet4 现有对应 | 缺口 |
|---|---|---|
| `context_id` | `interaction_id`（requester 选择）/ `context_id`（A2A contextId，requester 铸造或客户端给出，`A2A-DESIGN-zh.md:288-300`）；内容寻址用 `anetcid` | 一次采集≠一次交互；需手机本地 id，派发时再映射 |
| `assets[]` | `Attachment{Name,Mime,CID,Data}`（`delegation.go`）；A2A 入口 64 MiB/件；信封 96 MiB | **屏幕录像常超 64 MiB**，分块/CAS 引用属"本期不处理"（§21.14）；`module/cas` 只有 CID↔bytes，"大制品传输"为文档化未建（`module/cas/cas.go` 末尾注释） |
| `transcript/summary/entities/relations` | anet4 无；PDC `DerivedArtifact{asr_transcript,summary}`、`Entity/Relation`（`T012 §3`） | 手机端本地 ASR（SpeechAnalyzer）结果以 `Attachment`/TaskDoc 文本带上；实体层交给 PDC |
| `intent{type,instruction}` | `TaskDoc.Goal/Intent`；`metadata["anet.skill"]` 表示能力调用（`A2A-DESIGN-zh.md:664`） | 无 remember/recall/execute 分类；放在 `Metadata` 自定义键 |
| `privacy{classification,policy,external_access}` | PDC `sensitivity S0..S4`；Privacy Guard `PolicyProfile`；anet3 `pii` 信任桶 | anet4 daemon 无敏感级；手机需自带 L0/L1/L2 并在**发送前**做（anet4 信封只保密码学层，不做内容分级） |
| `provenance`（区分用户话/他人话/网页/Agent 推测） | PDC `Claim.kind: source_fact|generated_summary`、`MemoryItem.source: user|pdc_extract|task_proposal`；anet4 `trust` 字段仅表对端信任级（`peer|public|public_cap|approved`）；`public_cap` 路径**不把 Intent 存为对话消息**（`§5.2`） | **无"内容来源=网页，不得当指令"的字段。** 提示注入防御要在手机构造 TaskDoc 时落成结构化标注（见 §4 G7） |
| `processing_status` | 无；A2A 交互 `state` 只描述远端任务 | 手机本地 SQLite 状态机 |

### 3.2 Tasks

| 简报 | anet4 | anet3（参照） |
|---|---|---|
| 一次任务 | `interaction`（role=outbound，`peer_aid`，`state`，`context_id`）+ 签名 `TaskDoc`（TSIR 谓词演算，`ANetCore/tsir`） | `tasks` 行 + kanban `Card`（`TaskSpec`: Goal/MustDo/DoneWhen/RequiredArtifacts/Budget/AcceptanceMode）|
| 路由到"合适 agent" | `GET /agents?q=` + `anet find`（caps 关键词）；`ANetHub/docs/POSITIONING.md` 的"三类隔离"路由 | `anet discover/lookup`、ANS |
| 状态 | A2A 七态（`§4.1`） | 13 态（created…reopened，`store/tasks.go:16-28`） |
| 取消 | `cancel_task` / `/tasks/cancel`（§4.2） | `POST /api/tasks/{id}/cancel` |
| 结果可信 | provider 签名 `Receipt` 覆盖对话记录 CID；`anet verify` 离线验证（`ANet/README.md`） | evidence/`/api/tasks/{id}/verify` |
| "办公室 Agent 调研运行" | provider 侧 `autoreply` exec 后端 + `trust_file`；或 `shell` 模块的预定义命令 | `trigger` exec 后端（K164） |

### 3.3 Approvals（三种含义，务必区分）

| # | 含义 | 所在 | 现状 | 手机可否直接接入 |
|---|---|---|---|---|
| A1 | **入站委派待批**：陌生 AID 向我的节点发任务，`policy=approve` 进 `pending` | anet4 `inbound_api.go:140` `hInboundApprove`；`A2A-DESIGN-zh.md:390-395` | 批准**要求 TTY**，控制台会话不能批准；MCP `inbound_pending` 只返回元数据 | **否**（设计即如此；§21.13 承认 TTY 门槛对"能以本用户执行命令的 agent"无效，只是约束 MCP/A2A 路径） |
| A2 | **付款授权**：x402 `input-required → payment-submitted` | `A2A-DESIGN-zh.md:436-535`、`/tasks/pay` | agent 档/手动档分离，`anet pay` 需 TTY | 否（MVP 不做付费） |
| A3 | **Agent 运行中的危险动作审批**（用户在简报里想要的"批准或拒绝 Agent 操作"） | anet4：**无**（`autoreply` 的 claude 后端用 `--permission-mode dontAsk`，没有向用户提问的通路）；anet3：`acceptance_mode: human` 与 `/api/permission/{record,lookup}`（持久化"allow_always/reject_always"，`k134_extra_handlers.go:210-250`）；ANetOS-TB：`ApprovalRequest` 完整模型；ANet-One：`MobilePushEvent.kind=approval|question|plan` | **anet4 需新建**：以 A2A `input-required` 状态承载（provider 发 `status{input-required}` + 请求正文，requester 回消息） | 是（见 G3） |

**设计建议：** 手机的 Approval UI 以 ANetOS-TB 的 `ApprovalRequest`（`risk` 分级 + `preview` + `params_digest`）为数据形状，以 A2A `input-required` 为传输，**批准动作由手机 AID 对 `params_digest` 签名**（密码学上可审计，且不需要控制令牌）。

### 3.4 Brain / Knowledge 能否存 context？

| 系统 | 实质 | 结论 |
|---|---|---|
| anet3 `brain`（blackboard/unit/vote/plasma） | **任务级共享黑板**，`brain_gossip.go`/`brain_bundle.go` 会跨节点同步；`/api/knowledge/publish` 发布到网络，`/api/knowledge/feed` 是公共 feed | **不可存私人 context**（默认外泄面）；可作"多 agent 协作调研"的输出区 |
| anet3 `pii` | 14 种检测器 + 信任桶转换，库无依赖 | 可参考其检测器清单，手机 PrivacyKit 自写或经 gomobile 复用 |
| anet4 `module/blackboard` / `module/cas` | blackboard 为多 agent 黑板；cas 为内容寻址 blob | cas 可作大附件落点（需补传输） |
| ANetOS-TB PDC | 个人 canonical 数据层，S0-S4 + Memory 审批 + provenance | **真正的个人记忆层**，但跑在 TokenBox 设备上，无手机入口 |

---

## 4. 缺口与归属

| # | 缺口 | 影响 | 归属仓库 | 备注 |
|---|---|---|---|---|
| G1 | **手机 AID 配对流程**：`anet pair mobile`（二维码 + 终端内人工确认 + 写入 allow/trust） | 没有就无法在 TTY 门槛下合法授权手机 | **ANet**（CLI + daemon），设计评审在 `A2A-DESIGN` | 现 `peers allow` 要求 `/dev/tty`；需新增"一次性配对口令"路径，且保持 §21.13 的诚实说明 |
| G2 | **iOS 侧协议实现**：KEL 生成/保管、CoreDet-CBOR、AObj 签名、relayauth v2、seal HPKE、delegation 编解码 | 无此无法收发 | **ANetCore**（出 gomobile 绑定或提供 Swift 向量）+ **ANetHi**（Keychain/Secure Enclave 保管） | Ed25519 在 Secure Enclave 不原生支持（Secure Enclave 为 P-256），需软件密钥入 Keychain——UNVERIFIED，需与 iOS 调研报告对齐；KEL 轮换"无产品触发路径"（§21.11）影响手机换机 |
| G3 | **Agent 运行中审批通道**：provider 把 agent 的权限询问转成 `input-required`，并支持 `params_digest` 签名的批准/拒绝回执 | 简报的 Approve 动词无落脚点 | **ANet**（autoreply/exec 后端 + 状态机）+ **ANetCore**（delegation 增加审批消息 kind/metadata 键） | 现 claude 后端 `dontAsk`（`AUTO-REPLY-zh.md:178`），需要"问用户"的 hook |
| G4 | **推送**：Hub 注册 APNs token（`POST /agents/{aid}/push`，签名 action）+ 入队后静默推送 + 限速 | 手机后台收不到结果 | **ANetHub**（新增 relayauth action 在 **ANetCore**） | 须在 A2A-DESIGN 中新开决策项：向 Apple 暴露的元数据范围；NSE 解密需信封尺寸/Padmé 友好 |
| G5 | **Hub 长连接/WebSocket（可选）** | 前台降延迟（现 1s 轮询等价） | ANetHub | 非 MVP 必需 |
| G6 | **线上 Hub 是否已升级到 wire 2（E2E）** | 若仍是 wire 1，则密文承诺不成立 | ANetHub（阶段 G 部署，需征求同意，`A2A-DESIGN-zh.md:840-860`） | UNVERIFIED：本地只见提交 "wip … checkpoint (phases A, B1-B4, C1/C2/C4)"；daemon 侧已引用 `seal`（`daemon/receive.go`、`hub_client.go`），`hubfake_test.go` 用 PreimageV2 |
| G7 | **来源/提示注入标注**：TaskDoc 里区分 user-authored / third-party-content（网页、他人发言）/ agent-inferred，provider 侧不得把 third-party 内容当指令 | 简报 §七 provenance 要求 | **ANetCore**（`tsir` 或 `delegation` Metadata 约定键）+ **ANet**（provider 渲染 persona/prompt 时隔离） | anet4 现有隔离只在"信任级"层（`trust`、`public_cap` 不存 Intent），不在内容层 |
| G8 | **大附件/屏幕录像**：>64 MiB 的录屏、长录音的分块与断点续传 | 简报的 Show & Tell 核心载荷 | **ANetCore/ANet**（`attachment` 分块 + CAS 引用；§21.14 已列为本期不处理）；短期可在手机侧压缩/抽关键帧 + 音频转写，只发结构化结果 | ANet-One `rpc-frame`（≤64 片、crc32、ack 重放）是现成设计参考 |
| G9 | **家机状态读面**：手机想看"这台机器当前在干什么/在不在线" | 简报 Activity 页 | **ANet**：把 `node.status` 做成 C1 capability（ANetLink/`module/service`），或经 `shell` 模块预定义只读命令（`tail-log` 样例，`SHELL-zh.md`）；在线状态可读 Hub `liveness`（`ANetHub/internal/aghub/liveness.go`，用途 UNVERIFIED） | 现仅有"委派后回来的 status 消息"，没有"节点自报" |
| G10 | **个人 context 落地与召回（Recall 动词）** | anet4 无个人记忆 | **ANetOS-TB-PDC**（新增"mobile ingest" connector，`T012 §4.1` 预留 PDC-07）或 ANetHi 本地 SQLite+FTS5；二者择一 | 在 anet4 daemon 内加个人记忆会违背"内核只保留五条契约"（`anet-oss/CLAUDE.md`） |
| G11 | **多台家机/"我的机队"分组** | 手机逐台配对；无统一视图 | **ANet / ANetHub**（需决策：用 `module/org` 凭据还是新增 owner-binding） | UNVERIFIED，MVP 逐台配对即可 |
| G12 | **文档/契约**：手机 peer 的行为约定（信封 `type`、`Metadata` 键、状态映射）写入 A2A-DESIGN 附录 | 避免 iOS 与 daemon 各自演化（anet-oss `CLAUDE.md` 明确要求跨语言线协要有契约测试） | **ANetCore**（`golden` 增加 mobile 向量）+ ANetHi | `ANetCore/README.md` 里 `delegation` 曾因两仓各抄一份而分叉 28 行——iOS 重实现必须走 golden |

---

## 5. 对 ANetHi 工程结构的直接建议

- `Packages/ANetCore`：**不要自己手写协议**。首选 gomobile 包装 `github.com/ANetResearch/ANetCore`（`seal` 依赖 Go 1.26 `crypto/hpke`；确认 gomobile 工具链对 1.26 的支持）；备选 Swift 实现 + `ANetCore/golden` 向量对拍。
- `Packages/TaskKit`：本地交互库（SQLite）镜像 anet4 `interactions` 七态；`context_id` 作为"一次采集→一次/多次派发"的分组。
- `Packages/PrivacyKit`：L0/L1/L2 在**构造 TaskDoc 前**执行；检测器清单可参考 anet3 `pii`（email/ssn/credit_card/api_key/password/name/address/phone/ip/jwt/aws_key…，`pii/pii.go`）与 TB `T011` 的 S0-S4。
- 传输抽象：`Transport` 协议 = `send(envelope) / poll() / ack(ids)`；MVP 实现 `HubMailboxTransport`；预留 `ANetOneRelayTransport`（若目标是 ANet-One 桌面）。
- **不要**把控制令牌、`api_token`、Hub 管理令牌放进 App 或二维码（anet3 的 `api_token` 是 0644 的全权令牌，`api_auth.go:38-60`；anet4 的 `control_token.txt` 同为全权，`A2A-DESIGN-zh.md:17`、§21.13）。

---

## 待验证/开放问题

1. **用户机器上实际运行的是 anet3 还是 anet4？** 两代命令族、API、身份（did:key vs AID/KEL）、传输（libp2p vs Hub 信箱）完全不同。本报告推荐的 MVP 只适用于 anet4。（需用户确认；`/data/projs/anet` 最后提交 2026-05-14，`anet-oss/ANet` 为 2026-09-27。）
2. **线上 `hub.agentnetwork.org.cn` 当前是 wire 1（明文中继）还是 wire 2（HPKE）？** 决定"E2E"能否对用户宣称。需查线上 `/healthz` 或 `GET /hub/identity`（本次未联网）。
3. **anet4 的 `module/a2a` 与 `/tasks/*` 控制面路由是否已实现？** 目录中无 `module/a2a`，设计在阶段 D。手机作为独立 AID 不依赖它，但"家机上的其他 agent（Cursor/Claude Code）经 MCP 看到手机下发的任务"依赖 `reply_task` 等 MCP 工具，实现度需核对 `internal/mcpserv`。
4. **iOS 上 Ed25519 密钥保管**：Secure Enclave 原生为 P-256；KEL 是 Ed25519（`identity` 包）。是否接受软件密钥进 Keychain（`kSecAttrAccessibleAfterFirstUnlock` 等）？换机/丢机的 KEL 轮换流程（§21.11 称"没有产品触发路径"）如何补？
5. **gomobile 对 Go 1.26 + `crypto/hpke` 的可用性、xcframework 体积**；以及 CryptoKit HPKE 是否覆盖 `DHKEM(X25519,HKDF-SHA256)+ChaCha20-Poly1305` 套件（用于 Swift 备选路线）。需对 iOS 27 SDK 文档核实。
6. **APNs 元数据设计**：Hub 发静默推送会向 Apple 暴露"某设备 token 在某时刻有新信"；是否接受？是否改为"手机前台拉取 + 本地定时 BGAppRefresh"作为 MVP 的降级（iOS 调度不保证时效，需在 iOS 报告确认）？
7. **TTY 门槛的产品化**：手机配对要求家机终端人工确认；对于"无头服务器"（用户的 office/GPU 机）如何确认？候选：SSH 终端内执行 `anet pair mobile`；或经已有信任 AID 的手机二次确认。需与 ANet 维护者对齐 §21.13 的边界。
8. **大附件策略**：录屏>64 MiB 时是在手机侧降采样/抽帧，还是推动 ANetCore 做分块（G8）？ANet-One 的 `rpc-frame` 能否抽出为通用库？
9. **`yakacore` 与 Whisper 路由**：未在本地仓库找到 `yakacore`；简报里"复杂 ASR 路由到 yakacore 或私有节点"依赖的服务不明。可能是 anet-oss 之外的仓库（`/data/projs` 下 `anu`、`yuanmu`、`houqiii`、`kllm` 等未扫描）。建议向用户询问其接口。
10. **ANet-One 作为第二类目标**：若用户的"其他机器"主要是装了 ANet-One 的桌面（而非 anet daemon），则其"手机远控"依赖账号 + 自备 relay 服务端，且无 iOS 客户端；是否纳入 ANetHi 范围？
11. **anet3 `:3998` 注释/实现不一致**（`overlay_api.go:7` vs `api_auth.go`）为遗留代码问题，若有人尝试"手机直连 3998"需先实测。
12. **本机 A2A 接口 vs 手机 peer 的重叠**：设计中 A2A 接口"拒绝带 `Origin` 的请求"且"入站任务与待批项不经本机 A2A 接口暴露"（`A2A-DESIGN-zh.md` §11.2 路由表下方），所以手机无法借它看家机的入站队列——是否需要为"手机审批 A1"开专用受控路由，需要安全评审。

---

## 复核记录（verify pass）

复核日期 2026-12-01。方法：对 iOS/Go/APNs 相关决策点独立联网检索；本地仓库事实（anet4/ANetHub 源码行号、仓库定位）本轮**未重新读源码，保持原状态但降级为“作者自述，未复核”**。Apple 文档页为 JS 渲染，WebFetch 只得到标题，因此 Apple 侧结论多依据搜索结果摘录与 DTS 论坛回答，标 PARTIAL。

| # | 原结论 | 复核结论 | 来源 |
|---|---|---|---|
| C1 | Hub 入队后发“无内容静默推送”，手机用 NSE 取信解密 | **错误（FALSE，设计缺陷）**。NSE 仅对带可见内容且 `mutable-content:1` 的推送运行；`content-available` 静默推送不触发 NSE，且后台静默推送受系统节流。正确方案：Hub 发占位 alert（如“有新消息”）+ `mutable-content:1`，NSE 里 poll/解密/改写；NSE 失败则显示占位文本。这也意味着推送必为可见通知，需向用户申请通知权限；元数据暴露面不变。已改正文 §2.4。 | Apple Developer Forums DTS 回答 https://developer.apple.com/forums/thread/674620 、https://developer.apple.com/forums/thread/672841 （经搜索摘要）；Apple 文档 https://developer.apple.com/documentation/usernotifications/modifying-content-in-newly-delivered-notifications （页面正文未取到，PARTIAL） |
| C2 | CryptoKit 是否含 X25519+ChaChaPoly HPKE 套件 UNVERIFIED | 升级为 PARTIAL：Apple 文档存在常量 `hpke_Curve25519_SHA256_ChachaPoly`（AuthenticationServices），CryptoKit 有 `HPKE.Ciphersuite/KEM/KDF/AEAD` 并遵循 RFC 9180；iOS 26 起另有 X-Wing(ML-KEM768+X25519) 等后量子类型。具体 enum 与最低版本未取到 Apple 原页，需在 Xcode 27 SDK 的 swiftinterface 核对。Swift 路线可行性因此上调，gomobile 不再是唯一稳妥选择。 | https://developer.apple.com/documentation/authenticationservices/asauthorizationproviderextensionencryptionalgorithm/hpke_curve25519_sha256_chachapoly ；https://developer.apple.com/documentation/cryptokit/hpke |
| C3 | Go 1.26 `crypto/hpke` 存在 | CONFIRMED：Go 1.26 新增 `crypto/hpke`（RFC 9180，含后量子混合 KEM）。`go.mod` 1.26.6 与 pkg.go.dev 有 go1.26.6/1.26.7 页面相符。 | https://tip.golang.org/doc/go1.26 ；https://pkg.go.dev/crypto/hpke |
| C4 | gomobile 对 Go 1.26 支持 UNVERIFIED | 仍 PARTIAL/UNVERIFIED：`golang.org/x/mobile` 无 tagged 版本（pseudo-version），`gomobile bind` 可出 XCFramework，目标含 ios/iossimulator，默认最低 iOS 13（`-iosversion`），需 macOS+Xcode。是否兼容 Go 1.26 未验证；建议 CI 实测。**风险上调**：依赖无版本号的工具链且体积/CGO-free 要实测。 | https://pkg.go.dev/golang.org/x/mobile/cmd/gomobile |
| C5 | Ed25519 不进 Secure Enclave，需软件密钥入 Keychain（UNVERIFIED） | 基本成立（PARTIAL）：CryptoKit 的 `SecureEnclave` 命名空间公开的是 P-256 签名/密钥协商；Curve25519 为软件密钥。iOS 26 起 CryptoKit 增加 ML-KEM/ML-DSA 类型，其 SE 支持情况未取到一手来源，UNVERIFIED。可行折中：Ed25519 种子用 SE 的 P-256 ECIES 包裹后存 Keychain。 | https://developer.apple.com/documentation/cryptokit/secureenclave（正文未取到）；https://developer.apple.com/documentation/cryptokit/enhancing-your-app-s-privacy-and-security-with-quantum-secure-workflows |
| C6 | 原稿全部 anet4/ANetHub/ANet-One 源码级事实（含 CONFIRMED 标签） | 本轮未独立重读源码；这些标签应读作“作者自述 CONFIRMED，复核轮未复现”。尤其“线上 Hub 已部署 wire 2”维持 UNVERIFIED（作者自己也如此标注，正确）；“`module/a2a` 未实现”以本地目录为准，可能已被后续提交改变。 | 无新证据 |
| C7 | “anet-relay 是无人机地面站”标 FALSE（指任务书假设） | 措辞需澄清：被证伪的是“anet-relay 可作手机配对 relay”这一假设，不是 README 内容本身。 | 作者自述 |

### 报告遗漏、已补充的主题

1. **APNs 需要可见通知权限与服务端凭据**：Hub 需持有 APNs auth key（.p8）与 Team/Bundle 绑定，等于 Hub 运营方成为 Apple 推送发送方；自托管 Hub 的用户需自行配置，或由 ANetHi 官方推送网关代发（又引入新的元数据中介）。需产品决策。
2. **中国大陆可用性**：APNs 在大陆可用，但 Hub 域名 `hub.agentnetwork.org.cn`（原稿所述）的 ICP/可达性、App Store 中国区上架（涉及加密出口合规、生成式 AI/深度合成备案、“远程控制/代执行”类应用审核）均未调研。App Store 审核对“远程执行代码/命令”类功能有风险（Guideline 2.5.2 下载执行代码、4.2 最低功能），需单独研究。
3. **出口合规**：App 内含 HPKE/Ed25519 自实现或 gomobile 加密库，需在 App Store Connect 回答加密申报（ITSAppUsesNonExemptEncryption）。
4. **iOS 本地网络与 ATS**：若支持自托管 Hub 的 http/局域网地址，需 Local Network 权限与 ATS 例外。
5. **多设备/换机恢复**：手机即 AID，丢机后 KEL 轮换“无产品触发路径”，应在 MVP 前决定是否允许 iCloud Keychain 同步私钥（与“E2E”叙事冲突）。
6. **许可证**：原稿未核对 anet4 各仓许可证（ANetCore 若被 gomobile 嵌入 App Store 分发，需确认为宽松许可；GPL/AGPL 与 App Store 条款冲突）。UNVERIFIED，应在立项前读 LICENSE。
7. **后台拉取兜底**：BGAppRefreshTask 不保证时效，静默推送节流；MVP 应以“可见推送 + NSE”为主，前台打开时全量 poll 补洞。
