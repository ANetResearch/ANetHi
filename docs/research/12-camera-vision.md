# 12 - iOS 采集 3：相机、扫描、相册、Visual Intelligence

调研日期 2026-12-01。来源：Apple 文档 JSON/MD 端点（developer.apple.com/tutorials/data/documentation/...，等同官方文档页）、WWDC25/26 session 页。状态：CONFIRMED=见到一手来源；PARTIAL=部分确认；UNVERIFIED=未见一手来源；FALSE=与来源矛盾。
说明：Linux 环境无法在真机验证，所有"行为"结论均来自文档，需 Mac+真机补测（见末尾）。

## TL;DR

1. **LockedCameraCapture（iOS 18+，CONFIRMED）可用，但"沙盒极紧"**：扩展不能联网、不能读写 App Group 共享容器、挂起即清空自己的容器；只能把素材写进 `sessionContentURL`（或 PhotoKit），解锁后主 App 通过 `LockedCameraCaptureManager.shared.sessionContentUpdates` 取走再 `invalidateSessionContent(at:)`。因此 "Capture & Command" 的锁屏形态只能是：拍照 → 暂存 → 解锁交接给主 App 再发给 anet。**锁屏下不可能直接外发**。
2. 扩展若没有使用 `AVCaptureEventInteraction` 的活动相机视图（或没请求相机权限）会"启动后很快被终止"（CONFIRMED）。想要语音指令：文档未提及锁屏扩展内麦克风可用性，**UNVERIFIED，必须真机测**；保守设计为锁屏只拍照，指令在解锁后补。
3. **Visual Intelligence 第三方集成是真的（CONFIRMED，iOS 26+）**，但定位是"**你的 App 作为被搜索的内容提供方**"：系统把相机/截图选区的 `SemanticContentDescriptor`（`labels` + `pixelBuffer`）交给你的 `IntentValueQuery`，你返回 `AppEntity`（`@UnionValue` 可多类型），用户点击后走 `OpenIntent`。它**不是**"把图片发给任意 App 做动作"的通用分享通道；你只能被动响应，不能让用户把图发到 ANet 作为"任务指令"。对 ANetHi 可行的用法：把 ANet 里已有的 Context（历史截图/照片/文档）作为可检索实体，让用户用相机"找回 Recall"。iOS 27 新增：iPadOS/macOS 扩展、Camera App 内 Siri 模式（媒体报道，PARTIAL）、`visualIntelligence.semanticContentSearch` schema 用于"更多结果"跳转（CONFIRMED，WWDC26 297）。
4. **文档扫描/OCR 全部端侧、免费、可用**：`VNDocumentCameraViewController`(iOS 13) 做多页扫描；`DataScannerViewController`(iOS 16, A12+) 做实时文本/二维码；iOS 26 新增 **`RecognizeDocumentsRequest`**（CONFIRMED，iOS/macOS 26+）输出结构化 `DocumentObservation`（段落/表格/列表/条码/detectedData）。中文 OCR：`zh-Hans`/`zh-Hant` 受支持（CONFIRMED，Apple 文章），但**无中文语言纠错/customWords**，且中文**不提供 word 级**访问。
5. **PhotoKit 增量同步**：`fetchPersistentChanges(since:)`（iOS 16+，CONFIRMED）+ 可序列化 `PHPersistentChangeToken`，token 可能过期（`persistentChangeTokenExpired`）→ 需全量兜底。**iOS 27 新增** `PHPhotoLibraryPersistentChangesObserver`（PARTIAL：仅见协议签名 `photoLibraryPersistentChangesDidUpdate(_:)`，后台语义无文档）和 **Photos 后台上传扩展**（`PHAssetResourceUploadJob`，iOS 26.1+，`com.apple.photos.background-upload` 扩展；注意 iOS 27 起 `PHBackgroundResourceUploadExtension` 已 deprecated，须改用 `PHBackgroundResourceUploadJobExtension`，且 `PHAssetResourceUploadJob.resource` 也已 deprecated），对"相册备份/导入"价值很大，但与 ANet 的 P2P 目标地址（`URLRequest` destination）的适配要验证。
6. 建议优先级：P0 = Share/截图/语音（其他调研）；本主题内 **P1 = 应用内相机（拍照+口述指令）+ VNDocumentCamera 扫描 + PhotoKit 持久变更的"历史导入"**；**P2 = LockedCameraCapture（拍后暂存，解锁补指令）**；**P2 = Visual Intelligence 作为 Recall 入口**（价值有限，先不做）。

## 一、对产品简报相关表述的核对

| 简报表述 | 状态 | 结论 |
|---|---|---|
| 快速拍照 = LockedCameraCapture, P0 | PARTIAL | 技术上成立；但锁屏扩展无网络、无 App Group，只能暂存，"快速"受限于必须解锁才能交接。建议降为 P1/P2，且别承诺锁屏"秒发" |
| 文档扫描 = VisionKit | CONFIRMED | VNDocumentCameraViewController 仍是系统级方案；结构化提取靠 Vision 的 iOS 26 `RecognizeDocumentsRequest` |
| 相册增量同步 = PhotoKit | CONFIRMED | persistent change history 自 iOS 16 |
| Visual Intelligence 作为系统入口 | PARTIAL | 它是"检索你的 App 内容"入口，不是采集入口 |
| Camera Control 相关 | CONFIRMED | 见下 |

## 二、能力矩阵

| 能力 | API / 框架 | 最低版本 | 来源 | 状态 | 锁屏可用 | 关键限制 | 对 ANetHi 建议 |
|---|---|---|---|---|---|---|---|
| 锁屏相机扩展 | `LockedCameraCaptureExtension` / `LockedCameraCaptureUIScene` / `LockedCameraCaptureSession` | iOS 18 | [doc](https://developer.apple.com/documentation/lockedcameracapture) | CONFIRMED | 是 | 见第三节 | P2，仅拍照暂存 |
| 启动入口 | `CameraCaptureIntent` + WidgetKit Control | iOS 18 | [doc](https://developer.apple.com/documentation/appintents/cameracaptureintent) | CONFIRMED | 是 | 用户须自行把 Control 加到锁屏/控制中心/Action Button；`appContext` 最多 4KB | 配套 Control |
| Camera Control 按钮 | `AVCaptureControl`(iOS 18, iPhone 16+)；`AVCaptureEventInteraction`(iOS 17.2)；SwiftUI `onCameraCaptureEvent` | iOS 17.2/18 | [AVCaptureControl](https://developer.apple.com/documentation/avfoundation/avcapturecontrol)、[AVCaptureEventInteraction](https://developer.apple.com/documentation/avkit/avcaptureeventinteraction) | CONFIRMED | 仅在你的相机视图活动时 | 设置里用户可把按钮指向第三方相机 App（媒体报道，PARTIAL）；锁屏扩展必须用 AVCaptureEventInteraction 否则被杀 | 应用内相机接入，成本低 |
| 多页文档扫描 | `VNDocumentCameraViewController` | iOS 13 | [VisionKit](https://developer.apple.com/documentation/visionkit) | CONFIRMED | 否（需前台） | 返回每页 `UIImage`，自行导出 PDF | P1 |
| 实时文字/码扫描 | `DataScannerViewController` | iOS 16, A12+ | [doc](https://developer.apple.com/documentation/visionkit/scanning-data-with-the-camera) | CONFIRMED | 否 | 须检查 `isSupported`/`isAvailable` | P2 |
| 图片 Live Text | `ImageAnalyzer` / `ImageAnalysisInteraction` | iOS 16 | VisionKit 页 | CONFIRMED | n/a | 偏交互 UI；批量 OCR 用 Vision | 仅查看器用 |
| 通用 OCR | `RecognizeTextRequest`(Swift Vision, iOS 18) / `VNRecognizeTextRequest` | iOS 13/18 | [doc](https://developer.apple.com/documentation/vision/recognizetextrequest) | CONFIRMED | n/a | 中文：`zh-Hans`,`zh-Hant`；中文仅可与英文配对；无语言纠错；accurate 路径中文框为行/行片段 | P0 基础 OCR |
| 结构化文档识别 | `RecognizeDocumentsRequest` → `DocumentObservation` | iOS 26 | [doc](https://developer.apple.com/documentation/vision/recognizedocumentsrequest)、[WWDC25-272](https://developer.apple.com/videos/play/wwdc2025/272/) | CONFIRMED | n/a | 26 种语言（视频称；未见逐项列表，中文**隐含**支持但 `supportedRecognitionLanguages` 需真机确认）；word 级不支持中日韩泰 | P1：票据/表格/名片 |
| 镜头污渍检测 | `DetectLensSmudgeRequest`（视频称名可能为 `DetectCameraLensSmudgeRequest`） | iOS 26 | WWDC25-272 | PARTIAL（名称待核） | n/a | 置信度 0-1 | 拍摄质量门，可选 |
| 相册增量 | `fetchPersistentChanges(since:)`、`currentChangeToken`、`PHPersistentChange.changeDetails(for:)` | iOS 16 | [doc](https://developer.apple.com/documentation/photos/phphotolibrary/fetchpersistentchanges(since:)) | CONFIRMED | n/a | token 可过期 | P1 |
| 持久变更观察者 | `PHPhotoLibraryPersistentChangesObserver.photoLibraryPersistentChangesDidUpdate` | **iOS 27** | [doc](https://developer.apple.com/documentation/photos/phphotolibrarypersistentchangesobserver) | CONFIRMED（仅签名） | n/a | 后台唤醒语义文档未写 | 真机验证 |
| 相册后台上传 | `PHAssetResourceUploadJob` + 扩展 `com.apple.photos.background-upload` | iOS 26.1 | [job](https://developer.apple.com/documentation/photos/phassetresourceuploadjob)、[options(iOS 27)](https://developer.apple.com/documentation/photos/phassetresourceuploadjoboptions) | CONFIRMED | n/a | `jobLimit` 上限；需 acknowledge/retry；`PHBackgroundResourceUploadExtension` 在 iOS 27.0 已 deprecated，官方提示 "Adopt PHBackgroundResourceUploadJobExtension instead"（CONFIRMED，复核）；新项目应直接面向 `PHBackgroundResourceUploadJobExtension` | 研究：可作"大批量历史导入"通道 |
| Visual Intelligence 集成 | `IntentValueQuery` + `SemanticContentDescriptor` + `AppEntity` + `OpenIntent` + `@UnionValue` | iOS 26 | [framework](https://developer.apple.com/documentation/visualintelligence)、[guide](https://developer.apple.com/documentation/visualintelligence/integrating-your-app-with-visual-intelligence) | CONFIRMED | n/a | 见第六节 | P2 |

## 三、LockedCameraCapture 详解（CONFIRMED，[官方指南](https://developer.apple.com/documentation/lockedcameracapture/creating-a-camera-experience-for-the-lock-screen)）

- 入口：WidgetKit control（控制中心 / 锁屏 / Action Button）。入口 Intent 遵循 `CameraCaptureIntent`，需同时加入 App、Control widget、Capture 扩展三个 target；`appContext` 最多 4KB，用于传"上次前/后摄"之类配置，App 和扩展都可读写。
- 限制（原文）：**无网络；不能读写 App Group 共享容器；扩展挂起时（上划退出或按侧键）容器目录被清空；没有使用 AVCaptureEventInteraction 的活动相机视图或未请求相机权限会很快被终止。**
- 相机权限继承自主 App；未授权时系统让用户认证解锁、打开主 App 请求权限。
- 存储：写入 `LockedCameraCaptureSession.sessionContentURL`（位于主 App 数据容器内的临时目录）或 PhotoKit。
- 交接：`session.openApplication(for:)`，传 `NSUserActivity`（类型 `NSUserActivityTypeLockedCameraCapture`）；设备未解锁时系统要求认证；失败抛 `ApplicationLaunchError`。
- 主 App 取数：`LockedCameraCaptureManager.shared.sessionContentUpdates`（`.initial/.added/.removed`），处理完 `invalidateSessionContent(at:)` 后系统删除。注意文档提示最新 session 目录可能在 App 启动后稍晚才出现 -> 必须容忍延迟、幂等处理。
- 模板默认用 `UIImagePickerController`（自带 AVCaptureEventInteraction）。自定义取景需自行接 AVCaptureEventInteraction。
- 设计影响：`sessionContentURL` 在"挂起即清空"前必须被主 App 取走。若用户拍完直接上划、未解锁，则**素材可能丢失** -> 需先实测"拍后立刻上划"是否仍可由主 App 取到（UNVERIFIED，决定可靠性指标）。可考虑同时写 PhotoKit（相册里留底，文档允许），但那会污染用户相册，且与"相册权限"耦合。
- 平台：iOS/iPadOS/Mac Catalyst 18+；未见 iOS 27 变更（页面元数据未标注新 API，PARTIAL）。

## 四、Capture & Command（拍照 + 语音指令）UX 模式

文档层没有"系统级拍照+口述"组件，需自研；模式建议：

| 形态 | 流程 | 约束 | 评价 |
|---|---|---|---|
| A 应用内相机（前台） | 打开即取景 → 快门（Camera Control/音量键，`AVCaptureEventInteraction`）→ 立即进入"按住说话"（SpeechAnalyzer 另文）→ 松手即发 | 无沙盒限制，可直发网络 | **主形态，P1** |
| B 锁屏相机 | Control/Action Button → 拍 N 张 → 点"在 ANetHi 打开"→ 解锁 → 主 App 取走并弹出指令输入（语音/文字/预设"调研这个"） | 锁屏无网、无共享容器；指令在解锁后 | P2，作为"先拍后说" |
| C 先拍后命令的批处理 | 连拍多张进入 Context 草稿箱，之后统一加一条语音指令 | 与 Command 页天然契合 | 与 A/B 配套 |
| D 视频 | 应用内用 `AVCaptureMovieFileOutput` 录像+音频；锁屏扩展也支持视频（模板 mediaTypes 含 movie） | 大文件需后台上传；锁屏视频同样要及时被取走 | P2；"录屏+口述"另见屏幕录制调研 |

要点：
- 指令与媒体用同一 Context Object 的 `assets` + `intent.instruction` 关联；拍照发生时就生成 `context_id`，指令后补，状态机 `captured -> instructed -> queued -> sent`。
- 拍摄质量门：可选 `DetectLensSmudgeRequest`、`DetectFaceCaptureQualityRequest`（来源：WWDC25-272，PARTIAL）。
- 视频：iOS 26 允许第三方录 Cinematic 视频（媒体报道，PARTIAL），与 ANet 场景无关。

## 五、VisionKit / Vision OCR 要点

- 文档扫描 `VNDocumentCameraViewController` -> `VNDocumentCameraScan.imageOfPage(at:)`；系统 UI 含自动边缘检测/透视矫正；需 `NSCameraUsageDescription`。
- 推荐流水线：扫描页图 -> `RecognizeDocumentsRequest`（iOS 26+，得到 paragraphs/tables/lists/barcodes/detectedData）-> 失败或 <iOS 26 回退 `RecognizeTextRequest`。`detectedData` 基于新 DataDetection（email/电话/地址/URL/日期/度量/货币/运单号/航班号）。
- 中文：显式设 `recognitionLanguages = ["zh-Hans","zh-Hant","en-US"]`（Apple：中文可与英文配对，其他语言不行 -> 日文/韩文需另起请求）。注意 `usesLanguageCorrection` 对中文无效，OCR 后纠错需交给 LLM/agent 端。
- `DataScannerViewController` 适合"扫二维码/运单号/序列号直接成任务"，要求 A12+，可用性随相机权限变化。
- **UNVERIFIED**：`RecognizeDocumentsRequest.supportedRecognitionLanguages` 是否含中文（视频仅间接暗示）；识别速度/内存；在 App Extension（内存上限）内能否运行。

## 六、PhotoKit 增量同步

流程（CONFIRMED API，使用语义为文档+惯例）：
1. 首次：`currentChangeToken` 存盘（`NSSecureCoding`）；历史导入另走 `PHAsset.fetchAssets`（按 creationDate / 截图 subtype `PHAssetMediaSubtype.photoScreenshot`）。
2. 增量：`fetchPersistentChanges(since:)` -> 遍历 `PHPersistentChange.changeDetails(for: .asset)` 得 insert/update/delete 的 localIdentifier -> `PHAsset.fetchAssets(withLocalIdentifiers:)`。
3. 错误 `persistentChangeTokenExpired`：退回全量对账（本地哈希/ID 集合比对）。
4. 触发：前台启动、`BGAppRefreshTask`/`BGProcessingTask`（另文）、iOS 27 的 `PHPhotoLibraryPersistentChangesObserver`（行为待验）。
5. 取原图：`PHAssetResource` + `PHAssetResourceManager.requestData`，设 `isNetworkAccessAllowed = true` 触发 iCloud 原图下载（文档未在本次抓取中核对，属 PhotoKit 既有行为，PARTIAL）；后台下载需用户在 iCloud 优化存储下容忍延迟。
6. 权限：`requestAuthorization(for: .readWrite)`；**Limited Library**下只能看到用户选定的资产，`presentLimitedLibraryPicker` 可重选（CONFIRMED 于 PHPhotoLibrary 页）；变更历史在 limited 模式下是否只覆盖已授权资产：UNVERIFIED。建议：截图自动归档类需求要引导用户给 Full Access，并在 limited 时降级为"手动选取"（PHPicker，免权限）。
7. 大批量：iOS 26.1 起的 `PHAssetResourceUploadJob` 可让系统在后台替你下载并上传到 `URLRequest` 目的地（`creationRequestForJob(destination:resource:)` / `creationRequestForDownloadJob`），有 `jobLimit`，须 `acknowledge()`；iOS 27 提供 `PHAssetResourceUploadJobOptions.preventsExpensiveNetworkAccess`。**用于 ANet 需要一个 HTTP(S) 上传端点（网关/relay），无法直连 P2P**，是否值得取决于 ANet 网关设计（开放问题）。

## 七、Visual Intelligence 第三方集成（CONFIRMED）

官方指南 [integrating-your-app-with-visual-intelligence](https://developer.apple.com/documentation/visualintelligence/integrating-your-app-with-visual-intelligence)：
- 机制：用户用相机按钮/截图选区做视觉搜索，系统把捕获信息转给你实现的 App Intents 查询，你返回 `AppEntity`，Visual Intelligence 在搜索结果视图展示，点击后打开你的 App。
- 代码骨架：`struct Q: IntentValueQuery { func values(for input: SemanticContentDescriptor) async throws -> [VisualSearchResult] }`；`SemanticContentDescriptor` 提供 `labels`（高层英文 `en_US` 标签，不翻译、无同义词）和 `pixelBuffer`；用 `DisplayRepresentation`（标题/副标题/图片）展示；`OpenIntent` 处理点击；`@UnionValue` 返回多实体类型；**一个 App 只能有一个接收 SemanticContentDescriptor 的 IntentValueQuery**；结果过多时返回前 ~100 并通过 `@AppIntent(schema: .visualIntelligence.semanticContentSearch)`（"More results"）跳 App 内搜索。要求快速返回。
- iOS 27 / WWDC26 session 297（[页面](https://developer.apple.com/videos/play/wwdc2026/297)）：扩展到 iPadOS/macOS（Mac 上 pixelBuffer 可能很大，需缩放）；视觉智能可"加联系人/保存多个日历事件/记录医疗设备读数"，结果落入系统库（EventKit/Contacts/HealthKit），App 通过 `.EKEventStoreChanged`/`CNContactStore`/`HKHealthStore` 读取；示例用 `GenerateImageFeaturePrintRequest` 做图像匹配。Camera App 内 Siri 模式（[媒体](https://mezha.net/eng/?p=2579250)，PARTIAL，未见 Apple 一手页）。
- **不能做**：不能让 ANet 出现在"把这张图发给…"的动作列表；没有文档说明可注册为通用 handler；用户必须已安装 App，且你的内容要能与图像匹配（`IndexedEntity` 等）。
- 对 ANetHi：可把"已采集 Context 的缩略图 + OCR/摘要"建索引成 `AppEntity`，用 `GenerateImageFeaturePrintRequest` 以向量相似度回答"我拍的这个东西以前记过吗"。需要本地 feature print 索引 + 用户隐私授权，属 Recall 增值，P2。
- 复核：apple.com/ios/feature-availability 中，Visual Intelligence 相关 Apple Intelligence 功能列出 Chinese (Simplified) 但注明 "not available in China mainland"，中国大陆不在列（CONFIRMED）；第三方 App Intents 集成路径在大陆是否可用 UNVERIFIED，应假定不可用；第三方结果的排序/展示位置；审核要求。

## 八、建议与落地顺序

1. **P1 应用内 Capture 页**：AVFoundation 相机 + `AVCaptureEventInteraction`（Camera Control/音量键），拍后立刻"按住说话/文字"；同一 Context Object，离线队列。
2. **P1 扫描**：`VNDocumentCameraViewController` + `RecognizeDocumentsRequest`（iOS 26+）/`RecognizeTextRequest` 回退；OCR 文本入库，原图加密保存。
3. **P1 PhotoKit**：Full Access 下 persistent change + 截图 subtype 过滤 + 哈希去重；Limited 降级到 PHPicker；iOS 27 评估 persistent observer 与后台上传扩展。
4. **P2 LockedCameraCapture**：Control + 扩展只拍照写 `sessionContentURL`，"在 ANetHi 打开"交接，主 App 收 `sessionContentUpdates`；先做 spike 验证丢失率。
5. **P2 Visual Intelligence 检索**：Recall 用；不要作为采集入口。
6. 目标系统：iOS 26 为底线（`RecognizeDocumentsRequest`、Photos 上传作业），iOS 27 特性用 `#available` 增强。

## 待验证/开放问题

1. 锁屏 Capture 扩展中麦克风/语音是否可用（可否"拍照+口述"一气呵成）？`UNVERIFIED`，真机测。
2. 拍完不解锁直接上划/按侧键，`sessionContentURL` 内容是否可被主 App 随后取走？官方称"挂起即擦除容器"，需测实际丢失率；是否应同时写 PhotoKit。
3. 锁屏扩展内存/时间上限、可否运行 Vision/OCR（预期不行或受限）。
4. `RecognizeDocumentsRequest.supportedRecognitionLanguages` 是否含 zh-Hans/zh-Hant；中文票据/表格识别质量；与 `RecognizeTextRequest` 的 A/B 对比。
5. `DetectLensSmudgeRequest` 的准确类型名。
6. Limited Library 下 persistent change history 的覆盖范围；`PHPhotoLibraryPersistentChangesObserver`（iOS 27）是否能在后台/被杀后唤醒 App；是否替代 BGTask。
7. Photos 后台上传扩展（`com.apple.photos.background-upload`）：`PHBackgroundResourceUploadExtension` 标注 26.1–27.0，iOS 27 的新形态是什么？对 `URLRequest` 目的地的认证/协议限制；能否对接 ANet 网关。
8. Visual Intelligence：中国区/中文可用性；`SemanticContentDescriptor` 在 iOS 27 的额外属性；Siri-in-Camera 对第三方的开放程度（仅有媒体报道）。
9. Camera Control：第三方"启动 App"的具体 opt-in 机制（`AVCaptureControl` 子类如 `AVCaptureSystemZoomSlider`/`AVCaptureIndexPicker` 已确认存在于文档，iOS 18+；Settings 中把按钮指向第三方 App 的细节仅媒体报道），以及 iPhone 17 / iOS 26 的新行为。
10. Linux 无法调试：以上所有"行为"项都需要 Mac + 真机（锁屏扩展、相机、Camera Control 均不能在模拟器完整验证）。

## 复核记录（verify pass）

复核日期 2026-12-01，独立重取 Apple 文档 JSON 端点与 apple.com 可用性页。

| 原结论 | 裁定 | 更正 | 来源 |
|---|---|---|---|
| LockedCameraCapture 无网络/无 App Group/挂起清空/无 AVCaptureEventInteraction 即被终止 | 维持 CONFIRMED | 原文逐条吻合；页面确实未提麦克风限制，故麦克风可用性仍 UNVERIFIED（不能据此推断可用） | developer.apple.com/documentation/lockedcameracapture/creating-a-camera-experience-for-the-lock-screen |
| `RecognizeDocumentsRequest` iOS/macOS 26+ | 维持 CONFIRMED | 页面只给 `supportedRecognitionLanguages: [Locale.Language]`，不列语言；中文支持仍须运行时/真机确认。结构表述为 words/lines/paragraphs + tables + lists，barcode/detectedData 以 WWDC25-272 为准 | developer.apple.com/documentation/vision/recognizedocumentsrequest |
| `PHPhotoLibraryPersistentChangesObserver` CONFIRMED | 降级为 PARTIAL | iOS 27.0+ 属实，但仅有协议与单个必需方法，无任何后台唤醒语义，勿当作替代 BGTask 的依据 | developer.apple.com/documentation/photos/phphotolibrarypersistentchangesobserver |
| `PHBackgroundResourceUploadExtension` 为上传扩展入口 | 修正 | iOS 27.0 已 deprecated，改用 `PHBackgroundResourceUploadJobExtension`；`PHAssetResourceUploadJob.resource` 亦 deprecated；`PHAssetResourceUploadJob` 本身 iOS 26.1+（Mac Catalyst/macOS 27+） | .../phbackgroundresourceuploadextension , .../phassetresourceuploadjob |
| Visual Intelligence 中国可用性 UNVERIFIED | 补充 | Apple 功能可用性页：简体中文列出但注明大陆不可用；大陆不在支持地区 | apple.com/ios/feature-availability |
| Siri-in-Camera / iOS 27 扩展 | 维持 PARTIAL | 未能找到一手来源，保持 PARTIAL，勿作规划依据 | - |

漏掉的议题（补充）：
1. 大陆用户：Visual Intelligence / Apple Intelligence 相关功能不可用，ANetHi 不应依赖其为核心路径；Recall 入口优先级进一步下调。
2. Photos 上传作业绑定 HTTP(S) URLRequest 目的地，且 `jobLimit`、acknowledge/retry 机制要求主 App 管理作业生命周期；新项目直接按 iOS 27 的 JobExtension 设计，iOS 26.x 需条件回退。
3. 其余未复核项（Camera Control 细节、DetectLensSmudgeRequest 名称、WWDC26-297 内容）保持原状态，未获新一手证据。
