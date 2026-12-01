# ANetHi（暂名）产品初稿 — 用户提供，2026-12-01

> 来源：用户粘贴的调研初稿（外部 AI 生成，未经真机验证）。原文保留要点，去掉了渲染残留的 mermaid CSS。
> 文中所有关于 iOS 27 / 竞品的说法都**待验证**，见 `docs/research/`。

## 用户原始意图

做一个 ANet 终端入口（名字另说）。安装后用户可以从这里下发任务给自己其他装了 anet 的 agent，通过 anet 去管一切。
最重要的功能是 **context 收集**：详细研究所有能【方便】采集信息的能力，从 iOS app 开始——快速录屏+录音、拍照、分享入库、快速文字等。同时调研竞品。

## 一、产品定义

Personal Agent Terminal：不是新 Agent，而是人与自己整个 Agent Network 交互的入口。
四个动词：Remember（记住）/ Recall（找回）/ Execute（完成）/ Approve（同意或拒绝 Agent 操作）。
Remember、Execute 高频；一次采集可直接转为任务（截屏 GitHub 项目→让办公室 Agent 调研运行；录音商务讨论→整理纪要；拍设备参数→服务器跑评估）。

## 二、采集能力清单（初稿优先级）

| 采集能力 | 推荐实现 | 优先级 |
|---|---|---|
| 系统截屏 | Screenshot Automation (iOS 27) | P0 |
| 录屏＋麦克风 | ScreenCaptureKit (iOS 27) | P0 |
| 快速录音 | AudioRecordingIntent | P0 |
| 快速语音记事 | App Intent + 本地 ASR | P0 |
| 链接/文字/PDF/文件/视频分享 | Share Extension | P0 |
| 快速文字 | Control + App Intent | P0 |
| 快速拍照 | LockedCameraCapture | P0 |
| 剪贴板 | Shortcuts / PasteControl | P1 |
| Safari 网页全文 | Safari Extension | P1 |
| 系统通知采集 | Notification Automation (iOS 27) | P1 |
| 文档扫描 | VisionKit | P1 |
| 相册增量同步 | PhotoKit | P1 |
| Apple Watch 语音 | watchOS App | P1 |
| 日历/提醒 | EventKit | P2 |
| 位置 | Core Location | P2 |
| NFC 触发 | Shortcuts NFC Automation | P2 |

系统入口：Action Button、Control Center、Lock Screen、Back Tap、Share Sheet、Shortcuts、Dynamic Island / Live Activities、Push、Spotlight、Siri、Safari Extension、Watch、AirPods、Visual Intelligence、Notification Automation、Widget、NFC、Focus、CarPlay、Custom Keyboard。

### 关键场景
- **截屏即记忆**：正常截屏，Screenshot Automation 触发 ANet App Intent 自动归档；模式 Auto / Selective / Historical Import（PhotoKit + 哈希去重）。待验证：自动化是否直接给截图对象、是否有确认弹窗、App 被杀时可靠性、连续截图去重。
- **Show & Tell（录屏+口述）**：边操作边说意图，结束后生成关键帧+时间戳、语音转写、视觉上下文、识别出的项目/链接、意图、可下发任务。用画面变化检测、关键帧、OCR、带时间戳 ASR 压缩为结构化多模态 Context。需系统授权，不能无提示后台录屏。
- **一键录音**：Action Button / 控制中心 / 锁屏 / Siri / Watch；AudioRecordingIntent + Live Activity；SpeechAnalyzer 端侧转写，复杂的路由到 yakacore 或私有节点；保留原始音频。
- **锁屏相机**：LockedCameraCapture；Capture / Capture & Command；VisionKit 文档扫描。
- **Universal Share**：Remember / Send to ANet 两个动作，存完回原 App；国内 App（微信、小红书、抖音）常不走标准分享，截屏/录屏补位。
- **快速文字**：Drafts 哲学，打开即写，写完再决定。

## 四、iOS 不允许的
全局截屏监听、读他人 App 数据、读微信记录、读通知历史、后台持续监听剪贴板、读其他 App UI、模拟点击/输入、无提示麦克风、无授权全局录屏、录通话、安装后自动改快捷指令。审核指南 2.5.14：记录用户活动需明确同意 + 清晰视觉/听觉提示。

## 五、竞品（初稿）
- 远程 Agent 终端：OpenClaw（iOS 客户端、Gateway 配对、手机作为节点）、Claude Cowork Dispatch / Claude Code Remote Control、OpenAI Codex Mobile（2026-05）。
- Context/记忆：Fabric、mymind、Voicenotes（有 MCP）、Drafts、Pixel Screenshots、Mem。
- 细分/开源：Captr、CloudShots、Readwise Reader、Raindrop.io、Fleeting Thoughts、Murble、vox.md（CodyBontecou/vox.md，开源 iOS 采集参考，需查许可证）。
- 定位：采集 Fabric/mymind 化，语音 Voicenotes 化，任务执行 OpenClaw 化，数据控制权个人化。

## 六、交互结构
三个主页面：**Command**（我想干什么，自动路由 Agent）/ **Context**（统一时间线，无强制文件夹）/ **Activity**（任务、结果、审批）。低频功能进设置。

## 七、统一 Context SDK
所有采集生成相同 Context Object：
```json
{
  "context_id": "ctx_01", "type": "screen_narration",
  "source": {"device": "iphone", "method": "screen_capture", "app": null},
  "created_at": "2026-12-01T09:00:00Z",
  "assets": [], "transcript": "", "summary": "", "entities": [], "relations": [],
  "intent": {"type": "remember", "instruction": null},
  "privacy": {"classification": "private", "policy": "local_first", "external_access": false},
  "provenance": {}, "processing_status": "pending"
}
```
provenance 很重要：区分用户自己的话、他人发言、网页内容、Agent 推测；采集到的网页内容不能当成给 Agent 的指令（Prompt Injection 防御）。

工程结构建议：`App/`、`Packages/{ANetCore,CaptureKit,ContextKit,PrivacyKit,InferenceKit,TaskKit}`、`Extensions/{ShareExtension,ControlWidgets,CameraCapture,AppIntents,LiveActivities,SafariExtension}`、`WatchApp/`。
技术：SwiftUI、App Intents、WidgetKit、ScreenCaptureKit/ReplayKit、AVFoundation、SpeechAnalyzer、Vision/Core ML、VisionKit、SQLite+FTS5、加密文件、Keychain/Secure Enclave、App Groups、Background URLSession、ANet Protocol + APNs、BackgroundTasks。持久化队列，断网先存后传。

## 八、隐私
L0 Local Only / L1 Redacted / L2 Trusted Agents / L3 Shareable。每个 Agent 只拿完成当前任务所需的最小 Context。复用 TokenBox、Whisper、鉴敏脱敏复敏技术。

## 九、阶段
1. 采集层技术验证（8 个 Demo：截屏自动化、ScreenCaptureKit 全屏+麦克风、锁屏/Action Button 录音、Share Extension、LockedCameraCapture、Back Tap、快速文字、App Groups）。先 iOS 27，再向下兼容 iOS 26。
2. ANet 任务链路：配对、身份、能力发现、自然语言下发、离线队列、状态通知、结果回传、审批；高风险操作单独授权。
3. Context Intelligence：OCR、ASR、yakacore、多模态、全文/向量检索、隐私引擎、Context API。
4. 生态：Watch、Safari、Desktop 采集器、TokenBox、MCP、Android。

## 十、指标
录音启动 <1s；截屏入库零额外操作；分享无需二次确认；离线采集成功率 ≥99%；Top-5 Recall ≥90%；来源可追溯 100%；未授权外发 0。长期：每日有效 Context 采集数、Agent 任务中历史 Context 复用率。

## 十一、战略
Stop Prompting, Start Networking. Capture. Remember. Command.
最优先三件事：① 截屏即记忆 ② 录屏+语音即多模态任务 ③ 一键录音即 Context 或 Agent 指令。
ANet Mobile 是人的 Context 入口，也是人的 Intent 出口。

## 用户在本轮提出的问题
- 研究如何构建这个 iOS app；在 Linux 机器上能否调试？还是必须有一台 Mac？先做可行性研究。
- 同时调研（iOS 能力 + 竞品），然后一起设计 ANetHi iOS app 的功能。
