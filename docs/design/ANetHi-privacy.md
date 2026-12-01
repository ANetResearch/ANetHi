# ANet Hi · PrivacyKit 设计（鉴敏 → 脱敏 → 复敏）

状态：v0.1 草案（2026-12-01）。输入：`docs/research/60-privacy-codec.md`、`61-privacy-codec-on-device.md`、现有 `Packages/HiKit/Sources/HiCore/Privacy.swift`、`docs/design/ANetHi-agent-core.md` §3.1/§3.3（P0/P1/P2）。

## 0. 决策摘要

| 项 | 决定 |
|---|---|
| 产品前提（已由用户确认） | 脱敏后文本可发 DeepSeek 及用户自配的 OpenAI/Anthropic 兼容 endpoint；金融/健康/身份类脱敏后也可外发，**设置里默认开，可关**；关闭时含该类命中的片段整条不发 |
| 管线 | 正则+校验位 → 金融模型(Core ML) → 通用 PII 层 → 合并 → 占位符分配 → 外发前复检 |
| 模型 | 金融 XLM-R-large 裁词表 + int8（329MB，`61` 结论 §1-2）；不进主包，ODR/首次下载 |
| 通用 PII 层 | v1 用规则 + 中文姓名/地址启发式；OPF 暂不上端（见 §1.4）；v2 看蒸馏/自训 |
| 占位符 | 保持 `⟦KIND_n⟧`，typed、全会话稳定；流式复敏用"未闭合 `⟦` 缓冲" |
| 运行位置 | 仅主 App；懒加载；后台预热；内存告警即卸载；Extension 只做正则层 |
| 兜底 | 模型召回约 0.70（`61` §7.6），是"补充层"，不是唯一防线；保留"整条不发送" |

## 1. 分层管线

```
text ─► L0 规则+校验位 ─┐
     ─► L1 金融模型(CoreML) ─┼─► 合并(优先级仲裁) ─► 占位符分配(会话级) ─► 外发复检 ─► LLM
     ─► L2 通用PII层 ────────┘                                                  │
                                                                 复敏(流式) ◄────┘
```

三层并行产出 `[Span]`，由 `SpanMerger` 统一仲裁；L1 最贵，仅当文本长度/类别需要时运行（§3.4）。

### 1.1 L0 规则 + 校验位（毫秒级，所有进程可用）
- 沿用 `Privacy.swift:29-37` 的模式：apiKey、email、idCard、bankCard、phone、ipv4、money。
- 新增校验以降低误报/漏报：
  - 银行卡：Luhn（现在 `Privacy.swift:33` 只匹配 16-19 位数字，会把任意长数字当卡号）。
  - 身份证：GB 11643 加权校验位（`Privacy.swift:32` 只看 17 位 + 末位 X），并校验出生日期、行政区码前两位。
  - 手机号：`Privacy.swift:34` 保留；补座机、`+` 国际号码。
  - 新增：IBAN(mod 97)、护照号、统一社会信用代码(18 位校验)、URL 内 token 查询参数、JWT、PEM 头、`Bearer …`、助记词(12/24 个 BIP39 词)。
  - 金额：`Privacy.swift:36` 保留；补"三百万""4.8w""RMB 480,000"。金额同时也是金融模型的 `fin_transaction_amount`，两者取并集。
- 校验失败的候选不丢弃：降级为"弱命中"，仅在上下文含关键词（"卡号""身份证""账号"）时升级为命中。

### 1.2 L1 金融模型（Core ML）
- 模型：`ckpt-xlmr-s12`，`pruned_128-256-512_int8.mlpackage`，329MB，Mac 上 F1 0.7115（fp32 0.7157），ANE 43ms/512 窗口（`61` 结论 §1、§3 表）。备选 int4b32（186MB，仅 GPU/CPU，ANE 退回 CPU 544ms）。
- 标签：15 类 `fin_*` + O（`60` §2.1）。阈值：`P(O)<0.5` 命中，类别取其余 15 类 argmax（`61` §5.2；`training/train.py:81-106`、`spans.py:11-42`）。
- 输入：自写最小 Unigram 分词器（约 300 行，`61` §5.1），输出 ids + scalar 偏移；`old2new` 映射到裁剪词表；窗口 512/stride 128（HF `stride` 是重叠 token 数，`60` §3），形状取 128/256/512 三档以省算力。
- 偏移：HF 偏移是 Unicode 码点；Swift 统一在内部用 `Range<String.UnicodeScalarView.Index>`，只在对外 `Span` 上提供 UTF-16 `NSRange` 转换。
- 窗口重叠概率取平均再判定；`spans_from`（纯 numpy，约 40 行）直接移植，含"补单个空格、按换行切分、类别多数票"。
- 弱点已知：医疗问诊 F1 24.1%、邮件页脚 14.9%（`60` §7），中文训练只占约 13%，短消息/聊天未验证。**因此 L1 召回缺口必须由 L0/L2 与"整条不发送"开关兜底。**

### 1.3 类别映射：模型 15 类 → Kind
统一 `Kind`（扩展现有 `Redactor.Kind`，`Privacy.swift:12-13`）：

| 模型类别 | Kind（占位符前缀） | 类别族 |
|---|---|---|
| fin_payment_account | `ACCT` | finance |
| fin_auth_secret | `SECRET` | credential |
| fin_transaction_amount / fin_balance_asset / fin_income_payroll / fin_investment_position / fin_tax_detail 的数值 | `AMOUNT`（金额数值）| finance |
| fin_transaction_date | `DATE` | finance |
| fin_transaction_ref / fin_tax_detail 个案号 | `REF` | finance |
| fin_counterparty | `ORG` | finance |
| fin_credit_risk / fin_product_terms / fin_insurance_claim / fin_kyc_profile / fin_transaction_context | `FIN`（语义描述类，保留类型 `FINTEXT`）| finance |

占位符保持 typed 以便 LLM 理解（"⟦AMOUNT_1⟧ 比 ⟦AMOUNT_2⟧ 高"），但不要无限细分（细分越多，占位符越难被 LLM 正确复用）。

### 1.4 L2 通用 PII 层：端上用什么
- **OPF（OpenAI Privacy Filter，Apache 2.0）**：8 类 PII，BIOES+Viterbi，主要面向英文，参数量与中文能力仓库未记载，我们没有下载权重（`60` §4）。金融模型自身的 PII 召回只有 31%，所以 L2 不可省（`60` §7）。
- **结论：v1 不依赖 OPF 上端。**理由：(1) 参数量/架构未核实，转换可行性未知；(2) 中文能力未知，而 ANet Hi 主要是中文输入；(3) Mac CPU 整篇运行 62 份文档 57.7 秒，对手机偏重。
- **v1 L2 = 规则 + 轻量启发式**：
  - 中文人名：称谓/关系词触发（"张总""王老师""找李四"）+ 常见百家姓前缀 + 2-3 字限制；用户通讯录姓名（本机授权后读取）作精确词典匹配，这是召回最高的来源。
  - 地址：省市区/路/号/室 模式。
  - Vault 中已出现的联系人/公司名词典（本机建立，增量更新）。
  - 日期（出生日期）：仅在"生日/出生"上下文触发，避免与交易日期混淆。
- **v2**：评估两条路 —— (a) 在 Mac 上试转 OPF（先由 Mac 实验确认参数量、算子可转换性、中文测试集上的 F1）；(b) 用 `training/synthesize.py`（`60` §9）生成中文 PII 数据，蒸馏一个 xlm-roberta-base 级多任务模型（金融 15 类 + PII 8 类共头），一次推理产出两类。(b) 更可控，需要 GPU（dmax 的 A40 目前被占，`61` §6）。
- 许可：负责人 2026-12-02 确定 ANetHi 与 privacy-codec 均为**自有闭源**（专有许可）。仍需复核的只剩第三方部分：XLM-R 底座（MIT，署名即可）、OPF、训练数据（gpt-5.5 合成）的商用条款；Piiranha（CC BY-NC-ND）禁用。

### 1.5 Span 合并
规则（按顺序）：
1. 同范围同 Kind → 去重，取 `max(confidence)`，记录 `sources`（regex/model/lexicon）。
2. 重叠且不同 Kind → 优先级：`credential > identity(ID/PASSPORT) > ACCT > PHONE/EMAIL > AMOUNT > 其余 fin_*`；`60` §4 指出完整系统是并集、无类别仲裁，我们补上这条。
3. 重叠同族 → 取并集范围（最左起点，最右终点），Kind 取优先级高者。
4. 包含关系 → 外层大范围优先，除非内层是 credential（内层单独打码，保持外层可读）。
5. 相邻同 Kind 且间隔 ≤1 空白 → 合并（对应 `spans.py` 补空格）。
6. 候选在 `⟦…⟧` 内的丢弃（现有 `Privacy.swift:54` 的 hasPrefix 检查改为范围检查，避免对已有占位符二次脱敏）。

### 1.6 占位符分配（会话一致）
- 同一规范化原文 ⇒ 同一占位符；规范化 = NFKC + 去首尾空白 + 数字内部分隔符归一（`13812345678` 与 `138 1234 5678`）。现有 `Privacy.swift:47,56` 以原始字符串为键，上述变体会被分配为不同占位符；改用 canonical key，但 mapping 保留首次出现的原文形态。
- 计数器按 `(session, Kind)`，不是按调用。**同一会话多轮对话必须共用 `RedactionSession`**，否则第二轮的 `⟦PHONE_1⟧` 指向另一个号码，LLM 的历史上下文会错乱（现 `HiBrain` 每次调用新建，见 `HiBrain.swift:46,92`）。
- 一次 Ask 里多条记忆片段共享同一 session，因此"同一个人在不同片段里"得到同一占位符。
- 持久化：session 映射表只在内存；需要跨会话回看的（Inspector 历史）写入加密 SQLite 表，数据保护等级 `completeUnlessOpen`，保留期默认 30 天、可清除。

### 1.7 外发复检（Outbound Gate）
发出前对**最终请求体**（system + 全部 messages + tool 结果）再跑一遍 L0（廉价）：
- 命中任何原文未被占位的 L0 高危类别（卡号、身份证、密钥）⇒ 阻断并报告 `OutboundViolation`；不静默放行。
- 校验"请求体里没有 mapping 中任何 original 的子串"（Aho-Corasick）；命中即阻断。这能抓到分词/拼接/截断引入的泄漏。
- 请求体日志只记占位后的文本哈希，不记原文。

## 2. 占位符格式与 LLM 输出可用性

### 2.1 格式
- `⟦KIND_n⟧`，KIND 取 §1.3 表，n 从 1 起，按 session 内同 Kind 递增。`⟦`/`⟧`（U+27E6/27E7）在中英文文本里极少自然出现，分词稳定。
- 系统提示固定追加一段"占位符协议"（现 `askPrompt` 只有一句，`HiBrain.swift:75`）：占位符是不透明的变量，原样复制；不要改写、翻译、拆分、加空格、改数字；不要对占位符所代表的值做推测或计算；需要引用时直接写占位符。
- 不使用 surrogate 假值（`60` §5 里的金额缩放、日期平移）作为默认：对 LLM 更自然，但会让"看似真实的假数据"混入回答，复敏时无法区分。仅在 v2 为"需要数值推理"的任务评估。

### 2.2 需要对隐藏值计算时
"总共花了多少"类问题，占位符无法计算。策略：
1. 默认：LLM 只写表达式 `⟦AMOUNT_1⟧ + ⟦AMOUNT_2⟧`，复敏时按原值在手机上求和（只对 `AMOUNT` 类、单一币种、简单四则）。需要在系统提示里约定写法。
2. 参考 `60` §5 的"远端 LLM 出程序、本机沙箱执行"方案，作为 v2 研究，不在 v1 做（该代码未入库，无效果数据）。

### 2.3 模型输出变形的容错
复敏器按优先级匹配：
1. 精确 `⟦KIND_n⟧`。
2. 宽松匹配：`[KIND_n]`、`⟦ KIND_n ⟧`、`⟦KIND n⟧`、全角/大小写差异（LLM 常见变形）。
3. 未知占位符（mapping 里没有）→ 原样保留并在 Inspector 里标红，不猜测。
4. 占位符被改写成近似值（LLM 编造了数字）无法检测；Inspector 的"对账"视图提示"回答中出现了未在输入中出现的金额/号码"（对 L0 模式扫描输出，不在 mapping 里则标记）。

### 2.4 流式复敏（delta 边界）
现状：`HiBrain.ask` 每次累加 `acc` 并整段 `rehydrate(acc)`（`HiBrain.swift:96-100`）：O(n²)，且 `⟦PHO` 这类半截占位符会闪现给用户。
设计：`StreamRehydrator`（Swift `struct`，值语义，每个流一个实例）：
- 状态：`pending: String`（尚未确定可输出的尾部）。
- `feed(delta) -> String`：`buf = pending + delta`；找最后一个未闭合的 `⟦`（或在宽松模式下 `[`）：
  - 若其后无 `⟧` 且距末尾 ≤ 24 个字符（最长占位符 + 余量）→ 把从 `⟦` 起的尾部留在 `pending`，其余替换后输出；
  - 超过 24 字符仍未闭合 → 判为普通文本，全部输出。
- `finish() -> String`：冲出 `pending`（原样，不猜测）。
- 若尾部是 `⟦` 的前缀碎片（如分词把 `⟦` 拆成字节碎片，Swift `String` 在 delta 层已是完整 scalar，不需字节级处理；但 SSE 的 JSON delta 可能在占位符中间断开，这是主要场景）。
- 输出给 UI 的是**增量**，不是累计字符串；`HiBrain.ask` 的接口从 `AsyncThrowingStream<String>`（累计）改为增量，并保留一个 `accumulated` 适配层，UI 端少改动。
- 另外 `Result.rehydrate` 的 `reduce + replacingOccurrences`（`Privacy.swift:24`）按 mapping 顺序替换：若原文本身含有 `⟦…⟧` 字样会被二次替换；改为单次扫描替换。

测试用例：占位符被切成 `["⟦PHO","NE_1⟧"]`、`["⟦","PHONE_1","⟧"]`、`["…⟦PHONE_1⟧⟦PHONE_2⟧"]`、孤立 `⟦` 无闭合、中文标点紧邻。

## 3. 运行位置与内存

### 3.1 进程边界
- **只在主 App 进程运行模型。** Share Extension / 键盘 / Widget / Action Extension 内存上限很低（Share Extension 通常仅数十 MB），**永远不加载 Core ML 模型**。扩展只做：L0 规则 + 写入 spool（`Ingestor`，见 `HiCoreTests.swift:30-36`），原文留在本机 spool，后续由主 App 脱敏与外发。扩展里绝不外发。
- `PrivacyKit` 拆两个 target：`PrivacyCore`（规则、合并、占位符、复敏，无 CoreML 依赖，扩展可链接）和 `PrivacyModel`（Tokenizer、CoreML 推理，仅主 App 链接）。

### 3.2 加载与预热
- 懒加载：第一次需要 L1 时才 `MLModel.load`；之前走 L0+L2，不阻塞输入。
- 后台预热：App 进入前台后空闲（`.utility` QoS）预加载并跑一次 128 形状 dummy 推理，触发 ANE 编译并缓存编译结果（A15 首次加载/编译估计 2-10 秒，`61` §4）。
- 首次使用前模型不在设备：L1 不可用 → 退化为 L0+L2，并在 UI 中显示"增强脱敏未就绪"；**不能因模型缺失而降低外发门槛**——敏感类别开关关闭时本就整条不发；开启时，没有 L1 则金融类召回下降，Inspector 提示用户。是否允许在 L1 不可用时外发由用户设置 `requireModelForSend`（默认关，避免首次不可用）。
- 模型分发：On-Demand Resources 或首次使用下载（`61` 结论 §4），校验 SHA-256，存 `Application Support/PrivacyKit/models/<version>/`，排除 iCloud 备份。

### 3.3 内存预算（iPhone 13 Pro Max，6GB）
- int8 权重 329MB + 激活，估计峰值 500-700MB（`61` §4，未实测）。目标：**模型常驻 ≤ 400MB，峰值 ≤ 700MB**，真机用 Instruments 校准后写入测试门槛。
- 监听 `UIApplication.didReceiveMemoryWarningNotification` 与进入后台：卸载模型（置 nil），下次用时重新加载。长时间无使用（默认 5 分钟）自动卸载。
- 串行推理：同一时刻只允许一个推理任务（actor 隔离的 `ModelRunner`）；长文档按窗口流式处理，不一次分配全部 `MLMultiArray`。
- 窗口与形状：消息 < 128 token 用 128 形状；≤256 用 256；其余 512。长文档 3000 token 约 8 个窗口，估计 1.5-3 秒（真机待测）。
- 计算单元：默认 `.cpuAndNeuralEngine`；A15 的 ANE 对 int8 的实际表现未知，真机基准决定默认（§6）。int4b32 只允许走 GPU。热状态 `.serious` 以上降级为"只 L0+L2"并提示。

### 3.4 何时跑 L1
- 实时短输入（Hi 输入框，< 300 token）：同步，期望 20-100ms 量级（估计）。
- 记忆片段批量外发（Ask 的 8 条 × 1200 字符）：并发受限，结果按 `(memoryID, contentHash, modelVersion)` 缓存到 Vault 的 `redaction_cache` 表，**缓存的是 Span 与 Kind，不是原文**；内容变化或模型升级时失效。这样同一条记忆反复被检索不会反复推理。
- 采集入库时（Ingestor 之后）可由主 App 后台预先打标，让 Ask 时延只剩占位符分配。

## 4. 类别 → P0/P1/P2 与用户开关

### 4.1 P 层定义回顾
P0 原文、P1 脱敏后片段、P2 摘要/元数据（`ANetHi-agent-core.md` §3.1）。P0 永不自动放行（§3.3、§3.6）。

### 4.2 类别族

| 类别族 | 含 Kind | 说明 |
|---|---|---|
| `credential` | KEY, SECRET（CVV/PIN/动态码/恢复码/助记词）| 无论开关如何，**永不外发，哪怕脱敏**；命中则占位后仍可发送上下文，但该值不可被还原请求（见 4.4） |
| `identity` | ID, PASSPORT, NAME, ADDRESS, DOB | 受开关控制 |
| `finance` | ACCT, CARD, AMOUNT, DATE(交易), REF, ORG(交易对手), FIN | 受开关控制 |
| `health` | （v1 无模型类别，用词典+规则兜底；`60` §7 指出无 health/identity 类别）| 受开关控制；v1 召回很低，须在 UI 中明示 |
| `contact` | PHONE, EMAIL, IP | 脱敏后总是可发（低敏）|

注意：`60` §10 建议 `auth_secret`、`payment_account`、`kyc` 归 P0。与产品决定的差异处理：
- 产品决定"敏感类脱敏后可发，默认开"，这指的是**P1 脱敏文本**。
- 因此：这些类别的**原值**始终是 P0（永不外发、永不进 P1 之外的形态）；它们的**脱敏占位文本**属于 P1，由开关控制。`credential` 族更严：占位文本中也不保留其周边语义描述之外的任何结构信息（如卡号后四位）。

### 4.3 映射表（谁在什么档位能走）

| 数据 | P0 原值外发 | P1 脱敏外发 | P2 摘要/元数据 |
|---|---|---|---|
| contact | 否 | 是 | 是 |
| finance / identity / health | 否 | **默认是，可关**（开关 `sendRedactedSensitive`） | 是（系统摘要自身要经 L0-L2，摘要里的数值也算命中）|
| credential | 否 | 否（含命中的片段整条丢弃该值；周边文本可发）| 否 |

### 4.4 开关语义（`SensitivePolicy`）
- 全局开关 `sendRedactedSensitive: Bool = true`（对应现有 `HiBrain.allowSensitive`，`HiBrain.swift:29`；现 `Kind.isSensitiveCategory` 写死 4 类，`Privacy.swift:16`，改为按类别族查表）。
- 分类细开关（高级）：finance / identity / health 各一个，默认继承全局。
- 关闭时的行为（保留现有语义，`HiBrain.swift:86-89`）：含该类命中的**整条片段不外发**，换成一行"含敏感信息，按用户设置未发送内容"，并在回答里明示被省略的条数。不做"只省略命中字段后继续发"，因为模型召回约 70%，漏掉的 30% 会随残余文本泄漏——整条不发是唯一不依赖召回的保证。
- 开关打开时的提示：首次开启（默认值也要首次提示一次）说明"金融类脱敏召回约 70%"，并链接 Inspector。
- T3 自动放行范围上限 ≤ P1 且永不 P0（`ANetHi-agent-core.md` §3.2），与此一致；`credential` 在任何档位都不可放行。

### 4.5 Grant 与隐私层的连接
`context.share` 的 Grant 里 `maxTier` 取 P1 时，PrivacyKit 的 `RedactionSession` 作为**唯一的 P0→P1 转换器**；任何绕过它的路径（工具调用结果、附件 OCR 文本、URL 抓取内容）都要走同一个 `Outbound Gate`（§1.7）。

## 5. Privacy Inspector UI 所需数据

三栏对照：原始 → 脱敏外发 → 复敏结果，可按一次"外发事件"（`OutboundEvent`）查看。

数据需求（`InspectorRecord`，本机加密存储）：

| 字段 | 用途 |
|---|---|
| `id`, `timestamp`, `endpoint`（DeepSeek/自配，仅域名）, `model`, `purpose`（intent/ask/…）| 事件头 |
| `sessionID`, `memoryIDs` | 关联记忆 |
| `original: String` | 左栏（默认折叠，Face ID 后展开；保留期短）|
| `redacted: String` | 中栏 = 实际外发的内容（以外发复检通过后的最终请求体为准，不是重新生成的）|
| `rehydrated: String` | 右栏 |
| `spans: [Span]`（range, kind, family, confidence, sources, detectorVersion）| 高亮 + 点击看"谁命中的、为什么"|
| `mapping: [placeholder: original-ref]` | 占位符悬浮/点击显示原值；mapping 只存引用与加密值 |
| `dropped: [{memoryID, reason}]` | "因敏感开关整条未发送"的片段 |
| `outputAnomalies` | 回答中未知占位符、输出里新出现的金额/号码 |
| `modelState`: L1 是否可用、版本、窗口数、耗时 | 解释召回缺口 |
| `userActions`: 手动标记/取消标记 | 反馈（见下）|

交互：
- 用户可在原文里**手动加遮盖**（选中文字 → 加到本会话/永久词典）和**取消误报**（加入白名单，仅对该词）。这是 L2 词典与评估集的数据来源，只存本机；是否导出作为数据集需要单独授权，默认不上传。
- 顶部"本次外发 N 项，被拦 M 项"；一键"以后这类不发"（把类别族关掉）。
- 发送前预览模式（可选，高敏类默认开）：展示中栏并让用户确认；与 T1/T2 档位的 approval 合并，不再弹第二个框。
- 保留期与清除：默认 30 天，设置里可一键清除；`original` 与 `mapping` 单独加密，清除后事件仍保留脱敏文本。

## 6. 端上评估计划

指标与门槛（v1 暂定，真机数据后修订）：

| 维度 | 数据 | 指标 / 门槛 |
|---|---|---|
| 分词器正确性 | HF 金样本（`ref_fp32.pkl` 的 143 窗口 ids/offsets，`61` §5.1）+ 全角数字、`ﬁ` 连字、emoji、混合脚本 | ids 与偏移 **100% 一致**（CI 门禁）|
| 数值对齐 | 同一批窗口的 logits：Swift CoreML vs Mac Python CoreML vs fp32 | token 一致率 ≥ 99.5%（Mac 上 int8 为 99.70%）|
| 精度 | benchmark v0.2 的 47 份（`inputs.json`），字符级金融 F1 | 与 Mac 差 ≤ 0.5 点（Mac 0.7115）；记录 P/R |
| 中文精度 | 用 `synthesize.py` 生成中文金融/聊天/短消息 + 人工抽检 100 条 | 中文召回单独报告；目标 ≥ 0.70；不达标就不放宽开关默认 |
| 规则层 | 校验位单测（真/假卡号、真/假身份证）、`HiCoreTests.redactAndRehydrate`（`HiCoreTests.swift:39-46`）| 100% 通过；卡号误报率在含长数字串语料上 < 1% |
| 端到端泄漏 | 红队集：每条含已知敏感值，跑完整管线后对**外发请求体**做子串检查 | 已知值泄漏率：L0 覆盖类 = 0；模型类按召回报告，且"整条不发"路径 = 0 |
| 复敏 | 流式分片 fuzz（随机在任意位置切 delta）+ LLM 变形样本 | 复敏结果与不分片完全相同（属性测试，10⁴ 次）|
| 性能 | iPhone 13 Pro Max：128/256/512 × {CPU, ANE, GPU}，首次加载、热加载、峰值内存、30 次连续推理发热 | 128 形状 p95 < 150ms；512 p95 < 600ms；峰值内存 < 700MB；记录 ANE 是否被使用（Instruments Core ML 模板，`61` §5.3）|
| 能耗 | 连续 Ask 20 次的电量/温度 | 无 `.serious` 热状态 |
| 回归 | benchmark 评分器（`training/score.py` 与 benchmark 包 `score.py`，`60` §9）移植为端上/Mac 对照脚本 | 每次换模型版本必跑 |

分层报告：金融模型 vs 规则 vs 并集 的召回，按类别（尤其 `fin_auth_secret` 仅 169 条标注，`60` §7，需单独验证）。真实数据评估只用用户自己授权的、本机脱敏标注的样本，不外传。

## 7. Swift API 草图

目标：替换 `Redactor`，同时保持 `HiCoreTests.redactAndRehydrate`（`HiCoreTests.swift:39-46`）与 `HiBrain` 调用点最小改动。

```swift
// Packages/HiKit/Sources/HiCore/PrivacyCore/…（无 CoreML 依赖，扩展可链接）

public enum Family: String, Sendable { case credential, identity, finance, health, contact }

public enum Kind: String, Sendable, CaseIterable {
    case apiKey = "KEY", secret = "SECRET"
    case idCard = "ID", passport = "PASSPORT", name = "NAME", address = "ADDR", dob = "DOB"
    case bankCard = "CARD", account = "ACCT", money = "AMOUNT", date = "DATE", ref = "REF", org = "ORG", finText = "FIN"
    case phone = "PHONE", email = "EMAIL", ipv4 = "IP"
    public var family: Family { /* 查表，替代写死的 isSensitiveCategory */ }
    /// 兼容旧 API：finance/identity/health/credential 为 true
    public var isSensitiveCategory: Bool { family != .contact }
}

/// 半开区间，UTF-16 偏移（与 NSRange/NSString 一致）；内部检测器可用 scalar 偏移，出口统一转换。
public struct Span: Sendable, Hashable {
    public var range: Range<Int>
    public var kind: Kind
    public var confidence: Float
    public var source: DetectorID        // .regex / .financeModel / .pii / .lexicon
}

public protocol Detector: Sendable {
    var id: DetectorID { get }
    var version: String { get }
    /// 纯函数；不得持有或外发 text。
    func detect(_ text: String, context: DetectionContext) async throws -> [Span]
}
public struct DetectionContext: Sendable { public var language: Language?; public var budget: Duration? }

public struct RegexDetector: Detector { /* 现有 patterns + Luhn/ID 校验位 */ }
public struct LexiconDetector: Detector { /* 通讯录/Vault 词典 */ }
// PrivacyModel target（仅主 App）
public actor FinanceModelDetector: Detector { /* 懒加载、窗口化、unload() */ }

public struct SpanMerger: Sendable { public static func merge(_ spans: [Span], text: String) -> [Span] }

/// 会话级：占位符分配 + 映射 + 复敏。引用类型便于多轮共享。
public final class RedactionSession: @unchecked Sendable /* 内部用锁 */ {
    public struct Finding: Sendable, Hashable { public var kind: Kind; public var original: String; public var placeholder: String }
    public struct Result: Sendable {
        public var text: String
        public var findings: [Finding]
        public var spans: [Span]
        public var dropped: [DropReason]          // 因敏感开关/credential 被整条去掉的
        public func rehydrate(_ s: String) -> String   // 与旧 Redactor.Result 同名同义
    }
    public init(policy: SensitivePolicy, detectors: [any Detector])
    public func redact(_ text: String) async throws -> Result
    public func makeStreamRehydrator() -> StreamRehydrator
    /// 外发复检；失败抛 OutboundViolation。
    public func verifyOutbound(_ request: [ChatMessage]) throws
}

public struct StreamRehydrator: Sendable {
    public mutating func feed(_ delta: String) -> String
    public mutating func finish() -> String
}

public struct SensitivePolicy: Sendable, Codable {
    public var sendRedactedSensitive = true           // 默认开（产品决定）
    public var perFamily: [Family: Bool] = [:]        // 空 = 继承
}
```

兼容 shim（保证旧测试与调用点编译）：
```swift
public struct Redactor: Sendable {                 // 保留类型名，内部只用 RegexDetector，同步
    public typealias Kind = PrivacyKit.Kind
    public init(kinds: Set<Kind> = Set(Kind.allCases))
    public func redact(_ text: String) -> RedactionSession.Result   // 同步，仅 L0
}
```
- `HiBrain`：`redactor: Redactor` 改为 `session: RedactionSession`（按会话传入）；`allowSensitive` 改为读 `SensitivePolicy`。`guessIntent`/`ask` 改为 `try await session.redact`，流式输出走 `StreamRehydrator`。
- 测试：保留 `redactAndRehydrate` 原样（走 shim）；新增 `Luhn`、`CNIDChecksum`、`SpanMerger`、`StreamRehydrator` 分片、`SensitivePolicy` 整条丢弃、`OutboundViolation`、分词器金样本。
- 并发：Swift 6 严格并发；`RedactionSession` 内部用 `Mutex`（或改 actor + `await`，择一，由调用点数量决定；推荐 actor，shim 单独保持同步）。
- LLM endpoint 可配置（OpenAI/Anthropic 兼容，Token 用户自配）与本设计的关系：`ChatClient` 无论目标是谁，**必须经 `verifyOutbound`**，自配 endpoint 与 DeepSeek 同等对待（Token 本身存 Keychain，不进入任何日志与 Inspector）。

## 8. 里程碑

| 里程碑 | 内容 | 验收 |
|---|---|---|
| M0（0.5 周）| 本文评审；确认 `Kind` 列表、占位符协议、开关文案 | 评审通过 |
| M1（1 周）| `PrivacyCore`：Span/Detector/SpanMerger/RedactionSession/Redactor shim；Luhn+身份证校验；canonical key；会话级共用；旧测试全绿 | 单测 + `HiBrain` 切到 session |
| M2（1 周）| `StreamRehydrator` + 宽松匹配 + 外发复检 + `SensitivePolicy` 开关 UI；`HiBrain` 增量流 | 分片 fuzz 通过；泄漏红队集 L0 = 0 |
| M3（2 周，可与 M2 并行）| 最小 Unigram 分词器 + 金样本；`FinanceModelDetector`；span 解码移植 | 分词 ids/偏移 100%；Mac 上 F1 与 Python 差 ≤ 0.5 点 |
| M4（1 周）| **真机基准**（iPhone 13 Pro Max）：延迟、ANE 使用、内存、发热；定默认变体（int8 / int4b32）；ODR/下载与预热；内存告警卸载 | §6 性能门槛 |
| M5（1 周）| Inspector UI + `InspectorRecord`；手动遮盖/白名单；redaction_cache | 三栏可用，原文需 Face ID |
| M6（2 周）| L2：通讯录/Vault 词典、中文姓名地址启发式；中文评估集；health 词典；OPF Mac 试转评估 | 中文召回报告；决定 v2 路线（OPF / 蒸馏）|
| M7（并行，需 GPU）| xlm-roberta-base 蒸馏（金融+PII 共头，约 115MB int8，预计 -1~3 F1，`61` §6）| 若真机 large 不达标则升为主线 |
| 发布阻塞项 | privacy-codec 已定为自有闭源；仍需复核 XLM-R（MIT 署名）/OPF 许可、训练数据（gpt-5.5 合成）商用条款；Piiranha（CC BY-NC-ND）禁用 | 法务确认 |

## 9. 风险与待定

1. 金融召回 ~0.70、benchmark 与合成 dev 差距大（0.72 vs 0.949，`60` §6）：产品文案不得宣称"保证脱敏"；Inspector 与开关是兜底。
2. 中文与短文本未验证：M3/M6 前不得把 L1 当作默认外发的充分条件。
3. 真机延迟/内存仅为推算（`61` §4）；A15 ANE 对 int8 是否可用待测。
4. health/identity 无模型类别：v1 靠规则与词典，召回低，开关默认开时需在设置页明示这一点——**这与"默认开"的产品决定有张力，建议产品确认文案。**
5. 占位符被 LLM 改写/编造数值无法 100% 检出（§2.3）。
6. 用户自配 endpoint 的可信度不同：建议 Inspector 里显示 endpoint 域名，并对非白名单域名首次外发弹确认。
