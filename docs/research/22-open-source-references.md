# 22 · 竞品 3：可复用的开源 iOS 工程参考

调研日期：2026-12-01。方法：GitHub REST API（stars / pushed_at / license 为当日实测）+ README / 源码目录 raw 读取 + WebFetch/WebSearch。状态标记：CONFIRMED（一手源已见）/ PARTIAL / UNVERIFIED / FALSE。
未做：未克隆/编译任何仓库，未审计代码质量，只看目录与 README。后半段 GitHub API 被限流，部分仓库只有 WebFetch 的页面级信息（标 PARTIAL）。

---

## TL;DR

1. **最值得精读的两个：`slopus/happy` 的 `packages/happy-ios`（MIT）和 `openclaw/openclaw` 的 `apps/ios`（MIT）。** 两者都是活跃的“手机 = 本人 agent 网络的终端”，与 ANetHi 定位最近。
   - happy-ios：纯 Swift + UIKit + GRDB，**SwiftPM + xtool，可在 Linux 上 `swift test` / `xtool dev build`**，E2E 加密（AES-256-GCM / NaCl 回退），协议文档齐全。对“没有 Mac 也要开发”的约束极有参考价值。
   - OpenClaw iOS：Gateway 配对（`role: node`）、Share Extension、ActivityWidget、WatchApp、Push relay、exec 审批弹窗，正好覆盖我们的 Execute / Approve 动词。
2. **vox.md（`CodyBontecou/vox.md`）确实存在，但许可证是 AGPL-3.0，只能“读设计、不能搬代码”**（除非 ANetHi 也 AGPL 开源）。它是采集侧最全的开源参照：Share Extension、Control、Live Activity、Action Button、Watch、Apple Speech / Whisper / Parakeet 本地 ASR、App Group 共享存储、失败重试 + 幂等 tombstone。仅 10 stars，但当天仍在提交。
3. **许可证分层（决定能不能抄）**：
   - 可直接依赖/改造：happy（MIT）、OpenClaw（MIT）、WhisperKit/argmax-oss-swift（MIT）、whisper.cpp（MIT）、sherpa-onnx（Apache-2.0）、FluidAudio（Apache-2.0）、GRDB（MIT）、HaishinKit（BSD-3）、Omnara（Apache-2.0，但已转型）。
   - 只能看思路：vox.md、Immich（AGPL-3.0）、Signal-iOS（AGPL-3.0）、Element X iOS（AGPL-3.0 / 商业双许可）、Bitwarden iOS（GPL-3.0）、IceCubesApp（AGPL）。
   - 许可证不明/不要碰：Telegram-iOS（GitHub 未识别出许可证；happy 的 AGENTS.md 说它是“获得个人许可后才改写”，说明不能当作可自由复用）。
4. **没有找到**“一个开源项目同时覆盖截屏自动化 / ReplayKit 广播 / LockedCameraCapture”。ReplayKit Broadcast Upload Extension 只有各 RTC 厂商 SDK 的示例（Twilio、100ms、Cloudflare、Dolby），没有通用的独立样例。OpenClaw 的 `ScreenRecordService` 用的是**应用内 `RPScreenRecorder.startCapture`**（需前台），不是 Broadcast Extension。
5. **Immich mobile（本地 ref）对 ANetHi 的价值有限**：它是 Flutter + Drift + 自写原生 URLSession / BGTask 桥，iOS Share Extension 实际只是 `share_handler` 插件的薄壳（`ShareViewController.swift` 仅 2 行）。可参考的是**后台上传的原生部分与 BGTask 标识符、PhotoKit 同步与哈希**，其余别抄（AGPL）。
6. **简报里的相关声明**：“vox.md 是开源 iOS 采集参考，需查许可证”——存在、开源，但 AGPL；“Omnara / happy / OpenClaw 是远程 agent 终端”——happy、OpenClaw 属实；**Omnara 已转型**为“开源 managed agent 平台”（API / SDK），README 不再以手机端 Claude Code 控制为卖点（PARTIAL，仅读了 README）。

---

## 1. 总表

| 项目 | URL | Stars | 最近 push | License | 栈 | 对 ANetHi 的价值 |
|---|---|---|---|---|---|---|
| happy / happy-ios | https://github.com/slopus/happy | 24.9k | 2026-12-01 | MIT | Swift 6.2 + UIKit + GRDB，xtool，XcodeGen | 极高：手机端 agent 终端 + E2E + Linux 构建 |
| OpenClaw iOS | https://github.com/openclaw/openclaw/tree/main/apps/ios | 395k（整个 monorepo） | 2026-12-01 | MIT | Swift（SwiftUI），XcodeGen，Fastlane | 极高：Gateway 配对、Share、Live Activity、Watch、审批 |
| vox.md（Voxboard） | https://github.com/CodyBontecou/vox.md | 10 | 2026-12-01 | **AGPL-3.0** | Swift + whisper.xcframework + Rust core + Worker | 高（只读）：采集全家桶 |
| WhisperKit（现 argmax-oss-swift） | https://github.com/argmaxinc/argmax-oss-swift | 6.5k | 2026-10-27 | MIT | Swift / CoreML，iOS 16+（Package.swift） | 高：端侧 ASR 首选 |
| FluidAudio | https://github.com/FluidInference/FluidAudio | 3.3k | 2026-12-01 | Apache-2.0 | Swift / CoreML：ASR（Parakeet）、VAD、diarization、TTS | 高：Parakeet / VAD / 说话人 |
| whisper.cpp | https://github.com/ggml-org/whisper.cpp | 55.7k | 2026-12-01 | MIT | C++；`examples/whisper.swiftui`、`whisper.objc` | 中：备选，vox.md 也用它 |
| sherpa-onnx | https://github.com/k2-fsa/sherpa-onnx | 16.4k | 2026-12-01 | Apache-2.0 | C++ / onnxruntime；`ios-swiftui` 等；仅 iOS arm64 | 中：中文/多语种流式 ASR、VAD、TTS |
| GRDB.swift | https://github.com/groue/GRDB.swift | 8.8k | 2026-12-01 | MIT | Swift / SQLite，含 FTS5 支持 | 高：存储层 |
| Immich mobile | 本地 `/data/projs/anet-oss/anet/ANetNAS/Refs/immich/mobile`（上游 https://github.com/immich-app/immich） | 120.6k | 2026-12-01（本地 ref 提交 2026-08-15） | **AGPL-3.0** | Flutter + Drift + 原生 Swift | 低-中：后台上传 / PhotoKit 思路 |
| Omnara | https://github.com/omnara-ai/omnara | 3.5k | 2026-12-01 | Apache-2.0 | 全栈 TS/Python 平台 | 低：已转型 |
| Bitwarden iOS | https://github.com/bitwarden/ios | 748 | 2026-12-01 | GPL-3.0 | Swift，XcodeGen 多 yml，多 extension | 中（只读）：扩展 + 共享模块的工程拆分 |
| Signal-iOS | https://github.com/signalapp/Signal-iOS | 12.4k | 2026-11-25 | **AGPL-3.0** | Swift | 低-中（只读）：Share ext / NSE / 加密存储 |
| Element X iOS | https://github.com/element-hq/element-x-ios | 975（WebFetch） | 未取到 | AGPL-3.0 + 商业双许可 | Swift + matrix-rust-sdk | 低（只读）：Rust SDK 的 Swift 封装 + Share/NSE |
| HaishinKit.swift | https://github.com/HaishinKit/HaishinKit.swift | 3.1k | 2026-12-01 | BSD-3 | Swift，含 ReplayKit 广播/推流 | 低-中：ReplayKit 采集样板 |
| Telegram-iOS | https://github.com/TelegramMessenger/Telegram-iOS | 9.5k | 2026-11-06 | 无识别许可证 | Swift/ObjC/Texture | 不要碰 |
| VibeTunnel | https://github.com/amantus-ai/vibetunnel | 4.7k（WebFetch） | 未取到 | MIT | macOS app + Web；`ios/` 目录“WIP，不建议生产” | 低 |
| Memos | https://github.com/usememos/memos | 64.8k | 2026-12-01 | MIT | Go + TS 服务端；无官方 iOS 原生端 | 低：作为“个人时间线捕获”的产品形态参考 |

各项均 CONFIRMED（API 数据），除标注“WebFetch”/“未取到”者为 PARTIAL。

---

## 2. 逐项分析

### 2.1 vox.md（CodyBontecou/vox.md，产品名 Voxboard / Vox.md）—— 简报点名

- **存在性：CONFIRMED。** 描述：“Open source, privacy-first iOS capture app for sending voice notes, scans, photos, and Markdown into Obsidian”。App Store 有上架（README 链接 apps.apple.com/us/app/voxboard/id6758967337）。仓库 10 stars，2026-12-01 当天有多笔提交（多为依赖更新）。
- **许可证：AGPL-3.0（LICENSE 全文已读，CONTRIBUTING 明确贡献者同意 AGPL）。** 结论：不可拷贝进闭源/非 AGPL 的 ANetHi；只能读文档与设计思路。
- **实现内容（来自 README，未审代码）：**
  - Targets：`Voxboard`（主 app）、`Voxboard Keyboard`（自定义键盘做语音输入）、`Voxboard Share Extension`、`Voxboard Widget`（含 Control / Live Activity）、`Voxboard Watch` + `Watch Widget` + `Watch Shared`、`Voxboard Mac`、`Packages/{VoxboardShared, contracts, vox-core-rust}`、`whisper.xcframework`、`worker`（Cloudflare Worker，用于分析/onboarding）。
  - ASR：iOS 26+ 默认 Apple `SpeechAnalyzer`/`SpeechTranscriber`；可选 Whisper（whisper.cpp）与 Parakeet（FluidAudio/CoreML）。**CONFIRMED（README）**。
  - App Group 共享容器存 Transcript History；“跨进程写入协调，避免 app 与扩展互相覆盖”。
  - **失败安全**：草稿、附件、待投递先本地落盘；投递完成后把请求替换成“只有 ID+时间戳的幂等 tombstone”；失败可重试而不重复。这正对应简报的“离线采集成功率 ≥99%”设计。
  - **Action Button / 后台录音**：iOS 26+，Open When Run 关闭时走后台执行，**必须有一个 Live Activity**（显示时长 + Stop）；README 明确写“直接 picker 暴露、冷/热、锁屏/解锁行为仍需真机验证”，且 `docs/action-button-recording.md` 是一份集成阻塞清单——**这是极有价值的“前人踩坑记录”**。
  - 提到 **iOS 27 beta 真机**上用“编译期无音频探针”观察到 Stop 解码正确、iOS 26.5 模拟器上把 Stop 解码成 Start；README 同时写明“实际录音、前台交接、兼容性仍未验证，勿依赖 Stop”。**仅为作者自述（PARTIAL），不能据此认定 iOS 27 行为变化**，也不是 Apple 文档。
  - iOS 27 的 Apple Intelligence 图片 alt text（`docs/ios-27-on-device-intelligence-plan.md`）。
  - 隐私姿态：历史只存粗粒度元数据；单次位置、不连续追踪。
- **可复用：** 不复用代码；复用 **文档与测试矩阵**（Action Button / 后台录音 QA 矩阵、tombstone 幂等模型、Capture Preset 概念）。可读其 `docs/` 获取 iOS 27 实测结论。
- **风险：** AGPL 污染；README 显示 Apple 版已转硬付费墙（$2.99/周、$29.99/年、$79.99 买断，作者自述 2026-11-26 核对），可作订阅定价参考；项目极小（10 stars），单人维护；仓库含大量营销/store 资产与 agent 配置文件（`.claude`、`.codex`、`.argent` 等），代码可读性待查（UNVERIFIED）。

### 2.2 happy（slopus/happy）及 happy-ios —— 简报点名（“happy (slopus/happy?)”）

- **存在性/许可：CONFIRMED。** MIT，24.9k stars，2026-12-01 活跃。描述：“Orchestrate Claude, Codex and Grok in one app…”。
- **架构（CONFIRMED，读 README/AGENTS.md/Package.swift）：**
  - monorepo：`happy-cli`、`happy-server`（+ rust / self-host 版）、`happy-wire`（Zod 协议）、`happy-push-server`、`happy-ios`（原生）、`happy-android`。**React Native 版已被删除，改为原生 Swift 重写**（AGENTS.md：“The React Native app has been removed”）；iOS 要求 iOS 26 / Swift 6.2。
  - **happy-ios 规则很强硬**：UIKit only（不用 SwiftUI / Core Data / SwiftData / CloudKit），SQLite 经 GRDB，SwiftPM 唯一依赖管理，XcodeGen 生成工程（不提交 `.xcodeproj`），**“在非 Mac 机器上用 `xtool` 与 `swift` 构建测试”**，布局是纯 Swift 函数、Linux 可测帧。同步永不在主线程，有主线程预算（单次 ≤1ms）并用 Linux benchmark 守护。
  - 命令：`swift test --build-system native`（Linux/macOS：crypto、wire、store、sync、layout）；`xtool dev build`（Linux，需 `xtool sdk`）；macOS 用 `xcodegen && open Happy.xcodeproj`。→ **直接回答我们“Linux 能不能开发”问题的一个活样本**（与 01/02 号报告交叉验证）。
  - Package 拆分：`HappyCrypto / HappyWire / HappyStore / HappyCore / HappyLayout / HappyUI / HappyGuest…`，非 UIKit 代码用 `#if canImport(UIKit)` 隔离，使其能在 Linux 编译。
  - **E2E 加密**（`docs/encryption.md`）：服务端对内容“blind”；两种变体——legacy NaCl（XSalsa20-Poly1305，32B 共享密钥）与 DataKey（AES-256-GCM，按 session/machine 的 key）；Linux 用 `swift-crypto` 顶替 CryptoKit。
  - 协议文档：`protocol.md`（WebSocket、序号、并发）、`session-protocol.md`、`realtime-sync-and-rpc.md`、`permission-resolution.md`（审批/权限模式）、`api.md`、`cli-architecture.md`（daemon）。
- **可复用（MIT，可直接参考/移植）：** 工程骨架（SwiftPM + xtool + XcodeGen + 纯 Swift 布局测试）；GRDB 观察式 store 与“同步不上主线程”规则；离线/断线 catch-up 的批处理；E2E 加密格式；权限/审批的状态模型；push server 设计。
- **风险：**
  - 规则 7：它改写了 Telegram-iOS 的代码（“获得作者个人许可”），**该部分代码可能不能随 MIT 再分发**——复用时避开 `HappyUI` 里相关的文本布局/气泡动画部分。
  - 风格偏激进（UIKit-only、手写 frame 布局），与我们用 SwiftUI + App Intents / WidgetKit 的方向不同；扩展（Share / Controls / Intents）**不是它的重点**（App 目录里只看到 AppClip、TestHost，未见 Share extension；UNVERIFIED，未递归扫描）。
  - 绑定 happy 自己的 relay 服务器；与 ANet 的 P2P 身份模型不同，需自行映射。

### 2.3 OpenClaw iOS（openclaw/openclaw/apps/ios）—— 简报点名

- **开源：CONFIRMED。** MIT，monorepo 395k stars，`apps/ios` 2026-12-01 仍有提交（“fix(ios): …”）。README：“officially released iPhone app. It connects to an OpenClaw Gateway as a `role: node` for chat, voice, approvals, sharing, and device-aware automation”，App Store 分发，Xcode 27.1+。
- **目录（CONFIRMED）：** `Sources/{Gateway, Voice, Screen, LiveActivity, Push, Calendar, Contacts, Health, Location, Motion, Camera, Reminders, Permissions, Node, Services…}`、`ShareExtension/`、`ActivityWidget/`、`WatchApp/`、`ThirdParty/`、`project.yml`（XcodeGen）、`fastlane/`、`StartLiveVoiceIntent.swift`、`APP-REVIEW-NOTES-APPLE.md`（**过审说明，值得读**）。
- **与 ANetHi 相关的点：**
  - `Gateway/`：发现（Bonjour）、TLS 指纹 trust prompt、设备配对、Cloudflare Access 登录、连接健康监控、`ExecApprovalPromptDialog`（审批 UI）——对应 ANet 配对 + Approve。
  - `ShareExtension/`：扩展内抽取内容（`ShareContentExtractor`）→ 草稿合成 → 直接发给 Gateway，附件在扩展内编码为 base64 再发；**未见本地持久化队列**（PARTIAL：只读了 ShareViewController 前 60 行与文件列表），所以“断网先存后传”需自建。
  - `Screen/ScreenRecordService.swift`：用 **`RPScreenRecorder.shared().startCapture`**（应用内录屏，有 AVAssetWriter），不是 Broadcast Upload Extension → **只在 app 前台可用**，印证简报“需系统授权、不能无提示后台录屏”。
  - `Voice/`：`VoiceWakeManager`、增量语音缓冲、`TalkModeManager`（含 WebRTC/relay 实时对话）；`StartLiveVoiceIntent` 是 App Intent 入口。
  - `LiveActivity/`：`LiveActivityManager` + presentation arbiter（多活动仲裁）。
  - `Services/WatchConnectivityTransport` 与 `WatchApp/`：手机↔Watch 传输。
  - README 的 “Some node commands require foreground access because of iOS platform limits” 是对“手机当节点”能力边界的官方自述。
- **可复用（MIT）：** Gateway 配对/信任/审批 UI 的结构、ShareExtension 草稿合成、Live Activity 仲裁、Watch 传输、APP-REVIEW-NOTES、XcodeGen+Fastlane 配置。
- **风险：** 代码量大、耦合 OpenClawKit / OpenClawProtocol（在 monorepo 其他位置）；构建需要 Xcode 27.1+、pnpm、Rust Watch 工具链，**不能在 Linux 构建**；产品与 ANet 语义不同（Gateway 为中心 vs P2P）；由于“openclaw”改名/迁移痕迹（README 提及 pre-rename），API 稳定性一般。

### 2.4 Omnara —— 简报点名

- 原 `OmnaraAI/omnara` 现 404；新地址 **`omnara-ai/omnara`**，Apache-2.0，3.5k stars，2026-12-01 活跃。
- README 现定位：“The open-source managed agent platform… self-hostable alternative to Claude Managed Agents and OpenAI's Agents API”，主线是 API / SDK / machine pool，不再是“手机上控制 Claude Code”（CONFIRMED 于 README 首屏；是否保留 iOS 客户端未查，UNVERIFIED）。
- 价值：仅作“agent 平台 API 形态”参考（Apache-2.0 可借鉴）；对手机端工程帮助小。

### 2.5 其它“移动端 AI agent 客户端”（WebSearch 汇总，PARTIAL）

仅来自搜索摘要，未逐个核实 stars / 活跃度，**使用前必须复查许可证**：

| 项目 | 说明（搜索摘要） | 许可证（摘要） | 备注 |
|---|---|---|---|
| CodeLight（MioMioOS/CodeLight） | SwiftUI 原生，Claude Code + cmux | CC BY-NC 4.0 | 非商用，不可复用 |
| MobileCode（skelpo/mobilecode） | Swift iOS 客户端 + 自托管 API；已归档（作者称 Anthropic 于 2026-02-25 推出 Remote Control） | 未核实 | 归档 |
| CodeAgents Mobile（eugenepyvovarov） | SSH 连接 Claude Code | Apache-2.0 | 2025-11 后无更新 |
| Tailscode（guitaripod） | UIKit，opencode/Claude Code bridge | GPL-3.0 | 只读 |
| Codync | Rust host + Swift 客户端 | Apache-2.0 | 待核实 |
| Agmente（rebornix） | Swift，ACP / Codex app-server | 未核实 | 可看 ACP 接入 |
| iCode（obekt） | 手机 Safari web 终端 | MIT | 非原生 |
| VibeTunnel（amantus-ai） | 浏览器当终端；`ios/` WIP | MIT | 不建议生产 |

### 2.6 端侧 ASR

| 方案 | 要点 | 许可/活跃 | 适配建议 |
|---|---|---|---|
| **Apple SpeechAnalyzer（系统）** | vox.md 在 iOS 26+ 默认使用；零模型体积，系统管理资产（CONFIRMED 于 vox.md README；Apple 文档见 11 号报告） | 系统 | P0 默认 |
| **WhisperKit / argmax-oss-swift** | 现为合集：WhisperKit + SpeakerKit（pyannote 说话人）+ TTSKit；`Package.swift` 平台 iOS 16+/macOS 13+；Pro SDK 才有实时说话人、Android | MIT，6.5k，2026-10-27 | 备选高精度；注意仓库已改名（旧 URL 301） |
| **FluidAudio** | CoreML：Parakeet ASR、VAD、diarization、TTS；vox.md 用其跑 Parakeet | Apache-2.0，3.3k，当日活跃 | 流式/低功耗首选，ANE 友好 |
| **whisper.cpp** | `examples/whisper.swiftui`、`whisper.objc`（目录已确认）；vox.md 内置 `whisper.xcframework` | MIT，55.7k | 兜底；与 CoreML encoder 需另配 |
| **sherpa-onnx** | `ios-swiftui`、`ios-swift` 示例 + `build-ios*.sh`；平台表仅 iOS arm64；使用者含 MentraOS、BreezeApp 等；GitHub 页面 Releases 区显示为空（UNVERIFIED，页面渲染所致，应以 tag 为准） | Apache-2.0，16.4k | 中文 / 多语种与流式需求时考虑 |

结论：**先用系统 SpeechAnalyzer，WhisperKit 或 FluidAudio（Parakeet）做可下载增强**，与 vox.md 的“Automatic + 可选模型下载”策略一致。

### 2.7 存储 / 同步 / 队列

- **GRDB.swift**（MIT，8.8k，当日活跃）：happy-ios 以它为全部持久化；支持 FTS5、DatabaseObservation（`updateChanges` 跳过无变化写入）。App Group 里放 SQLite 需注意：WAL + 跨进程需 `DatabasePool`/`journal_mode` 与 `0xdead10cc` 挂起风险（GRDB 官方文档有 “Sharing a database in an app group” 章节，**本次未重新抓取，UNVERIFIED**；落地前读官方文档）。
- **后台上传：** Immich 本地 ref：`ios/Runner/Background/BackgroundWorker.swift`、`Core/URLSessionManager.swift`、`Info.plist` 注册 `BGTaskSchedulerPermittedIdentifiers`（`…background.refreshUpload`、`…background.processingUpload`），Flutter 侧 `background_downloader ^9.5.4` + `drift ^2.34`。**PARTIAL**：只读了目录与配置，未读实现。可借鉴“refresh + processing 两种 BGTask”和“原生 URLSession 管理器”的分工；代码 AGPL，不抄。
- **E2E 加密同步：** happy（MIT）是最现成的参考；Signal-iOS（AGPL）、Element X（AGPL，matrix-rust-sdk 封装）只读思路。
- **Immich 对 ANetHi 的相关性（按要求仅记录相关性）：** ①PhotoKit 增量同步 + 资源哈希（`PHAssetExtensions.swift` / `PHAssetResourceExtensions.swift`，对应简报“Historical Import + 哈希去重”）；②后台上传双 BGTask；③`WidgetExtension` 用 App Group 读取服务端图片；④`Runner.entitlements` 里 App Group 用 `$(CUSTOM_GROUP_ID)` 变量化，方便多 flavor。Share Extension 靠 `share_handler` 插件，几乎无自有代码。

### 2.8 Share / App Group / 扩展工程模式

- **Bitwarden iOS（GPL-3.0）**：Targets：`BitwardenShareExtension`、`BitwardenActionExtension`、`BitwardenAutoFillExtension`、`BitwardenNotificationExtension`、`BitwardenWatchWidgetExtension`；共享代码拆为 `BitwardenShared`、`BitwardenKit`、`Networking`、`AuthenticatorBridgeKit`；`project-*.yml` 多文件 XcodeGen。→ 学“扩展共享模块 + 多 yml 工程”的拆法。**许可 GPL-3.0，只读。**（WebFetch 页面未提 App Group，PARTIAL。）
- **Signal-iOS（AGPL-3.0）**：`SignalServiceKit`（核心）、`SignalShareExtension`、`SignalNSE`、`SignalUI`；2013–2026 持续维护。思路参考，不复用。
- **Element X iOS**：`ShareExtension`、`NSE`、Rust SDK 封装；AGPL + 商业双许可。
- **OpenClaw / vox.md** 的 Share extension 见上。
- **小型 SwiftUI quick-capture 开源（WebSearch，PARTIAL）：** `thomasgregg/FollowUps`（SwiftUI + AVAudioSession + App Intents + WidgetKit，iOS 18）、`runkaiz/Notable`（SwiftUI 语音笔记，WTFPL）。均未核实 stars/活跃，属练手级；**没有找到同时含 Action Button + Control + Live Activity 的成熟小项目，vox.md 是目前唯一的全覆盖者**。
- **Memos（MIT，64.8k）**：自托管 Go 服务端 + Web；无官方原生 iOS 客户端（PARTIAL，未逐一查第三方 iOS 客户端）。借鉴“时间线 + 无文件夹”的 Context 页产品形态与 API。**Obsidian** 本体闭源，不在本节范围；vox.md 就是面向 Obsidian 的开源采集端。

### 2.9 ReplayKit

- **未找到通用、独立、维护良好的开源 Broadcast Upload Extension 样例。** WebSearch 命中的是 Twilio `video-quickstart-ios/ReplayKitExample`、100ms broadcast SDK、Cloudflare RealtimeKit、Dolby VoxeetScreenShareKit 的文档/示例，均绑定各家 SDK。
- 可参考：`HaishinKit.swift`（BSD-3，3.1k）含 ReplayKit 推流（PARTIAL，仅凭已知；未核对其示例目录）；Apple 官方 WWDC17 session 606 与 Xcode 的 Broadcast Upload Extension 模板。
- 工程要点（来自这些资料的共通点，非本次独立验证）：扩展与主 app 经 **App Group** 共享；扩展内存上限很紧，需在扩展里就把帧编码落盘而不是缓存。
- 与 10 号报告（screen-capture）交叉：简报写“ScreenCaptureKit (iOS 27)”，需在 10 号报告里单独核实；OpenClaw 实际采用的是 ReplayKit，这是个旁证。

### 2.10 其它被问到的

- **Hamrick（VueScan/Hamrick 等）**：本次未找到与 iOS 开源采集相关的项目（UNVERIFIED，无结论）。
- **IceCubesApp（AGPL，7.1k，2026-10-13）、mastodon-ios（GPL，2.3k）**：SwiftUI 大型开源 app 的目录与 Share extension / Widget 参考，许可限制同上。
- **Telegram-iOS**：GitHub 未识别出许可证；happy 团队自己说需要个人许可才可改写。不要用。

---

## 3. 对 ANetHi 的建议（基于以上证据）

1. **先精读（不复制）三份：** happy-ios 的 `AGENTS.md` + `Package.swift` + `docs/encryption.md`；OpenClaw `apps/ios` 的 Gateway / ShareExtension / ActivityWidget / `APP-REVIEW-NOTES-APPLE.md`；vox.md 的 `docs/action-button-recording.md` 与 tombstone 重试模型。
2. **依赖直接上：** GRDB（MIT）、swift-crypto、WhisperKit 或 FluidAudio（按 ASR 需求二选一）。
3. **工程骨架采用 happy 的 “SwiftPM 核心包 + XcodeGen + Linux 可测” 思路**，但 UI 层用 SwiftUI（扩展/Intents/Widgets 需要），保持 `ANetCore / ContextKit / PrivacyKit` 等纯 Swift 包可在 Linux 测试。
4. **AGPL/GPL 项目（vox.md、Immich、Signal、Bitwarden、Element X）一律“净室”：** 读文档与行为，写自己的实现；不要把代码片段贴进 repo。如果团队要抄，需先决定 ANetHi 是否也走 AGPL。
5. **离线队列要自建：** 现有开源样本里只有 vox.md（AGPL）清楚实现了“本地先存 + 幂等重试”，OpenClaw Share 直接联网发送。可按 vox.md 的概念（待投递 → 完成后替换为 ID+时间戳 tombstone）+ Immich 的双 BGTask 思路设计。

---

## 待验证/开放问题

1. vox.md 的实际代码质量与 App Group SQLite/JSON 并发写入方式（只读了 README）；`docs/action-button-recording.md` 与 `docs/ios-27-on-device-intelligence-plan.md` 全文未读，应作为 iOS 27 行为的二手证据精读。
2. happy-ios 是否含 Share Extension / App Intents / Controls（只看了顶层目录与 Sources 列表）；`Harness/` 的作用；与 Linux `xtool` 构建的真实可行边界（是否能产出带扩展 target 的 ipa——xtool 对 App Extension 的支持需另查，对应 01 号报告）。
3. OpenClaw 的 Share Extension 是否有持久化重试；`ThirdParty/` 内容与许可；Gateway 协议能否借鉴到 ANet 配对。
4. Telegram-iOS 真实许可证（页面和 API 都没给出）；Element X / Bitwarden / Signal 的 App Group 与 SQLite 方案（WebFetch 未覆盖，需读 BUILDING / 源码）。
5. Omnara 是否仍保留手机端；MobileCode / CodeAgents Mobile / Codync / Agmente 等的 stars、最近提交、许可证（只来自搜索摘要）。
6. GRDB 在 App Group 里跨进程共享的官方建议（`DatabasePool`、WAL、`0xdead10cc`）——落地前读官方文档。
7. sherpa-onnx 最新 release/tag 与 iOS xcframework 预编译包是否可直接 SwiftPM 引入（页面 Releases 区空白不可信）。
8. Immich：`BackgroundWorker.swift` 与 `URLSessionManager.swift` 的实际实现细节、BGTask 触发频率与耗电；仅记录相关性，未精读。
9. 是否还有我们漏掉的：Hamrick 相关项目、中文生态（国内 App 的分享/ASR）开源项目；Reddit/HN 上“quick capture + App Intents”的小众开源项目未系统检索。
10. GitHub API 后半段限流，Element X、IceCubesApp 等的 pushed_at 以及部分 star 数来自 WebFetch，未做二次核对。


---

## 复核记录（verify pass）

复核日期 2026-12-01。方法：独立调用 GitHub API / raw 文件（未使用作者给出的结论）。

| 原声明 | 复核结论 | 修正 / 来源 |
|---|---|---|
| vox.md 存在、AGPL-3.0、10 stars、当日有提交 | CONFIRMED | API：stars=10，spdx=AGPL-3.0，pushed_at 2026-12-01T11:21Z；LICENSE 首行 GNU AFFERO GPL v3。https://github.com/CodyBontecou/vox.md |
| vox.md 在 iOS 27 beta 真机“Stop 解码正确” | PARTIAL（降级措辞） | README 原文：仅用“compile-time no-audio probe”观察；“actual recording, foreground handoff and compatibility remain unverified”。不能当作 iOS 27 行为已变的证据。已改正文。 |
| happy MIT、24.9k stars、happy-ios 用 xtool/swift 在非 Mac 构建 | CONFIRMED | API：24928 stars，MIT；LICENSE “Happy Coder Contributors”；packages/happy-ios/AGENTS.md 第 20 行 “Build and test with xtool and swift on machines that aren't Macs”。注意：xtool 能否产出含 App Extension 的 ipa 仍未验证，“Linux 可开发”仅对核心包和主 app 成立。 |
| OpenClaw iOS 开源 MIT，含 ShareExtension/ActivityWidget/WatchApp | CONFIRMED | API：MIT，395,496 stars，pushed 2026-12-01；apps/ios 目录含 ShareExtension、ActivityWidget、WatchApp、APP-REVIEW-NOTES-APPLE.md。MIT 为整个 monorepo 许可证，未逐目录核对 ThirdParty/ 字体等例外（THIRD_PARTY_FONTS.md 存在）。 |
| OpenClaw 录屏用 RPScreenRecorder.startCapture（应用内） | CONFIRMED | ScreenRecordService.swift 第 48-50 行。“仅前台可用”是 Apple 对应用内 ReplayKit 的行为，属推断，README 只说“部分 node 命令需前台”。 |
| Omnara 转型 | CONFIRMED | OmnaraAI/omnara API 返回 Not Found；omnara-ai/omnara Apache-2.0，3,467 stars，README 标题 “The open-source managed agent platform”。是否保留 iOS 客户端仍 UNVERIFIED。 |
| argmax-oss-swift MIT、iOS 16+ | CONFIRMED | Package.swift：`.iOS(.v16)`，产品含 WhisperKit/TTSKit/SpeakerKit；API MIT，6,478 stars。 |
| Telegram-iOS 不可自由复用 | CONFIRMED（措辞修正） | API license=null，master 无 LICENSE 文件（raw 404）。happy AGENTS.md 第 44 行：“may be adapted, not pasted”，持有的是**个人许可**（happy 作者自述，Telegram 方未独立核实）。结论“勿复用、勿移植 happy 中标注 Adapted from Telegram-iOS 的代码”成立，但“许可证不明”不等于“明确禁止”，应写作“无公开许可，默认保留所有权利”。 |
| Immich Share Extension 无自有实现 / 无通用 ReplayKit 样例 | 未重验 | 本地文件与搜索结论沿用原文，保留原状态；“不存在”类结论本质上只能是 UNVERIFIED，已不建议当作 FALSE 的强断言。 |

### 补充（原报告遗漏）

- **vox.md 已硬付费墙**：README 记录 Apple 订阅 $2.99/周、$29.99/年、$79.99 买断，iOS 2.14 (58) 被开发者撤回、尚无带订阅版本发布（作者自述，2026-11-26）。说明开源 + AGPL 的采集 app 的商业化路径，可作定价参考。
- **MIT 不等于整仓可搬**：happy 的 Telegram 改写部分与 OpenClaw 的 ThirdParty/字体需逐文件核对署名与许可，移植前建立 license 清单。
- **本复核未覆盖**：2.5 表中各小项目 stars/许可、sherpa-onnx、GRDB App Group 建议、HaishinKit 的 ReplayKit 示例，均维持 PARTIAL/UNVERIFIED。
