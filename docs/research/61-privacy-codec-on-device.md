# 61 · privacy-codec 金融模型上端（Core ML）可行性实验

实验日期 2026-12-01。模型：dmax `/root/privacy-codec/train-work/ckpt-xlmr-s12`（XLM-R large，24 层 / hidden 1024 / 16 标签，fp32 2.2GB，阈值 0.5，dev F1 0.949，见该目录 `config.json`、`threshold.json`）。仓库引用均相对 `/data/projs/anet-ios/refs/privacy-codec`。脚本与原始结果：`docs/research/61-assets/`（`build.py` `compress.py` `ref.py` `evalml.py` `bench.py` `vocab.py`，`results.jsonl` `bench.jsonl`）。dmax 上原件在 `/root/anethi-coreml`（只读未改动 `/root/privacy-codec`，全程 CPU，`CUDA_VISIBLE_DEVICES=""`），mac 上在 `~/work/anethi-coreml`。

## 结论（先看这里）

1. **能上端，而且精度几乎无损。** 词表裁剪 + int8 权重量化后，329MB 的 `.mlpackage` 在 47 份 benchmark 文档上字符级金融 F1 为 0.7115，fp32 为 0.7157，只差 0.42 个百分点；逐 token argmax 一致率 99.70%。
2. **推荐：`pruned_int8`（329MB，ANE 友好）为首选；`pruned_int4b32`（186MB）作为小体积备选，但它在 ANE 上不可用（会退到 CPU，544ms/512 token），只能走 GPU/CPU。**
3. **4-bit 调色板（palettize 4bit，per-grouped-channel）不可用**：224MB 但 F1 掉到 0.612（-10.3 点），召回从 0.70 掉到 0.50，除非做量化感知微调，否则放弃。
4. 体积仍然偏大（300MB 级）。不要打进 App 主包，走 On-Demand Resources / 首次使用下载。中期方案是蒸馏到 xlm-roberta-base（估 ~60–115MB，见 §6）。
5. 延迟（Mac M5 Pro，512 token 窗口）：CPU_ONLY 约 140ms，CPU+ANE 约 43ms，CPU+GPU 约 16ms，`ALL` 在 Mac 上实际选了 GPU。A15 估计 150–400ms/窗口，**必须真机验证**（§5.3）。
6. 注意：这个模型**只出 15 类金融标签**，姓名、证件号、电话、邮箱等 PII 仍靠现有正则（`Packages/HiKit/Sources/HiCore/Privacy.swift`）或另一个 PII 层，不能替代。

## 1. 转换过程与踩坑（每步命令见 assets 脚本）

- dmax：`python3 -m venv --system-site-packages venv && pip install coremltools`，PyPI 直连可用（coremltools 9.0）。torch 2.13 / transformers 5.14.1 官方未测，但转换成功。Linux 上 coremltools 没有 `libcoremlpython`，只能转换/量化/保存，不能 predict（预期内）。
- **坑 1**：直接 `torch.jit.trace(HF 模型)` 后 `ct.convert` 报 `NotImplementedError: PyTorch convert function for op 'new_ones'`（transformers 5.x 构造 attention mask 引入）。解决：手写等价 forward（`build.py` 里 `Wr`，embedding + 24 层 self-attention + FFN + classifier + softmax），用 `m.roberta.*` 的原权重。与 HF 输出最大差 5.4e-7（fp32）。
- **坑 2**：想要可变长度，`view(B, L, ...)` 会把 L 烧成常量。改用 `view(1, -1, 16, 64)`，trace 在 512 上，再以 `ct.EnumeratedShapes([128, 256, 512])` 转换，成功，三个形状在 Mac 上都跑通且精度一致。输出直接在模型内做 softmax（`probs`，shape `[1, L, 16]`），端上不再做 softmax。
- 目标：`mlprogram`、`minimum_deployment_target=iOS18`、`compute_precision=FLOAT16`。iOS18 是因为 per-grouped-channel 调色板和 int4 分块量化需要；App 本身是 iOS 26+，没问题。
- **坑 3**：4-bit 调色板 group_size=16 要求通道数被 16 整除，`position_embeddings`（514 行）被跳过；完整词表 250002 行同理，所以完整词表的 pal4 只有 635MB。裁剪词表 39636 行同样不整除，嵌入表在 pal4 下也没压。若要压嵌入，需把词表 pad 到 16 的倍数（未做）。
- int8/int4 量化时有 `RuntimeWarning: invalid value encountered in cast`，来自 coremltools 对 fp16 权重的 round/cast，结果精度验证无异常。
- 数据传输：dmax→mac 经 Linux 中转极慢（约 20KB/s）；改用 ssh agent 转发，让 mac 直接 `scp root@10.253.20.5:...` 拉取，多流并行约 1MB/s。（mac 能直连 dmax:22。）

## 2. 词表裁剪

250002 词中，嵌入矩阵是 250002×1024，fp32 1.02GB / fp16 512MB，占 fp16 总体积近一半。

- 训练语料（`data/train/synth-1.json`、`synth-2.json`，各 800 文档）实际出现 19,871 个不同 token；加上 benchmark 共 19,874。
- 保留集 = 特殊符号前 4 个 ∪ 训练语料出现过的 token ∪ 所有纯 CJK/全角标点词片（17,186）∪ 长度 ≤3 的纯 ASCII 词片，共 **39,636** 个。**benchmark 的 token 没有参与选择**，所以 benchmark 上的数字没有乐观偏差（`build.py:14-24`）。
- 效果：fp16 1.1GB → 656MB（-40%）；int8 535MB → 329MB。精度代价：fp16 token 一致率 99.77%（对比完整词表 int8 99.87%，两者量化方式不同，差异约 0.1 点），F1 0.7139 对 0.7141，可以忽略。
- 极端方案：只保留训练语料出现的 19.9k 个 token，嵌入再省约 20MB（int8），但未见字会全部落成 `<unk>`，风险高，不推荐。保留 ASCII≤3 + 全部 CJK 是安全的折中。
- 端上需要一张 `old2new` 映射表（250002 项，uint16 约 500KB，`old2new.npy`/`keep_pruned.json`），分词后把原 id 映射成新 id，不在保留集的映射为 `<unk>`(3)；`<pad>`(1) 映射后不变。

## 3. 结果表

测试集：benchmark v0.2 全部 47 份文档（`benchmarks/finance-positive-v0.2.zip` 的 `benchmark.json`），按训练同款窗口（max_length 512、stride 128，`training/train.py:35-38`）切成 143 个窗口、63,718 个 token；窗口内取最小的 ≥ 长度的枚举形状（128/256/512）补 pad，窗口间概率平均（`train.py:81-106`），再用 `training/spans.py:11` 的 `spans_from`（阈值 0.5）出 span，`spans.py:45` 的 `char_scores` 算字符级 F1。fp32 PyTorch 参照 F1 = **0.7157**（P 0.735 / R 0.698），与 README 的 71.7% 吻合。

「span F1 差」= 变体 F1 − 0.7157。「Mac CPU / ANE / GPU」= 单个 512 窗口预测中位数，15 次，预热 3 次（`bench.py`），compute units 分别为 `CPU_ONLY`、`CPU_AND_NE`、`CPU_AND_GPU`。

| 变体 | 体积 | token 一致率 vs fp32 | span F1（差） | Mac CPU | Mac ANE | Mac GPU | 建议 |
|---|---|---|---|---|---|---|---|
| PyTorch fp32（参照） | 2.2GB | 100% | 0.7157（0） | – | – | – | 基线 |
| full fp16 | 1.1GB | 未测* | 未测* | – | – | – | 太大 |
| full int8 | 535MB | 99.87% | 0.7141（-0.16） | ≈141† | ≈43† | ≈16† | 不如裁剪版 |
| pruned fp16 | 656MB | 99.77% | 0.7139（-0.18） | 138ms | 51ms | 16ms | 精度上限，体积大 |
| **pruned int8** | **329MB** | 99.70% | **0.7115（-0.42）** | 141ms | **43ms** | 16ms | **首选** |
| pruned pal6（分组 16） | 298MB | 99.57% | 0.7096（-0.61） | 137ms‡ | – | 16ms‡ | 无优势 |
| pruned pal4（分组 16） | 224MB | 95.78% | 0.6124（-10.33） | 124ms | 42ms | 18ms | 不可用 |
| **pruned int4 b32** | **186MB** | 98.73% | **0.7135（-0.22）** | 138ms | **544ms（退回 CPU）** | 16ms | **小体积备选，仅 GPU/CPU** |

\* full fp16 1.1GB 没传到 mac（链路太慢，见 §1），full int8 已测，足以说明裁剪前后精度相当。
† full int8 的延迟没有单独跑 `bench.py`，计算图与 pruned 相同，仅嵌入 gather 不同，按 pruned 数字估计；`results.jsonl` 里有其 512 窗口 CPU 138ms、ALL 16ms 的实测。
‡ pal6 取自 `results.jsonl` 的 `evalml.py` 中位数（非 `bench.py`）。

其他观察：
- 128/256 形状在 `results.jsonl` 里的延迟（`ALL`）包含首次编译/加载，不可参考；`bench.py` 预热后数据为：pruned int8 CPU 32/62/141ms，ANE 6.4/16.7/43ms，GPU 5.6/8.4/16ms（对应 128/256/512）。
- `ALL` 在 M5 Pro 上等同于 GPU 的速度（Mac 的 GPU 很强）；iPhone 上 `ALL` 的调度会不同，别照搬。
- int4 b32 在 ANE 上 544ms：ANE 不支持分块 int4 权重，整图退回 CPU。A15 的 ANE 更老，大概率同样不行。要在 ANE 上跑就用 int8（或 fp16/pal）。
- 预测一致的 token 里，`max_prob_diff` 接近 1 说明有个别边界 token 在阈值处翻转，对 span 影响见上面的 F1。
- 局限：47 份文档、其中 38 份英文（`baselines/results/summary-v0.2.json`），中文样本少，量化对中文的影响需要补测；benchmark 的绝对 F1（0.72）远低于合成 dev 的 0.949，模型实际召回仍有限，这是模型本身的问题，不是量化的问题。

## 4. A15（iPhone 13 Pro Max）延迟估计

没有真机数据，下面仅为推算，真机后以实测为准。

- 依据：M5 Pro 上 pruned int8 为 CPU 141ms / ANE 43ms / GPU 16ms（512 token）。A15 的 CPU 单核约为 M5 的 1/2–1/3，ANE 16 核 15.8 TOPS，GPU 5 核约 1.4 TFLOPS（M5 Pro GPU 大一个数量级以上）。
- 估计每 512 窗口：CPU 300–450ms，ANE 150–250ms，GPU 150–250ms。首次加载/ANE 编译可能 2–10 秒，应在 App 启动后后台预热，并缓存编译结果。
- 一条聊天消息（100–300 token，用 128/256 形状）约 20–100ms。长文档按窗口数线性增长（stride 128 → 约 1.3 倍重叠）：约 3000 token 的文档约 8 个窗口，1.5–3 秒，可接受（只在发送前执行一次，可显示进度）。
- 内存：int8 权重 329MB，加激活，预计峰值约 500–700MB；13 Pro Max 为 6GB，要放在后台，且需在内存告警时卸载。

## 5. 端上集成与分词

### 5.1 分词器

XLM-R 用 SentencePiece Unigram，导出的 `tokenizer.json` 为 17MB，结构：normalizer = `Precompiled`（sentencepiece 的 NFKC 字符映射表）、pre_tokenizer = `WhitespaceSplit` + `Metaspace(▁, prepend always)`、model = `Unigram`（250002 词，unk_id 3，无 byte fallback）、post_processor = `<s> A </s>`。

- 已核实 `huggingface/swift-transformers`（2026-11-06 版）的 `Tokenizers` 包支持这套组合：`Sources/Tokenizers/Normalizer.swift:53,74`（`PrecompiledNormalizer` 带 `PrecompiledCharsmap` 解析）、`UnigramTokenizer.swift`、`TokenLattice.swift`（Viterbi 格）。**但它的公开 API 不返回字符偏移**，只给 id。我们的流程需要偏移来把 token 概率还原到字符区间（`spans_from` 逐字符取概率）。
- **推荐方案：自己写一个最小 Unigram 分词器**（约 300 行 Swift），读 `tokenizer.json`，复用 swift-transformers 的 charsmap 解析思路（或直接依赖其 `Tokenizers` 作为 normalizer/词表来源）。步骤：
  1. 逐 Unicode scalar 过 charsmap 得到规范化文本，同时记录每个输出 scalar 对应的原文 scalar 下标（对应表）；
  2. 按空白切分，每段前加 `▁`；
  3. 对每段做 Viterbi（词表的 log 概率分数），记录每个词片起止在规范化文本的位置，用对应表映射回原文偏移；
  4. 加 `<s>`/`</s>`，过 `old2new` 映射，窗口化（512，stride 128，与 `train.py:35-38` 一致）。
- **逐字符规范化是安全的**：在 dmax 上用 HF `tokenizers` 对 bench + synth-1 共 247 篇文档比较，`normalize(整篇) == concat(normalize(单字符))` 对所有文档成立（0 篇不同），因此对应表可以按 scalar 做。偏移用 Unicode scalar（Python 的 code point）下标，对应 Swift 的 `unicodeScalars`；与 Swift `String` 的 UTF-16/字素下标换算要集中在一处，否则 emoji、组合字符会错位。
- 验证方案：把 HF 分词输出（ids + offsets）存成金样本（本次 `ref_fp32.pkl` 就有 143 个窗口的 ids/offsets），Swift 单测要求 ids 与偏移 100% 一致；再加全角数字、`ﬁ` 连字、NBSP、emoji、CJK 的专项用例。
- 也可以导出 sentencepiece `.model`，但没有现成的 Swift 包，不比上面的方案省事。

### 5.2 输出到脱敏

`probs[:, 0] < 0.5` 为命中，类别取其余 15 类 argmax（`spans.py:11-43` 的逻辑：单个空格补连、按换行截断、去尾空白），可直接移植到 Swift，约 60 行。窗口间重叠部分的概率要按字符平均。可以映射到现有占位符（`⟦AMOUNT_1⟧` 之类），按 §3 数据分级决定哪些类别默认脱敏。

### 5.3 真机测试清单

1. 把 `pruned_128-256-512_int8.mlpackage` 放进 Xcode 工程（`Models/`），先在 iPhone 13 Pro Max 上跑 `bench.py` 等价的 Swift 基准（3 个形状 × 4 种 computeUnits）；
2. 看 ANE 是否真的被用到（Instruments 的 Core ML 模板）、首次加载耗时、内存峰值、发热；
3. 用 `results.jsonl` 同样的 47 篇文档在真机上跑一遍，比对 Mac 的 F1。

## 6. 如果端上还是太大/太慢：蒸馏方案

当前 large 变体的变量是体积（≥186MB）和 A15 上约 0.2–0.4 秒/窗口。若真机上不理想，则蒸馏：

| 学生模型 | 参数（裁剪词表 40k） | fp16 | int8 | 备注 |
|---|---|---|---|---|
| xlm-roberta-base（12 层/768，保留原分词器） | 12×7.1M + 40k×768 ≈ **115M** | ~230MB | ~115MB | 首选；ANE 友好；可直接复用 `training/train.py` |
| multilingual-MiniLM-L12-H384（同 XLM-R 分词器） | 12×1.8M + 40k×384 ≈ **37M** | ~74MB | ~37MB | 更小更快，精度风险更大 |
| 4-bit/分块 int4 的 base | ≈ 115M × 0.5B | – | ~60MB | 但 ANE 不支持，只能 GPU |

做法与可复用资产：
- **复用**：`training/train.py`（`windows`/`features`/`batches`/`evaluate`，`--model` 参数可直接换成 base）、`training/spans.py`、`training/score.py`、`data/train/synth-1.json` `synth-2.json`（合成数据 1,600 篇）、`training/synthesize.py`（再合成更多，尤其中文/中英混排，与产品场景（微信/支付宝/银行短信）更接近）、本次的 `build.py`/`compress.py`/`evalml.py`（转换与评估管线）。dmax 上已有 `ckpt-mdeberta-s1`、`ckpt-xlmr-s1`，说明 base 级别训练已经在做，可以对照 base 直接训练与蒸馏的差别。
- **新增**：蒸馏损失（教师 `ckpt-xlmr-s12` 的 softmax 概率与学生 KL，加原硬标签 CE，温度 2–4）；学生词表直接用裁剪词表初始化嵌入（从 base 的嵌入子集拷贝）；教师在**无标注**文本上打伪标签（日常聊天、账单截图 OCR 文本、短信），扩充数据；训练时即做 QAT 或量化感知评估，避免 4-bit 的掉点。
- 预计：base 蒸馏损失 1–3 个 F1 点，体积/延迟约为 large 的 1/3；MiniLM 损失可能 3–6 点，要看产品对召回的要求。需要 GPU 训练，dmax 的 A40 目前被占用，这一步要等可用卡（本次实验没用 GPU）。

## 7. 建议的下一步

1. 真机验证 `pruned_int8`（§5.3），同时验证 `pruned_int4b32` 的 GPU 路径，选定默认变体；
2. 写 Swift 最小 Unigram 分词器 + 金样本单测（§5.1），再写 Core ML 推理 + span 解码，接入 `Redactor`，作为 `Privacy.swift` 正则层之后的第二层，结果合并后再发 DeepSeek；
3. 模型文件走 On-Demand Resources 或首次下载，不进主包；加用户开关（金融类默认开，可关闭）；
4. 补测中文：用 `synthesize.py` 生成中文金融样本，在 Mac 上复测 int8/int4 的精度；
5. 并行启动蒸馏（§6），等 A40 空闲或申请卡；
6. 模型本身召回只有 0.70，超出量化问题：产品层面应把它视为“补充层”，不是唯一防线，发送前仍需正则与规则兜底。

## 附：产物位置

- mac `~/work/anethi-coreml/`：`pruned_128-256-512_{fp16,int8,int4b32,pal4,pal6}.mlpackage`、`full_128-256-512_int8.mlpackage`、`tokenizer.json`、`old2new.npy`、`keep_pruned.json`、`ref_fp32.pkl`、`results.jsonl`、`bench.jsonl`、venv。
- dmax `/root/anethi-coreml/`：以上全部，另有 `full_128-256-512_{fp16,pal4,pal6}.mlpackage`、`venv`。
