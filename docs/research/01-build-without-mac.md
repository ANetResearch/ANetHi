# 01 可行性 A：没有 Mac 能否构建 / 签名 / 分发 iOS 27 App

调研日期：2026-12-01。状态标记：CONFIRMED（见到一手来源）/ PARTIAL / UNVERIFIED / FALSE。
说明：部分网页是经抓取摘要得到的，价格类数字凡来自第三方或可能过期的，一律标 PARTIAL。

## TL;DR

1. **纯 Linux、零 Mac 做出"能上 TestFlight 的 ANetHi"：现在不现实。** xtool 能在 Linux 上把 SwiftPM 项目编成 iOS app、签名、装到真机，并且文档明确支持 Widget / Share / Safari 扩展；但它的 App Store 链路（发行签名、上传）和 App Intents 元数据都还停留在**未合并的社区 PR**，xtool 2.0 beta 的 Linux/WSL 上 asset catalog、App Intents、storyboard 仍"不支持"。我们的核心入口（App Intents、Control Widget、LockedCameraCapture、Live Activity）恰好压在这些缺口上。
2. **推荐路线：Linux 做日常开发 + 云 Mac 做构建/归档/上传。** 具体：代码在 Linux 写；纯逻辑包（Context 模型、队列、ANet 协议）用 Linux 上的 `swift test` 测；App/扩展用 **GitHub Actions `xcode-27` 镜像**（arm64，macOS 27，GA 于 2026-10-15/16）或 Codemagic 构建；`xcodebuild archive/export` 后经 **App Store Connect API `buildUploads`** 上传 TestFlight。真机调试用 xtool（Linux 直连 iPhone）作为"快速通道"，仅限不依赖 asset catalog / intents 元数据的部分。
3. **一次性问题：Xcode Cloud 的首次接入文档上仍围绕 Xcode（Mac）**；API 可建 workflow 但首次 onboarding 无官方无 Mac 路径（UNVERIFIED）。若走 Xcode Cloud（含 25 h/月免费），建议按小时租一台 Scaleway Mac mini 做一次性接入，或直接放弃 Xcode Cloud 改用 GitHub Actions。
4. **必须付 $99/年 Apple Developer Program**：TestFlight、App Store 分发、稳定使用 App Groups / Push 等能力都需要；免费账号 7 天过期、3 个 App、10 个 App ID（CONFIRMED，Apple 官方对比页摘要），且 Share/Widget 扩展 + App Group 的组合在免费账号下有 App ID 频率限制（PARTIAL，来自个人博客）。
5. **macOS 虚拟机（OSX-KVM / Docker-OSX）**：技术上可行但违反 macOS SLA（Apple 品牌硬件限制），且 macOS 27 仅支持 Apple 芯片（Apple 官方新闻 CONFIRMED），Intel x86 虚拟机跑 macOS 27/Xcode 27 基本死路。**不推荐，且不用进一步调研。**
6. **长期最稳**：买/租一台 Apple silicon Mac mini（Scaleway M4 €149/月、MacStadium M4.S $149/月，PARTIAL）。如果项目要持续迭代扩展与 Intents，月租一台比跟 xtool 的缺口赛跑便宜得多。
7. 时间点：**2027-04 起上传 App Store Connect 的 iOS App 必须用 iOS 27 SDK 构建**（CONFIRMED，Apple 官方新闻 2026-09-10）。我们本来就做 iOS 27，影响不大；但意味着 Xcode 26 路线已无后路。

---

## 1. 判定表（核心结论）

| 路线 | 能否构建 | 扩展 | 签名 | 到 TestFlight | 成本 | 摩擦 | 建议 |
|---|---|---|---|---|---|---|---|
| A. xtool 1.x（Linux，SwiftPM） | 是（SwiftUI/SwiftPM，需 Xcode 27.1 .xip 抽 SDK） | Widget/Share/Safari 有文档；Control/LockedCamera/Live Activity 未见文档 | 开发签名可（API Key 或 Apple ID） | **否**（上传与发行签名为未合并 PR #326/#327） | $0 + $99 | 中高；无 Simulator，无 asset catalog（PR #219/#325 未合并）、无 App Intents 元数据（PR #397 draft） | 仅作真机快速调试，不作发布链路 |
| B. xtool 2.0 beta（Linux） | 是，可建 Xcode 项目 | 扩展签名/Widget appex 有修复 issue | 同上 | 否 | 同上 | Linux/WSL 明确"asset catalog、app intents、storyboard 暂不支持"；Draft PR，beta | 观望；每月复查 |
| C. GitHub Actions `xcode-27` macOS runner | **是（完整 Xcode 27）** | 全部（有 Xcode 即可） | 是（`xcodebuild` + ASC API key 或导入证书） | **是**（`buildUploads` API / Transporter / fastlane） | 私有仓 $0.062/min 档（PARTIAL），个人账户含 $12/月额度≈190 min | 低；调试靠日志、无 GUI Simulator | **首选 CI** |
| D. Xcode Cloud | 是 | 全部 | 云端托管签名 | 是，内置 | 含在 $99 内 25 h/月 | 首次接入需 Xcode（UNVERIFIED 无替代） | 次选；需一次性借 Mac |
| E. Codemagic | 是 | 全部 | 是 | 是（API key 发布） | M2 $0.095/min，个人 500 min/月免费（PARTIAL） | 低 | 备选 CI |
| F. Bitrise | 是 | 全部 | 是 | 是 | 套餐价高（Hobby 免费额度来源互相矛盾） | 低 | 不优先 |
| G. 云 Mac 租用（Scaleway/MacStadium/MacinCloud/EC2 Mac） | 是 + 可 VNC 跑 Simulator | 全部 | 是 | 是 | €149–$149/月起；EC2 Mac 24h 最短 | 中；需运维 | **想要 Simulator/交互调试时的最佳选择** |
| H. macOS VM on x86（OSX-KVM） | 理论可 | — | — | — | 低 | 违反 SLA；macOS 27 仅 Apple silicon | **否决** |
| I. Darling / theos | Darling 无 iOS SDK 工具链；theos 针对越狱/ObjC tweak | — | — | — | — | 不匹配 SwiftUI+扩展 | **否决**（UNVERIFIED：本轮未深查，但与需求不匹配） |
| J. swift-sdk-darwin 等社区 SDK + 手工签名 | 编译可 | 无打包能力 | rcodesign 可签 | 否 | — | 要自己造 xtool 已做的事 | 否决，xtool 更完整 |

---

## 2. Linux 原生路线细节

### 2.1 xtool（xtool-org/xtool）

| 事实 | 状态 | 来源 |
|---|---|---|
| 跨平台 Xcode 替代：Linux/WSL/macOS 上用 SwiftPM 构建 iOS app、签名、安装、启动；`setup/auth/sdk/new/dev` 命令 | CONFIRMED | https://github.com/xtool-org/xtool |
| Linux 安装要求：Swift 6.4（swift.org）、usbmuxd、**Xcode 27.1 .xip（浏览器登录 Apple 下载，curl 不行）**，`xtool setup` 从中生成 `darwin` Swift SDK | CONFIRMED（来自 xtool 安装文档仓库源文件；另一份文档快照写的是 Swift 6.3+/Xcode 26，说明文档在更新，以 6.4/27.1 为准） | https://xtool.sh/documentation/xtooldocs/installation-linux |
| 登录方式：付费会员用 App Store Connect API Key（Team Key，App Manager 角色，推荐）；免费账号用 Apple ID 密码（调用私有 API，需 2FA） | CONFIRMED | 同上 |
| 扩展：在 `Package.swift` 加 `.library` product + target，在 `xtool.yml` 注册，提供 Info.plist；文档示例含 Widget、Share、Safari | CONFIRMED | xtool 文档（App Extensions 章节，经 docsearch 摘要） https://docsearch.algolia.com/mcp/docs/repo/xtool-org/xtool |
| Entitlements：通过 `entitlementsPath` 指定，xtool 自动映射受支持的 Capability；部分需付费账号或 Apple 额外批准 | CONFIRMED | 同上 |
| App Groups 在上述文档页未涉及 | PARTIAL（缺文档不等于不支持） | 同上 |
| 真机 bundle ID 会加前缀（如 `XTL-1234.com.example.Hello`），免费账号场景 | CONFIRMED | 同上 |
| 无 Simulator（Linux），必须插真机，USB 走 usbmuxd | CONFIRMED（第三方文章 + 文档要求） | byteiota / xtool 文档 |
| 最新稳定 1.24.0（2026-10-26）；**2.0.0-beta.2（2026-11-25）**：Xcode 项目构建、热重载（仅 macOS）、新构建系统直连 SwiftBuild、Metal | CONFIRMED | https://api.github.com/repos/xtool-org/xtool/releases |
| **2.0 beta 在 Linux/WSL：asset catalog、app intents、storyboard 尚不支持；watchOS/tvOS 不支持** | CONFIRMED | https://github.com/xtool-org/xtool/pull/449 |
| asset catalog 编译：PR #219（2026-05，open）、PR #325 "compile asset catalogs with AssetKit"（draft）；issue #310 "actool wrapper 生成失败 on WSL2" open；早期 #123 "actool 支持？" 被关为 not planned | CONFIRMED（GitHub API 搜索结果） | https://github.com/xtool-org/xtool/issues/310 等 |
| App Intents 元数据：PR #217（纯 Swift 生成器）已关闭未合并；**PR #397 "write the App Intents metadata"（draft，2026-10-24 创建）**：仅支持**无参数**的 intent、`LiveActivityIntent`、`AudioRecordingIntent`、一个 `AppShortcutsProvider`，带参数/Entity/非字面量标题则不写索引；作者称真机上 Shortcuts 动作、Control Center 按钮、Widget 按钮可用，但代码为 AI 生成、未逐行评审、未在 macOS 验证 | CONFIRMED | https://github.com/xtool-org/xtool/pull/397 |
| 发行签名（App Store/TestFlight/AdHoc）：PR #326 "sign for distribution with an existing identity"（draft），`xtool sign`，Linux 上 87 测试通过 | CONFIRMED（PR 自述；未合并） | https://github.com/xtool-org/xtool/pull/326 |
| 上传：PR #327 `xtool upload <ipa>` 走 Build Uploads API，需 API key，需要 App Store 描述文件；issue #117 "Upload build to App Store" 仍 open（用户反映图标、签名、上传都难） | CONFIRMED（未合并） | https://github.com/xtool-org/xtool/pull/327 / issues/117 |

**含义：** 对 ANetHi，xtool 当前只能覆盖"SwiftPM + 无 xcassets（或把图标预编译成 Assets.car 当 resources 放进去）+ 简单 intent"的子集。LockedCameraCapture、Control Widget、Live Activity、`AppEntity`/带参数 intent 的路径在 xtool 上**无证据可用**（UNVERIFIED）。

### 2.2 其它 Linux 工具

| 工具 | 作用 | 对我们的价值 | 状态 |
|---|---|---|---|
| swift-sdk-generator（apple/swift-sdk-generator） | 生成**Linux** 目标 SDK（Linux→Linux 交叉），非 Darwin | 无 | CONFIRMED（README：目前只做 Linux 发行版之间） https://github.com/apple/swift-sdk-generator/ |
| swift-sdk-darwin（社区）、Swift Forums "Introducing: An SDK for building iOS/macOS apps on Linux (experimental!)" | 用 unxip 解 Xcode 得 Darwin SDK，`swift build --swift-sdk arm64-apple-ios` | xtool 已包含同类能力并更完整；iOS 支持"更不稳" | CONFIRMED https://forums.swift.org/t/introducing-an-sdk-for-building-ios-macos-apps-on-linux-experimental/66233 |
| rcodesign / apple-codesign（Rust） | Linux 上签名（含 notarize，用 ASC API key） | 可用于自写签名脚本；本轮未找到 .ipa 发行签名流程的官方文档，最新文档版本为 0.25.1 | PARTIAL https://gregoryszorc.com/docs/apple-codesign/main/ |
| zsign | 类似签名工具 | 本轮未核实 | UNVERIFIED |
| xcodegen / tuist | 生成 .xcodeproj，**构建仍需 Xcode** | 可在 Linux 上维护 project.yml，在 CI mac 上生成；xtool 2.0 beta 号称能直接建 xcodeproj | CONFIRMED（xtool 2.0 PR 描述）/ xcodegen 在 Linux 能否运行 UNVERIFIED |
| Darling | macOS 用户态兼容层 | 没有 iOS SDK / Xcode 工具链的可用路径 | UNVERIFIED（未深查，不匹配需求） |
| theos | 越狱 tweak 构建系统 | 不匹配 | UNVERIFIED |
| Swift 宏 | xtool 用 swift.org 的 Linux 工具链，宏（SwiftUI `@Observable`、`#Preview`、App Intents 宏）由编译器内置/插件处理 | 是否在 Linux 上对 Darwin SDK 全部可用未验证 | UNVERIFIED |

### 2.3 App Intents 元数据：为什么它是关键阻塞

- Apple 工具 `appintentsmetadataprocessor` 由 Xcode 构建系统自动调用，产出 `Metadata.appintents`/`Extract.actionsdata`；iOS 依此索引来发现 Shortcuts 动作、Control、交互 Widget。没有它，Shortcuts 里看不到 App Shortcuts。
- 佐证：Apple 论坛有人用 Swift Playgrounds + TestFlight 构建，`AppShortcutsProvider` 在 Shortcuts 里不被发现（https://developer.apple.com/forums/thread/843454，只见标题与摘要，PARTIAL）。
- 未发现 Apple 工具的 Linux 版（CONFIRMED 无证据）；xtool PR #397 是社区重实现，子集覆盖。
- **我们的 P0 采集入口全靠 Intents（AudioRecordingIntent、Control + App Intent、Screenshot Automation 触发 Intent）**，所以这条是硬依赖：**发布构建必须由真 Xcode 产出**。

---

## 3. CI / 云 Mac

### 3.1 GitHub Actions

| 事实 | 状态 | 来源 |
|---|---|---|
| **Xcode 27 runner image GA：2026-10-15/16**；label `xcode-27` / `xcode-27-xlarge`；**仅 arm64**；跑在 macOS 27；每个镜像只含一个 Xcode 大版本；公测始于 2026-07-16，2026-09-10 切到 macOS 27 | CONFIRMED | https://github.blog/changelog/2026-10-16-xcode-27-runner-image-generally-available/ ，https://github.blog/changelog/2026-09-10-xcode-27-runner-image-now-runs-on-macos-27 |
| `macos-latest` → macos-26 arm64（README 当前映射）；`macos-26`、`macos-26-xlarge`、`macos-26-intel/large`、`macos-15`、`macos-15-xlarge/intel` | CONFIRMED（README 摘要；注意 README 可能略滞后） | https://raw.githubusercontent.com/actions/runner-images/main/README.md |
| macOS 标准（3/4 核）$0.062/min，larger x64 $0.077/min，larger arm64 (M2 Pro 5 核) $0.102/min；Linux 2 核 $0.006/min | PARTIAL（官方文档页，但页面未标日期；GitHub 2026-01-01 宣布托管 runner 降价最多 39%，macOS 实际现价需复核） | https://docs.github.com/en/billing/reference/actions-runner-pricing ，https://github.blog/changelog/2026-01-01-reduced-pricing-for-github-hosted-runners-usage/ |
| 私有仓含额度为**美元额度**：Free $12、Pro/Team $18、Enterprise $300，折合标准 macOS 约 190/290 分钟 | PARTIAL（官方页摘要，折算为我计算） | https://docs.github.com/en/billing/concepts/product-billing/github-actions |
| 公共仓标准托管 runner 免费（larger runner 仍计费）；macOS 在公共仓是否免费页面未明说 | PARTIAL | 同上 |
| 自托管 runner 平台费 $0.002/min 的计划：2025-12 宣布，随后有报道称推迟，当前状态未确认 | UNVERIFIED | https://github.blog/changelog/2025-12-16-coming-soon-simpler-pricing-and-a-better-experience-for-github-actions/ |

粗估：一次 App+4 个扩展的 `xcodebuild archive` + 导出 + 上传约 15–25 分钟，≈ $1–$2.5/次；每天 3–5 次 CI 约 $100/月量级——此时租一台 Mac mini（~$149/月）更划算。

### 3.2 其他 CI / 云 Mac

| 服务 | 价格（时点 2026-12） | 要点 | 状态 |
|---|---|---|---|
| Xcode Cloud | $99/年会员含 **25 h/月（不结转，已核对 Apple 页）**；官方明确「首个 workflow 需在 Xcode（15.0+）中配置」，故无 Mac 首次接入 CONFIRMED 不可行（原 UNVERIFIED 上调）；付费档 100 h $49.99 / 250 h $99.99 / 1000 h $399.99 | 内置 TestFlight 分发；首次接入需 Xcode 内 Integrate > Create Workflow；ASC API 有 `POST /v1/ciWorkflows`，但 onboarding 无官方无 Mac 路径 | CONFIRMED 价格（Apple 页面/新闻搜索摘要）；无 Mac onboarding：CONFIRMED 不可行（Apple 页：Xcode is required）。https://developer.apple.com/xcode-cloud/get-started |
| Codemagic | M2 $0.095/min，M4 $0.114/min；个人账户 500 免费 min/月（Team 无）；$3,990/年不限分钟含 3 并发 | 官方文档 | PARTIAL（搜索摘要；是否已提供 Xcode 27 镜像未查到）https://docs.codemagic.io/billing/pricing/ |
| Bitrise | Starter $99/月；Hobby 免费额度各来源矛盾（300/500 credits） | Xcode 27 stack 未查到 | PARTIAL |
| AWS EC2 Mac | 按秒计费，**专用主机最短 24 小时**（符合 Apple SLA）；mac2-m2.metal 约 $0.878/h（≈$21/24h，第三方）；M3 Ultra $12.50/h | 可 SSH/VNC；需 Dedicated Host | 24h 最短 CONFIRMED（AWS FAQ 摘要）；价格 PARTIAL。https://aws.amazon.com/ec2/instance-types/mac/faqs/ |
| Scaleway Apple silicon | M4-S €149/月 或 €0.22/h；M4-M €199/月；M4 Pro €335/月（巴黎，不含税） | 24h 最短仅见第三方竞品页，官方页未见 | 价格 CONFIRMED（搜索摘要显示官方页 €0.22/h、€149/月；官方页本轮 403 无法直接抓取，降为 PARTIAL）；24h 最短仅见竞品页与 2021 年 M1 旧报道，UNVERIFIED。https://scaleway.com/en/pricing/apple-silicon |
| MacStadium | M2.S 约 $109/月，M4.S 约 $149/月（2026Q2 涨价记录）；Orka 不公开价 | 专用 Mac mini，VNC | PARTIAL（第三方追踪站） |
| MacinCloud | M4 约 $124.99/月、M2 约 $99/月（竞品页转述） | 共享/专用 | PARTIAL |
| Hetzner | 本轮**未发现**其 Mac 产品 | — | UNVERIFIED |

**能否 VNC 跑 Simulator：** 专用云 Mac（Scaleway/MacStadium/MacinCloud/EC2 Mac）都是完整 macOS，可 VNC 开 Xcode+Simulator（vendor 通用能力，本轮未逐家核实 = PARTIAL）；GitHub Actions/Codemagic/Bitrise 是临时 VM，无交互。Simulator 不能测 Locked Camera、真实 Action Button、Back Tap 等，最终仍要真机。

---

## 4. 分发（无 Mac）

| 事项 | 结论 | 状态 / 来源 |
|---|---|---|
| Apple 官方上传工具 | Xcode、altool、Transporter(Mac App Store) 为 macOS；Xcode Cloud 云端；**App Store Connect API 平台无关** | CONFIRMED https://developer.apple.com/help/app-store-connect/reference/upload-tools |
| REST 上传 API（Apple 文档只列出端点与 Transporter/Xcode，**未写“平台无关”，该结论为推断**；分片 PUT 细节本轮未复核） | `POST /v1/buildUploads` + `buildUploadFiles`（reserve → 分片 PUT → commit），有 `BUILD_UPLOAD_STATE_UPDATED` webhook | CONFIRMED https://developer.apple.com/documentation/appstoreconnectapi/build-uploads.md |
| Apple 页面也说可用 Transporter 命令行 + 同一 API JWT | CONFIRMED（同上） |
| Linux 版 Transporter（iTMSTransporter） | rcodesign 文档称 Apple 提供 macOS/Windows/Linux 版；论坛有 Linux 上传"偶发失败"的帖子 | PARTIAL |
| fastlane `pilot/upload_to_testflight` on Linux | 官方文档称可在 Linux 上传（需 Transporter、AppStoreInfo.plist，应用专用密码路径限 `skip_waiting_for_build_processing`+`apple_id`）；另有旧快照说不支持；API Key 上传 Linux 支持的 PR #22014 是否合并未知 | PARTIAL https://docs.fastlane.tools/actions/pilot/ |
| 结论 | 只要手里有"带 App Store 描述文件正确签名的 .ipa"，Linux 上用 `buildUploads` REST 或 Transporter 上传即可；**难点是产出那个 .ipa** | — |
| 首个外部测试需 Beta 审核；内部测试不需；构建 90 天过期 | 第三方转述，TestFlight 规则 | PARTIAL（newly.app，营销文） |
| 2027-04 起 iOS App 须用 iOS 27 SDK 构建上传 | CONFIRMED https://developer.apple.com/news/?id=k1mtkt1k |
| macOS 27 仅 Apple 芯片（macOS 26 为最后支持 Intel/Rosetta 的版本） | CONFIRMED（同上） |

建议最小分发链：GitHub Actions(xcode-27) → `xcodebuild -allowProvisioningUpdates -authenticationKeyPath/ID/IssuerID`（用 ASC API key 让 Xcode 自动管理 Distribution 证书与描述文件）→ `xcodebuild -exportArchive` → 上传。其中 `-authenticationKey*` 参数是 xcodebuild 已有能力（本轮未在 2026 文档中复核 = UNVERIFIED，上线前在 CI 里小试）。

---

## 5. 账号、能力与限制

| 项 | 付费 $99/年 | 免费 Apple ID | 状态 |
|---|---|---|---|
| 描述文件有效期 | 1 年（分发证书） | **7 天** | CONFIRMED（Apple 论坛/帮助页摘要） |
| 真机 App 数 | 无此限制 | **3 个/设备** | CONFIRMED |
| App ID | 数量更大 | **10 个，7 天过期**；"10 个 App ID 变更 / 7 天"限制（个人博客报告，加 App Group 时触发） | PARTIAL |
| TestFlight / App Store | 是 | 否 | CONFIRMED |
| App Groups、Push、Live Activity push、Time Sensitive、iCloud 等 | 是 | 部分不可用（官方无完整能力清单） | PARTIAL；以 xtool 文档为准：Network Extension 需付费，User Notifications Filtering 需 Apple 特批 |
| 我们的扩展组合（App + Share + Widget/Control + LockedCamera + 可能 Broadcast）= 5+ 个 App ID + App Group | 免费账号几乎无法承载 | — | 推论（基于 10 App ID 限制） |
| **LockedCameraCapture entitlement** | DTS 称该能力**不受限**，并指出提问者写的 `com.apple.developer.locked-camera-capture` 不是有效 entitlement（Xcode 报 "not found and could not be included in profile"），应对照 AVCam 示例的 Locked Camera Capture Extension target。`com.apple.securecapture` 作为 extension point 标识是**提问者自己报告的解法，不是 DTS 原话** | — | PARTIAL（原标 CONFIRMED；已修正）https://developer.apple.com/forums/thread/815656 |
| **iOS 上的 ScreenCaptureKit** | **不需要任何 entitlement**；`com.apple.developer.screen-recording` 不是真实 entitlement，是示例遗留项（DTS Quinn 回复，Apple 已提 bug 修示例；已核对原帖） | — | CONFIRMED https://developer.apple.com/forums/thread/856067 （对简报"SCK on iOS 27"一项：存在且不需特殊 entitlement，属 CONFIRMED；系统授权交互形态在别的调研课题里验证） |
| Broadcast Upload Extension | 需要 App Group + 扩展目标；本轮未核实任何新规 | — | UNVERIFIED |

结论：**账号必须付费**。用 API Key（Team Key，App Manager）驱动 xtool / xcodebuild / 上传 API，Linux 与 CI 共用同一把 key。

---

## 6. macOS VM on 非 Apple 硬件（仅注明）

- 技术：OSX-KVM、Docker-OSX 存在并有教程。
- 法务：macOS SLA 将使用限定在 Apple 品牌硬件；社区共识为在 PC 上跑违规（Docker-OSX 的 FAQ 自己也提示可能违反许可）。非律师意见，来源为论坛，PARTIAL。
- 技术死路：macOS 27 仅支持 Apple 芯片（CONFIRMED），x86 上的 macOS 27/Xcode 27 VM 路径基本关闭；即便用旧 macOS + 旧 Xcode，也不能构建 iOS 27 SDK 的提交（2027-04 要求）。
- 结论：**否决。**

---

## 7. 对 ANetHi 的具体建议

1. **仓库结构**：业务逻辑放 `Packages/*`（纯 Swift），保证 `swift test` 能在 Linux 通过，这部分占大头且可在无 Mac 下 100% 迭代。UI/扩展/Intents 目标用 XcodeGen（`project.yml`）在 CI 生成 xcodeproj（xcodegen 在 Linux 能否跑 UNVERIFIED，反正 CI 在 macOS 上跑）。
2. **CI**：GitHub Actions `xcode-27` 镜像跑 build/test(Simulator)/archive/upload；API key 放 secrets。先在公共仓或额度内试，观察单次耗时。
3. **真机回路**：Linux 上 xtool 直连 iPhone 做快速试验，限于 SwiftUI 界面与无 xcassets/简单 intent；复杂特性以 CI 产物经 TestFlight 装机验证。
4. **何时买/租 Mac**：当出现下列任一情形——需要在 Simulator/Xcode 里调试 Control Widget、Live Activity、LockedCamera 布局；CI 日均 >4 次；排查签名/描述文件问题。起步方案：Scaleway M4-S 按小时租（€0.22/h）验证，再决定包月；或买二手 Mac mini（价格本轮未查，UNVERIFIED）。
5. **Xcode Cloud**：仅作为锦上添花；首次接入借一次云 Mac。
6. **监控 xtool**：每月看一次 PR #326/#327/#397/#325/#449 的合并状态，若 2.0 正式版在 Linux 上补齐 asset catalog + 带参数 intent + 发行签名 + 上传，则可降低对 CI Mac 的依赖。

---

## 8. 简报相关项核对

| 简报说法 | 判定 |
|---|---|
| "ScreenCaptureKit (iOS 27)" 可做录屏+麦克风 | 存在 iOS 上的 SCK 示例（"Capturing screen content on iOS"），无需 entitlement：CONFIRMED（本课题只验证了构建/授权层面，行为细节归其它课题） |
| "LockedCameraCapture" P0 | Entitlement 不受限：CONFIRMED；注意 extension point 标识 `com.apple.securecapture` |
| 工程结构含 `Extensions/{...}` 多扩展 | 可行，但在 Linux 构建链上多数无证据：见 2.1 |
| 其他 iOS 27 能力（Screenshot Automation、Notification Automation 等） | 本课题未核；见其它调研报告 |

---

## 待验证 / 开放问题

1. xtool 在 Linux 上能否构建含 **Control Widget、LockedCameraCapture（ExtensionKit appex）、Live Activity** 的包？目前无任何文档或 issue 证据，需实机小实验（用 Xcode 27.1 xip + Swift 6.4）。
2. xtool 加载预编译 `Assets.car` / 手工 `Metadata.appintents` 当作 `resources` 的变通方法是否可行（PR #397 提到"resources 中提供的 Metadata.appintents 优先"）。
3. GitHub Actions 的 macOS 实际当前每分钟价格（官方文档页未标日期；2026-01-01 降价后的 macOS 数字需在 billing 页或 pricing calculator 复核）；`xcode-27` 标签是否在私有仓/个人账户下可用、是否按 xlarge 计价。
4. Scaleway Mac 官方是否仍有 24 小时最短计费；Hetzner 是否有 Mac 产品。
5. Xcode Cloud 是否存在无 Xcode 的首次接入方式（App Store Connect Web 创建工作流是否允许从 GitHub 仓库首次连接）。
6. `xcodebuild` 使用 ASC API key（`-authenticationKeyPath` 等）在 Xcode 27 下全自动签名 + 导出 App Store IPA 的具体流程，在 CI 中验证。
7. fastlane 在 Linux 上以 API Key 上传是否已合并（PR #22014），或直接自写 `buildUploads` 脚本（推荐，规格已 CONFIRMED）。
8. rcodesign/zsign 能否产出被 App Store Connect 接受的发行签名 .ipa（xtool PR #326 的签名器是否基于 rcodesign）。
9. Swift 宏、`#Preview`、App Intents 宏在 Linux→Darwin SDK 交叉编译下的完整性。
10. Xcode 的许可条款对"在 Linux 上解包 Xcode.xip 抽取 SDK"的约束（xtool 的做法需用户自己下载 xip；法务是否可接受未核）。
11. 二手/新购 Apple silicon Mac mini 的价格与采购可行性。


## 复核记录（verify pass）

复核日期 2026-12-01，独立重取一手来源。

| 原说法 | 结论 | 修正 / 来源 |
|---|---|---|
| xcode-27 runner GA、label、仅 arm64、macOS 27 | upheld | GA 日期以 changelog 为 2026-10-15（URL 日期 10-16）。https://github.blog/changelog/2026-10-16-xcode-27-runner-image-generally-available/ |
| macOS 标准 $0.062/min | upheld（PARTIAL 维持） | 文档页：3/4 核 M1/Intel $0.062，arm64 larger(M2 Pro) $0.102。注意：`xcode-27` 是仅 arm64 的镜像，标准 macOS 档是否能跑未证实，**若须用 `xcode-27-xlarge` 则按 $0.102/min 估算**，成本估算上调约 65%。https://docs.github.com/en/billing/reference/actions-runner-pricing |
| xtool PR #449：Linux/WSL 不支持 asset catalog/app intents/storyboard | upheld | PR 仍是 open draft「[WIP] v2.0.0」；Metal 在 Linux 已由已合并 #471 经 Wine 支持。https://github.com/xtool-org/xtool/pull/449 |
| LockedCameraCapture「无需申请，extension point com.apple.securecapture 来自 DTS」 | **downgraded 到 PARTIAL** | DTS 只说不受限，且指出 `com.apple.developer.locked-camera-capture` 不是有效 entitlement；`com.apple.securecapture` 是提问者自述解法。已改正文。https://developer.apple.com/forums/thread/815656 |
| iOS ScreenCaptureKit 无需 entitlement | upheld | DTS Quinn 确认 `com.apple.developer.screen-recording` 不是真实 entitlement。https://developer.apple.com/forums/thread/856067 |
| 2027-04 起须 iOS 27 SDK；macOS 27 仅 Apple 芯片 | upheld | 页面只写「April 2027」无具体日；macOS 26 为最后支持 Intel 版本。https://developer.apple.com/news/?id=k1mtkt1k |
| Xcode Cloud 25h/月；无 Mac 无官方路径 | corrected（升为 CONFIRMED 不可行） | Apple 明说首个 workflow 须在 Xcode 15+ 中配置；付费档 100h $49.99/250h $99.99/1000h $399.99 属实。https://developer.apple.com/xcode-cloud/get-started |
| buildUploads 平台无关 | downgraded | 官方文档仅列端点，未声明平台无关；属合理推断。https://developer.apple.com/documentation/appstoreconnectapi/build-uploads.md |
| Scaleway €149/月、€0.22/h；24h 最短 | PARTIAL | 价格经搜索摘要核对；官方页 WebFetch 403；24h 最短仅竞品页/2021 M1 报道。https://scaleway.com/en/pricing/apple-silicon |
| 免费账号 7 天、3 App/设备、10 App ID、3 设备 | upheld | https://developer.apple.com/support/compare-memberships ；该页未给 $99 价格，也未提中国区。 |
| macOS VM 违反 SLA | PARTIAL 维持 | 未取到 SLA 原文，不作法律结论。 |

### 本报告遗漏、补充的议题（均 UNVERIFIED，待后续核）

1. **中国区**：Apple Developer Program 在中国大陆以人民币计价、需 D-U-N-S/实名等；GitHub Actions、Scaleway（巴黎）从国内访问的稳定性、TestFlight 在中国区可用性均未查。若用户账号为中国区，价格与流程需单独核实。
2. **Xcode 许可**：在 Linux 解包 Xcode.xip 抽 SDK（xtool 做法）与 Xcode/SDK 许可协议的关系，开放问题 10 仍未解，建议视为风险。
3. **xtool 许可证**：未核对 xtool 与其依赖的开源协议，若要内嵌进 CI 需复核。
4. **Apple 开发者账号注册本身**：首次注册 Developer Program 需要 Apple ID 双重认证及 Apple Developer App（iOS 设备即可，无需 Mac），未验证。
5. **GitHub macOS runner 并发限制与 Xcode 27 镜像在私有仓的可用性**未核（与开放问题 3 重叠）。
