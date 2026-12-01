# 可行性 B：在 Linux 上调试/测试 iOS App + 远程 Mac 工作流

日期：2026-12-01　状态标注：CONFIRMED（读到一手来源）/ PARTIAL / UNVERIFIED / FALSE
说明：本报告由 WebSearch/WebFetch 汇总。WebFetch 返回的是小模型摘要，凡标 CONFIRMED 的条目均指摘要中有明确原文依据；关键条目建议落地前在真机/真 Mac 上复核。

## TL;DR

1. **结论：纯 Linux 无法完成 iOS App 的完整开发闭环，必须有一台 Apple silicon Mac。** Xcode 27 需要 macOS Tahoe 26.6+、on-device 调试 iOS 17+（CONFIRMED，Apple 官方 [release notes](https://developer.apple.com/documentation/xcode-release-notes/xcode-27_1-release-notes.md) 与 [Xcode Support](https://developer.apple.com/support/xcode/)）；“仅 Apple silicon”**仅二手来源（PARTIAL，Apple 官方两页均未明说）**，实务上按 Apple silicon 规划（[Xcode 27.1 release notes](https://developer.apple.com/documentation/xcode-release-notes/xcode-27_1-release-notes.md)、[Xcode 27 Is Out](https://blakecrosley.com/blog/xcode-27-release)）。Simulator / Device Hub / xcodebuild / XCUITest / WebDriverAgent 的构建与签名全部只在 macOS 上。
2. **Linux 能做什么**：与真机直连（pymobiledevice3、go-ios：装 ipa、syslog、截图、崩溃日志、启动进程、起 debugserver 给 lldb 远程调试），以及 xtool 在 Linux 上用 SwiftPM 构建并签名安装简单 iOS App。但这些路径对 **iOS 27 的稳定性未经我们实测**（见第 2 节），且 WebDriverAgent/XCUITest 型 UI 自动化仍需 Mac 先构建一次。
3. **推荐形态**：Linux（Claude Code）经 SSH 驱动一台**常开的 Mac mini 作为 build + Simulator + 真机桥接主机**，再配一台**专用测试 iPhone 插在 Mac 上**（或同局域网）。Linux 上同时装 pymobiledevice3 作为“Mac 不在场时的备用真机通道”。
4. **成本**：新 Mac mini M6（16GB）美国定价 $899（教育 $799），**国行 ¥6,999（教育 ¥6,199），9-22 发售（CONFIRMED，[Apple 中国新闻稿](https://www.apple.com.cn/newsroom/2026/08/apple-unveils-powerful-mac-mini-with-m6-and-m5-pro/)）**；基础存储容量新闻稿未写；二手 M1/M2/M4 mini 更便宜（价格未核实）。云端 Mac 约 $149/月（MacStadium M4.S、Scaleway €149/月或 €0.22/小时）。测试机 iPhone 另计。
5. **单轮迭代延迟（估算，未实测）**：增量 build+安装到 Simulator+截图 约 20–60s；跑一组 XCUITest 约 1–5 min；真机路径多 10–30s（签名安装）。云 CI（GitHub Actions macOS $0.062/分钟）排队+冷启动 2–10 min，不适合 AI 紧循环。
6. **Simulator 无法验证（必须真机）**：截屏自动化触发、ScreenCaptureKit 全屏录屏、Action Button、Back Tap、LockedCameraCapture、真实相机/麦克风、锁屏 Live Activity/灵动岛真实表现、第三方 App 的 Share Extension、NFC、Apple Watch 真机联动。
7. **ANet 已有 `ios-simulator-plugin` 可复用但仅限同机 macOS**：它是本地 spawn `xcrun simctl/xcodebuild/idb` 的 MCP server，无 SSH、无真机、无 XCUITest。需包一层“远程执行器”才能在 Linux 上用（第 5 节）。
8. **简报（brief）纠偏**：iOS 27 的 Screenshot 自动化触发器与 iOS 版 ScreenCaptureKit 均**属实**；但“ScreenCaptureKit 全屏录屏 + 麦克风”是通过**系统选择器 picker 由用户授权**，不是静默录制；且 iOS 27 beta 阶段有论坛报告的音频 bug（见 3 节）。**重要新事实**：Xcode 27 用 **Device Hub 取代 Simulator.app**，devicectl 现在也能管理模拟器。

---

## 1. 前置事实：当前工具链状态（2026-12）

| 项 | 事实 | 状态 | 来源 |
|---|---|---|---|
| Xcode 27 发布 | 2026-09-14 发布，27.1 于 2026-10-15 | CONFIRMED（二手博客，build 号可对照） | [blakecrosley.com](https://blakecrosley.com/blog/xcode-27-release) |
| Xcode 27.1 | Swift 6.4；需要 macOS Tahoe 26.6+；on-device 调试支持 iOS 17+；模拟器 iOS 17+。Xcode Support 页另列出 27.2、27.3 beta 2 | CONFIRMED | [Apple release notes](https://developer.apple.com/documentation/xcode-release-notes/xcode-27_1-release-notes.md) |
| 仅 Apple silicon | “Xcode 27 will only install and run on Apple silicon Macs” | PARTIAL（仅二手博客；Apple release notes/Xcode Support 页均未明说，只确认 macOS 26.6+） | 同上 blake 博客 |
| Device Hub | 随 Xcode 27，“取代 Simulator.app”**仅 Bitrise 博客（beta 期）这样说；WWDC26 260 原文只称“同时管理真机与模拟器”，未提 Simulator.app（PARTIAL）**；统一管理真机+模拟器；Canvas 可交互、Inspector 含诊断/崩溃日志/App 容器 | CONFIRMED | [WWDC26 Session 260](https://developer.apple.com/videos/play/wwdc2026/260)、[Bitrise](https://bitrise.io/blog/post/wwdc-2026-device-hub-and-what-it-means-for-ci-cd) |
| devicectl 扩展到模拟器 | 同一 CLI 管真机与模拟器，`--json-output`（需文件路径）；新增 orientation、biometrics 模拟、memory warning 等；beta 时 `copy to/from`、`info files`、`profile` 等在模拟器上报错 | PARTIAL（仅 Bitrise beta 期文章；WWDC 260 逐字稿的 devicectl 示例全是真机，未提模拟器；现状需复核） | [Bitrise](https://bitrise.io/blog/post/wwdc-2026-device-hub-and-what-it-means-for-ci-cd) |
| simctl 仍可用 | simctl 与 devicectl 并存，simctl 27 新增 `reboot` | CONFIRMED | Bitrise、blake 博客 |
| Simulator 首次启动慢 | “Initial Simulator launch can take several minutes” | CONFIRMED | Xcode 27.1 release notes |
| 2027-04 强制 iOS 27 SDK | “starting April 2027 … must be built with iOS 27 SDK” | PARTIAL（博客转述 Apple 公告，官方 Upcoming Requirements 页当时未列） | blake 博客 |
| Device Hub 不支持远程屏幕共享 iOS 27 以前系统 | 评论者所述 | UNVERIFIED | 搜索摘要 |

---

## 2. 从 Linux 与真机通信

### 2.1 工具矩阵

| 工具 | Linux | iOS 17+ | 能做 | 备注 / 状态 |
|---|---|---|---|---|
| **pymobiledevice3** (doronz88) | 是（需 usbmuxd） | 是，no-root tunnel；iOS 17.4+ 推荐 lockdown tunnel；tunnel 需 root（`remote tunneld` / `start-tunnel`） | syslog/oslog、截图、crash reports、DDI 自动挂载、apps/profiles、DVT launch、`developer debugserver start-server`（lldb 远程）、`amfi enable-developer-mode`（设备无密码才能自动开） | README CONFIRMED（[GitHub](https://github.com/doronz88/pymobiledevice3)）。最近发布 v11.66.1（11-27）声明在 iOS 27.2 真机验证；v11.65.0 提到 iOS 27.3（[releases](https://github.com/doronz88/pymobiledevice3/releases)）—— **对 iOS 27 积极维护，CONFIRMED**。debugserver 子命令细节来自 [dinghy-lib 源码](https://docs.rs/crate/dinghy-lib/0.8.4/source/src/apple/device.rs) 的用法示例，PARTIAL，需 `--help` 核对 |
| **go-ios** (danielpaulus) | 是 | 需 `sudo ios tunnel start`；有 `--userspace-port` 用户态隧道 | install ipa/app、debug（LLDB 会话/dproxy）、screenshot（含 MJPEG 流）、syslog、`runwda` | [README](https://github.com/danielpaulus/go-ios) CONFIRMED；iOS 26/27 逐版本支持 UNVERIFIED |
| **libimobiledevice** | 是 | 对 iOS 17+ 的 CoreDevice/RemoteXPC 服务支持滞后 | 老式 lockdown 服务（afc、syslog 部分） | 本次未取得一手来源，UNVERIFIED。**不建议作为主力** |
| **xtool** (MIT) | 是（Linux/WSL/macOS） | — | SwiftPM 构建 iOS App、签名安装 (`xtool install/launch/devices`)、Apple Developer Services | [GitHub](https://github.com/xtool-org/xtool) CONFIRMED 基本能力；**扩展(Share/Widget/Control)、lldb、Xcode 项目支持程度 UNVERIFIED（2.0 beta 称支持 Xcode 项目）**。ANetHi 大量依赖 App Extension/Widget/Control/Live Activity，**不能假设 xtool 够用** |
| **Appium / WebDriverAgent** | 否 | — | UI 自动化 | 构建并签名 WDA 必须 macOS+Xcode（[Appium 文档 latest](https://appium.github.io/appium-xcuitest-driver/latest/getting-started/system-requirements/)，CONFIRMED）；**Xcode 27 / iOS 27 支持：CONFIRMED（driver 11.1.2–12.12.4 完整支持 Xcode 16–27.x；12.12.5+ 支持 Xcode 26.0+；iOS/iPadOS 27 设备由 driver 11.1.2+ 完整支持）**；真机经 appium-ios-remotexpc（iOS 18+ 走 Remote XPC 隧道），官方另有 Non-macOS Hosts 指南称 Windows/Linux “有限支持”——**Linux 驱动 Appium 的边界值得 spike，不再简单判“否”**。WDA 在 Mac 上构建一次后，可用 pymobiledevice3/go-ios `runwda` 从 Linux 启动（go-ios 有该命令，端到端 UNVERIFIED） |
| **idb** | companion 仅 macOS | — | 模拟器 tap/swipe/describe | ANet 插件已用；Xcode 27 兼容性 UNVERIFIED |
| **Device Hub / devicectl** | 否 | 是 | 真机安装、启动、日志、Canvas 实时操作 | Mac 本地工具；见 1 节 |

### 2.2 iOS 26 / 27 上的已知风险（均来自论坛/issue，非 Apple 官方定论）

- 真机要求：**Developer Mode 开启** + **开发者签名的构建**（免费 Personal Team：最多 10 个 App ID、3 台设备、每设备 3 个 App，profile 7 天过期（CONFIRMED，[Apple compare memberships](https://developer.apple.com/support/compare-memberships/)）；Share Extension/App Group/Control/Live Activity 等 capability 是否受限——Apple 该页未列，UNVERIFIED，付费账号 $99/年更稳）。
- iOS 27 beta 有 “The developer disk image could not be mounted”（错误 12040，Cryptex 个性化向 Apple 服务器取票失败，[论坛](https://developer.apple.com/forums/thread/834610)）。意味着 **DDI 个性化需要联网访问 Apple**；Linux 工具同样受影响。现状（正式版）UNVERIFIED。
- pymobiledevice3 v11.13.0：macOS 27 上非 root 时内核只返回调用者自己的 socket，导致原生 tunnel 找不到 remoted 连接，已修复（搜索摘要，PARTIAL）。**Linux 不受此特定问题影响，但说明 Apple 在 27 上持续改动 RemoteXPC 周边**。
- rvictl 在 iOS 27 beta3 失效（论坛，PARTIAL）——影响抓包流程，不影响本方案。
- “iOS 27+ 屏幕镜像/控制”：pymobiledevice3 README 原文“in any browser or VNC client, with touch, buttons, keyboard, audio and clipboard (iOS 27+)”（CONFIRMED 存在）；v11.66.1 发布说明称在 iPhone12,1 / iOS 27.2 上测过 `serve-vnc`、`serve-web` 11 分钟会话（CONFIRMED，[releases](https://github.com/doronz88/pymobiledevice3/releases)，最新 v11.67.2，11-30）；**延迟/稳定性仍 UNVERIFIED，且 README 未提 debugserver/lldb，故 lldb 路径只有第三方示例**；一篇日文博客的 CoreDevice 实验显示输入注入可行而视频流在 iOS 26.6 上被拒（PARTIAL，未指明用的是否 pymobiledevice3）。若成立，将是 Linux 上无需 WDA 就“看见并操作真机”的关键能力，**值得作为第一个 spike**。
- 无法通过任何官方 API 在真机上注入触摸（Apple DTS 称需外设模拟，[论坛](https://developer.apple.com/forums/thread/794952) 搜索摘要，PARTIAL）；真机 UI 自动化只能靠 XCUITest/WDA。

### 2.3 Linux 直连真机的最小命令流（模板，需实测）

```bash
# 一次性：真机开 Developer Mode，信任电脑
sudo systemctl start usbmuxd
sudo pymobiledevice3 remote tunneld &                  # iOS 17+ tunnel
pymobiledevice3 mounter auto-mount                      # DDI（需联网）
pymobiledevice3 apps install ./ANetHi.ipa
pymobiledevice3 developer dvt launch com.anet.hi
pymobiledevice3 syslog live | grep ANetHi
pymobiledevice3 developer dvt screenshot out.png        # 子命令名以 --help 为准
pymobiledevice3 crash pull ./crashes
# 远程调试：起 debugserver，lldb 连入（Linux 需自带 lldb，且要有设备端符号）
pymobiledevice3 developer debugserver start-server
```

Linux 上的 lldb 对 arm64 iOS 目标可用，但需要匹配的 dSYM/SDK 符号；**未验证**。务实做法：用 `os_log` + 崩溃日志 + 单元测试定位，lldb 交互调试留给 Mac。

---

## 3. 哪些功能只能真机验证

Apple 对相机类的态度：“Test camera apps on real devices”，Simulator 对实时性能给“虚假安全感”（Apple 工程师在 [论坛](https://developer.apple.com/forums/thread/848083) 回复，CONFIRMED）。iPhone Duo 模拟器 runtime 里 `AVCaptureDevice.DiscoverySession` 返回空（楼主报告，PARTIAL）。

| 功能 | Simulator | 真机必需？ | 状态/依据 |
|---|---|---|---|
| Screenshot 自动化触发（“截图保存时”） | 无法触发真实系统截图流程 | **是** | 触发器存在：Apple《New in iOS 27》列出 “Screenshot（When a screenshot is saved）”，WWDC26 “What's new in Shortcuts” 介绍（[Apple Support](https://support.apple.com/en-us/149045)、[WWDC26 310](https://developer.apple.com/videos/play/wwdc2026/310)）；CONFIRMED 存在，**是否把截图对象直接交给 App Intent、有无确认弹窗、App 被杀可靠性 UNVERIFIED**，只能真机测 |
| ScreenCaptureKit（iOS 27）全屏/录屏+麦克风 | 否 | **是** | Apple 示例（availability iOS 27.0+）“requires a device running iOS 27 or later”；另有 `SCRecordingOutput`（直接编码 MP4）、`SCClipBufferingOutput`（15 秒内存滚动缓冲）；相机叠加仅 in-app 模式（`SCVideoEffectOutput`）；用系统 `SCContentSharingPicker`；后台需 `UIBackgroundModes: screen-capture`、`audio`；全屏模式**不支持相机叠加**（[Apple 文档](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios.md)，CONFIRMED）。已知论坛问题：VoIP 音频全零、`excludesCurrentProcessAudio` 异常、iPadOS 120Hz 限 60fps（PARTIAL，个人报告）。**FALSE/overstated 提醒**：brief 的“ScreenCaptureKit 全屏+麦克风 P0”可行，但必须经系统 picker 由用户选择，不能静默（“每次”授权是否必须：Apple 文档未说明，UNVERIFIED） |
| ReplayKit | 否 | 是 | iOS 27 已有弃用迹象（`audioApp` 缓冲类型弃用，指向 SCK；论坛 PARTIAL） |
| Action Button 触发 | 否 | **是** | 硬件按键；无 Apple 文档证明 Simulator 支持。UNVERIFIED，按“否”处理 |
| Back Tap | 否 | **是** | 辅助功能硬件手势（加速度计）；UNVERIFIED，按“否”处理 |
| LockedCameraCapture | 否 | **是** | 框架 iOS 18.0+，入口为 Control Center/锁屏/Action button（[Apple 文档](https://developer.apple.com/documentation/lockedcameracapture) CONFIRMED）；需锁屏态+专属 entitlement（论坛提到 appex provisioning 缺 locked-camera entitlement，PARTIAL）。本轮未读官方文档，需另行查 |
| 相机、麦克风质量 | 否/Mock | **是** | 见上 |
| Live Activity 锁屏/灵动岛 | Simulator 可显示 Live Activity 与灵动岛（Xcode 14.1+ 起；本轮未重取证，UNVERIFIED），**锁屏真实渲染、AOD、刷新预算需真机** | 部分 | — |
| 推送 (APNs) | Simulator 支持 `xcrun simctl push` 的模拟推送；真实 APNs 需真机 | 真实 APNs 是 | 模拟推送能力来自既往知识，UNVERIFIED（本轮未取证） |
| 第三方 App 的 Share Extension | 仅能用系统 App（Safari/Photos 等 sim 内置）验证 | **是**（微信/小红书/抖音等） | 国内 App 在模拟器上基本不可用 |
| NFC | 否 | 是 | 硬件 |
| Apple Watch 联动 | Watch Simulator 可与 iPhone Sim 配对（Device Hub 支持配对，CONFIRMED，见 WWDC26 260），但 Digital Crown/传感器/HealthKit/真实录音需真机 | 部分 | — |
| Control Center Control / 小组件 | Simulator 可看 Widget；Control Widget 的系统入口与锁屏位需真机 | 部分 | UNVERIFIED |
| Face ID / 生物识别 | 可模拟（devicectl `simulate biometrics`，CONFIRMED） | 否 | Bitrise |

---

## 4. AI agent 迭代循环：Linux 经 SSH 驱动远程 Mac

### 4.1 Mac 端准备（一次性）
- Mac 登录用户保持自动登录（Simulator / 部分 UI 测试需要 GUI session；纯 `xcodebuild test` 对模拟器可 headless，但稳定性建议保留登录会话 + 防休眠 `caffeinate`/节能设置）。
- 安装 Xcode 27.1，`xcodebuild -runFirstLaunch`，下载 iOS 27 simulator runtime，**预启动一次模拟器**（首次启动可达数分钟，见 1 节）。
- SSH key 登录，Linux 侧用 `~/.ssh/config` 的 `ControlMaster auto / ControlPersist 10m` 降低每次连接延迟。
- 代码同步：`rsync -az --delete` 或 Mac 侧 git worktree（推荐：Linux 提交到 git remote/本地裸仓，Mac `git fetch && git checkout`），避免两边编辑。
- 真机接入 Mac：USB 配对、信任、开 Developer Mode，Xcode 注册设备；之后 `xcrun devicectl` 可无头安装启动。

### 4.2 命令清单（均为已知命令；simctl 27 具体行为以实机为准）

| 步骤 | 命令（在 Mac 上执行，Linux 经 `ssh mac '...'`） | 备注 |
|---|---|---|
| 构建 | `xcodebuild -scheme ANetHi -destination 'platform=iOS Simulator,id=<UDID>' -derivedDataPath ~/dd build \| xcbeautify` | 增量快 |
| 单测/UI 测 | `xcodebuild test -scheme ANetHi -destination ... -resultBundlePath r.xcresult` | 输出 `.xcresult` |
| 解析结果 | `xcrun xcresulttool get ...` / `xcresulttool get test-results summary`（子命令随版本变化，需核对） | 回传 JSON 给 Linux |
| 安装/启动 | `xcrun simctl install booted X.app`；`xcrun simctl launch booted com.anet.hi`；`simctl openurl booted anethi://...` | ANet 插件已封装 |
| 截图/录屏 | `xcrun simctl io booted screenshot s.png`；`xcrun simctl io booted recordVideo v.mp4` | `scp` 回 Linux，agent 用多模态读图 |
| 日志 | `xcrun simctl spawn booted log stream --predicate 'subsystem=="com.anet.hi"'` / `log show --last 60s` | |
| 设置状态 | `xcrun devicectl ...`（27 新增 orientation/biometrics）或 `simctl ui booted appearance dark`、`simctl privacy` | |
| 真机安装 | `xcrun devicectl device install app --device <id> X.app`；`device process launch --console` | |
| 真机截图/日志 | Mac 上：devicectl/Device Hub（Linux 侧无命令式截图，需 `screencapture` 在 Mac 抓 Device Hub 窗口，UNVERIFIED）；或 Linux 上 pymobiledevice3 直连另一台真机 | |
| UI 断言 | XCUITest 内 `XCTAttachment(screenshot:)` 写入 xcresult，并用 accessibility id 做断言 | AI 稳定性高于坐标点击 |

### 4.3 Agent 循环

```
edit(Linux) -> git push -> ssh mac: build+test(sim) -> xcresult/screenshot/log -> scp 回 -> agent 读图+日志 -> 修正 -> 重复
```
可见反馈来源优先级：编译错误 > 单测 > XCUITest 断言+附件截图 > simctl 截图（让模型视觉判断）> 真机（人工）。

### 4.4 延迟估算（**均为经验估算，未实测**）

| 路径 | 典型单轮 |
|---|---|
| Linux→Mac 增量 build + 模拟器安装启动 + 截图回传 | 20–60 s |
| 同上 + 小规模 XCUITest | 1–5 min |
| Mac 冷编译（全量，含 Widget/Extension） | 3–10 min |
| 真机 devicectl 安装启动（Mac 上） | +10–30 s |
| 云 CI（GitHub Actions macOS）push→结果 | 3–15 min 含排队 |
| Simulator 首次启动 | 数分钟（Apple 已知问题） |

---

## 5. ANet 的 `ios-simulator-plugin` 评估

路径：`/data/projs/ANet-One/apps/anet-cli/packages/ios-simulator-plugin`（已读 README、package.json、skill、command、src/providers、test；未读任何密钥文件）。

**是什么**：版本 0.1.0、MIT、私有包 `@anet/ios-simulator-plugin`，一个 ANet 插件：manifest `.anet-one-plugin/plugin.json` + stdio MCP server（`@modelcontextprotocol/server 2.0.0` + zod，Node 24）+ skill `ios-dev` + slash command `/ios-dev`。官方捆绑名 `ios-simulator@anet-plugins-official`，模型可见名 `mcp__ios_simulator__<tool>`。

**20 个工具**：`ios_preflight / list_simulators / boot_simulator / show_simulator / discover_project / create_app / build_app / build_and_run / install_app / launch_app / terminate_app / open_url / screenshot / logs / ui_status / ui_tap / ui_swipe / ui_type_text / ui_button / ui_describe`。实现：`src/lib/run.ts` 里用 `child_process.spawn` **本地**执行 `xcrun simctl`、`xcodebuild`、`idb`；截图返回 base64 PNG；logs 用 `simctl spawn log show --last Ns` + 以 bundle id 过滤的 predicate（含 ID 白名单正则防注入）；UI 动作仅走 `idb`，且作为可替换 backend 预留 XcodeBuildMCP；`ios_create_app` 可生成最小 SwiftUI 工程（内含防覆盖/路径逃逸测试）。

**能复用的**：工具面设计、skill 工作流（preflight→discover→build_and_run→screenshot）、输入校验、测试结构、截图直接回给多模态模型。

**不满足我们需求之处**：
1. **仅 macOS 本机**——所有命令本地 spawn，无 SSH/远端抽象；在 Linux 上 `ios_preflight` 就失败。
2. **无 `xcodebuild test`/XCUITest/xcresult 解析**——grep 未命中 test 相关实现，AI 无结构化断言反馈（只能看图）。
3. **无真机**（无 devicectl / pymobiledevice3），无录屏 `recordVideo`。
4. **依赖 Simulator.app 渲染**（README：“Use Apple's macOS Simulator app for rendering”）。Xcode 27 已换成 Device Hub；`ios_show_simulator` 等是否仍有效 **UNVERIFIED**。
5. **idb 在 Xcode 27 上的兼容性 UNVERIFIED**，idb 项目活跃度本轮未查。
6. 默认设备 “iPhone 16” 是旧的；Xcode 27 可用设备需更新。

**改造建议**（最小）：给 `run()` 加一个 `executor`（`local | ssh:<host>`），所有 `xcrun/xcodebuild` 命令包进 `ssh -o ControlPath=... host --`；`screenshot` 先在 Mac 落盘再 `scp`/`ssh cat` 回传；新增 `ios_test`（xcodebuild test + xcresulttool 摘要）、`ios_record_video`、`ios_device_*`（devicectl）、`ios_sim_set`（devicectl 新命令）；真机在 Linux 一侧新增 pymobiledevice3 provider。预估工作量：1–3 天（估算）。

---

## 6. 成本与方案对比

汇率按 1 USD ≈ 7.1 CNY 粗估（未核实）；人民币价格未查国行/教育优惠。

| 方案 | 一次性 | 持续 | 迭代延迟 | 评价 |
|---|---|---|---|---|
| **A. 新 Mac mini M6 16GB** | $899（教育 $799）；**国行 ¥6,999（教育 ¥6,199）** | 电费、几乎为零 | 最低（本地） | **推荐**。[Apple 2026-08 发布](https://www.apple.com/li/newsroom/2026/08/apple-unveils-powerful-mac-mini-with-m6-and-m5-pro/)，9-22 上市（CONFIRMED）。“M4 款已停产”**无 Apple 一手来源（UNVERIFIED）**；仅确认 2026-05 Apple 取消 256GB M4 款，M4 起价升至 $799/512GB（[9to5Mac](https://9to5mac.com/2026/05/01/apple-discontinues-base-mac-mini-now-starts-at-799-with-512gb-storage/)）；M6 官网配置页可选 256GB/512GB/1TB。16GB 够 Xcode+Sim，但 512GB 以下存储要紧——Xcode+runtime 多版本很占盘（建议 ≥512GB，价格未核实） |
| A'. 二手 M1/M2/M4 mini | 价格 UNVERIFIED | 同上 | 同 A | Xcode 27 支持 Apple silicon（含 M1，需 Tahoe 26.6）——可行；省钱首选 |
| **B. 云 Mac 租用** | 0 | MacStadium M4.S（16GB/256GB）$149/月、M4.M $249、M4.L（M4 Pro）$349，页面未列 M6（[MacStadium](https://www.macstadium.com/pricing)，CONFIRMED）；Scaleway €149/月、€0.22/小时（官网 403，未能复核，UNVERIFIED） | SSH 往返 + 网络延迟 | 一年成本≈买一台 mini；**无法接真机 USB**（真机需另想办法），不适合 ANetHi（极度依赖真机） |
| **C. 纯云 CI** | 0 | GitHub Actions macOS 标准 runner $0.062/分钟（CONFIRMED，[GitHub docs](https://docs.github.com/en/billing/reference/actions-runner-pricing)，标准为 M1/Intel；M2 Pro xl $0.102）；Xcode Cloud 含 25 h/月，100 h $49.99（PARTIAL，二手摘要） | 分钟级、不可交互 | 只适合回归，不适合 AI 紧循环；跑不了真机 |
| D. 纯 Linux（xtool+pymobiledevice3） | 0 | 0 | 秒级 | 只能做极简 App；Extension/Widget/Control/测试/签名能力 UNVERIFIED；**不推荐作主路径，作备用通道** |
| 测试 iPhone | 用现有旧机即可，须能升 iOS 27（Xcode 27.1 提到 iPhone 15 Pro 配对 unsupported 的论坛 bug，PARTIAL） | — | — | 必须；至少 1 台，建议 iOS 27 最新 + 1 台 iOS 26 兼容机（可选） |
| Apple Developer Program | $99/年 | — | — | Share/App Group/Control/Push/LockedCameraCapture 等 capability 需要；TestFlight 分发也需要 |

**建议**：A（或 A'）+ 专用测试 iPhone；预算 ≈ ¥4,000–6,500 + $99/年。

---

## 7. 推荐 Dev-Loop 架构

```
┌───────────────────────── Linux x86_64 (Claude Code) ─────────────────────────┐
│  Swift 源码/测试/XCUITest 编辑   git (origin)                                  │
│  ANet ios-plugin (改造: executor=ssh)   pymobiledevice3/go-ios (备用真机通道)   │
└───────┬───────────────────────────────┬─────────────────────────────┬──────────┘
        │ ssh+ControlMaster / git pull  │ 截图、xcresult、日志回传      │ USB/网络(tunneld)
        ▼                               │ (scp/rsync)                 ▼
┌──────────────── Mac mini (Apple silicon, Xcode 27.1, 常开) ──────┐   ┌───────────────┐
│ xcodebuild build/test ──► iOS 27 Simulator / Device Hub           │   │ 备用: 直连测试机 │
│ simctl io screenshot|recordVideo, log stream, openurl, push       │   └───────────────┘
│ xcresulttool -> JSON 摘要                                         │
│ devicectl: install/launch/console ──► 测试 iPhone (USB, DevMode)  │
│ launchd: caffeinate、自动登录                                      │
└────────────────────────────────┬──────────────────────────────────┘
                                 │ USB / Wi-Fi 调试
                                 ▼
                    测试 iPhone (人手可达) ── 人工验证: 截屏自动化/录屏/
                    Action Button/Back Tap/锁屏相机/Live Activity/NFC/Share
Fast loop(秒~分钟): Linux→Mac Simulator;  Slow loop(人在场): 真机
CI(可选): GitHub Actions macOS 跑回归，TestFlight 分发
```

## 8. AI 独立能做 vs 需要拿手机的人

| 任务 | AI 独立完成？ | 说明 |
|---|---|---|
| 编写 SwiftUI/App Intents/Widget/Extension 代码 | 是 | Linux 上编辑 |
| 编译、静态检查、单元测试 | 是（经 SSH Mac） | |
| Simulator 内 UI 流程、截图判读、日志分析 | 是 | XCUITest + simctl |
| 深链、模拟推送、外观/定位/生物识别模拟 | 是 | simctl/devicectl |
| 安装/启动 App 到真机并读日志、崩溃 | 是（前提：手机已一次性配对、Developer Mode 开启、插在 Mac 上） | |
| 真机 XCUITest（点击流） | 基本是 | 需一次性在 Mac 上授权/信任开发者；Mac 上执行 |
| 真机截图/录屏取回 | 部分 | 依赖 devicectl/Device Hub 或 pymobiledevice3；iOS 27 行为需 spike |
| Screenshot 自动化触发（需用户创建 Shortcuts 自动化并授权） | 否 | 人配置自动化+截屏，AI 读日志验证 |
| ScreenCaptureKit picker 授权、麦克风/相机权限弹窗 | 否 | 首次授权需人点击 |
| Action Button / Back Tap / 控制中心配置 | 否 | 系统设置 |
| LockedCameraCapture（锁屏状态）| 否 | 人需锁屏拍照 |
| Share Extension 在微信/小红书/抖音 | 否 | 人在对应 App 里分享 |
| NFC、Watch 真机、音质主观评价、电量/发热 | 否 | |
| Developer Mode 首次开启、信任电脑、登录 Apple ID/签名 | 否（一次性） | pymobiledevice3 `amfi enable-developer-mode` 仅设备无密码时可自动 |
| 打包上架 / TestFlight | 半自动 | 账号/双重认证需人 |

## 9. 待验证/开放问题

1. pymobiledevice3 在 **iOS 27.x 正式版真机**上：tunnel、`mounter auto-mount`（Cryptex 个性化 12040 错误是否已消失）、`debugserver`+Linux lldb 是否真能下断点？需 spike（半天）。
2. pymobiledevice3 README 所说“iOS 27+ 屏幕镜像与控制（含剪贴板）”的具体命令、延迟、是否允许触摸注入？
3. xtool 对 App Extension / Widget / Control / Live Activity / App Group 的支持度；能否在 Linux 构建 ANetHi 全部 target？
4. Appium XCUITest driver / WDA 对 Xcode 27 的支持版本；idb 对 Xcode 27 / Device Hub 的兼容性。
5. `xcrun devicectl` 27.x 是否提供真机 screenshot/录屏/ log stream 的命令行（WWDC26 260 页未展示）；`simctl io recordVideo` 在 Device Hub 时代是否不变。
6. LockedCameraCapture 官方文档、entitlement、模拟器支持状态（本轮未读官方页）。
7. Screenshot 自动化触发器是否能传入截图对象给 App Intent、是否有确认弹窗、App 被杀时的可靠性（需真机实测）。
8. 免费 Apple ID 能否运行含 Extension/App Group 的 ANetHi；是否必须 $99 账号。
9. 国行 Mac mini M6 价格、教育优惠、二手 M1/M2/M4 行情；汇率。
10. 单轮延迟、Mac 无头 Simulator 稳定性（登录会话要求）均为估算，需在首台 Mac 上实测。
11. ANet 插件对 Xcode 27（Device Hub 取代 Simulator.app）的兼容；是否应改为 devicectl 统一接口。
12. 各条 CONFIRMED 的二手博客（blakecrosley.com、Bitrise）信息应回到 Apple 官方 Xcode 27 release notes 复核。

---

## 复核记录（verify pass）

复核日期 2026-12-01。原则：Apple 官方页读不到则降级。

| # | 原结论 | 复核结果 | 来源 |
|---|---|---|---|
| 1 | Xcode 27 仅 Apple silicon（CONFIRMED） | **降为 PARTIAL**。Apple release notes 与 Xcode Support 页只确认 macOS Tahoe 26.6+、设备调试 iOS 17+、模拟器 iOS 17+；“仅 Apple silicon”只有二手博客 | [release notes](https://developer.apple.com/documentation/xcode-release-notes/xcode-27_1-release-notes.md)、[Xcode Support](https://developer.apple.com/support/xcode/) |
| 2 | Device Hub 取代 Simulator.app；devicectl 扩展到模拟器（CONFIRMED） | **降为 PARTIAL**。WWDC26 260 逐字稿未提 Simulator.app 被取代，devicectl 示例全为真机，未提模拟器；这两点仅 Bitrise（beta 期）。Xcode 27.1 release notes 仍有 “Simulator” 小节（首次启动数分钟；iPhone Duo runtime 下大多数 app extension 不能运行/调试，StandBy 不可用） | [WWDC26 260](https://developer.apple.com/videos/play/wwdc2026/260)、[Bitrise](https://bitrise.io/blog/post/wwdc-2026-device-hub-and-what-it-means-for-ci-cd) |
| 3 | pymobiledevice3 Linux/iOS 27（CONFIRMED） | **维持 CONFIRMED**。README 明说 Windows/Linux 可用、no-root tunnel；最新 v11.67.2（11-30）；v11.66.1 在 iOS 27.2 实机测了 `serve-vnc`/`serve-web`。**补充**：README 另有 iOS 27+ 屏幕镜像/控制（触摸、按键、键盘、音频、剪贴板，经浏览器/VNC），报告原先低估；README 未提 debugserver/lldb | [GitHub](https://github.com/doronz88/pymobiledevice3)、[releases](https://github.com/doronz88/pymobiledevice3/releases) |
| 4 | lldb 远程调试（PARTIAL） | 维持 PARTIAL，未找到 Apple/官方来源 | — |
| 5 | Appium/WDA Xcode 27 矩阵未知（PARTIAL） | **已可确认**：driver 11.1.2–12.12.4 完整支持 Xcode 16–27.x，12.12.5+ 支持 Xcode 26.0+，iOS 27 设备完整支持；真机走 appium-ios-remotexpc；非 macOS 主机“有限支持”。构建/签名 WDA 仍需 macOS | [Appium 文档](https://appium.github.io/appium-xcuitest-driver/latest/getting-started/system-requirements/) |
| 6 | Screenshot 自动化触发器（CONFIRMED） | **维持 CONFIRMED**：Apple 支持页列 “When a screenshot is saved”，iOS/iPadOS/macOS；对象传递/确认弹窗等仍 UNVERIFIED | [Apple Support](https://support.apple.com/en-us/149045) |
| 7 | ScreenCaptureKit iOS 27（CONFIRMED） | **维持**。精确化：availability iOS 27.0+；picker `present()` / `presentForCurrentApplication()`；背景模式 `screen-capture`+`audio`；相机叠加仅 in-app 模式；新增 `SCRecordingOutput`、`SCClipBufferingOutput`（15s 滚动缓冲）。原文“每次授权”Apple 未说明，已改 UNVERIFIED | [Apple 示例](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios.md) |
| 8 | Mac mini M6 $899、9-22 上市（PARTIAL） | **价格/日期升为 CONFIRMED**：$899（教育 $799）、16GB 起（可选 32GB）、9-22 到货；**国行 ¥6,999（教育 ¥6,199）**，原 ¥6,400 估算有误已更正。新闻稿未写基础存储。**M4 停产无一手来源**（仅确认 2026-05 取消 256GB M4 款） | [Apple 新闻稿](https://www.apple.com/li/newsroom/2026/08/apple-unveils-powerful-mac-mini-with-m6-and-m5-pro/)、[中国新闻稿](https://www.apple.com.cn/newsroom/2026/08/apple-unveils-powerful-mac-mini-with-m6-and-m5-pro/)、[9to5Mac](https://9to5mac.com/2026/05/01/apple-discontinues-base-mac-mini-now-starts-at-799-with-512gb-storage/) |
| 9 | 云 Mac 价格（PARTIAL） | MacStadium M4.S/M/L = $149/$249/$349 月付 CONFIRMED（无 M6）；GitHub Actions 标准 macOS $0.062/分钟 CONFIRMED；Scaleway 官网 403，保持 UNVERIFIED | [MacStadium](https://www.macstadium.com/pricing)、[GitHub docs](https://docs.github.com/en/billing/reference/actions-runner-pricing) |
| 10 | ANet 插件无 ssh/test/devicectl/录屏（CONFIRMED） | **复核成立**：对 `src` grep ssh、xcodebuild test、devicectl、recordVideo 均无命中 | 本地 grep |
| 11 | DDI 12040（PARTIAL） | 维持；Apple 官方 release notes 未见相关条目，正式版状态仍 UNVERIFIED | — |
| 12 | 相机模拟器空（PARTIAL） | 维持；Xcode 27.1 release notes 仅提到 iPhone Duo runtime 下 `CameraCaptureAccessory` 与 extension 调试的限制，未证实“相机发现为空” | release notes |

### 新增补充

- **iPhone Duo**：Xcode 27.1 出现 “iPhone Duo” 模拟器 runtime；该 runtime 下**大多数 app extension 无法运行/调试**，对 ANetHi 的 Widget/Share/Control 测试有直接影响，应使用常规 iPhone runtime。
- **LockedCameraCapture**：框架 iOS 18.0+（非 iOS 27 新增），入口含 Control Center/锁屏/Action button；entitlement 名称仍未核实。
- **免费账号**：Personal Team 限 10 App ID、3 设备、每设备 3 个 App、7 天过期；capability 限制 Apple 未在该页列出，仍需实测；Developer Program 国区价格（常见记忆 ¥688）Apple 页未列，UNVERIFIED。
- **xtool**：MIT 许可；2.0 beta 称支持 Xcode 项目构建与热重载，extension/lldb 仍无证据。
- **中国区**：Mac mini M6 国行 ¥6,999 可买，已纳入预算；国内 App 的 Share Extension 仍须真机。
- **Appium 另一条路**：既然 driver 官方有 Non-macOS 指南，建议 spike “Mac 一次性构建 WDA，Linux 侧 Appium + remotexpc 驱动真机”。
