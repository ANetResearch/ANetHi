# 14 · iOS 平台约束：后台执行、App Group、推送、离线队列、上架（含中国区）

调研日期 2026-12-01。状态标记：CONFIRMED（见到一手来源）/ PARTIAL（部分来源或只有二手）/ UNVERIFIED（未能核实）/ FALSE（与来源矛盾）。
方法说明：WebFetch 对 developer.apple.com 部分页面只返回标题，标注"凭既有知识"的条目一律 PARTIAL，落地前需在 Xcode 27 文档里复核。

---

## TL;DR

1. **手机不能当常驻 agent gateway。** iOS 后台是机会性的、省电优先（WWDC25 session 227 原话：background execution 是 opportunistic and optional）。App 被挂起后 socket/libp2p 全部冻结；用户划掉 App 后连 silent push 都不再唤醒。结论：iPhone 只做**客户端/采集端/审批端**，永远不做被动监听的节点。（CONFIRMED，见 §1）
2. **BGContinuedProcessingTask（iOS 26+）可用，但窄**：必须由用户显式点击发起、必须有有限目标和可度量 progress、系统用 Live Activity 展示并允许用户取消；不适合"自动同步/备份/相册增量"。适合"用户点了发送 → 大文件/录屏上传在后台继续跑完"。论坛反馈 iOS 26 正式版有注册/过期不稳定问题，必须有 fallback。（CONFIRMED + 论坛反馈 PARTIAL）
3. **大文件上传主力用 background URLSession**（系统守护进程接管，App 被杀也能续传）；BGContinuedProcessingTask 只做上传前的本地处理（转码/抽帧）和锦上添花。
4. **共享 SQLite 放 App Group 有 0xdead10cc 风险**，业界（Marco Arment 等）建议不要放；GRDB 官方有"suspend 通知"缓解，但需要自己做对。推荐架构：**主库只由主 App 进程写**；扩展（Share/Control/Camera）只往 App Group 的 **spool 目录原子落文件（JSON + 资源）**，主 App 启动/前台时 ingest 进库。这样扩展不持 SQLite 锁。（PARTIAL，工程判断，依据见 §2）
5. **LockedCameraCapture 的数据**由系统在扩展挂起后从 `sessionContentURL` 拷到主 App 容器；锁屏下读写受 Data Protection 限制。主 App 容器的默认保护类是 `completeUntilFirstUserAuthentication`，落盘不要升级到 `complete`，否则锁屏/后台 ingest 读不到。（目录语义 CONFIRMED；"锁屏扩展只能 CUFUA"为工程推断，PARTIAL）
6. **推送需要服务端发 APNs**——iPhone 不能直接收 libp2p 消息当推送。ANet 必须有一个持有 APNs 密钥的 relay（或用户自建小服务）。**这是架构上的硬依赖**，现有 ANet 是否有 relay 需确认（见开放问题）。
7. **libp2p on iOS**：gomobile 能编，但无官方 iOS 生命周期管理（gomobile-ipfs README 仍把 Android/iOS 生命周期列为未完成）；rust-libp2p 可用 UniFFI 绑定。**前台才连，后台断开，靠 APNs 唤醒再重连。** 不要为保活上 Network Extension。（PARTIAL）
8. **Network Extension（packet tunnel）**：技术上能让进程长驻，但会被 App Review 5.4 当 VPN 看（论坛称：仅"组织"账号、不得外售数据）、有电量代价、用户看到 VPN 图标。**强烈不推荐**用来保活。（PARTIAL）
9. **端侧 AI**：Foundation Models 在 iOS 27 有 `PrivateCloudComputeLanguageModel` 与 `LanguageModel` 协议（可接 Claude/Gemini 等）、Core AI 新框架（CONFIRMED，Apple 页面）。**中国区**：Apple Intelligence 随 iOS 27.3（2026-12 公开）进中国，但**不含 Siri AI/Image Playground**；开发者论坛报告 FoundationModels 在国行机上仍返回 `deviceNotEligible`，Apple 未表态（PARTIAL）。**不能依赖 Foundation Models 作为中国区的唯一 AI 路径**。
10. **中国区上架（新增硬约束）**：
    - 新 App 需 ICP/APP 备案号（Apple 自 2023-09-29 起要求；CONFIRMED，多家媒体）。
    - **2026-11 起 App Store Connect 新增 AIGC 服务声明/备案与安全评估证明字段，存量 App 截止 2027-01-31，新 App 立即适用**（IT之家转自开发者截图，**非 Apple 官方公告**，PARTIAL）。调用第三方模型还要提供该模型的算法备案号 + 双方盖章合作协议。
    - 结论：**只要 ANetHi 在大陆区自带/转发 LLM 生成功能就会触发 AIGC 备案**；纯"采集 + 转发给用户自己的 agent"则可论证不是 AIGC 服务提供者，但需法务确认。
    - **MVP 策略：先走 TestFlight / 美区等非中国大陆 storefront，不上国区。**
11. **最低版本建议**：部署目标 **iOS 26.0**，用 `#available(iOS 27, *)` 增强；若只供自己与小范围内测，可直接 iOS 27-only。iOS 27 支持机型与 iOS 26 完全一致（iPhone 11 及以后，无机型被放弃）。截至 2026-06-07 iOS 26 占全部 iPhone 79%（近 4 年机型 86%）；iOS 27 官方占比数据 Apple 未发布（见 §7）。

---

## 0. 对产品初稿（brief）相关说法的核对

| 初稿说法 | 状态 | 说明 |
|---|---|---|
| "先 iOS 27，再向下兼容 iOS 26" | PARTIAL | 可行，但 iOS 26 与 27 机型相同，向下兼容没有硬件理由；决定因素是 iOS 27 专有 API（见 §7）。 |
| "BackgroundTasks" 作为技术栈项 | CONFIRMED 但需加限定 | 只能做机会性任务，不能当 gateway。 |
| "ANet Protocol + APNs" | PARTIAL | APNs 必须有发送方（provider server），初稿未说谁发。 |
| "持久化队列，断网先存后传" | CONFIRMED 可行 | 配合 background URLSession；见 §2、§3。 |
| "App Groups"、"加密文件"、"Keychain" 并列 | 需补充 | 三者的保护类/锁屏可用性相互冲突，见 §2。 |
| 审核指南 2.5.14 记录用户活动需明确同意 | 本章未重新核对 | 属其他主题，未验证。 |
| Foundation Models / 端侧 AI 默认可用 | PARTIAL | 中国区国行机报 `deviceNotEligible`；Apple 未承诺。 |
| 未提及中国区备案 | 遗漏 | 见 §6，是上架硬约束。 |

---

## 1. 后台执行（iOS 26/27）

### 1.1 机制总览

| 机制 | 适用 | 限制 | 状态 |
|---|---|---|---|
| `BGAppRefreshTask` | 短时刷新（拉取任务状态） | 时机由系统决定，不保证；用户划掉后不触发 | PARTIAL（既有知识；WWDC25/227 确认"opportunistic and optional"） |
| `BGProcessingTask` | 长时维护（索引、OCR、清理），可要求外接电源/网络 | 通常夜间充电时机运行，无保证 | PARTIAL |
| `BGContinuedProcessingTask`（iOS 26.0+） | 用户发起的有限任务在 App 进后台后继续 | 见下 | CONFIRMED（[Apple 类文档](https://developer.apple.com/tutorials/data/documentation/backgroundtasks/bgcontinuedprocessingtask.md)，availability iOS/iPadOS 26.0+） |
| Background `URLSession` | 上传/下载，系统守护进程执行，App 被杀可续 | 需用户未强杀；回调到 App 的时机有限 | PARTIAL（既有知识） |
| Silent push (`content-available:1`, priority 5) | 提示 App 去拉取 | 不保证送达、会合并/节流、低电量模式延迟、用户强杀后不送达；约 30s 窗口 | PARTIAL（WebFetch 未取到 Apple 原文，以此为既有知识） |
| `UIApplication.beginBackgroundTask` | 进后台后短暂收尾（常用于释放 DB 锁） | 只在被唤醒的同一 run loop 内调用才保证安全（DTS 原话，见 [forums/126438](https://developer.apple.com/forums/thread/126438)） | CONFIRMED |
| Live Activity / ActivityKit push | 状态展示，可由 APNs 更新 | 不是通用后台执行 | PARTIAL |
| App Intents `LongRunningIntent`（**iOS/iPadOS/macOS/tvOS/visionOS/watchOS 27.0+**） | 协议，继承 `ProgressReportingIntent`；在 `perform()` 内用 `performBackgroundTask(options:operation:)` 把 iOS 上默认 30s 后台时限延长；**必须定期更新 `progress`，否则系统可取消延长**；仅 App Intent 路径，不是通用后台执行 | **CONFIRMED（复核修正）**：[Apple 文档](https://developer.apple.com/documentation/appintents/longrunningintent.md) availability 27.0+；WWDC26 session 345 含该章节。延长的具体上限未公布。原"UNVERIFIED"作废。BackgroundTasks updates 页面未列它是因为它属 App Intents 框架。 |

### 1.2 BGContinuedProcessingTask 详解（CONFIRMED，来源 [WWDC25/227](https://developer.apple.com/videos/play/wwdc2025/227/) + [类文档](https://developer.apple.com/tutorials/data/documentation/backgroundtasks/bgcontinuedprocessingtask.md)）

- **性质**：任务在前台启动，App 进后台后继续；系统用 **Live Activity** 展示进度，用户可随时取消。
- **硬性要求**：
  - 必须由**用户显式动作**触发（按钮/手势），不得因"用户曾设置过偏好"而自动启动。
  - 有**明确有限目标**（导出文件、发布内容、配件更新）。
  - **必须上报 progress**（`ProgressReporting`）；无进度的任务会被优先终止，进度过慢系统会弹窗问用户是否继续。
  - Info.plist `BGTaskSchedulerPermittedIdentifiers` 须含以 bundle ID 为前缀的标识符；支持以 `.*` 结尾的通配符，动态后缀在注册与提交时拼接。
  - 与其他 BG 任务不同：**launch handler 在用户表达意图时动态注册**，不是启动时注册。
- **提交策略**：默认 queue（排队）；`.fail`（不能立即开始就失败，给即时反馈）。
- **GPU**：可选 Background GPU capability，仅部分设备支持；需运行时查询 `supportedResources`，请求不支持的资源会在提交时被拒。论坛有开发者报告 iOS 26 上 iPhone 无支持设备（[thread 816774](https://developer.apple.com/forums/thread/816774)，PARTIAL）。
- **系统可随时终止**；后台 QoS 可能较低，回前台会被提升。
- **官方"不适用"清单**：自动维护、备份、**相册同步**、需要用户中途输入的工作、无可见目标的工作。→ **对 ANetHi：不能用它做"相册增量同步"或"持续监听"。**（复核：Apple 文档页只写"仅响应用户动作如点按钮"，举例为导出视频/生成缩略图/压缩图片；"不适用清单"出自 WWDC25/227 视频，本次未能读取视频逐字稿，降为 PARTIAL。）
- **复核补充（CONFIRMED，[Apple 文章](https://developer.apple.com/documentation/backgroundtasks/performing-long-running-tasks-on-ios-and-ipados.md)）**：用户在 App 切换器里划掉 App 时系统取消所有运行中的任务且 App 收不到取消通知；该任务**可用网络**与 CPU 密集操作；GPU 需 `com.apple.developer.background-tasks.continued-processing.gpu` entitlement。因此**划掉 App 后只有 background URLSession 能继续上传**。文档中 launch handler 示例在 `register` 内，原稿"动态注册"说法保留但以 WWDC 视频为准（PARTIAL）。
- **论坛实测问题（PARTIAL，均为开发者自述）**：iOS 26 正式版后注册/launch handler 不被调用、锁屏后暂停、过期不可预测、CPU/ML 型任务后台慢 4–5×（[801126](https://developer.apple.com/forums/thread/801126)、[807957](https://developer.apple.com/forums/thread/807957)、[805554](https://developer.apple.com/forums/thread/805554)）。多数帖子为 2025 年，iOS 27 现状未验证。
- **设计含义**：把它当"体验增强"：失败时必须退化为 iOS 18 行为（保存状态 + 挂起），上传主力仍走 background URLSession。

### 1.3 为什么手机不能当 always-on agent gateway（结论 CONFIRMED，依据组合）

1. 挂起后进程被冻结，TCP/WebSocket/libp2p 连接不再收发（Apple 论坛："other networking APIs ... don't work when the app is suspended"，见 [forums/760431](https://developer.apple.com/forums/thread/760431)）。
2. 允许常驻的后台模式（audio/VoIP/location/Bluetooth 等）必须真的用于该用途，App Review 会查；滥用会被拒（工程常识，PARTIAL）。
3. Silent push 不保证、不抗强杀；BGAppRefresh 时机不可控。
4. 连续心跳耗电（libp2p 社区讨论也指出此点）。
5. 蜂窝网络 NAT 与 IP 变化频繁，P2P 直连不稳。

**设计原则**：手机是 **initiator**，不是 **responder**。所有"别人要找手机"的场景（审批请求、任务完成）走 **APNs alert push**（用户可见）+ App 前台拉取；永远不要依赖手机在线被动响应。

---

## 2. App Group、共享存储、加密

### 2.1 共享 SQLite 与 0xdead10cc

- **机制（CONFIRMED，[Apple forums 126438](https://developer.apple.com/forums/thread/126438)）**：App/扩展被挂起时仍持有文件锁或 SQLite 锁 → 系统以 `0xdead10cc` 终止。未 finalize 的 prepared statement 也算。**真机才复现，模拟器不会**（[其他帖子](https://developer.apple.com/forums/thread/126438)）。
- **WAL 在 App Group 里的额外问题**：多进程共享需要 `-wal/-shm` 文件；只读进程需要持久 WAL（GRDB 文档建议 `SQLITE_FCNTL_PERSIST_WAL`）。（PARTIAL，[GRDB 指南](https://mintlify.com/groue/GRDB.swift/guides/sharing-a-database)）
- **GRDB 缓解（CONFIRMED，GRDB 文档）**：监听挂起通知，进入"suspended"状态后数据库**不再获取新锁**，改抛中断错误，恢复后重试。代价：写入被中断/中止。
- **行业意见（CONFIRMED，[Michael Tsai 2025-05-15](https://mjtsai.com/blog/2025/05/15/sqlite-databases-in-app-group-containers-dont/)）**：Marco Arment 称"别把 SQLite 放共享容器，崩溃你永远清不完"；每个查询包一层 background task 会产生大量 power assertion，曾导致 SpringBoard 崩溃；扩展里的 `NSProcessInfo` 后台活动 API 不可靠。
- **Core Data / SwiftData 同样不免疫**（forums 126438；SwiftData + cloudKitDatabase 的 0xdead10cc 论坛帖 [762093](https://developer.apple.com/forums/thread/762093)，PARTIAL）。

**推荐架构（工程判断，PARTIAL）**

```
扩展(Share/Control/Camera/Intents)         主 App
  └─ 原子写入 AppGroup/spool/<uuid>/         ├─ 前台/启动/BG 唤醒时扫描 spool
       manifest.json + 资源文件                ├─ 单进程写入 SQLite(WAL) 主库
       (写临时名 → rename)                   └─ 成功后删除 spool 条目
  └─ Darwin notification 通知主 App（可选）
```
- 扩展只做文件级原子操作，不开 SQLite 连接 → 不持锁，规避 0xdead10cc。
- 主库放主 App 自己的 Application Support，**不放 App Group**；扩展需要读（如 Control 显示"最近 N 条"）则由主 App 导出只读小 JSON 快照到 App Group。
- 若必须共享库：GRDB `DatabasePool` + suspend 通知 + 持久 WAL，并在真机反复做挂起测试。

### 2.2 SwiftData in App Groups
- 可配置 `ModelConfiguration(groupContainer:)`，但同样受 0xdead10cc 约束，且扩展内存预算小；不如自管文件 spool + SQLite 可控。（PARTIAL，既有知识）

### 2.3 Keychain access groups
- 主 App 与扩展同 Team 下通过 `keychain-access-groups` 共享；用于 Ed25519/X25519 设备身份私钥、配对令牌。（既有知识，PARTIAL）
- 可访问性：扩展可能在设备锁定时运行（LockedCameraCapture、锁屏 Control），所以要被锁屏扩展读的条目须 `kSecAttrAccessibleAfterFirstUnlock(ThisDeviceOnly)`；**只给前台主 App 用的**（如审批签名密钥）可用 `WhenUnlockedThisDeviceOnly` + Secure Enclave + 生物识别。
- 不要把 P2P 长期私钥放在 CUFUA 以外的可迁移类（用 `ThisDeviceOnly`，避免 iCloud Keychain 同步造成身份克隆）。

### 2.4 Data Protection 类（PARTIAL，WebFetch 只拿到标题，内容来自既有知识）

| 类 | 语义 | 对 ANetHi |
|---|---|---|
| `complete` | 锁屏后不可读 | 用于已经 ingest 的敏感原件；后台任务可能读不到 |
| `completeUnlessOpen` | 锁前已打开的句柄可继续 | 录音/录屏边录边写时的候选 |
| `completeUntilFirstUserAuthentication`（缺省） | 开机后首次解锁后一直可读 | **spool 目录、扩展写入、后台上传源文件的推荐值** |
| `none` | 不绑定口令 | 不推荐 |

- **LockedCameraCapture（CONFIRMED，[sessionContentURL 文档](https://developer.apple.com/documentation/lockedcameracapture/lockedcameracapturesession/sessioncontenturl.md)）**：`sessionContentURL` 是扩展容器内临时目录；扩展挂起时系统把内容拷到**包含 App 的数据容器**，然后清空扩展容器；所有需要跨扩展生命周期保留的数据必须写进此目录。WWDC24/10204 笔记：锁定时只能读取本次 session 的照片/视频，深度交互要求解锁，需联网动作可请求解锁后打开 App。
- **"锁屏扩展只能用 CUFUA"**：这是工程推断（设备锁定时 `complete` 类文件对扩展不可读/不可创建），**未找到 Apple 明文**，标 UNVERIFIED；设计上直接按"扩展写入一律 CUFUA"处理即可，无需依赖该说法。
- 落地策略：入库时可再把原件重新加密/改保护类（App 内部做 AES-GCM，密钥放 Keychain，类别 AfterFirstUnlock），使"磁盘上的敏感内容"独立于文件系统保护类。

---

## 3. 与自己 agent 的联网

### 3.1 推送：谁发 APNs？

- APNs 需要 **provider**（持有 Apple 签发的 .p8 密钥，向 `api.push.apple.com` 发 HTTP/2 请求），手机端只拿 device token。**P2P 网络本身无法产生 APNs 推送。**（既有知识，CONFIRMED 性质的架构事实）
- 选项：

| 方案 | 说明 | 优点 | 缺点 |
|---|---|---|---|
| A. ANet 官方 relay 持有 APNs 密钥 | 用户的 agent 通过 relay 请求推送 | 体验最好 | 需要中心化服务；需要 App 的 topic 绑定到一个密钥；元数据可见 |
| B. 用户自部署 push relay（小服务，用户自己的 .p8） | 开源提供 | 去中心化、元数据自控 | 每个用户要有自己的 Apple 开发者账号与 bundle ID 不可行 → **实际上无法让 App Store 版 App 用别人的密钥**（APNs 密钥绑 Team ID） |
| C. 只发无内容 push（"有新事件"）+ Notification Service Extension 本地拉取/解密 | 隐私友好 | relay 看不到明文 | 需 `mutable-content`，NSE 有约 30s 与内存限制；用户强杀仍可收到 alert |
| D. 不用 push，只前台轮询 | 无服务端 | 最简 | 审批延迟，体验差，不满足"状态通知" |

- 结论：**方案 A + C**。必须有一个由 App 发布方（ANetResearch）运营的 APNs relay，payload 端到端加密，relay 只转发密文 + 唤醒标记。这与 "Stop Prompting, Start Networking" 的去中心化叙事有张力，需要在产品文档里明说"推送是唯一中心化组件"。（工程判断）
- 审批类通知用 **alert push**（用户可见，可靠性高于 silent）+ `UNNotificationAction` 内联批准/拒绝，高风险动作要求解锁后在 App 内二次确认。
- Live Activity 用 ActivityKit push（`apns-push-type: liveactivity`）更新任务进度——同样走 relay。（PARTIAL，既有知识）

### 3.2 WebSocket / 前台直连
- 前台可开 WebSocket / HTTP/2 到 agent 的网关（或 relay）；`URLSessionWebSocketTask` 进后台即冻结，回前台要重连并对账（用事件序号 resume）。（既有知识，PARTIAL）

### 3.3 libp2p on iOS / NAT 穿透

| 选项 | 现状 | 评估 |
|---|---|---|
| go-libp2p + gomobile | 能打包 xcframework；[Berty gomobile-ipfs](https://berty.tech/blog/gomobile-ipfs/) 称移动端资源受限需按前后台管理节点，其 README 仍未实现 iOS/Android 生命周期（PARTIAL） | 二进制体积大（数十 MB）、Go runtime 内存开销、后台被冻结时需手动 stop/start；适合 ANet 若本身是 Go |
| rust-libp2p + UniFFI | 社区有人用 UniFFI 绑定在 iOS App 内跑；有 iOS 链接问题的论坛帖（[libp2p forum](https://discuss.libp2p.io/t/rust-libp2p-link-error-on-ios-undefined-symbols-kscnetworkinterfacetypeirda/2208)）；官方无 iOS 指南（PARTIAL） | 内存/体积更小，适合 ANet 若是 Rust |
| swift-libp2p | 存在，成熟度未验证（UNVERIFIED） | 不推荐押注 |
| 不跑 libp2p，手机只走 HTTPS/WSS 到一个"桥"（用户某台常开机器上的 anet daemon 或 relay） | 最简 | **推荐 MVP**：手机作为 thin client，不参与 P2P 路由 |

- 结论：**MVP 不在手机上跑完整 libp2p 节点**。手机持有设备密钥，通过 HTTPS/WSS 连到用户的 anet daemon（经 relay 或直连/Tailscale 类网络）。以后再评估嵌入轻量 libp2p client（仅 dial，不 serve、不做 DHT 路由）。
- 蜂窝 NAT：手机只 dial 出站，对端需有公网可达点（relay/hole punch 依赖对端）；手机不要承担被动可达。
- 电量：持续 libp2p 保活（心跳）在 iOS 上要么不可能要么毁电（libp2p 社区观点，PARTIAL）。

### 3.4 Network Extension（packet tunnel）作为保活手段

| 项 | 评估 |
|---|---|
| 技术 | packet tunnel provider 作为独立扩展进程可长驻，能保持连接（既有知识，PARTIAL） |
| App Review | 论坛反映 **App Review 把任何 NEPacketTunnelProvider 按 5.4 VPN 对待，即使不转发一个包**；5.4 要求使用 NEVPNManager、**仅以组织账号提交**、不得出售/披露数据（[forums 844983](https://developer.apple.com/forums/thread/844983)、[844103](https://developer.apple.com/forums/thread/844103)，开发者自述，PARTIAL） |
| 用户感知 | 状态栏出现 VPN 图标；用户可能误以为全局代理 |
| 电量/稳定性 | 扩展内存限制严格（约 50 MB 量级，既有知识 PARTIAL）；崩溃影响全设备网络 |
| 权限 | Packet Tunnel 等为自助 entitlement（论坛称 2016 起，PARTIAL） |
| 结论 | **不建议**。只有当产品目标变成"手机作为 mesh 节点"且接受 VPN 审核路径时才考虑；更合理的替代：与已安装的 Tailscale/WireGuard 共存，或让用户在 anet daemon 侧提供公网入口。 |

### 3.5 离线队列
- 数据面：扩展写 spool（§2.1）→ 主 App ingest → `upload_queue` 表（状态机 pending/uploading/acked/failed + 幂等键 + 内容哈希）。
- 传输面：上传一律用 **background URLSession（`isDiscretionary=false` 用户触发；`sessionSendsLaunchEvents=true`）**；先写成临时文件再 `uploadTask(with:fromFile:)`（后台会话不支持 body 流）。（既有知识，PARTIAL）
- 对账面：服务端以 `context_id` + 内容哈希幂等去重；客户端回前台与 push 到达时拉取状态增量。
- 断网/弱网：`NWPathMonitor` + `waitsForConnectivity`。
- 目标"离线采集成功率 ≥99%"在**采集**侧可达（本地落盘），在**送达**侧取决于用户何时回到网络；指标应拆成两个。

---

## 4. 端侧 AI

| 项 | 状态 | 要点 |
|---|---|---|
| Foundation Models（iOS 26 起） | CONFIRMED（框架存在，~3B 端侧模型据第三方文章，Apple 页面未给参数量，PARTIAL） | 需 Apple Intelligence 机型，无网可用 |
| iOS 27：`LanguageModel` 协议、可接 Claude/Gemini 等、多模态图像输入、Vision 工具、Dynamic Profiles、Evaluations | CONFIRMED（[What's new in iOS 27 · WWDC26](https://developer.apple.com/wwdc26/guides/ios/)） | 对 ANetHi：可把"用户自己的 agent"包装成一个 `LanguageModel` 实现，统一调用 |
| iOS 27：`PrivateCloudComputeLanguageModel`（PCC 上的 Apple 模型） | CONFIRMED（[Apple 类文档](https://developer.apple.com/documentation/foundationmodels/privatecloudcomputelanguagemodel.md)，iOS 27.0+）；"32K 上下文 vs 端侧 4K"仅来自第三方博客，UNVERIFIED；PCC 对小企业计划（首次下载<200 万）免云费用，WWDC26 指南称 | 模拟器可能不可用，需真机。**复核补充（CONFIRMED，[Apple PCC 开发者页](https://developer.apple.com/private-cloud-compute/)）：使用需同时满足 App Store Small Business Program + 首次下载<200 万 + 通过 capability request 申请 PCC managed entitlement；当前免云 API 费用但"将来可能收费"，有未公布数值的每日用量上限；超限/退出计划后须 6 个月内迁移；TestFlight/ad hoc 测试可用且不计下载。** 即 PCC 不是默认可用，需申请，也不适合作为唯一后端。 |
| iOS 27：Core AI 新框架 | CONFIRMED（同上指南） | 自带模型的本机推理，AOT 编译，替代部分 Core ML 场景；iOS 26 不可用 |
| Core ML / Vision / SpeechAnalyzer | 既有知识，PARTIAL | OCR、ASR 端侧可用，iOS 26 即可 |
| MLX Swift | PARTIAL | 4-bit ~4B 模型磁盘约 2.4–2.7 GB、运行内存约 2.5–3.5 GB（社区模型卡，非权威）；需 `increased-memory-limit` entitlement；论坛反映 App Store 版 6 GB 上限（[thread 834805](https://developer.apple.com/forums/thread/834805)，开发者自述，UNVERIFIED）；用 `os_proc_available_memory()` 运行时判断 |
| 中国区可用性 | **PARTIAL，风险高** | 见下 |

**中国区 Foundation Models**
- Apple 论坛官方回复（DTS）：无法评论未来计划；用 `SystemLanguageModel.availability` / `PrivateCloudComputeLanguageModel.availability` 在设备上检查；也可经 `LanguageModel` 协议接入如 `ChatCompletionsLanguageModel`（[foundation-models-utilities](https://github.com/apple/foundation-models-utilities)）（[thread 854768](https://developer.apple.com/forums/thread/854768?answerId=914354022)，CONFIRMED）。
- 开发者在 iOS 27.3 beta、国行机上报告 `deviceNotEligible`（[855201](https://developer.apple.com/forums/thread/855201)，PARTIAL）。
- Apple Intelligence 中国：2026-07-15 网信部门登记 Apple 端侧生成式 AI 服务（[MacRumors](https://www.macrumors.com/2026/07/15/apple-intelligence-cleared-to-launch-in-china/)，CONFIRMED）；9-29 许可更新加入模型备案号；**iOS 27.3 beta 于 11-04，公开版 12 月**，**不含 Siri AI、Image Playground**（[MacRumors 10/14](https://macrumors.com/2026/10/14/apple-intelligence-china-ios-27-3)、[9to5Mac](https://9to5mac.com/2026/11/03/ios-27-3-brings-apple-intelligence-features-to-china/)，二手汇总，PARTIAL）；阿里 Qwen 为主要模型（Alibaba 已确认）。2026-03-30 曾意外上线后撤回（MacRumors/9to5Mac）。
- **设计结论**：中国区端侧 AI 走**我们自带的小模型（Core ML/Core AI/MLX，如 Whisper 类 ASR、OCR、小 LLM 摘要）+ 用户自己的 agent**；Foundation Models 作为"可用时加速"的可选后端，用 availability 检测降级。自带模型下载需 App 内按需下载（On-Demand Resources 或自有 CDN），避免包体超限；**在中国区分发 LLM 生成功能又会触发 §6 的 AIGC 备案**。

---

## 5. 与初稿采集路径相关的平台约束（仅与本主题交叉处）

- **ScreenCaptureKit on iOS 27：CONFIRMED（复核修正，原稿"可能是幻觉"错误）**。[Apple 示例文档](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios.md) availability iOS 27.0+/Xcode 27：通过系统 `SCContentSharingPicker`（`present()` 全屏 / `presentForCurrentApplication()` App 内）由用户选择，`SCStream` + `SCRecordingOutput` 直接录 MP4，`SCClipBufferingOutput` 内存滚动 15 秒缓冲导出片段，可带麦克风；全屏采集需 `UIBackgroundModes: screen-capture`（+`audio`）才能后台存活；全屏模式不支持相机叠加。含义：用户授权由系统 picker 每次确认，**不是静默采集**；论坛有报告称加 `screen-capture` 后台模式导致 App Store Connect 上传被拒（Apple 工程师暗示为临时 allowlist 缺口，[forums 840821/842854](https://developer.apple.com/forums/thread/840821)，UNVERIFIED，需 TestFlight 实测）；ReplayKit 部分 API（如 `RPSampleBufferType.audioApp`）在 iOS 27 已弃用。
- "Screenshot Automation"、"Notification Automation" 仍 **UNVERIFIED**（本次未检索到 Apple 文档），交采集主题报告核实。
- 采集后的上传/处理不要假设能在扩展里完成：扩展内存与时长受限；统一"扩展只落盘 + 触发主 App"（§2.1）。

---

## 6. 上架：App Store、中国区、分发渠道

### 6.1 中国大陆 storefront

| 要求 | 状态 | 细节 |
|---|---|---|
| ICP / APP 备案 | CONFIRMED | 自 2023-09-29 Apple 要求新 App 在 App Store Connect 提交 ICP 备案号（[MacRumors 2023-10-03](https://www.macrumors.com/2023/10/03/apple-adopts-tighter-china-app-store-rules/)）；存量 App 期限至 2024-03；获取备案通常需中国大陆主体或本地发行商。论坛答复称**不在中国大陆提供服务则无需填**（[forums 743661](https://developer.apple.com/forums/thread/743661)，PARTIAL）。 |
| 个人信息合规（MIIT） | PARTIAL | 论坛有 MIIT 通知：违反《移动互联网应用程序个人信息保护管理规定》将被要求下架，示例截止 2026-04-20（[forums 823065](https://developer.apple.com/forums/thread/823065)，开发者转贴） |
| AIGC 服务声明/备案 + 安全评估证明 | **PARTIAL（无 Apple 官方文，来自 IT之家转自开发者后台截图）** | 2026-11-17 报道：App Store Connect 新增"AIGC 服务声明与备案信息""已完成安全评估的证明"字段；使用第三方技术还需"授权或使用协议"；调用第三方模型需该模型算法备案号 + 双方盖章合作协议；**新 App 立即提交，存量 App 2027-01-31 前补齐**（[凤凰科技/IT之家](https://tech.ifeng.com/c/8y7j7w5WFvZ)）。依据：《生成式人工智能服务管理暂行办法》，阿里云文档提醒即使调用第三方模型，你仍是法律意义上的服务提供者（[help.aliyun.com](https://help.aliyun.com/document_detail/2667824.html)） |
| 生成式 AI 备案 / 算法备案 | PARTIAL | 面向"向境内公众提供生成式 AI 服务"的主体；纯工具/纯转发是否算，需法务 |

**对 ANetHi 的含义**
- 若国区版包含：端侧 ASR/OCR（非生成）→ 一般不触发 AIGC；LLM 摘要/命令解析/对话 → 触发；"把任务转给用户自己的 agent（agent 在用户自有设备）"→ 灰区，agent 调用的云模型责任在用户/agent 侧，但 App 若内置 LLM 入口并面向公众则可能被认定为服务提供者。
- **建议**：MVP 不上国区；国区版（若做）单独构建开关：关闭内置生成功能，只保留采集/传输/审批。需法务确认后再决定是否做 AIGC 备案。
- 微信/小红书/抖音不走标准分享（初稿）与上架无关，但国区用户群主要场景在此，截屏/录屏补位仍成立（采集主题另议）。

### 6.2 分发渠道（均为既有知识，PARTIAL；TestFlight 页面搜索结果支撑部分数字）

| 渠道 | 限制 | 审核 | 适用 |
|---|---|---|---|
| TestFlight 内部 | 最多 100 个 App Store Connect 用户 | **无需 Beta App Review** | 团队内测，首选 |
| TestFlight 外部 | 最多 10,000 人，构建有效 90 天 | 首个构建需 Beta App Review，后续同版本构建通常免 | 扩大内测（[Apple 帮助](https://developer.apple.com/help/app-store-connect/test-a-beta-version/overview-of-testflight/)） |
| Ad Hoc | 每年每类设备 100 台，需登记 UDID，描述文件 1 年 | 无 | 自己的多台设备/Linux 侧无 Mac 时不可行（仍需 Mac 签名，属另一主题） |
| Enterprise 计划 | 仅限雇员内部、门槛高 | 无 | **不适合**（对外分发违规） |
| Custom Apps（Apple Business Manager） | 指定组织 | 需审核 | 企业客户 |
| 欧盟替代市场 | — | — | 与本项目无关 |

- **TestFlight 与中国区**：搜索未找到"TestFlight 在中国 storefront 受限"的权威说法（UNVERIFIED）。TestFlight 是测试渠道，不依赖国区上架；但**从大陆登录的测试者是否可用、AIGC 声明是否在 TestFlight 阶段校验**，未验证，列入开放问题。

---

## 7. 最低 iOS 版本建议

**数据**
| 指标 | 数值 | 来源 / 状态 |
|---|---|---|
| iOS 26 占全部 iPhone | 79%（2026-06-07 App Store 数据） | CONFIRMED（[MacRumors](https://www.macrumors.com/2026/06/09/ios-26-adoption-stats-wwdc/)，Apple 称最后一次 iOS 26 报告） |
| iOS 26 占近 4 年机型 | 86% | 同上 |
| 对比 iOS 18（2025-06-05） | 全部 82%，近 4 年 88% | 同上 → iOS 26 落后约 2–3 个百分点 |
| iOS 27 发布日期 | 2026-09-14 | PARTIAL（搜索摘要，MacRumors/Apple 转述） |
| iOS 27 采用率 | **Apple 未发布官方数字**（截至 10 月 MacRumors 称尚未分享）；Gruber/David Smith（Widgetsmith 数据）称增长平稳、无首日激增，Apple 自动更新推送偏慢（[Daring Fireball 2026-10-08](https://daringfireball.net/linked/2026/10/08/apple-is-slow-rolling-ios-27-adoption-so-far)）；10-08 起 Apple 开始推送给仍在 iOS 26 的用户（[MacRumors](https://macrumors.com/2026/10/08/apple-now-pushing-ios-27)） | 具体占比 **UNVERIFIED**；12 月实际占比需自行用第三方统计（TelemetryDeck 等）核对 |
| iOS 27 支持机型 | iPhone 11 及以后（含 SE 2/3）；**无机型被放弃**；iOS 26 已放弃 XR/XS 系列 | PARTIAL（多家媒体，未直接核 Apple 兼容页） |
| 完整 Apple Intelligence | 需 A17 Pro 及以上等（第三方转述） | PARTIAL |

**选 iOS 26 与 27 的差异**
| 能力 | iOS 26 | iOS 27 |
|---|---|---|
| BGContinuedProcessingTask | 有 | 有 |
| Foundation Models（端侧，基础） | 有 | 有 |
| `LanguageModel` 协议 / 第三方模型接入 / PCC 模型 / 多模态 / Dynamic Profiles | 无 | 有 |
| Core AI | 无 | 有 |
| `LongRunningIntent` | 无 | 有（CONFIRMED，27.0+） |
| ScreenCaptureKit（iOS 采集/录屏 picker） | 无 | 有（CONFIRMED，27.0+） |
| App Intents entity/intent schema、View Annotations | 部分 | 增强 |
| 中国区 Apple Intelligence | 无 | 27.3 起 |
| 初稿的 iOS 27 专有采集 API | 未验证 | 未验证（见 §5） |

**建议**
1. **Deployment target = iOS 26.0**，iOS 27 能力用 `if #available(iOS 27, *)` 提供增强。理由：机型相同，向下兼容成本低；iOS 26 仍是可观存量；BGContinuedProcessingTask 与基础 Foundation Models 已在 26。
2. 若 MVP 主要给创始人/内测团队自用且用户全在 iOS 27：**可直接 iOS 27-only 以减少分支**，等 Apple 发布 iOS 27 占比后再决定是否回落。
3. ScreenCaptureKit(iOS 27) 已确认存在，但需 `screen-capture` 后台模式且上架风险未知；Screenshot/Notification Automation 仍未证实。**不要让核心采集路径只依赖 iOS 27 API**，ScreenCaptureKit 作 `#available(iOS 27)` 增强；先保证 Share Extension / App Intents（录音）/ LockedCameraCapture / 手动录屏 这些 iOS 18+/26 已确认的路径。

---

## 8. 架构决策摘要

| 决策 | 选择 | 理由 |
|---|---|---|
| 手机角色 | initiator + 审批端，非节点 | §1.3 |
| 手机↔agent 通道 | HTTPS/WSS 到 daemon/relay；前台直连、后台靠 APNs 唤醒 | §3 |
| 推送 | ANetResearch 运营 APNs relay，E2E 加密 payload + NSE 解密 | §3.1 |
| 存储 | 主 App 单写 SQLite（主 App 容器）；扩展写 App Group spool 文件；文件默认 CUFUA，入库后应用层再加密 | §2 |
| 上传 | background URLSession（主力）+ BGContinuedProcessingTask（用户发起的大任务体验增强） | §1.2 |
| libp2p | MVP 不嵌入；后续评估 dial-only 客户端 | §3.3 |
| NetworkExtension | 不用 | §3.4 |
| 端侧 AI | 自带 Core ML/Core AI/MLX 小模型 + 可选 Foundation Models；中国区不依赖 Apple 模型 | §4 |
| 上架 | TestFlight 内部 → 外部；先不上国区；国区版另做合规评估 | §6 |
| 最低版本 | iOS 26.0 + 27 增强（或 27-only 自用） | §7 |

---

## 复核记录（verify pass）

复核日期 2026-12-01，独立读取 Apple `.md` 文档页（availability 元数据）。

| 原结论 | 复核结果 | 修正与来源 |
|---|---|---|
| BGContinuedProcessingTask iOS/iPadOS 26.0+、用户发起、必须报 progress、Live Activity、用户可取消 | **CONFIRMED**（仅 iOS/iPadOS，无 macOS） | [类文档](https://developer.apple.com/documentation/backgroundtasks/bgcontinuedprocessingtask.md)、[长任务文章](https://developer.apple.com/documentation/backgroundtasks/performing-long-running-tasks-on-ios-and-ipados.md)。 |
| 官方明确不适用于自动备份/相册同步 | **PARTIAL（降级）** | Apple 文档页无该清单，仅 WWDC25/227 视频据称有；文档还把"为照片上传批量生成缩略图"列为示例用途。新增：划掉 App 即取消且无回调。 |
| `LongRunningIntent` UNVERIFIED | **上调为 CONFIRMED，iOS 27.0+** | [Apple 文档](https://developer.apple.com/documentation/appintents/longrunningintent.md)：iOS 默认 30s，需 `performBackgroundTask`，必须定期报 progress，否则可被取消。第三方博客不再需要。 |
| 初稿 ScreenCaptureKit(iOS 27) "可能是幻觉" | **FALSE（原稿错）→ 存在，iOS 27.0+** | [Apple 示例](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios.md)；需 `screen-capture` 后台模式，系统 picker 授权；后台模式上传被拒为论坛自述，UNVERIFIED。Screenshot/Notification Automation 仍 UNVERIFIED。 |
| PCC `PrivateCloudComputeLanguageModel` iOS 27.0+ | **CONFIRMED，但补充重大限制** | [类文档](https://developer.apple.com/documentation/foundationmodels/privatecloudcomputelanguagemodel.md)、[PCC 页](https://developer.apple.com/private-cloud-compute/)：需申请 managed entitlement，仅 Small Business Program 且 <200 万首次下载，有每日上限，未来可能收费。原稿只提"免云费"，不完整。该类另有 `quotaUsage`、`contextSize`、`supportsLocale`，且 `availability` 取决于设备**和地区**。 |
| LanguageModel 协议、Core AI | 未逐页复核，维持 CONFIRMED（指南页）；类文档显示 PCC 类确实 conform `LanguageModel` | 同上。 |
| 手机不能当常驻 gateway | CONFIRMED（架构结论，来自 Apple 文档的挂起/终止语义与论坛）；"强杀后 silent push 不唤醒"仍为既有知识 PARTIAL | — |
| 0xdead10cc / App Group SQLite | 本轮未重新读论坛原帖，维持原状态 | 未独立复核。 |
| 中国区 Apple Intelligence 随 iOS 27.3 于 2026-12 | **PARTIAL→基本确认**：Apple 称 12 月公开，具体日期未给；27.3 beta 1 于 11-03/04；不含 Siri AI/Image Playground；初期仅 iPhone；接入 Alibaba Qwen（[MacRumors 10/30](https://www.macrumors.com/2026/10/30/ios-27-3-apple-intelligence-china/)、[9to5Mac](https://9to5mac.com/2026/11/03/ios-27-3-brings-apple-intelligence-features-to-china/)）。**截至今日检索未见正式版发布**，需区分"已发布"与"将发布"。 | 第三方媒体，非 Apple 原文。 |
| FoundationModels 中国区第三方可用 | 维持 PARTIAL，未获新证据 | — |
| AIGC 备案字段、ICP、采用率、Network Extension | 本轮未复核，保持原标记（AIGC 仍仅二手） | — |

**遗漏主题补充**
1. `BGContinuedProcessingTask` 无 macOS/iPadOS 以外平台，且 GPU 需额外 entitlement（已补）。
2. PCC 资格门槛对商业化的影响：若 ANetHi 作为 ANetResearch 产品，需确认其开发者账号是否入 Small Business Program；PCC 不应进入 P0 依赖。
3. ScreenCaptureKit `screen-capture` 后台模式的上架风险：建议最早做一次 TestFlight 上传验证。
4. ReplayKit/Broadcast Extension 在 iOS 27 的弃用走向（论坛 831465 标题称 iOS 28 弃用，Apple 回答称 27，UNVERIFIED），不要新押注 Broadcast Upload Extension。
5. 用户划掉 App 时 `BGContinuedProcessingTask` 被无通知取消，UI 需在重启后检查队列并续传。

---

## 待验证/开放问题

1. **ANet 现有是否有 relay / 中心服务？** APNs 必须有 provider；若无，需新建并决定谁持有 APNs 密钥与 bundle ID/Team。（需看 anet 代码/架构文档；本次未读 `/data/projs` 下的 anet 仓库内容）
2. **iOS 27 采用率**：Apple 是否在 2026-11/12 发布过官方数字？当前 iOS 26 / 27 实际占比（建议查 TelemetryDeck、StatCounter、Apple 开发者"App Store 采用页"）。
3. ~~`LongRunningIntent` 是否真实存在~~：已在复核中确认（iOS 27.0+）。剩余：延长时限上限、与锁屏/Siri 调用的交互需真机测。
4. **BGContinuedProcessingTask 在 iOS 27 的稳定性**：2025 论坛问题（注册失败、过期不可预测、GPU 无支持设备）是否已在 26.x/27 修复？需真机验证。
5. **Silent push / APNs / Data Protection 官方原文**：本次 WebFetch 未取到正文，需在 Apple 文档中复核限额、`apns-priority`、保护类语义；"扩展锁屏时只能 CUFUA"需真机验证 LockedCameraCapture 写入各保护类的结果。
6. **GRDB WAL + App Group + 扩展**的实测：在真机上做大量挂起/恢复压力测试，量化 0xdead10cc 发生率；比较"spool 文件"与"共享库"方案。
7. **中国区 Foundation Models**：iOS 27.3 正式版发布后（2026-12）`SystemLanguageModel.availability` 在国行机上的真实返回值；Apple 是否开放第三方 API。
8. **AIGC 备案适用范围**：App Store Connect 的字段是否由 Apple 官方文档确认（目前仅 IT之家转述）；"纯采集 + 转发到用户自己 agent"是否需要声明；法务/备案代理意见。
9. **ICP/APP 备案要求细节**：是否需要大陆主体、个人开发者能否备案、TestFlight 阶段是否校验。
10. **TestFlight 在大陆用户的可用性与合规**：未找到权威来源。
11. **Network Extension 5.4 审核实况**：本地不转发流量的 packet tunnel 是否能以个人账号过审；仅有论坛自述，未读 Apple 当前 Review Guidelines 全文。
12. **go-libp2p / rust-libp2p 在 iOS 的体积、内存、后台实测**：无一手来源；若未来要嵌入需做原型。
13. **初稿的 iOS 27 专有采集 API**（Screenshot Automation、Notification Automation、ScreenCaptureKit on iOS 27）：WWDC26 iOS 指南摘要中未见，归入采集主题调研核实。
14. **MLX/Core AI 在 App Store 版的内存上限**（论坛报告约 6 GB 与 entitlement 失效）：需用 TestFlight 构建实测。
