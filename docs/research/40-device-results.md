# 真机实测记录

测试机：iPhone 13 Pro Max（iPhone14,3，A15，无 Action Button），iOS 27.0.1，国行。
开发机：MacBook M5 Pro，macOS 27.2.1，Xcode 27.2。
复现：`scripts/mac.sh selftest`、`scripts/mac.sh bench`。

## 2026-12-01 自检（`--selftest`，11/11 通过）

| 项 | 结果 | 耗时 | 说明 |
|---|---|---|---|
| Vault（SQLite FTS5 trigram） | 通过 | 2ms | 中文 4 字检索命中 |
| App Group spool | 通过 | 1ms | 容器可用，写入→收件→删除 |
| DeepSeek 意图识别 | 通过 | 1967ms | execute，置信 0.97 |
| DeepSeek Ask Memory | 通过 | 833ms | 带引用 [1]；手机号脱敏外发、本地复敏 |
| SpeechTranscriber zh-CN | 通过 | 89ms | **国行设备已内置 zh_CN 模型**（installed 列表含 zh_CN、zh_TW），无需下载 |
| 中文转写（8 秒合成语音） | 通过 | 618ms | 原文"…抢占式推理的 KV Cache 共享方案…让办公室的 Agent 把代码拉下来…"；结果"抢战士推理的 KVcash…egent 把代马拉下来"。**中文主体正确，中英混杂的技术词错误多** |
| Vision OCR（中英截图） | 通过 | 682ms | 中英文都识别 |
| 相册权限 | 未决定 | — | 自检不弹窗 |
| Live Activity | 可用 | — | |
| ScreenCaptureKit `isAvailable` | true | — | iOS 27 真机可用 |

### 结论与动作
- 端侧中文转写可用且快（约 13 倍实时），离线可用，国行设备不依赖下载。**技术名词需要纠错**：两条路一起走：(1) SpeechAnalyzer 的上下文词表（AnalysisContext contextual strings，用用户记忆里的高频专有名词：KV Cache、AutoDL、Agent、kLLM…）；(2) 转写后用模型做一次"仅纠正专有名词"的轻量后处理（脱敏后发送）。
- 合成语音（macOS `say`）偏理想，真人录音（噪声、口音、会议）还要测。

## 隐私模型（privacy-codec → Core ML）

| 项 | 结果 |
|---|---|
| Swift 分词器 vs HuggingFace | 112 篇文档（约 42 万字符）token id 100% 一致；偏移仅组合字符 1 处差异 |
| Swift 端到端 F1（benchmark v0.2，47 篇，pruned_int8） | 0.7121（Python 0.7115） |
| Mac M5 Pro 端到端 | 47 篇 9.8 秒（GPU，debug 构建） |
| iPhone 13 Pro Max 延迟/内存 | 见下表（`--bench`） |

### iPhone 13 Pro Max（A15）Core ML 基准，2026-12-01

| 变体 | 单元 | 首次加载 | 缓存后加载 | 512 token 窗口 | 128 token | 进程内存 |
|---|---|---|---|---|---|---|
| **pruned_int8（329MB）** | **ANE** | **20.5s** | **0.8s** | **70–73ms** | **11–13ms** | **43–46MB** |
| pruned_int8 | GPU | 0.9s | 0.85s | 446–477ms | 140–162ms | 49–101MB |
| pruned_int8 | CPU | 1.0s | 0.03s | 472–554ms | 128–135ms | 52–56MB |
| pruned_int4b32（185MB） | ANE | 92s | 88s | 4357ms | 254ms | 1.5GB（退化） |
| pruned_int4b32 | GPU | 0.8s | 0.4s | 283ms | 93ms | 633–677MB |
| pruned_int4b32 | CPU | 1.1s | 0.03s | 482–501ms | 127–133ms | 45–225MB |

**结论**：选 `pruned_int8` + `.cpuAndNeuralEngine`。一条记忆（几百字）约 10–20ms，一篇 3000 token 的长文档约 0.5s，完全满足"每次外发前跑一遍"。int4 块量化在 ANE 上不受支持（退化且吃 1.5GB），放弃。**无需蒸馏**（docs/design/ANetHi-privacy.md 的 M7 降级为可选）。
**2026-12-02 追加：ANE 编译不稳定。** 同一台机器、同一个 int8 模型，多次启动中有的约 18–48 秒编译成功（之后 11–14ms/128 token），有的约 88–95 秒后"成功"但实际退化到慢路径（4.9s/512、270ms/128、占 1.5GB）。GPU 每次都稳定（加载约 1.2s，105ms/128、400ms/512）。
另一个坑：ANE 输出的 MLMultiArray 是 Float16 且带对齐填充，**不能用线性下标读**（会读错位，脱敏区间整体错乱），必须按 strides 读底层内存（FinanceModelDetector.rows）。

**落地策略（PrivacyEngine）**：先用 GPU（启动后约 0.8 秒可用），后台再试 ANE；实测单窗 ≤60ms 才切换并释放 GPU 那份，否则立即丢弃；连续 2 次失败不再尝试。真机自检：GPU 0.56s 就绪 → ANE 47.7s 编译成功、14ms/窗 → 自动切换。

（以下为原记录）首次加载 20 秒是 ANE 编译，系统会缓存：安装/更新模型后在后台（充电或空闲时）预热一次；未预热完成前，外发只走规则层并在 Privacy Inspector 标注"模型未就绪"。
