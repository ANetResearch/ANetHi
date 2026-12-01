# 10 - iOS 采集 1：截屏与录屏（Screenshot automation / ScreenCaptureKit / ReplayKit）

调研日期 2026-12-01。状态标记：CONFIRMED（见到一手来源）/ PARTIAL / UNVERIFIED / FALSE。
本文所有"一手"= developer.apple.com 文档（通过 `.md` 版本读到的 availability 元数据与正文）、Apple Developer Forums 里 Apple DTS/工程师的回复、support.apple.com。二手 = 博客/新闻/GitHub PR，已单独标注。

## TL;DR

1. **brief 的"ScreenCaptureKit (iOS 27)"成立（CONFIRMED）**。ScreenCaptureKit 在 iOS/iPadOS/tvOS/visionOS 27.0 首次可用（此前仅 macOS 12.3+/Mac Catalyst 18.2+）。Apple 文档原话："ScreenCaptureKit replaces ReplayKit for screen streaming and mirroring. A broadcast extension is no longer necessary."
   [framework 文档](https://developer.apple.com/documentation/screencapturekit.md)
2. **架构变化是决定性的**：全屏（跨 App）录屏现在在**主 App 进程内**完成：`SCContentSharingPicker.shared.present()` -> 用户在系统 picker 里选"整个显示器"并可开麦克风开关 -> `SCStream` 帧/麦克风音频直接进主 App，`SCRecordingOutput` 直接写 MP4。**不再需要 Broadcast Upload Extension、App Group、50MB 内存限制**（对 SCK 路径）。需要 Info.plist `UIBackgroundModes` 含 `screen-capture`（+ `audio`）才能在后台继续。[Apple 官方 sample](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios.md)
3. **ReplayKit 旧路径已被标 deprecated**：`RPSystemBroadcastPickerView` availability 为 "iOS 12.0 - 27.0"（区间结尾 27.0 = 在 27.0 弃用）。仍可用，但 ANetHi 作为新项目应只做 iOS 27+ 的 SCK 路径，**不必实现 Broadcast Extension**（除非要支持 iOS 26 及以下）。
4. **brief 的"Screenshot Automation (iOS 27)"成立但细节全是未知（PARTIAL）**：Apple 的 iOS 27 "New in..." 页面确认新增触发器 "When a screenshot is saved"（iOS/iPadOS/macOS）。iOS 26 **没有**该触发器（Apple 的 iOS 26 Shortcuts 更新说明只列了时间/闹钟停止/特定发件人邮件/特定联系人消息）。**Apple 一手文档未说明：触发器是否把截图作为 Shortcut Input、是否可免确认运行**。唯一的实测二手文章（Classmethod）的做法是触发后用 "Get Latest Screenshots" 动作自己取图，并**关掉 trigger notification 开关**以避免每次提示。-> 必须真机验证。
5. **第三方 App 未见公开 API 能把自己"插进"iOS 26 的截屏预览 UI（PARTIAL，缺失证据，非肯定的否定；见复核记录）**。Visual Intelligence 框架（iOS 26+）只让 App 通过 App Intents **返回搜索结果**（用户在截屏里圈选对象 -> 系统在你的 App 内容里搜匹配），不是"截屏后把图交给我"。适合作为 P2 的"被动入口"，不能替代截屏采集。
6. **PhotoKit 仍是截屏兜底（CONFIRMED）**：`PHPhotoLibraryChangeObserver` 只在 App 运行时回调；limited library 下只能看到用户勾选的资产。=> 用作 Historical Import + 前台追赶，不是实时通道。
7. **推荐**：P0 = (a) Shortcuts 截屏自动化 -> 自家 App Intent（先真机验证输入/确认行为，没有 Input 就在 Intent 里用 PhotoKit/`Get Latest Screenshots` 取图）；(b) iOS 27 SCK "Show & Tell"；(c) 系统录屏 -> Photos/Share Sheet 兜底。(d) PhotoKit 增量扫描做补漏。

---

## 1. 能力总表

| 能力 | min iOS | 实现方式 | 用户摩擦（点击次数） | 限制 | 仅真机？ | ANetHi 建议 |
|---|---|---|---|---|---|---|
| Shortcuts 截屏自动化触发 "When a screenshot is saved" | **27.0**（iOS 26 无） | Shortcuts 个人自动化 -> 动作 "Run ANetHi Intent"（IntentFile/图片参数） | 一次性配置（用户手动建，App 不能代建，brief 已知）；之后截屏 0 额外操作；若未关通知则每次需点确认 | 传入内容未文档化；免确认是否被允许未文档化；Apple 对其触发条件措辞："saved to Photos, Files, or Clipboard"（二手） | 是（模拟器无意义） | **P0，先验证**；提供"一键安装指引"+自检页 |
| PhotoKit 增量扫描（`smartAlbumScreenshots` / `PHAssetMediaSubtype.photoScreenshot`） | 8+（API）；limited 14+ | `PHPhotoLibraryChangeObserver`（前台）+ 启动时按 creationDate 增量 fetch | 一次授权（Full 最好；Limited 要用户手选） | 无后台常驻；observer 仅 App 运行时；limited 模式下只见勾选资产且不能 fetch 用户相册 | 是 | **P1 兜底 + Historical Import**，哈希去重 |
| Share Sheet 接收截图/录屏 | 8+ | Share Extension（Remember / Send to ANet） | 截屏预览 -> 分享 -> 选 ANetHi（约 3-4 次点击） | 扩展内存/时间有限，大视频要走 App Group 文件 + 后台 URLSession | 否（模拟器可测 UI） | **P0** |
| 系统控制中心录屏 -> Photos -> Share | 11+ | 用户用系统录屏；之后在 Photos 分享给 App，或自动化/PhotoKit 捡回 | 开始 2 次（CC 长按/点录屏，3 秒倒计时）+ 结束 1 次 + 分享 3 次 | 系统录屏**不带"意图/转写"，不进我们 App**；麦克风需长按 CC 按钮手动开 | 是 | **P0 兜底**（零开发），文案引导 |
| **SCK 全屏录屏 + 麦克风（Show & Tell）** | **27.0** | `SCContentSharingPicker.present()` + `SCStream`（`.screen` + `.microphone` output）+ `SCRecordingOutput` | App 内点"开始" -> picker 选整屏 + 开麦克风开关 -> 确认（约 3 次） | 必须用户每次经系统 picker 同意；后台需 `screen-capture` 背景模式；DRM 黑屏行为未验证；iOS 帧率 60fps 上限（iPad Pro 报告）；`minimumFrameInterval` 在 iOS SDK 不可用 | **是**（Xcode 27 beta 2 报告：SCK 只在选中真机时才能 import，模拟器无法构建，二手 X 帖） | **P0 核心** |
| SCK 应用内录屏（in-app） | 27.0 | `presentForCurrentApplication()` | 同上 | 只录自己 App；可叠加前置摄像头 | 是 | P2（ANetHi 自己的界面不需要录） |
| SCK `SCClipBufferingOutput` 15s 滚动缓冲 | 27.0 | 内存滚动缓冲，按需 `exportClip` | picker 一次，之后一键导出"刚才 N 秒" | 仅内存，最多 15 秒（sample 原文） | 是 | **P1 亮点**："刚才发生了什么"一键存 |
| `SCRecordingEditor`（系统录制预览/裁剪） | 27.0 | 二手：SwiftUI `recordingEditor` | - | iOS 呈现细节我没验证 | 是 | P2 |
| ReplayKit 应用内 `RPScreenRecorder` | 9+ | 旧 API | 系统弹确认 | 仅本 App；27 起迁移方向是 SCK | 是 | 不用 |
| ReplayKit Broadcast Upload Extension + `RPSystemBroadcastPickerView` | 12+（27 起 deprecated） | 扩展进程 + App Group | picker 点 2-3 次 | 扩展内存上限约 50MB（经验值，本次未重新核对 Apple 文档）；需 App Group 传数据 | 是 | **不做**（除非要支持 iOS 26 及以下） |
| iOS 26 截屏 UI + Visual Intelligence | 26（需 Apple Intelligence 机型） | 系统功能；第三方仅通过 `VisualIntelligence` + App Intents 返回搜索结果 | 用户在截屏里圈选 -> 点你 App 的结果 | 不提供"截屏图像交给 App 保存"能力 | 是 | P2 被动入口，非采集通道 |

---

## 2. 截屏自动化（Shortcuts "Screenshot" 触发器）

### 2.1 是否存在（brief 声称"iOS 27"）

| 声明 | 状态 | 证据 |
|---|---|---|
| iOS 27 新增 Shortcuts 截屏触发器 | **CONFIRMED** | Apple "New in iOS, iPadOS, macOS, watchOS, and visionOS 27" 列：Screenshot "When a screenshot is saved"（iOS/iPadOS/macOS）；Keyboard "When my keyboard is connected"（iOS/iPadOS）；Notification "When I receive a notification from News"。https://support.apple.com/en-us/149045 ；9to5Mac 同源 https://9to5mac.com/2026/09/29/ios-27s-shortcuts-app-adds-35-new-improved-actions-heres-whats-new/ |
| iOS 26 已有 | **FALSE（对 iOS 26）** | Apple iOS 26 Shortcuts 更新页新增触发器只有时间/闹钟停止/特定发件人邮件/特定联系人消息，无截屏。https://support.apple.com/125148 （我读到的是搜索摘要，非逐字核对全文，故该条用"未见"而非绝对断言） |
| 触发时机 | PARTIAL | 二手：TechRepublic 原句 "Runs when a screenshot is saved to Photos, Files, or the Clipboard"。https://www.techrepublic.com/article/news-ios-27-ai-shortcuts-automations/ 。我尝试的 Apple support 触发器页（apd932ff833f / add-automations）抓取结果里**没有**该触发器，Apple 自己的 Shortcuts 用户指南尚未写全。 |
| 通知触发器（brief 的 "Notification Automation (iOS 27)"） | **CONFIRMED** | 同 Apple 页；MacStories 评测：可限定 App，并可按标题/副标题/正文过滤。https://www.macstories.net/stories/ios-and-ipados-27-review/13/ |

### 2.2 传给 action 的是什么 / 是否免确认 / 能否调第三方 Intent

| 问题 | 状态 | 说明 |
|---|---|---|
| 触发器是否把截图作为 Shortcut Input 传入 | **UNVERIFIED（Apple 无文档）** | 多篇评测都没说。唯一动手实测（Classmethod）流程是：触发 -> "Get Latest Screenshots"（数量=1）-> Extract Text from Image -> Hide Photo，即**自己取最新截图**，暗示触发器不一定带图。https://dev.classmethod.jp/en/articles/ios27-confidential-info-auto-hide-shortcut/ |
| 是否无确认运行 | **UNVERIFIED** | 同上文章：有 "trigger notification" 开关，建议关掉以免每次提示，说明至少存在"关掉每次提示"的配置路径。但 Apple 的 "可自动运行的触发器" 列表（add-automations 页的 iOS 27 版）里我读到的摘要**没有 Screenshot**，且摘要工具对该页的转述不可靠（它把 Allow Running When Locked 描述得与既往版本不一致），**必须真机确认**。https://support.apple.com/guide/shortcuts/add-automations-apdfbdbd7123/10.0/ios/27 |
| 锁屏下是否运行 | UNVERIFIED | 文章未说明 |
| 能否调用第三方 App Intent 并传图 | **CONFIRMED（机制层面）** | `IntentFile`（iOS 16+）是 App Intents 里标准的文件/图片参数类型，有 `fileURL`/`data`/`type`/`removedOnCompletion`。https://developer.apple.com/documentation/appintents/intentfile.md 。任何 App Intent 作为 Shortcuts 动作都可接收 "Get Latest Screenshots" 的输出。**不确定的只是触发器自身是否直接喂入。** |
| App 被杀时可靠性 | UNVERIFIED | App Intent 由系统拉起（后台启动或 in-process），一般不依赖 App 常驻；但配额/超时没有文档。需真机压测：连续 10 张截图、杀进程、低电量模式、锁屏。 |
| 连续截图去重 | 需自行处理 | "Get Latest Screenshots" 是取最新，不是取"自上次以来"；快速连截会丢。Intent 内应走 PhotoKit：按上次水位线（最后处理的 `creationDate`/`localIdentifier`）增量取，哈希去重。 |

**设计含义**：自动化触发器当成"敲门铃"，Intent 内部自己用 PhotoKit 取"水位线之后的所有截图"，不依赖触发器的传参。这样无论 Apple 传不传图、快速连截与否，都正确。代价：需要 Photos 读权限（Full 或 Limited 都要覆盖到新截图，见 3.2）。

### 2.3 iOS 26 新截屏 UI + Visual Intelligence：第三方能插吗

- iOS 26 截屏后进入全屏预览，可圈选对象做 Visual Intelligence 搜索（二手：Engadget/9to5Mac；功能仅 Apple Intelligence 机型）。
- 第三方集成路径：`VisualIntelligence` framework（iOS 26+，macOS 27）。Apple 原文："By pointing their visual intelligence camera ... or by selecting objects in a screenshot, people can search for matching content in apps that offer integration ... Matches appear in the visual intelligence experience, allowing people to view and open items." `SemanticContentDescriptor` 代表被捕获的"场景，如截屏、照片或视频流"，App 通过 App Intents 接收并**返回匹配内容**。https://developer.apple.com/documentation/visualintelligence.md
- 结论：**CONFIRMED**——这是"搜索结果提供方"模型，不是"保存/分享到 App"。对 ANetHi 的价值：用户圈选截屏里的东西 -> 在 ANetHi 里搜自己的 Context（Recall 场景），可作为 P2。**不能**作为采集入口。
- 开发者论坛上有人问"第三方能否在截屏上提供 actions"，Apple DTS 未回答（https://developer.apple.com/forums/thread/833644 ）。可见没有公开的"截屏后 action"扩展点（UNVERIFIED 为"不存在"，只能说"未见"）。
- iOS 26 截屏预览自带 Save to Photos / Files / Copy&Delete，系统分享按钮可到 Share Sheet——即 Share Extension 是截屏预览里唯一的第三方入口之一（二手，未在 Apple 一手文档核对）。

---

## 3. 替代：PhotoKit

### 3.1 能做什么

| 项 | 状态 | 说明 |
|---|---|---|
| `PHPhotoLibraryChangeObserver` | **CONFIRMED** | Apple："Whenever you use a fetch method... Photos registers your interest... sends messages to your observer whenever the items in the resulting fetch request change"；Photos 告知"另一个 App 或设备"对资产的改动。需 App 进程在跑；**官方文档没有承诺 App 未运行时也投递**（我据此判断为仅运行时）。https://developer.apple.com/documentation/photokit/observing-changes-in-the-photo-library.md |
| Screenshots 智能相册 | PARTIAL | `PHAssetCollectionSubtype.smartAlbumScreenshots` 的文档页抓取 404，未能一手核对 availability；该枚举与 `PHAssetMediaSubtype.photoScreenshot` 在历史 SDK 中长期存在（我的既往知识，未在本次重新验证）。实现时用 Xcode 27 SDK 头文件再确认。 |
| 后台刷新 | UNVERIFIED | 通用 BGTask（`BGAppRefreshTask`）由系统决定时机，无保证；不是实时通道。本次未抓取 Apple 对 BGTask 限制的新文档。 |

### 3.2 Limited library（iOS 14+）

CONFIRMED（Apple "Delivering an Enhanced Privacy Experience in Your Photos App"，https://developer.apple.com/documentation/photokit/delivering-an-enhanced-privacy-experience-in-your-photos-app.md ）：

- 用户可选 "Select Photos…" 只共享子集；"your app can only access these assets"。
- 你的 App 用 `PHAssetCreationRequest` 创建的资产自动进入 limited 选择。
- limited 下"无法创建或抓取用户相册"。
- 旧 API `authorizationStatus()` 在 limited 时返回 `.authorized`，必须用 `authorizationStatus(for: .readWrite)` 才能区分 `.limited`。
- `presentLimitedLibraryPicker(from:)`（iOS 15+ 带回调返回新选中的 identifiers）；Info.plist 可关掉系统每个生命周期一次的自动提示；变化通过标准 change observer 监听。
- **对截屏自动化的后果**：Limited 模式下，**新截图不会自动进入可见集合**（用户需手动加选），截屏即记忆会"静默失效"。必须在引导里要求 Full Access；否则退而求其次：Intent 若直接收到 `IntentFile` 则不依赖相册权限（若触发器真的传图）。-> 又一个需要真机验证项。
- `PHPickerViewController`（iOS 14+）无需授权但需用户每次手动选，只适合 Historical Import（"批量导入最近 N 张截图"）。
- "iOS 17+/18+ limited 行为增量"：本次未找到一手文档说明与 iOS 14 描述不同的变化 -> UNVERIFIED（不要假设有改善）。

---

## 4. 录屏：ScreenCaptureKit on iOS 27

### 4.1 brief 的声明核对

| brief 声明 | 状态 | 说明 |
|---|---|---|
| "录屏＋麦克风：ScreenCaptureKit (iOS 27)" | **CONFIRMED** | framework 页 availability：iOS 27.0、iPadOS 27.0、tvOS 27.0、visionOS 27.0、macOS 12.3、macCatalyst 18.2。 |
| 需系统授权，不能无提示后台录屏 | **CONFIRMED** | 官方 sample 通过 `SCContentSharingPicker` 每次让用户选择；framework 页要求 `NSScreenCaptureUsageDescription`；Apple 工程师论坛原话："You can use SCContentSharingPicker in place of the broadcast extension. Frames will flow through SCStreamOutput to your host app and will be written to SCRecordingOutput directly."（https://developer.apple.com/forums/thread/831465，该帖标题误写 iOS 28） |
| "ScreenCaptureKit/ReplayKit" 二选一 | 过时 | ReplayKit broadcast 类在 27.0 被弃用（`RPSystemBroadcastPickerView` availability "iOS 12.0 - 27.0"）。https://developer.apple.com/documentation/replaykit/rpsystembroadcastpickerview.md |
| 一手 WWDC26 session | **UNVERIFIED** | 我没找到专门讲 iOS SCK 的 WWDC26 session 页（找到的 video 8018 是 Camera & Photos Tech Lab，与此无关）。framework 页的 "related WWDC sessions" 仍只列 WWDC22 10156/10155、WWDC23 10136（macOS 内容）。**示例代码名 = "Capturing screen content on iOS"（Apple 官方 sample，iOS 27 only）**。二手：iOSDC Japan 2026 有一场 "ReplayKitからScreenCaptureKitへ" 提案 https://fortee.jp/iosdc-japan-2026/proposal/ea580661-ab82-4fc0-bfbd-acf11cbe7ebd |

### 4.2 Show & Tell 的实现方案（基于官方 sample）

```
Info.plist:
  NSScreenCaptureUsageDescription
  NSMicrophoneUsageDescription   (仅在需要自己 AVAudioEngine 时；picker 麦克风开关由系统管)
  UIBackgroundModes: [screen-capture, audio]

流程:
1. let picker = SCContentSharingPicker.shared
   picker.defaultConfiguration.showsMicrophoneControl = true   // iOS 27
   picker.add(observer)                                        // SCContentSharingPickerObserver
   picker.present()                                            // 全屏；presentForCurrentApplication() 是仅本 App
2. 用户在系统 picker 选整个显示器、打开麦克风开关 -> 回调 contentSharingPicker(_:didUpdateWith:for:) 给 SCContentFilter
   filter.isMicrophoneEnabled 反映用户选择（App 不能自己代开，二手：LiveKit PR 说明）
3. AVAudioSession.setCategory(.playAndRecord) 激活，保证后台时麦克风 tap 持续出样本（sample 原文）
4. SCStream(filter:, configuration:, delegate:)
   addStreamOutput(self, type: .screen, ...)
   if filter.isMicrophoneEnabled { addStreamOutput(self, type: .microphone, ...) }
   addRecordingOutput(SCRecordingOutput(config: outputURL=...))   // 直接写 MP4（屏+音频+麦克风）
   // 同时可 addClipBufferingOutput 做 15s 滚动缓冲
   try await stream.startCapture()
5. 结束：removeRecordingOutput -> 等 recordingOutputDidFinishRecording -> 文件在 App 沙盒 tmp，移入主 App 的 Context 存储
```

要点：

- **帧+音频进 App Group？不再需要。** 采集在主 App 进程内；写文件到 App 自己的容器即可。仅当 Share Extension / Widget / Intent 要读时才通过 App Group 共享（Context 队列放 App Group 容器仍合理）。
- **关键帧/ASR 管线**：同时挂一个 `.screen` 输出做 CMSampleBuffer 抽帧（画面变化检测、OCR），并用 `SCRecordingOutput` 保存完整视频。麦克风样本可同时送 `SpeechAnalyzer` 实时转写（带时间戳），与 `SCRecordingOutput` 用同一媒体时间轴。（具体 API 组合未在真机验证。）
- **后台**：`screen-capture` + `audio` 两个背景模式，缺 `screen-capture` 时 delegate 报 `SCStreamError.Code.missingBackgroundMode`（-3824）。CONFIRMED 来自论坛实测与 Apple DTS："most likely cause was App Store Connect's allowlist hadn't been updated for iOS 27"；发帖者于 2026-08-21 确认 `screen-capture` 已不再被 ASC 拒绝。https://developer.apple.com/forums/thread/840821 。注意：该结论是发帖者的观察，端到端上传在该帖时点还没完成。
- **启动 UX / 摩擦**：Control Center **没有**我们能挂的系统级入口开始 SCK 录制；但 Control Widget（iOS 18+）可以做一个按钮，点击后 `openAppWhenRun` 进入 App 并弹 picker。picker 必须由前台 App 触发（`present()`），所以 **最少 = 点入口 -> App 前台 -> picker 选择 -> 确认**，并且是**每次**都要走 picker（官方 sample 的设计）。Action Button 运行 Shortcut -> 打开 App 同理。**不存在"一键后台无提示录屏"**。
- **状态指示**：官方文档未详述；系统对屏幕录制会显示系统级指示（红色状态栏/Dynamic Island 胶囊——iOS 系统录屏一贯如此，且 SCK 的 picker 属系统 UI）。我没有一手文档证明 SCK 路径下的指示形态 -> **UNVERIFIED**，真机观察。
- **DRM/受保护内容黑屏**：本次未找到 SCK iOS 对 FairPlay/HDCP 内容的一手说明；ReplayKit 历史上对受保护视频是黑屏/静音。**UNVERIFIED**，假设同样发生（Netflix/Apple TV/部分银行 App 的敏感视图）。
- **系统音频**：`SCStreamOutputType.audio` 在 iOS 新增（miniswift 二手）；`excludesCurrentProcessAudio` 在 iOS 27.0 无效（论坛 FB24170972，Apple DTS 称工程已知；发帖者称 27.2 beta 2 修复，未获独立确认）。对 ANetHi：采集期间 ANetHi 自己不要播声音，或不要同时录系统音频，只录麦克风。https://developer.apple.com/forums/thread/842854
- **帧率**：iPad Pro M4 上全屏 SCK 实测上限 60fps，`minimumFrameInterval`/`queueDepth` 在 iOS SDK 里标不可用（DTS：仅 macOS/Mac Catalyst）。对我们无影响（做关键帧抽取，不需要 120fps）。https://developer.apple.com/forums/thread/848296
- **模拟器**：二手（Kavsoft X 帖）称 Xcode 27 beta 2 里 SCK 只能在选真机时 import，选模拟器无法编译。这条在 Linux 开发机无关紧要（反正要 Mac+真机），但意味着 CI 编译需要 `#if targetEnvironment(simulator)` 防护。release 版 Xcode 27 是否已修复 UNVERIFIED。
- **持久捕获 entitlement** `com.apple.developer.persistent-content-capture`：仅 macOS 14.4+，面向 VNC 类 App。**对 iOS 无关**（CONFIRMED，availability 元数据）。

### 4.3 ReplayKit 路径（仅供 iOS ≤26 兜底参考，不推荐）

- `RPSystemBroadcastPickerView` + Broadcast Upload Extension（`RPBroadcastSampleHandler`）；`showsMicrophoneButton` 控制 picker 里的麦克风按钮。扩展里通过 `RPSampleBufferType.audioMic` 收麦克风。App Group 传数据。
- Apple 一手来源确认的部分：`RPSystemBroadcastPickerView` 的 `preferredExtension`、`showsMicrophoneButton` 存在，且 availability 到 27.0 结束（deprecated）。
- "50MB 内存限制"：我本次**没有**在 Apple 文档里重新核到该数字（来自社区经验/既往知识），标 **PARTIAL/历史经验**。
- 论坛 331465 号帖提问者称 "Broadcast extension is deprecated in iOS 28"，与 Apple 文档的 "27.0" 不一致；以 Apple 文档为准（提问者可能写错版本号）。

---

## 5. 系统录屏（Control Center）-> Photos -> 分享：兜底

| 项 | 状态 | 说明 |
|---|---|---|
| 可用 | CONFIRMED（行业常识，系统功能） | 控制中心录屏按钮，长按可开麦克风；产物是 Photos 里的视频 |
| 进我们 App 的方式 | 3 条 | (1) Photos 里分享 -> Share Extension；(2) PhotoKit 扫描新增视频 `mediaSubtypes` 无专用 screen-recording 标记，只能靠分辨率/文件元数据/“屏幕录制”相册；(3) 视频体积大，Extension 内用文件拷贝 + 后台 URLSession 上传 |
| 摩擦 | 高 | 无法一键；无"意图"提示；没有关键帧与转写，需 ANetHi 后处理（OCR/ASR）。但**零开发成本**，且 iOS ≤26 也可用 |
| 建议 | 做成"导入录屏"引导页 + Share Extension 对 `public.movie` 的支持；PhotoKit 在 Full Access 时可按"屏幕录制"系统相册增量扫描（相册名/subtype 未在本次一手核对，UNVERIFIED） |

---

## 6. 对 brief 的事实核对汇总

| brief 声明 | 状态 | 备注 |
|---|---|---|
| 系统截屏 = Screenshot Automation (iOS 27) | PARTIAL | 触发器存在 CONFIRMED；传参/免确认/后台可靠性 UNVERIFIED |
| 录屏＋麦克风 = ScreenCaptureKit (iOS 27) | CONFIRMED | 但注意：麦克风由用户在 picker 里开，App 不能代开；每次需 picker |
| ScreenCaptureKit/ReplayKit 并列 | 部分过时 | ReplayKit broadcast 27 起 deprecated |
| 系统通知采集 = Notification Automation (iOS 27) | CONFIRMED（触发器存在） | 非本主题，另文深挖；是否可拿到通知正文：MacStories 称有 "Notification" magic variable，可检查正文/时效/日期 |
| 需系统授权，不能无提示后台录屏 | CONFIRMED | |
| iOS 不允许"全局截屏监听" | CONFIRMED（修正） | 仍无 API；但 iOS 27 的 Shortcuts 触发器是**用户授权的官方通道**，所以"不允许"需改为"只能经用户自建的 Shortcuts 自动化" |
| 自动化"App 被杀时可靠性/连续截图去重" | UNVERIFIED | 见 2.2 |
| 审核指南 2.5.14 记录用户活动需明确同意+清晰提示 | 未核（本主题外） | SCK picker 本身即同意与提示的载体，天然合规；建议另文核对原文 |
| Xcode/Linux 调试 | 不适用 | 本主题全部真机验证项都要求 Mac+iPhone iOS 27；Linux 无法替代 |

---

## 7. 推荐（ANetHi）

1. **Show & Tell = SCK 全屏 + 麦克风（iOS 27+）**：入口 = App 内大按钮 + Control Widget + Action Button（Shortcut `StartShowAndTell` 打开 App 并立即 `present()` picker）；最少 3 次点击，**不要承诺"一键"**。录制中显示我们自己的 Live Activity（计时/停止）——**注意：Live Activity 能否在 SCK 后台录制中被另一个 App 的 Intent 停止未验证**。结束 -> 关键帧 + OCR + 带时间戳 ASR -> Context Object。
2. **同时加 `SCClipBufferingOutput` 的"回溯 15 秒"模式**：先开一次 picker（全天可开着，受限于系统是否允许长时间 + 电量/隐私，**需真机评估**），随时一键导出"刚才发生的事"。差异化功能，竞品未见（我没做竞品调研，此句仅限本主题）。
3. **截屏即记忆**：Shortcuts 自动化触发 -> Intent `IngestNewScreenshots`，Intent 内用 PhotoKit 水位线增量取图 + 哈希去重。引导用户建自动化并**关掉触发通知**，同时要求 Full Photos Access（Limited 下新截图不可见）。App 内做"自检"：定期检查"最近 N 小时有截图但未入库" -> 提示自动化可能被关。
4. **兜底三件套**：Share Extension（含 `public.movie`）、PhotoKit Historical Import、系统录屏引导。
5. **不做**：Broadcast Upload Extension（除非商业上必须支持 iOS ≤26）；不要依赖 `excludesCurrentProcessAudio`；不要依赖 `minimumFrameInterval`。
6. **版本策略**：与 brief "先 iOS 27，再向下兼容 iOS 26" 一致，但 iOS 26 上没有截屏触发器也没有 SCK，iOS 26 版本只剩 Share Extension + PhotoKit + 系统录屏。需要产品层决定是否值得支持 26。

---

## 8. 开发/验证需求（给 Linux 机器的结论）

- 所有 SCK、picker、Shortcuts 触发器、后台模式的验证 **必须在装 iOS 27 的真 iPhone + Mac(Xcode 27) 上做**；模拟器不可用（SCK 在 beta 里无法在模拟器编译，Shortcuts 自动化与 Photos 截屏流在模拟器也不可靠）。Linux 仅能写/审阅代码与文档。

---

## 待验证/开放问题

1. **Screenshot 触发器传参**：是否传入 Shortcut Input（图片/文件）？Apple 文档未写。真机测：新建自动化 -> 动作选 "Show Content"/自家 Intent，看 Input 变量。
2. **免确认**：Screenshot 触发器是否出现 "Run Immediately / Ask Before Running"？是否出现"Notify When Run"开关（Classmethod 文章暗示有）？锁屏、低电量、专注模式下是否运行？
3. **App 被杀/后台**：Intent 是否能在 App 未运行时被拉起；单次运行时间预算；连续 10 张快速截图是否全部触发（还是合并/丢失）。
4. **Limited Photos 下**新截图是否对 Intent 可见？iOS 17/18/27 有无改善？
5. **SCK picker 每次必弹？** 能否记住"整屏 + 麦克风开"的偏好？能否在一次授权下长时间/多次 start-stop？`SCContentSharingPicker` 的 `maximumStreamCount`、`isActive` 在 iOS 的实际行为。
6. **回溯缓冲（`SCClipBufferingOutput`）能否长期常开？** 电量、热、系统是否强制停止（`systemStoppedStream`）、红色指示长期显示是否让用户抵触。
7. **状态指示与停止方式**：SCK 全屏录屏期间系统 UI（状态栏/灵动岛）的外观；用户从系统 UI 停止时的回调（`userStopped`）。
8. **DRM/受保护内容**：黑屏还是跳过？麦克风在电话/FaceTime 通话中是否被系统阻止（`failedToStartMicrophoneCapture`）？
9. **Info.plist `screen-capture` 与 App Store 审核**：论坛称 ASC allowlist 已更新（2026-08），但发帖者尚未完成端到端上传；需亲自上传 TestFlight 验证，并确认审核是否要求额外说明。
10. **WWDC26 官方 session**：未找到 SCK-on-iOS 专门视频；建议在 developer.apple.com/videos 手工检索 "ScreenCaptureKit" 2026 并补链接。
11. **`SCRecordingEditor` 在 iOS 的呈现 API**（miniswift 页只展示 tvOS 的 Mode）。
12. **`smartAlbumScreenshots` / `.photoScreenshot` 的 availability** 一手页抓取失败，需读 Xcode 27 SDK 头文件；以及"屏幕录制"系统相册是否有 subtype。
13. **Xcode 27 正式版是否仍无法在模拟器编译 SCK**（beta 2 的二手报告）。
14. **iOS 27.2 对 Shortcuts 触发器的扩展**（MacObserver 称 27.2 更新扩展了触发器，二手未核）与 9to5Mac 的 27.2 报道，是否涉及 Screenshot 触发器的传参。
15. 50MB 扩展内存上限与 `RPSampleBufferType.audioMic`（仅 ReplayKit 路径用）本次未重新一手核对，若决定支持 iOS ≤26 再查。

## 复核记录（verify pass）

复核日期 2026-12-01，对关键断言独立重抓一手来源。

| # | 原断言 | 复核结论 | 更正 / 来源 |
|---|---|---|---|
| 1 | SCK 在 iOS 27.0 可用，取代 ReplayKit，无需 broadcast extension | 维持 CONFIRMED | framework 页 availability 元数据 iOS/iPadOS/tvOS/visionOS 27.0、macOS 12.3、macCatalyst 18.2，原文 "ScreenCaptureKit replaces ReplayKit for screen streaming and mirroring. A broadcast extension is no longer necessary."：https://developer.apple.com/documentation/screencapturekit.md 。但"无 App Group、无 50MB 限制"是对该路径的推断（采集在主 App 进程），Apple 文档未明说，降为 PARTIAL（推断）。 |
| 2 | 触发器 "When a screenshot is saved" iOS 27 新增 | 维持 CONFIRMED（iOS 27 部分） | Apple 页原文 `Screenshot ("When a screenshot is saved", iOS, iPadOS, and macOS)`：https://support.apple.com/en-us/149045 。"iOS 26 没有"仍是基于未见，降为 PARTIAL（未逐字核对 iOS 26 全文）。"saved to Photos, Files, or Clipboard" 仅 TechRepublic 二手，Apple 页未见此措辞。 |
| 3 | 触发器传图/免确认 | 维持 UNVERIFIED | 重新搜索仍无一手资料；Classmethod 只说明存在关闭 trigger notification 的开关，不等于 "Run Immediately" 被允许。设计上不依赖传参的决策不变。 |
| 4 | Broadcast picker 在 27 弃用 | CONFIRMED，措辞修正 | `RPSystemBroadcastPickerView` availability "iOS 12.0.0 - 27.0.0"（iPadOS、macCatalyst 13.1-27.0、visionOS 1.0-27.0 同）：https://developer.apple.com/documentation/replaykit/rpsystembroadcastpickerview.md 。这是区间终止元数据，页面正文无 "deprecated" 字样；"27.0 弃用"是对元数据的解读，高度可能但非 Apple 明文。 |
| 5 | iOS 26 无第三方截屏后 action 入口 | 状态由 FALSE 改为 "未见公开 API（PARTIAL）" | Visual Intelligence framework（iOS 26.0+、macOS 27.0）Apple 原文仅为 "Include your app's content in search results that visual intelligence provides"：https://developer.apple.com/documentation/visualintelligence.md 。该页是搜索结果集成；"不存在其他入口"是缺失证据，不能写成 CONFIRMED 的否定。 |
| 6 | SCK 每次必经 picker；后台需 screen-capture + audio | PARTIAL | 官方 sample 确认：`UIBackgroundModes` 含 `screen-capture`（全屏采集后台存活）与 `audio`（麦克风 tap）；全屏用 `present()`；picker 结果写入 `filter.isMicrophoneEnabled`，且 App 在后台时需 AVAudioSession `.playAndRecord`：https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios.md 。framework 页称 picker 是 "recommended approach"，并要求 `NSScreenCaptureUsageDescription`。**"每次必须经 picker"、"不可免提示"是推断，Apple 页未写**（sample 的流程如此，但未声明无其他路径）；更正：不要把它当 Apple 保证，仍按每次 picker 设计。 |
| 7 | PhotoKit 仅运行时 / limited 只见勾选 | 维持（"仅运行时"为推断） | 同报告原样。 |
| 8 | excludesCurrentProcessAudio 等 | 维持 PARTIAL | 论坛帖为一手但修复版本是发帖者自报，未重核。 |
| 9 | 状态指示 / DRM / 模拟器 | 维持 UNVERIFIED | 无新证据。 |

### 补充（原报告遗漏）

1. **SCScreenshotManager / SCScreenshotConfiguration / SCScreenshotOutput**：framework 页 Content capture 一节列出单帧截图类。这是 SCK 内的"单帧截屏"API，可能允许在已授权 picker filter 下拍单张，与"回溯缓冲"互补；iOS 可用性与是否需 picker 未核对，列为 UNVERIFIED，待读类页。
2. **SCClipBufferingOutput 的 15 秒**是官方 sample 描述的 "holds up to 15 seconds of rolling capture in memory"，是 sample 行为，**不一定是 API 硬上限**；原报告写成"仅内存，最多 15 秒"需加此限定。
3. **sample 用 Photos `.addOnly` 授权保存录屏**（`PHAssetResourceCreationOptions.shouldMoveFile = true`），说明"录屏落 Photos"路径只需 NSPhotoLibraryAddUsageDescription，不需要 Full Access；但 ANetHi 若要读回截图仍需 readWrite。同一 sample 另声明了 NSCameraUsageDescription（in-app 摄像头叠加）。
4. **in-app 模式才有摄像头叠加**：sample 原文 "ScreenCaptureKit doesn't support a camera overlay for full-display captures"。Show & Tell 全屏模式不能同时录前置摄像头。
5. **区域可用性（含中国大陆）**：未找到 Apple 对 SCK / Shortcuts 截屏触发器按地区限制的说明，推定无区域限制（UNVERIFIED）。但 Visual Intelligence 依赖 Apple Intelligence 机型与地区，中国大陆 Apple Intelligence 的可用性未核对，不应将其作为核心依赖（已列 P2，符合）。
6. **sample 的 Info.plist 未显式列 NSScreenCaptureUsageDescription**，而 framework 页要求添加；以 framework 页为准，两者不矛盾但实现时应都加。

## 来源清单

一手（Apple）：
- https://developer.apple.com/documentation/screencapturekit.md
- https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios.md
- https://developer.apple.com/documentation/screencapturekit/sccontentsharingpicker.md
- https://developer.apple.com/documentation/screencapturekit/scstreamerror/code.md
- https://developer.apple.com/documentation/replaykit/rpsystembroadcastpickerview.md
- https://developer.apple.com/documentation/BundleResources/Entitlements/com.apple.developer.persistent-content-capture.md
- https://developer.apple.com/documentation/visualintelligence.md
- https://developer.apple.com/documentation/appintents/intentfile.md
- https://developer.apple.com/documentation/photokit/delivering-an-enhanced-privacy-experience-in-your-photos-app.md
- https://developer.apple.com/documentation/photokit/observing-changes-in-the-photo-library.md
- https://support.apple.com/en-us/149045 （New in ... 27，经搜索摘要+抓取摘要读到）
- https://support.apple.com/125148 （What's new in Shortcuts 26，仅搜索摘要）
- Apple Developer Forums（含 Apple 工程师/DTS 回复）：https://developer.apple.com/forums/thread/831465 、/840821 、/842854 、/848296 、/833644

二手：9to5Mac、TechRepublic、MacStories、Classmethod、miniswift.run、macotakara.jp、LiveKit PR #1135、Kavsoft X 帖、iOSDC Japan 提案页。
