# ANetHi 调研总结（一页纸）

日期：2026-12-01。状态标注：CONFIRMED / PARTIAL / UNVERIFIED / FALSE。详细证据见同目录 01–30 号报告；下游设计见 `../design/ANetHi-design-v0.md`。
总体说明：多数 CONFIRMED 来自 Apple 文档页的 availability 元数据；所有"行为"类结论（锁屏、被杀、连拍、授权弹窗）一律需要 iOS 27 真机验证，Linux 无法替代。

---

## (a) 没有 Mac 能不能做

**结论：能写代码、能出包、能上 TestFlight，但不能只靠 Linux 完成"开发-调试-验证"闭环。必须有 (1) macOS 27 构建环境（CI 或实体 Mac）和 (2) 一台装 iOS 27 的真 iPhone。**

| 问题 | 结论 | 状态 |
|---|---|---|
| Linux 上编译/签名/上传 TestFlight | 做不通。xtool 1.x/2.0 beta 缺 asset catalog、App Intents 元数据、发行签名与上传（PR #326/#327/#397/#325 均未合并）；Control Widget / LockedCameraCapture / Live Activity 在 xtool 上无任何证据 | CONFIRMED（xtool 缺口）/ UNVERIFIED（能否绕过） |
| 无 Mac 的出包路径 | **Linux（Claude Code 写代码）+ GitHub Actions `xcode-27` runner（构建/测试/archive/上传）**。runner 2026-10-15/16 GA，仅 arm64。上传可用 App Store Connect `buildUploads` REST 或 Transporter，Apple 文档未写"平台无关"，属推断 | CONFIRMED（runner）/ PARTIAL（上传细节） |
| 能否在 Linux 上调试真机 | 部分：pymobiledevice3 / go-ios 可装 ipa、取日志、截图、起 debugserver。iOS 27 正式版上是否稳定未实测 | UNVERIFIED |
| Simulator / Device Hub / xcodebuild / XCUITest / WDA | 只在 macOS。Xcode 27 需 macOS Tahoe 26.6+，实务按 Apple silicon 规划（"仅 Apple silicon"无 Apple 明文） | CONFIRMED / PARTIAL |
| macOS VM / Hackintosh | 否决：违反 SLA，macOS 27 仅 Apple 芯片；2027-04 起上架必须用 iOS 27 SDK | CONFIRMED |
| 免费 Apple ID | 不可行：App+Share+Widget/Control+LockedCamera… 至少 5 个 App ID + App Group，超出免费号 10 App ID/7 天过期限制 | 推论 + PARTIAL |
| 云 Mac / Xcode Cloud | 云 Mac（Scaleway/MacStadium ~$149/月）适合要 Simulator 但无法接真机 USB，不适合 ANetHi；Xcode Cloud 首次接入需 Xcode（一次借 Mac） | PARTIAL / UNVERIFIED |

**推荐方案与成本**

| 阶段 | 方案 | 成本 |
|---|---|---|
| 现在（M0，无 Mac） | Linux 写 SwiftPM 纯逻辑包（`swift test` 在 Linux 过）+ GH Actions `xcode-27` 跑 build/test/archive/upload，TestFlight 内部测试装到 iPhone 人工验证。慢环：约 15–25 分钟/次，约 $1–2.5/次（价格 PARTIAL，2026-01 降价后现价待复核） | $99/年（个人；**组织账号需 D-U-N-S 与额外审核时间**）+ CI 约 $0–100/月 |
| 尽快（M0 内决定购买） | **Apple silicon Mac mini + 专用测试 iPhone，Linux 经 SSH 驱动**（xcodebuild/simctl/devicectl）；Linux 侧 pymobiledevice3 作 Mac 不在场时的备用真机通道 | 新 M6 16GB 国行 ¥6,999（教育 ¥6,199，CONFIRMED）；二手 M1/M2 更便宜（价格 UNVERIFIED）；建议 ≥512GB |
| 备选 | 若 CI 日均 >4 次，租 Mac 更划算；Scaleway M4-S €0.22/h 可作短期过渡（UNVERIFIED，官网 403） | — |

延迟（均为估算，未实测）：Mac 上增量 build+Simulator 截图约 20–60s；真机路径多 10–30s；云 CI 排队冷启动 2–10 分钟。

**AI（Linux 上的 Claude Code）能独立做 vs 必须人拿手机**

| AI 独立完成（有 Mac 或 CI） | 必须人做 |
|---|---|
| 写 SwiftUI / App Intents / Widget / Extension / 包代码；编译、单测、Simulator UI 流程与截图判读；深链、模拟推送；已配对手机上的安装/启动/日志/崩溃读取；`AppIntentsTesting` 回归 | 首次：Developer Mode、信任电脑、Apple ID/2FA、ASC 账号与 API key |
| 写协议层并用 ANetCore golden 向量对拍（Linux 可跑） | 所有系统授权弹窗（SCK picker、麦克风、相册 Full Access、通知） |
| 读 `devicectl`/pymobiledevice3 日志验证后台行为 | Screenshot 自动化的创建与触发；Action Button / Back Tap / 控制中心配置；锁屏相机；微信/小红书/抖音里分享；Watch/NFC；耗电发热与音质主观评价 |

---

## (b) brief 中被证伪或夸大的说法

| # | brief 说法 | 判定 | 事实 |
|---|---|---|---|
| 1 | Claude Cowork Dispatch 是活跃竞品 | **FALSE/过时** | 官方 support 写明 "being retired"，不接新用户，后继为 Projects(beta)/Cowork cloud；Remote Control 不受影响 |
| 2 | OpenAI Codex Mobile 是独立手机产品 | 夸大 | 是 ChatGPT App 内的预览功能（2026-05-14），宿主须为 macOS/Windows 的 ChatGPT 桌面端 |
| 3 | ChatGPT agent 仍可用（隐含） | FALSE | 已 "no longer available"，被 ChatGPT Work 取代 |
| 4 | Cursor iOS | 过时 | 官方文档称 1.21.0 起更名 Grok Build；所有权未被官方确认 |
| 5 | 快速录音：AudioRecordingIntent 即可（P0，"一键、锁屏、Action Button"） | 夸大 | API 存在（iOS 18+），但**强制配 Live Activity**；"锁屏免解锁无 UI 起录"无任何一手来源，DTS 称后台不能激活录音 session，iOS 26 有 setActive 失败报告（UNVERIFIED，必须真机） |
| 6 | 快速拍照 LockedCameraCapture 为 P0 | 夸大 | 锁屏扩展无网络、无 App Group，只能拍照暂存并在解锁后交接；麦克风未验证。降 P2 |
| 7 | 录屏+麦克风 = SCK，"一键" | 部分夸大 | SCK 在 iOS 27 存在（CONFIRMED，无需 entitlement，需 `screen-capture` 后台模式）；但每次需系统 picker（至少 3 次点击，"每次必弹"无明文 = PARTIAL），仅真机，模拟器无法编译 |
| 8 | ScreenCaptureKit 与 ReplayKit 并列 | 部分过时 | Broadcast Upload / RPSystemBroadcastPickerView availability 终止于 27.0（推断为弃用，PARTIAL） |
| 9 | Screenshot Automation 触发 App Intent 并自动归档 | PARTIAL | 触发器存在（CONFIRMED）；是否传入截图对象、能否免确认、App 被杀/连拍可靠性均无 Apple 明文（UNVERIFIED）。设计上改用 PhotoKit 水位线取图，不依赖传参 |
| 10 | Notification Automation 可做通知采集 | PARTIAL | 触发器存在，但有丢触发报告（FB25255777），只能当尽力而为的通道 |
| 11 | 快速文字 = Control + App Intent | PARTIAL | Control 不能直接输入文字（官方未明说，降级为 PARTIAL）；Control 只能 OpenIntent 打开 App 输入页，锁屏需解锁 |
| 12 | Visual Intelligence 可作系统入口 | 夸大 | 是"检索你 App 内容"的入口，不是采集入口；中国大陆不可用 |
| 13 | "录音启动 <1s"、"分享无需二次确认" | UNVERIFIED | 冷启动+session 激活+Live Activity 需真机测；含 Face ID 即不成立 |
| 14 | AirPods 作系统入口 | UNVERIFIED | 只发现音质 API，无第三方触发录音通道 |
| 15 | Pixel Screenshots 纯端侧 | 夸大 | 2026-06 设置文案已为"设备上或云端"（与 Private AI Compute 的关联为推测，PARTIAL） |
| 16 | CloudShots | 名称有误 | 实为 CloudShot，仅厂商自述，PARTIAL |
| 17 | Limitless/Rewind（隐含竞品） | 过时 | Limitless 被 Meta 收购，Rewind 已关停 |
| 18 | vox.md 可作开源参考 | 存在但受限 | **AGPL-3.0**：只能净室参考 |
| 19 | Omnara 是手机端 agent 终端 | 过时 | 旧开源版停止维护，转向 voice-first 平台 |
| 20 | 国区可用 Foundation Models / Apple Intelligence | UNVERIFIED | 国区 AI 随 iOS 27.3（Apple 称 12 月，接 Qwen），截至今日未见正式版；第三方 Foundation Models 国区放开未承诺 |
| 21 | "yakacore" 路由复杂转写 | UNVERIFIED | 任何报告均未找到该组件的仓库与接口 |
| 22 | iOS 27 专有采集 API 真实性（总体） | 混合 | SCK、LongRunningIntent、Screenshot/Notification 触发器 = 存在；传参/可靠性 = 未证实；"MacStories 涉及截图触发器"等转述已被更正为未涉及 |

我们自己初稿被推翻的点（供内部记）：APNs 静默推送 + NSE 方案**行不通**（content-available 不会触发 NSE），必须用占位 alert + `mutable-content:1` 的可见推送；`anet-relay` 仓库是无人机地面站而非 P2P relay（FALSE）；"ScreenCaptureKit(iOS 27) 可能是幻觉"的标注是错的（实际存在）。

---

## (c) iOS 采集能力最终优先级

排序依据：用户方便程度 × 对 ANet 的价值 × 实现风险。"真机?"= 无法在 Simulator 验证。

| # | capability | API | min iOS | 摩擦（点击） | 真机? | 级别 | 理由 |
|---|---|---|---|---|---|---|---|
| 1 | 分享入库（链接/文字/图/PDF/视频） | Share Extension（宽 activation rule）+ App Group spool | 8+ | 3（分享→选 App→Remember） | 仅国内 App 形态需真机探针 | **P0** | 覆盖最广、最稳；国内 App 分享形态需 ShareProbe；扩展内不联网，落盘交主 App |
| 2 | 快速文字 | App Shortcuts + Control(OpenIntent) + Widget + App 内输入页 | 18（Control） | 2 + 输入（锁屏需解锁） | 是（冷启动耗时） | **P0** | 实现最稳、频率高；Drafts 式"打开即写" |
| 3 | 截屏即记忆 | PhotoKit 水位线 + 哈希去重 为主；Shortcuts "Screenshot" 触发器（iOS 27）为加速器 | PhotoKit 8+；触发器 27.0 | 0（设好自动化后）；建议关通知 | 是 | **P0（带 spike）** | 零摩擦兑现"截屏即记忆"；触发器传参/免确认 UNVERIFIED，所以不依赖它；需 Full Photos Access |
| 4 | 一键录音+转写 | App 内按钮 + AudioRecordingIntent + Live Activity；SpeechAnalyzer（iOS 26）；`supportedModes=[.background,.foreground(.deferred)]` 尝试 | 18（Intent）/26（Speech） | 1–3（锁屏免解锁 UNVERIFIED） | 是 | **P0（带 spike）** | 竞品基线（Granola/Voicenotes）；承诺"≤2 步"，不承诺"锁屏无 UI"；中文模型国区可用性 UNVERIFIED，保留 whisper/sherpa-onnx 备选 |
| 5 | 录屏+口述 Show & Tell | ScreenCaptureKit `SCContentSharingPicker`+`SCStream`(.screen+.microphone)+`SCRecordingOutput` | 27.0 | 3 开始 +1 停止 | **仅真机**；TestFlight 审核风险未验 | **P0（差异化，早验证）** | 竞品真空；风险最高→M1 首个 spike，含一次 TestFlight 上传验证背景模式；兜底=系统录屏→Share |
| 6 | 回溯 15 秒 | `SCClipBufferingOutput` + `exportClip` | 27.0 | 一次 picker 后 1 | 仅真机 | P1（亮点） | 竞品未见；电量/长期常开/systemStoppedStream 待测 |
| 7 | 拍照/扫描 + 口述 | App 内 AVFoundation + `VNDocumentCameraViewController` + Vision `RecognizeDocumentsRequest`(26) / `RecognizeTextRequest` | 13/26 | 3–4 | 是 | P1 | 比锁屏相机稳；`AVCaptureEventInteraction` 接 Camera Control；中文质量待测 |
| 8 | 剪贴板 | `UIPasteControl` + `detectPatterns` | 16 | 1 | 否 | P1 | 无后台监听，只做显式粘贴 |
| 9 | 相册历史导入 / 增量 | `fetchPersistentChanges`；iOS 27 persistent observer（仅签名） | 16 / 27 | 一次授权 | 是 | P1 | 兑现首次批量导入（封顶 2000 张）；27 观察者能否后台唤醒 UNVERIFIED |
| 10 | Spotlight / App Shortcuts 零配置入口 | App Shortcuts、IndexedEntity | 16/26 | 1–2 | 是 | P1 | 零成本入口；iPhone 上 Spotlight 直接运行第三方 Intent 仅确认 Mac |
| 11 | 网页全文 | Share + `NSExtensionJavaScriptPreprocessingFile` | 8+ | 3 | 是 | P1 | 第三方浏览器/ iOS 27 Safari 支持待测 |
| 12 | 通知触发器 | Shortcuts "Notification" 自动化 | 27 | 引导建立 | 是 | P1（尽力而为） | 有丢触发报告，UI 标注"可能漏" |
| 13 | Apple Watch 录音 | watchOS App 前台录制，回传 iPhone 转写 | watchOS 11 | 抬腕 1–2 | 是 | P1→后置（M5 后） | Watch 无 SpeechTranscriber；Action Button 直绑第三方 intent 未见 |
| 14 | LockedCameraCapture | `CameraCaptureIntent` + Locked Camera Capture Extension | 18 | 2 + 解锁交接 | 是 | P2 | 锁屏无网络/App Group，丢失率未知 |
| 15 | Safari Web Extension / NFC / EventKit / Location / Visual Intelligence 检索 / Photos 后台上传扩展 / LongRunningIntent 上传 | — | — | — | 是 | P2 | 价值或确定性不足；Visual Intelligence 国区不可用 |
| — | **不做** | 自定义键盘、后台剪贴板监听、Broadcast Upload Extension（除非支持 iOS ≤26）、通话录音、宣称"全局截屏监听" | — | — | — | ✗ | 平台不允许/已弃用/审核风险 |

---

## (d) 竞品格局与差异化

**一句话**：手机遥控 coding agent 已是各大厂标配（Claude RC、Codex、Grok Build/Cursor、Copilot、OpenClaw、Happy，均为"出站连接+厂商 relay"，无一真 P2P），个人 Context 采集赛道的基线（锁屏/Action Button/Watch 一键、本地转写、MCP/CLI）已被 Voicenotes/Granola/Drafts/Readwise 抬高；**没有一家同时做到"零摩擦采集→一步转成对自己其他机器的任务→带审批"**。

**ANetHi 差异化（只押三点，不与 coding-agent 手机客户端正面竞争）**：
1. 采集是一等公民且可一键转任务：系统级截屏零操作入库、录屏+口述多模态 Context（在本轮调研范围内未见竞品同时具备；"均无"为未穷尽搜索的结论，PARTIAL）。
2. 目标是 anet P2P 网络里的任意机器/agent：不绑单一厂商账号/云 relay，E2E（HPKE）信封，手机作独立 AID peer。
3. 本地优先的隐私分级（L0–L3）+ provenance（防提示注入）+ 手机侧对 `params_digest` 签名的审批。
基线必须补齐：离线队列、MCP/CLI 同源、Context 导入导出（Markdown+JSON）。

---

## 最大的未解风险（均需真机/外部确认）

1. 锁屏免解锁录音是否可行；Screenshot 触发器传参/免确认；SCK picker 摩擦与 TestFlight 审核（`screen-capture` 背景模式）。
2. 线上 Hub 是否已升级到 E2E（wire 2）；Hub 无推送，需新增 APNs（可见推送）。
3. 手机配对需家机 TTY 确认，对无头服务器如何确认；Agent 运行中审批（A3）在 anet4 尚无通道。
4. Xcode/xtool 在 Linux 上对扩展的支持无证据，所以 CI Mac 或实体 Mac 为硬依赖。
5. 国区：ICP 备案、AIGC 声明字段（二手来源）、国区 AI 模型可用性——MVP 不上国区。
6. **Apple Developer 账号主体**（个人 vs 组织/D-U-N-S）决定 M0 工期与 APNs key 归属；报告 01 只提及未展开（Critic 补）。
7. **丢机/被盗 = 对所有已配对机器的远程执行面**；**采集内容提示注入**；provenance 仅为约定、provider 侧是否遵守不可验证。对策见设计 §6.7，ANet 侧实现未立项。
8. **中文 ASR 质量**：SpeechTranscriber 中文 locale/国区模型/长音频准确率无任何实测；若 M1 D3 不达标，须在 M2 前切换 sherpa-onnx/WhisperKit，包体与电量随之变化。
9. 内部不一致（Critic 发现）：报告 `30` G4 仍写"静默推送"而 C1 已判其 FALSE；报告 `11` 对 Apple 中国 newsroom 原文"已读/未读"前后矛盾——均以"可见推送+NSE"与"国行 27.3 上线时间 PARTIAL"为准。
