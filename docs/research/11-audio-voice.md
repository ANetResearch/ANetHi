# 11 — iOS 采集 2：快速录音 / 语音 / 转写 / 系统入口

调研日期：2026-12-01。状态标记：CONFIRMED（见到一手来源）/ PARTIAL / UNVERIFIED / FALSE。
说明：Apple 文档页用 `.md` 后缀可抓到正文（含 availability）；Developer Forums 里的 DTS 回复视为准一手。我没有真机，所有"锁屏能否直接起录"类结论都需要真机验证（见末尾）。

## TL;DR

1. **`AudioRecordingIntent` 存在，iOS 18.0+ / watchOS 11+ / macOS 15+，但"锁屏一键无 UI 起录"没有任何一手证据支持。**
   文档只说：采用它会让系统显示录音指示器；iOS/iPadOS/watchOS 上**必须在开始录音时启动 Live Activity 并在录音期间保持，否则录音被停止**。
   [AudioRecordingIntent](https://developer.apple.com/documentation/appintents/audiorecordingintent.md) CONFIRMED。
2. **后台/锁屏激活录音 AVAudioSession 被系统隐私机制拦截。** DTS 原话："There's a privacy block in place that prevents recording sessions from activating in the background"，只有 CallKit / LiveCommunicationKit / PushToTalk 例外（通讯类 App 专用）。[thread 816408](https://developer.apple.com/forums/thread/816408) CONFIRMED。
   另一帖（iOS 26）：Action Button + 锁屏下 `setActive(true)` 报 `561015905`，无人回复。[thread 836958](https://developer.apple.com/forums/thread/836958)。
   结论：**简报"Action Button/控制中心/锁屏/Siri/Watch 一键录音，<1s"过度乐观，PARTIAL → 倾向 FALSE（冷后台直接起录）**。可靠路径是"foreground 起录"：intent 把 App 拉到前台（锁屏时系统会要求 Face ID/解锁）再起 session，之后可锁屏继续录。
3. **持续后台录音是可行的**：`UIBackgroundModes=audio` + 只在前台激活 session，session 不失活则可无限期保活（DTS，[thread 826462](https://developer.apple.com/forums/thread/826462)）。但同帖有 iOS 26.5 上 ~50s 被 SIGKILL 的未解决案例，需要真机长录压测。
4. **Controls（iOS 18+）**：Control Center / 锁屏 / Action Button 均可放置；`authenticationPolicy` 默认 `alwaysAllowed`（锁屏也可跑 intent，不需解锁）；`LiveActivityIntent` 可在不打开 App 的情况下起 Live Activity。iOS 26 起 `ForegroundContinuableIntent` 已**弃用**，改用 `supportedModes`（`.background` / `.foreground(.immediate|.dynamic|.deferred)`）。
5. **转写**：`SpeechTranscriber`/`SpeechAnalyzer` iOS 26.0+，**无 watchOS**。中文在发布时语言列表里（第三方博客），但 `zh_CN` 具体 locale、中国区模型下载**未验证**，必须运行时 `supportedLocales` / `supportedLocale(equivalentTo:)` 检查；A13（SE2）上不可用（论坛个案）。端侧中文建议备选：sherpa-onnx（Paraformer-zh int8 ≈ 82MB / SenseVoice int8 ≈ 230MB，Apache-2.0）。
6. **Apple Intelligence / Foundation Models 在中国大陆**：监管备案 2026-07-15 已通过（Reuters 经 MacRumors），Apple 中国 newsroom 2026-10-31 声明（已由复核直接读到原文 https://www.apple.com.cn/newsroom/2026/10/apple-intelligence-features-are-coming-to-users-in-china/ ，CONFIRMED）称随 **iOS 27.3 于 12 月**上线（开发者 11-04 起 beta），**今天（12-01）未见已发布证据**。**第三方 App 的 Foundation Models 在大陆是否可用：Apple 拒绝评论**，beta 个案返回 `deviceNotEligible`。**产品不可依赖**，只能作为可选增强。
7. **AirPods**：iOS 26 的"录音质量提升"对第三方只暴露为 `AVAudioSession.CategoryOptions.bluetoothHighQualityRecording`（**欧盟不支持**，仅 default mode）；**未发现**"按杆起录/第三方触发"的 API。简报里的"AirPods 一键录音"UNVERIFIED，当前按不可行处理。
8. **推荐 P0 形态**：Action Button / 控制中心 Control → `AudioRecordingIntent`（`supportedModes` 前台）→ App 前台激活 session + 起 Live Activity → 之后可锁屏/后台继续；原始音频先落盘 + 端侧转写（SpeechTranscriber 有则用，无则 sherpa-onnx/上传）。同时把 Watch 作为独立录音端（Watch 上自带 App 前台起录，传回 iPhone 转写）。

---

## 1. 入口矩阵

"锁屏点按"= 手机已锁定时能否触发；"无 UI 起录"= 不拉起 App 界面即开始录音（核心争议点）。

| 入口 | 锁屏可触发 | 无 UI 直接起录 | 最低 iOS | 备注 / 状态 |
|---|---|---|---|---|
| **Action Button**（iPhone 15 Pro+，绑定 Control 或 Shortcut） | 是（Control 可跑；`authenticationPolicy` 默认允许锁屏） | **不确定**：文档无承诺；iOS 26 锁屏 `setActive` 失败案例 [836958](https://developer.apple.com/forums/thread/836958)；DTS 称后台不能激活录音 session | 18.0（Controls） | UNVERIFIED，需真机。保底：intent 前台拉起（锁屏会要求解锁） |
| **Control Center 控件**（ControlWidgetButton/Toggle） | 是（需下拉控制中心；锁屏底部两个槽位也可放） | 同上；`LiveActivityIntent` 可无 UI 起 Live Activity（CONFIRMED，见下），但 session 激活是另一回事 | 18.0 | 文档示例"start a live activity"属实；不等于能起录 |
| **锁屏底部控件** | 是 | 同上 | 18.0 | 同上；`openAppWhenRun`/`OpenIntent` 开 App 在锁屏需解锁 |
| **Back Tap → Shortcut → 我们的 Intent** | 多数资料称锁屏可用，Apple 手册未说明 | 与 Shortcuts 路径同：论坛称"Shortcuts 起录需 App 已在前台"（[756507](https://developer.apple.com/forums/thread/756507) 标题可见，细节未读全） | 14（Back Tap）+ App Intents 16 | PARTIAL；iOS 26.1 有"锁屏快捷执行被挂起"的社区报告，anecdotal |
| **Siri / App Shortcuts 短语** | 是（Siri 可锁屏响应，部分意图需解锁） | 同 Shortcuts 路径，未验证 | 16.0（AppShortcut） | 短语须含 App 名（训练记忆，本轮未核实）；iOS 27 另有 Siri App Schemas，见 §6 |
| **Shortcuts App / 自动化**（NFC、Focus 等） | 个人自动化可锁屏运行 | 同上 | 16 | 用于"触发拉起"而非"后台录" |
| **Live Activity 上的按钮**（暂停/继续/停止） | 是 | 对**已建立**的 session 做 pause/resume/stop：可行；不能冷启动新 session（社区答复，[815725](https://developer.apple.com/forums/thread/815725)，非 Apple 官方） | 17.0（LiveActivityIntent） | 建议设计：Live Activity = 录音遥控器 |
| **Dynamic Island 点按** | 解锁后 | 点按 = 回 App（深链） | 16.1 | 仅做控制/计时显示 |
| **Apple Watch App（前台）** | 抬腕/Digital Crown | 手表上 App 在前台时自己起录（标准 AVAudioRecorder） | watchOS 11（AudioRecordingIntent） | 手表上 SpeechTranscriber 不可用，需传回 iPhone |
| **Watch 控件 / Smart Stack / 表盘 complication** | 表盘可点 | 点击拉起 Watch App（前台） | watchOS 26 起 ControlWidgetButton 有 availability（CONFIRMED，页面标 watchOS 26.0） | 具体表盘位置未验证 |
| **Apple Watch Ultra Action Button** | 是 | 官方列表仅 workout/dive/backtrack/waypoint/flashlight/**运行快捷指令**；录音须经 Shortcut | Ultra | CONFIRMED：[Action button on Watch Ultra](https://developer.apple.com/documentation/appintents/actionbuttonarticle.md)；第三方自定义 intent 直绑未见 |
| **Watch Double Tap**（Series 9+/Ultra 2+） | 是 | 只对"主要按钮"生效，不是任意 intent | watchOS 10 | UNVERIFIED，未查一手 |
| **AirPods** 按杆/挤压 | — | 无第三方"触发录音"API（未发现） | — | UNVERIFIED；只有音质 API（§5） |
| **Share Sheet 音频文件**（Voice Memos 等） | 否 | N/A（导入已有录音） | — | 可作为兜底采集，见其他调研 |
| **App 内大按钮 / Widget 打开 App 起录** | 需解锁 | 前台直接起录（最稳） | — | 基线方案 |

要点：

- **`LiveActivityIntent`**（iOS 17.0+）：官方文档明确写：一般需要前台才能起 Live Activity，但用 `LiveActivityIntent`，"系统启动 App 进程而不打开 App"，并以"Control Center 放一个控件起 Live Activity"为例。[LiveActivityIntent](https://developer.apple.com/documentation/appintents/liveactivityintent.md) CONFIRMED。
- **`ForegroundContinuableIntent`** 标注 `iOS 16.4 – 26.0`，页面写"已弃用，请在 `supportedModes` 里加 `.foreground(.dynamic)`"。[ForegroundContinuableIntent](https://developer.apple.com/documentation/appintents/foregroundcontinuableintent.md) CONFIRMED。
- **`supportedModes: IntentModes`**（iOS 26.0+）：`.background`、`.foreground(.immediate | .dynamic | .deferred)`；可组合，例如 `[.background, .foreground(.deferred)]`；`perform()` 里用 `systemContext.currentMode` 判断，`canContinueInForeground` 判断能否转前台。[supportedModes](https://developer.apple.com/documentation/appintents/appintent/supportedmodes.md) CONFIRMED。
  对我们：录音 intent 建议 `[.background, .foreground(.deferred)]` 或 `.foreground(.immediate)`，先尝试后台，session 激活失败则转前台（待真机验证行为）。
- **Controls 打开 App**：用 `OpenIntent`，且 intent 的 Target Membership 需同时勾 App 和 widget extension。Controls 可"执行动作 / 启动 App 到指定页面 / 启动 LockedCameraCapture 扩展"，并可要求设备认证、锁屏下打码。[Creating controls…](https://developer.apple.com/documentation/widgetkit/creating-controls-to-perform-actions-across-the-system.md) CONFIRMED。
- **`authenticationPolicy`**（iOS 16+）默认 `alwaysAllowed`，"包括设备锁定时"。[authenticationPolicy](https://developer.apple.com/documentation/appintents/appintent/authenticationpolicy.md) CONFIRMED。→ "快速文字/快速备注"这类不涉及麦克风的 Control 可以真正锁屏直接落盘。
- `ControlWidgetButton`：iOS 18.0+，macOS 26，watchOS 26；"Buttons 无状态，用于 fire-and-forget"。[ControlWidgetButton](https://developer.apple.com/documentation/widgetkit/controlwidgetbutton.md) CONFIRMED。

## 2. AudioRecordingIntent 与后台录音规则

| 事项 | 结论 | 状态 / 来源 |
|---|---|---|
| 是什么 | `protocol AudioRecordingIntent : SystemIntent`，"starts, stops or otherwise modifies audio recording state"；采用后系统显示录音指示器 | CONFIRMED（文档） |
| 最低版本 | iOS/iPadOS/tvOS 18.0、macOS 15.0、visionOS 2.0、watchOS 11.0 | CONFIRMED |
| Live Activity 要求 | iOS/iPadOS/watchOS：开始录音时必须起 Live Activity 且录音期间保持，否则录音停止 | CONFIRMED |
| 起 Live Activity 的前台要求 | 一般须前台；`LiveActivityIntent` 例外 → `AudioRecordingIntent` 是否同样免前台**文档未写**；论坛有 `Target is not foreground` 报错（iOS 版本未知，Feb 2026） | PARTIAL，[815725](https://developer.apple.com/forums/thread/815725)（回复者非 Apple） |
| 后台激活录音 session | DTS：通用音频 API 下，后台被隐私机制阻止；通讯 API（CallKit/LiveCommunicationKit/PushToTalk）例外 | CONFIRMED（DTS） |
| 后台保活 | `UIBackgroundModes` 含 `audio` + 只在前台激活 session；session 不失活，进程可无限期存活；`backgroundTimeRemaining` 含义 iOS 26 未变 | CONFIRMED（DTS，[826462](https://developer.apple.com/forums/thread/826462)） |
| 避免高层 API 自动激活 session | DTS："Don't use those APIs"（会自己激活/反激活 session） | CONFIRMED |
| 非 VoIP App 不能用 CallKit 保活 | DTS 明确 | CONFIRMED |
| 异常 | 同帖 iPhone 17 Pro Max / iOS 26.5：声称锁屏后 ~50s 被 runningboardd 杀，未解决 | PARTIAL（单人报告，DTS 未复现） |
| 麦克风指示器 | 系统强制显示（橙点 + AudioRecordingIntent 指示器）；无法无提示录音 | CONFIRMED（文档语句）+ 与审核指南方向一致 |
| 中断（来电/闹钟/Siri） | 需监听 `AVAudioSession.interruptionNotification`；中断结束后是否能后台恢复：watchOS 帖称须前台恢复 | PARTIAL，社区答复，无 Apple 官方文字 |
| 录音时长上限 | 无硬上限；Live Activity 最长 8h（Dynamic Island 消失）+ Lock Screen 再留最多 4h | CONFIRMED（Live Activity）；"8h 到期后录音是否被停"为**推论，未验证** |

设计推论（标注为推论）：
- 起录路径应是"foreground 入场"。Action Button/Control → intent 声明前台模式 → 锁屏时系统请求 Face ID（论坛帖 836958 描述的正是这种"转交主 App 就要 Face ID"，作者视为缺点）→ 起录后可锁屏。**这与简报指标"录音启动 <1s、零额外操作"冲突**，PRD 里应改成"解锁一次 + 极短冷启动"，或接受"需解锁"。
- 如果真机验证 `AudioRecordingIntent` 在锁屏无需解锁就能激活 session（Voice Memos 是 Apple 自己的 App，有特权，不能类比），那是意外之喜，不要预设。
- 先落盘再转写：音频写 App Group 容器（Complete Unless Open / `.completeUntilFirstUserAuthentication`），否则锁屏状态下写文件会失败（数据保护，训练记忆，未在本轮核实）。

## 3. Live Activity / Dynamic Island 用于录音状态

| 项 | 内容 | 状态 |
|---|---|---|
| 展示 | Lock Screen、Dynamic Island（compact/minimal/expanded）、StandBy、配对 Watch、CarPlay、Mac 菜单栏；**必须支持所有展示形态** | CONFIRMED（[Displaying live data…](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities.md)） |
| 时长 | 活动最长 8h，之后 Dynamic Island 立刻移除，锁屏最多再留 4h（总计 ≤ 12h） | CONFIRMED |
| 数据上限 | 静态+动态数据合计 ≤ 4KB（含 push） | CONFIRMED |
| 沙盒 | Live Activity 自己的沙盒，**不能联网、不能拿定位**；更新靠 App 内 ActivityKit 或 ActivityKit push | CONFIRMED |
| 起 | 前台 `Activity.request`；后台仅 `LiveActivityIntent`；也可 APNs push-to-start | CONFIRMED（push-to-start 在文档段落"Start, update, and end ... with push notifications"提到，细节页未读） |
| 更新 | App 内 `update`；后台可通过 BackgroundTasks；APNs 推送更新 | CONFIRMED |
| 交互 | 按钮/Toggle 绑 App Intent（pause/resume/stop）；CarPlay 内按钮不执行动作 | CONFIRMED |
| 录音计时 | 用 `Text(timerInterval:)` 免更新耗电（训练记忆，未在本轮核实） | UNVERIFIED |
| 用途 | 对我们是双重角色：①满足 AudioRecordingIntent 强制要求；②"任务下发后状态/审批"可以用 ActivityKit push 从 ANet 网关推（Agent 任务进度 Live Activity）。后者需自建 APNs 推送服务，涉及隐私，见其他文档 | 设计建议 |
| 用户可关闭 | 用户可在设置里关闭某 App 的 Live Activity（`areActivitiesEnabled`）→ **关闭后 AudioRecordingIntent 路径等于不可用**，需引导 | 推论（文档要求"must start"+ 可禁用） |

## 4. 语音转写与端侧模型

### 4.1 SpeechAnalyzer / SpeechTranscriber（iOS 26）

| 项 | 内容 | 状态 / 来源 |
|---|---|---|
| 版本 | `SpeechTranscriber`：iOS/iPadOS/macOS/tvOS/visionOS/macCatalyst 26.0+；**无 watchOS** | CONFIRMED（[SpeechTranscriber](https://developer.apple.com/documentation/speech/speechtranscriber.md) availability 列表） |
| 设备支持 | 用 `SpeechTranscriber.isAvailable` / `supportedLocales`；不可用则退 `DictationTranscriber`。论坛个案：SE2（A13）不可用，A14+ 可用；Simulator 返回空 | PARTIAL（论坛 [807739](https://developer.apple.com/forums/thread/807739)；DTS 称不公布设备表，建议运行时检查） |
| 语言 | 第三方博客：发布时含 Cantonese、Chinese、English、French、German、Italian、Japanese、Korean、Portuguese、Spanish；**未给 `zh_CN`/`zh_TW`/`yue_CN` 具体 locale** | PARTIAL（[addpipe](https://blog.addpipe.com/apple-speechanalyzer-api/)）；Apple 文档页无语言表 |
| 列表可靠性 | Apple 承认曾错误列出 Arabic 为 supported；建议每个 locale 做试转写再上线 | CONFIRMED（[797835](https://developer.apple.com/forums/thread/797835)） |
| 模型下载 | 系统管理的资产，通过 `AssetInventory`/`downloadAndInstall()` 下载；失败后系统后台重试；`downloading` 表示排队 | CONFIRMED（同帖 DTS 答复） |
| 速度 | 第三方称"比 Whisper Small 快约 3x""比 Whisper Large V3 快 2.2x"（2025-06 测试） | UNVERIFIED（二手、非我们场景，仅供参考） |
| 长音频/时间戳 | 为长音频、远场设计；`ResultAttributeOption` 可含 audioTimeRange（时间戳）。`Result` 中带 `AttributedString` 时间范围 | 文档页列有 `ResultAttributeOption`、`ReportingOption`（volatile/final 之分为训练记忆）；具体选项未逐个核实 → PARTIAL |
| 说话人分离 | iOS 26 无；论坛问 iOS 27 是否有，**无官方回复** | UNVERIFIED，[829751](https://developer.apple.com/forums/thread/829751) |
| iOS 27 变化 | WWDC26 iOS 指南页没有提到 Speech 变化（仅 App Intents/Siri、Foundation Models、Core AI 等） | CONFIRMED（页面确无）；"无变化"不等于 Apple 没改，需看 release notes |
| 中国大陆可用性 | 模型从 Apple 资产服务器下载；中国区能否下载/是否有中文模型 **未见任何一手资料** | UNVERIFIED，必须真机（中国区 Apple ID/网络）验证 |

### 4.2 `SFSpeechRecognizer` 兜底
iOS 10+，`requiresOnDeviceRecognition`；本轮未取一手页面，识别时长限制（约 1 分钟/请求）等为训练记忆 → UNVERIFIED。在 iOS 26 之前的设备或 `SpeechTranscriber` 不可用设备上作为 fallback，但长录音不适合。

### 4.3 Foundation Models / Apple Intelligence（中国大陆）

| 项 | 内容 | 状态 |
|---|---|---|
| Foundation Models 版本 | `SystemLanguageModel`：iOS 26.0+，三代模型：26.0–26.3 / 26.4 / 27.0；`availability`、`supportedLanguages`、`supportsLocale` | CONFIRMED（[SystemLanguageModel](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel.md)） |
| iOS 27 | 可接云模型（Claude/Gemini）或任何符合 `LanguageModel` 协议的 provider；Dynamic Profiles；Private Cloud Compute（小企业计划且首次下载 <200 万的 App 免费用） | CONFIRMED（[WWDC26 iOS guide](https://developer.apple.com/wwdc26/guides/ios/)） |
| 中国：Apple Intelligence 备案 | CAC 于 2026-07-15 完成备案（含 Apple Intelligence）；Alibaba 向 Reuters 确认 Qwen 支撑中国用户功能 | PARTIAL（[MacRumors](https://www.macrumors.com/2026/07/15/apple-intelligence-cleared-to-launch-in-china/) 转述 Reuters） |
| 中国：上线时间 | 据 Apple 中国 newsroom 2026-10-31 声明（复核已读原文）：iOS 27.3、12 月，开发者 11-04 起测试；首批仅 iPhone，含 Writing Tools、Visual Intelligence、实时翻译、通知摘要、**Audio transcription 与通话转写摘要**、Type to Siri、Create（Qwen）；Qwen 接入 Siri/Writing Tools/Visual Intelligence（需 Qwen 账号或 Sign in with Apple）；**不含 Siri AI** 及 WWDC26 其他新功能；Apple 未给具体日期 | CONFIRMED（原文）；地区限制（中国购买 iPhone 等）仍为二手；今天未见"已发布"证据 |
| 中国：第三方可用 Foundation Models？ | Apple DTS："不能评论未来计划"，只建议运行时查 `availability`；追问"用哪个模型/Qwen?"无回复 | CONFIRMED（无承诺）[854768](https://developer.apple.com/forums/thread/854768?answerId=914354022) |
| 中国 beta 实测 | iOS 27.3 beta、国行 iPhone Duo（iPhone19,4）：系统 UI 里 Apple Intelligence 正常，但 `SystemLanguageModel.default.availability == .unavailable(.deviceNotEligible)`，`supportsLocale(zh_CN)==true`，无 Apple 回复 | PARTIAL（单帖，beta）[856179](https://developer.apple.com/forums/thread/856179) |
| 结论 | 国行设备上第三方 Foundation Models 当前**应视为不可用**；产品必须有非 Apple 的摘要/路由路径（ANet 节点 LLM / 云） | 设计建议 |

### 4.4 端侧替代方案（中文）

| 方案 | 许可 | 中文 | 体积 | iPhone 速度 | 状态 |
|---|---|---|---|---|---|
| **WhisperKit**（argmax） | MIT | Whisper 多语（含中文） | 推荐 `large-v3-v20240930_626MB`；`tiny` 最小 | README 仅有 benchmark 文件，未读到数字 | PARTIAL（[repo](https://github.com/argmaxinc/WhisperKit)；页面平台表只写 macOS 14+，iOS 支持度需查 Package.swift） |
| **whisper.cpp** | MIT（训练记忆） | 多语 | ggml 量化 base~140MB 等（训练记忆） | CoreML encoder 加速（训练记忆） | UNVERIFIED，本轮未查 |
| **sherpa-onnx**（k2-fsa） | Apache-2.0 | `paraformer-zh`、`SenseVoice(zh/en/ja/ko/yue)`、流式 zipformer 中英；有 `ios-swift`/`ios-swiftui` 示例；iOS 仅 arm64 | Paraformer-zh small int8 ≈ **82MB**；SenseVoice-Small int8 ≈ **225–241MB**（HF 各导出版本不同） | 桌面 CPU 8 线程约 20x 实时（FunASR 对比）；**iPhone 无实测** | PARTIAL（[repo](https://github.com/k2-fsa/sherpa-onnx)；体积来自 HF 镜像搜索摘要） |
| **FunASR / Paraformer / SenseVoice 官方** | 开源（具体 license 未核） | 强 | 同上 | 通常经 ONNX/CoreML 转换使用；已有 SenseVoice CoreML 社区版（iPhone ANE 未测） | UNVERIFIED |

建议（推论）：Provider 抽象：`Transcriber` 协议 → ①`SpeechTranscriber`（有且 zh 可用时）②sherpa-onnx SenseVoice/Paraformer（中文兜底，随 App 内置或按需下载，避免 App Store 体积）③上传给 ANet 节点/yakacore 做精转写。保留原音频。先落盘、转写异步。

## 5. Watch / AirPods / Siri 补充

- **Apple Watch**：`AudioRecordingIntent` 标注 watchOS 11+。Watch 上 Action Button（Ultra）"运行快捷指令"是官方列出的唯一通用入口；StartWorkoutIntent/StartDiveIntent 是类型化专用入口，**不能拿 workout 通道偷渡录音**（审核风险，推论）。watchOS 26.5 有"Action Button intent donation 被破坏"的社区报告（[826465](https://developer.apple.com/forums/thread/826465)，仅标题级别证据）。后台录音需 `audio` 背景模式，且 Watch 端 SpeechTranscriber 不存在 → Watch 录原音，同步到 iPhone（WatchConnectivity/文件传输）再转写。
- **AirPods**：
  - `bluetoothHighQualityRecording`（iOS 26.0+，iPadOS 26.0+）：全带宽 Bluetooth 录音；仅 `default` mode；**欧盟不支持**；会增加输入延迟；建议 `setPrefersNoInterruptionsFromSystemAlerts`。[文档](https://developer.apple.com/documentation/avfaudio/avaudiosession/categoryoptions-swift.struct/bluetoothhighqualityrecording.md) CONFIRMED。机型（AirPods 4 / Pro 2）来自媒体（[Engadget](https://www.engadget.com/audio/headphones/ios-26-updates-for-airpods-preview-enhanced-audio-recording-camera-remote-and-more-173036046.html)）→ PARTIAL。
  - 按杆/挤压触发第三方 App 录音：**未发现 API** → UNVERIFIED。AirPods 相机遥控是系统相机功能，不是第三方入口。
  - DTS 另说 BLE/HFP 配件"没有对系统状态的可见性/控制"，不能靠外设按钮在后台起录（同 816408）。
- **Siri / App Shortcuts**：`AppShortcut` iOS 16.0+（CONFIRMED availability）。iOS 27 的 Siri 变化：Entity schemas、Intent schemas（无需自定义短语）、View Annotations、`AppIntentsTesting` 框架（可用来在真实系统路径上验证 intent，值得采用）— CONFIRMED（[WWDC26 iOS guide](https://developer.apple.com/wwdc26/guides/ios/)）。中国区 Siri 的 Qwen 部分与 "Siri AI 不含" 见 §4.3。
- **Back Tap**：Accessibility → Touch → Back Tap → Shortcut；Apple 手册只说"双击/三击背面运行快捷指令"，**无锁屏条件说明**；社区称可锁屏用。因最终仍走 Shortcuts→Intent，受 §2 同样的录音限制。

## 6. 对简报的核对

| 简报说法 | 判断 | 说明 |
|---|---|---|
| "快速录音：AudioRecordingIntent（P0）" | PARTIAL | API 存在，iOS 18+；但"无 UI 冷启动起录"无支持证据，且强制要求 Live Activity |
| "一键录音：Action Button / 控制中心 / 锁屏 / Siri / Watch；AudioRecordingIntent + Live Activity" | PARTIAL / 倾向过度乐观 | 入口都能放置，是否免解锁起录 UNVERIFIED，DTS 明确后台不能激活录音 session |
| "SpeechAnalyzer 端侧转写" | PARTIAL | iOS 26 CONFIRMED；中文/国区未验证；Watch 无；老设备无 |
| "录音启动 <1s" | UNVERIFIED | 冷启动进程+session 激活+Live Activity 请求，需真机测；含 Face ID 则不成立 |
| "AirPods" 作为系统入口 | UNVERIFIED | 仅音质 API，无触发 API |
| "Foundation Models/Apple Intelligence 可用" | 国区 UNVERIFIED（倾向不可用） | 见 §4.3 |
| "无提示麦克风不被允许" | CONFIRMED（方向） | AudioRecordingIntent 文档：系统显示录音指示器 |

## 7. 建议的 Demo 验证顺序（Phase 1）

1. **D1 录音入口基线**：App 内大按钮 + Control（Action Button/CC/锁屏槽位）+ `AudioRecordingIntent`，三种 `supportedModes` 组合；记录锁屏/已解锁/App 被杀/App 在后台 四种状态下：是否要解锁、`setActive` 结果、Live Activity 是否起得来。
2. **D2 长录**：`audio` 背景模式，锁屏录 30/60/120 分钟，抓 runningboardd 日志（对照 826462）；来电/Siri/闹钟中断恢复；Live Activity 8h 边界行为。
3. **D3 转写**：真机打印 `SpeechTranscriber.supportedLocales`（iPhone 15/16/17、不同系统地区）；中文 `zh_CN` 安装与转写；国区 Apple ID + 国内网络下载模型；对比 sherpa-onnx SenseVoice 的 RTF 和耗电。
4. **D4 Watch**：Watch App 前台录音 + 回传；Ultra Action Button → Shortcut → 我们的 intent。
5. **D5 Foundation Models 可用性探针**：在国行与非国行设备上记录 `availability`，作为功能开关而非假设。
6. 用 WWDC26 的 `AppIntentsTesting` 做 CI 级 intent 回归。

## 待验证/开放问题

1. 锁屏 + 不解锁时，`AudioRecordingIntent` 能否在 iOS 26.x/27.x 上成功 `AVAudioSession.setActive(true)` 并起录？（现有证据：DTS 说后台被阻；836958 失败案例无回复；文档无承诺。）需真机 + 对不同 `supportedModes` 的实际行为。
2. `AudioRecordingIntent` 是否免除"起 Live Activity 须前台"限制（是否隐含 `LiveActivityIntent`）？文档未写；`Target is not foreground` 的 iOS 版本与上下文不明。
3. iOS 27 对 `AudioRecordingIntent`、录音指示器、后台录音规则有无改动？WWDC26 iOS 指南页未提及；需读 iOS/iPadOS 27 release notes 与 AVFAudio/AppIntents "What's new"。
4. `SpeechTranscriber` 的中文 locale 标识（`zh_CN`/`zh-Hans`/`zh_TW`/`yue_CN`）与模型体积、国区下载可行性、长音频稳定性、是否带词级时间戳（`audioTimeRange`）。
5. iOS 26.5/27.x 上 ~50s 被杀（826462）是 App 自身问题还是系统行为？
6. 国行 iOS 27.3 正式版：Apple Intelligence 是否已实际上线？第三方 `Foundation Models` 是否放开？用 Qwen 还是 Apple 模型？Apple newsroom 原文本轮未直接读到。
7. Watch：Action Button 能否直接绑第三方自定义 intent（非 workout）？Double Tap 能否触发录音？watchOS 26 控件在表盘/Smart Stack 的具体位置与点按行为？
8. AirPods：有无任何第三方可用的"按杆/手势"触发（如 MFi/Accessory 通道）？`bluetoothHighQualityRecording` 对哪些机型/固件生效，国内销售版本是否同样受限（欧盟已限制）？
9. Back Tap / Shortcuts 路径在锁屏的实际表现，iOS 26.1 起"锁屏执行被挂起"是否影响 Back Tap。
10. Live Activity 被用户禁用时的降级策略；录音超过 8h 时 Live Activity 结束后录音是否会被系统停止。
11. whisper.cpp / WhisperKit / FunASR 在 iPhone 17 / 16 / 15 上中文 RTF、内存、耗电的真实数据（本轮没有一手数据）。
12. 数据保护级别：锁屏下写入录音文件所需的 `NSFileProtection` 级别及其与 Keychain/加密队列设计的关系（训练记忆，需核实）。

## 复核记录（verify pass）

复核日期 2026-12-01，独立重读一手来源。总体：作者的核心结论方向正确且保守；下列为修正与补充。

| # | 原结论 | 复核结果 | 来源 |
|---|---|---|---|
| 1 | AudioRecordingIntent iOS 18.0+/watchOS 11+，须起 Live Activity | CONFIRMED。availability：iOS/iPadOS/tvOS 18.0、macOS 15.0、visionOS 2.0、watchOS 11.0；文档原文"If you don't start a Live Activity, the audio recording stops"。文档未提锁屏/免解锁 | https://developer.apple.com/documentation/appintents/audiorecordingintent.md |
| 2 | DTS：后台不能激活录音 session | CONFIRMED 原文（accepted answer，仅限 general audio API；CallKit/LiveCommunicationKit/PushToTalk 例外且不得挪作他用）。注意：它回答的是"后台能否激活"，并未直接评论 AudioRecordingIntent；AudioRecordingIntent 是否享有例外仍未知 -> 保持 UNVERIFIED，不下 FALSE | https://developer.apple.com/forums/thread/816408 |
| 3 | 836958 锁屏 setActive 失败 | CONFIRMED 帖子内容：iOS 26、错误 561015905、转交主 App 则要 Face ID、0 回复。单人报告，不是 Apple 声明 | https://developer.apple.com/forums/thread/836958 |
| 4 | 后台持续录音可行，原标 CONFIRMED | 下调为 CONFIRMED（DTS 单条回复，无 accepted answer）。DTS 原话：需 `audio` 后台类别且"ONLY activate your audio session in the foreground"，session 活跃则可无限期；对 ~50s 被杀 DTS 称"not sure why"，"50s 不是标准系统时间"，建议看 crash log/runningboardd，未解决；还说高层 API 会自行激活 session 应避免 | https://developer.apple.com/forums/thread/826462 |
| 5 | supportedModes iOS 26+；ForegroundContinuableIntent 弃用 | CONFIRMED。supportedModes availability iOS/iPadOS/macOS/tvOS/visionOS/watchOS 26.0；文档示例正是 `[.background, .foreground(.deferred)]`。补充：`.foreground` 与 `.background` 组合表示"尽量前台、必要时后台" | https://developer.apple.com/documentation/appintents/appintent/supportedmodes.md |
| 6 | SpeechTranscriber iOS 26.0+，无 watchOS | CONFIRMED（availability 含 iOS/iPadOS/macCatalyst/macOS/tvOS/visionOS 26.0，无 watchOS）。已删正文中"无 macOS 以下"的错误措辞。文档有 `installedLocales`（已装）与 `supportedLocales`（含可下载）之分，应据此区分"支持"与"已装"；中文 locale/国区下载仍 UNVERIFIED | https://developer.apple.com/documentation/speech/speechtranscriber.md |
| 7 | Apple Intelligence 国行：原 PARTIAL（未读原文） | 升级为 CONFIRMED（上线计划部分）：已直接读到 Apple 中国 newsroom 2026-10-31 原文。补充原报告遗漏：首批含 **Audio transcription / 通话转写摘要** 与 Type to Siri，Qwen 经 Siri/Writing Tools/Visual Intelligence 提供（需 Qwen 账号或 Sign in with Apple）——这些是系统 App 功能，**不等于**第三方可调用的 API；第三方 Foundation Models 国行可用性仍无承诺 | https://www.apple.com.cn/newsroom/2026/10/apple-intelligence-features-are-coming-to-users-in-china/ |
| 8 | WWDC26/iOS 27 对 Speech/AudioRecordingIntent/Controls 无变化 | 补查 iOS/iPadOS 27 release notes（RC）：全文检索 Speech、AVFAudio、AVAudioSession、ActivityKit、Controls 均无相关条目；App Intents 仅有 Notes schema 的 name 参数等小改；WidgetKit 仅一个 `@UnionValue` 修复；Live Activity 仅 Vision Pro 已知问题。结论：release notes 中**未见**录音/转写/控件规则变化（"未见"而非"无变化"，release notes 本就不覆盖全部文档更新） | https://developer.apple.com/documentation/ios-ipados-release-notes/ios-ipados-27-release-notes.md |
| 9 | 简报"<1s 无 UI 一键录音" | 维持 UNVERIFIED，不升 FALSE：证据是"一个失败案例 + DTS 对通用 API 的陈述"，无 Apple 针对 AudioRecordingIntent 的明确否定。PRD 指标应以真机为准 | 见 2、3 |

### 补充遗漏话题

- **AudioAccessoryKit**（iOS 27 release notes 新出现）：第三方音频配件厂商向系统提供耳机信息（固定空间音频），当前仅开发者测试，欧盟用户后续版本才开放；与"按杆触发录音"无关，但说明 AirPods/配件侧 iOS 27 新增的是该框架，仍未见第三方触发 API。https://developer.apple.com/documentation/ios-ipados-release-notes/ios-ipados-27-release-notes.md
- **DTS 建议的参考实现**：Apple 示例"Capturing stereo audio from built-in microphones"（DTS 称在后台正常工作），可作为后台录音基线样例（826462）。
- **Foundation Models 在 27 RC 的已知项**：Private Cloud Compute 在模拟器中的问题已修；`PrivateCloudComputeLanguageModel` 存在（release notes），可作为云侧摘要备选，但国区可用性未验证。
- **Apple 自家系统转写**：国行 27.3 将含系统级 Audio transcription，可能与我们的转写功能竞争/互补，PRD 需考虑与系统语音备忘录/电话转写的差异化。
- 仍未做：Live Activity 8h/4KB、Controls 文档、sherpa-onnx 体积与许可证本轮未独立重验，保持原标记（sherpa-onnx 的 Apache-2.0 与模型体积请在落地前直读 LICENSE 与 HF 文件列表，模型各自许可证可能不同）。
